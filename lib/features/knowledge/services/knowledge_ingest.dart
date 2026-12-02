import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:pdfrx/pdfrx.dart';
import 'package:xml/xml.dart';

import '../../../services/local_db_service.dart';
import '../../../services/supabase_auth_service.dart';
import 'knowledge_local.dart';

/// Документ базы знаний ИИ.
class KnowledgeDoc {
  final String id;
  final String title;
  final String? fileName;
  final DateTime? createdAt;
  const KnowledgeDoc({
    required this.id,
    required this.title,
    this.fileName,
    this.createdAt,
  });

  factory KnowledgeDoc.fromJson(Map<String, dynamic> j) => KnowledgeDoc(
        id: '${j['id']}',
        title: '${j['title'] ?? ''}',
        fileName: j['file_name'] as String?,
        createdAt: DateTime.tryParse('${j['created_at'] ?? ''}'),
      );
}

/// Извлечение текста, нарезка на чанки и загрузка в Supabase (FTS RAG).
class KnowledgeIngest {
  final SupabaseAuthService auth;
  final LocalDbService? db;
  final http.Client Function() clientFactory;
  KnowledgeIngest(this.auth, {this.db, http.Client Function()? clientFactory})
      : clientFactory = clientFactory ?? http.Client.new;

  /// PDF → текст (pdfrx). Сканы без текстового слоя дадут пустой текст —
  /// OCR отложен.
  static Future<String> extractPdf(Uint8List bytes) async {
    final doc = await PdfDocument.openData(bytes);
    try {
      final buf = StringBuffer();
      for (final page in doc.pages) {
        final text = await page.loadText();
        buf.writeln(text.fullText);
      }
      return buf.toString();
    } finally {
      await doc.dispose();
    }
  }

  /// DOCX → текст: распаковываем ZIP и читаем word/document.xml.
  static String extractDocx(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final file = archive.findFile('word/document.xml');
    if (file == null) return '';
    final xmlStr = utf8.decode(file.content as List<int>);
    final doc = XmlDocument.parse(xmlStr);
    return doc.findAllElements('w:t').map((e) => e.text).join(' ');
  }

  static Future<String> extract({
    required String fileName,
    required Uint8List bytes,
  }) async {
    final name = fileName.toLowerCase();
    if (name.endsWith('.pdf')) return extractPdf(bytes);
    if (name.endsWith('.docx')) return extractDocx(bytes);
    throw ArgumentError('Поддерживаются PDF и DOCX');
  }

  /// Режем по словам с перекрытием, чтобы не терять контекст на границе.
  static List<String> chunk(String text, {int size = 350, int overlap = 50}) {
    final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return const [];
    final chunks = <String>[];
    for (var i = 0; i < words.length; i += size - overlap) {
      final end = (i + size).clamp(0, words.length);
      chunks.add(words.sublist(i, end).join(' '));
      if (end == words.length) break;
    }
    return chunks;
  }

  Map<String, String>? _headers(String? token) {
    if (!auth.hasBase) return null;
    return {
      'apikey': auth.anonKey,
      'Authorization': 'Bearer ${token ?? auth.anonKey}',
      'Content-Type': 'application/json',
      'Prefer': 'return=representation',
    };
  }

  Future<List<KnowledgeDoc>> list({int limit = 50}) async {
    final local = db == null
        ? const <KnowledgeDoc>[]
        : [
            for (final r in LocalKnowledge.documents(db!))
              KnowledgeDoc(
                id: '${r['id']}',
                title: '${r['title']}',
                fileName: r['fileName'] as String?,
                createdAt: DateTime.tryParse('${r['created_at'] ?? ''}'),
              ),
          ];
    final h = _headers(auth.isSignedIn ? await auth.ensureFreshToken() : null);
    if (h == null) return local;
    final client = clientFactory();
    try {
      final res = await client.get(
        Uri.parse(
            '${auth.url}/rest/v1/knowledge_documents?select=*&order=created_at.desc&limit=$limit'),
        headers: h,
      ).timeout(const Duration(seconds: 25));
      if (res.statusCode >= 300) return local;
      final rows = jsonDecode(utf8.decode(res.bodyBytes)) as List;
      return [
        for (final r in rows) KnowledgeDoc.fromJson(r as Map<String, dynamic>),
        ...local,
      ];
    } catch (_) {
      return local;
    } finally {
      client.close();
    }
  }

  Future<void> delete(String id) async {
    if (db != null && id.startsWith('local-')) {
      LocalKnowledge.delete(db!, id);
      return;
    }
    if (db != null) LocalKnowledge.delete(db!, id);
    final h = _headers(auth.isSignedIn ? await auth.ensureFreshToken() : null);
    if (h == null) return;
    final client = clientFactory();
    try {
      await client.delete(
        Uri.parse('${auth.url}/rest/v1/knowledge_documents?id=eq.$id'),
        headers: h,
      ).timeout(const Duration(seconds: 25));
    } finally {
      client.close();
    }
  }

  /// Загружает документ: создаёт запись и вставляет чанки пачками.
  Future<KnowledgeDoc> upload({
    required String fileName,
    required Uint8List bytes,
  }) async {
    final token = auth.isSignedIn ? await auth.ensureFreshToken() : null;
    final h = _headers(token);
    final text = await extract(fileName: fileName, bytes: bytes);
    final chunks = chunk(text);
    if (chunks.isEmpty) {
      throw StateError('В документе не найден текст (скан без OCR?)');
    }
    if (h == null) {
      if (db == null) throw StateError('Сначала подключите личную базу Supabase');
      return _localDoc(fileName, chunks);
    }
    final client = clientFactory();
    try {
      final docRes = await client.post(
        Uri.parse('${auth.url}/rest/v1/knowledge_documents'),
        headers: h,
        body: jsonEncode({
          'title': fileName,
          'file_name': fileName,
          'mime': fileName.toLowerCase().endsWith('.pdf')
              ? 'application/pdf'
              : 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
          'size_bytes': bytes.length,
        }),
      ).timeout(const Duration(seconds: 30));
      if (docRes.statusCode >= 300) {
        throw StateError('Не удалось создать документ: ${docRes.statusCode}');
      }
      final docRow =
          (jsonDecode(utf8.decode(docRes.bodyBytes)) as List).first as Map<String, dynamic>;
      final doc = KnowledgeDoc.fromJson(docRow);
      // Пачками по 50 чанков, чтобы не упереться в лимит тела запроса.
      for (var i = 0; i < chunks.length; i += 50) {
        final batch = chunks.skip(i).take(50).toList();
        final rows = [
          for (var j = 0; j < batch.length; j++)
            {'document_id': doc.id, 'chunk_index': i + j, 'content': batch[j]},
        ];
        final res = await client
            .post(Uri.parse('${auth.url}/rest/v1/knowledge_chunks'),
                headers: h, body: jsonEncode(rows))
            .timeout(const Duration(seconds: 40));
        if (res.statusCode >= 300) {
          throw StateError('Не удалось сохранить чанки: ${res.statusCode}');
        }
      }
      return doc;
    } catch (_) {
      if (db == null) rethrow;
      // Облачные RAG-таблицы ещё не созданы — сохраняем локально.
      return _localDoc(fileName, chunks);
    } finally {
      client.close();
    }
  }

  KnowledgeDoc _localDoc(String fileName, List<String> chunks) {
    final id = LocalKnowledge.addDocument(
      db!,
      title: fileName,
      fileName: fileName,
      chunks: chunks,
    );
    return KnowledgeDoc(
      id: id,
      title: fileName,
      fileName: fileName,
      createdAt: DateTime.now(),
    );
  }
}

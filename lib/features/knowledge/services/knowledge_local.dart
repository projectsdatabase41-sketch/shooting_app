import 'dart:convert';

import '../../../services/local_db_service.dart';

/// Локальный запасной вариант базы знаний ИИ: если RAG-таблицы в Supabase
/// ещё не созданы, документы сохраняются на устройстве и поиск работает по
/// ним. Это не замена облачной базе, но функция не выглядит «мёртвой».
class LocalKnowledge {
  LocalKnowledge._();

  static bool _ready = false;

  static void ensure(LocalDbService db) {
    if (_ready) return;
    db.db.execute('''
      create table if not exists ai_knowledge_docs (
        id text primary key,
        title text not null,
        file_name text,
        created_at text not null
      )
    ''');
    db.db.execute('''
      create table if not exists ai_knowledge_chunks (
        id integer primary key autoincrement,
        document_id text not null,
        chunk_index integer not null,
        content text not null
      )
    ''');
    db.db.execute(
        'create index if not exists ai_knowledge_chunks_doc on ai_knowledge_chunks(document_id)');
    _ready = true;
  }

  static String addDocument(
    LocalDbService db, {
    required String title,
    String? fileName,
    required List<String> chunks,
  }) {
    ensure(db);
    final id = 'local-${DateTime.now().microsecondsSinceEpoch}';
    db.db.execute(
      'INSERT INTO ai_knowledge_docs (id, title, file_name, created_at) VALUES (?, ?, ?, ?)',
      [id, title, fileName, DateTime.now().toUtc().toIso8601String()],
    );
    for (var i = 0; i < chunks.length; i++) {
      db.db.execute(
        'INSERT INTO ai_knowledge_chunks (document_id, chunk_index, content) VALUES (?, ?, ?)',
        [id, i, chunks[i]],
      );
    }
    return id;
  }

  static List<Map<String, dynamic>> documents(LocalDbService db) {
    ensure(db);
    return db.db.select(
        'SELECT id, title, file_name AS fileName, created_at FROM ai_knowledge_docs ORDER BY created_at DESC');
  }

  static void delete(LocalDbService db, String id) {
    ensure(db);
    db.db.execute('DELETE FROM ai_knowledge_chunks WHERE document_id = ?', [id]);
    db.db.execute('DELETE FROM ai_knowledge_docs WHERE id = ?', [id]);
  }

  /// Простой поиск: чанк, где встречается больше слов запроса, идёт выше.
  static List<Map<String, String>> search(
    LocalDbService db,
    String query, {
    int limit = 5,
  }) {
    ensure(db);
    final words = query
        .toLowerCase()
        .split(RegExp(r'[^a-zа-яё0-9]+'))
        .where((w) => w.length >= 3)
        .toSet();
    if (words.isEmpty) return const [];
    final rows = db.db.select(
        'SELECT c.content, d.title FROM ai_knowledge_chunks c JOIN ai_knowledge_docs d ON d.id = c.document_id');
    final scored = <(int, String, String)>[];
    for (final r in rows) {
      final content = '${r['content'] ?? ''}';
      final low = content.toLowerCase();
      final score = words.where(low.contains).length;
      if (score > 0) scored.add((score, '${r['title'] ?? ''}', content));
    }
    scored.sort((a, b) => b.$1.compareTo(a.$1));
    return [
      for (final s in scored.take(limit)) {'title': s.$2, 'content': s.$3},
    ];
  }

  /// Заглушка для тестов/JSON.
  static String toJson(List<Map<String, String>> hits) => jsonEncode(hits);
}

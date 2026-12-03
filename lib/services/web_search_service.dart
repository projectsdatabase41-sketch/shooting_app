import 'dart:convert';

import 'package:http/http.dart' as http;

import '../i18n/i18n.dart';
import 'ai_settings.dart';

/// Поиск в интернете с ответом ИИ прямо в приложении: Gemini с
/// инструментом «Google Search» (grounding) сам ищет, читает страницы и
/// пишет ответ со ссылками на источники. Нужен собственный бесплатный
/// ключ Gemini (aistudio.google.com) — `AiSettings.geminiKey`.
class WebSearchService {
  final AiSettings settings;
  final http.Client Function() clientFactory;
  WebSearchService(this.settings, {http.Client Function()? clientFactory})
      : clientFactory = clientFactory ?? http.Client.new;

  /// Список по очереди: если у ключа нет доступа к первой модели (404) —
  /// пробуем следующую.
  static const models = ['gemini-2.5-flash', 'gemini-2.0-flash'];

  bool get configured =>
      settings.tavilyKey.isNotEmpty || settings.geminiKey.isNotEmpty;

  /// Поиск через наш сервер (Tavily): ключи живут в секретах воркера, поэтому
  /// работает без своего ключа Gemini. Возвращает адрес воркера и токен
  /// входа в мессенджер; null — сервер недоступен, идём прежним путём.
  static Future<({String url, String token})?> Function()? serverProvider;

  /// Поиск через сервер: ответ уже отфильтрован и укорочен там.
  Future<({String text, List<({String title, String url})> sources})?> _searchServer(
    ({String url, String token}) server,
    String query, {
    bool structured = false,
  }) async {
    final client = clientFactory();
    try {
      final res = await client
          .post(
            Uri.parse('${server.url}/search'),
            headers: {
              'Authorization': 'Bearer ${server.token}',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'query': query}),
          )
          .timeout(const Duration(seconds: 45));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(utf8.decode(res.bodyBytes));
      if (data is! Map) return null;
      final answer = '${data['answer'] ?? ''}'.trim();
      final results = (data['results'] as List? ?? const [])
          .whereType<Map>()
          .map((r) => (
                title: '${r['title'] ?? ''}'.trim(),
                url: '${r['url'] ?? ''}'.trim(),
                content: '${r['content'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim(),
              ))
          .where((r) => r.url.isNotEmpty)
          .toList();
      if (answer.isEmpty && results.isEmpty) return null;
      final buf = StringBuffer();
      if (answer.isNotEmpty) buf.writeln(answer);
      if (structured) {
        for (final r in results.take(4)) {
          if (r.content.isEmpty) continue;
          buf.writeln('• ${r.title.isEmpty ? r.url : r.title}: ${_shorten(r.content, 220)}');
        }
      }
      return (
        text: buf.toString().trim(),
        sources: [for (final r in results) (title: r.title.isEmpty ? r.url : r.title, url: r.url)],
      );
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// Прямой поиск через Tavily по своему ключу (отзыв 03.12): без сервера
  /// и без ключа Gemini.
  Future<({String text, List<({String title, String url})> sources})?>
      _searchTavily(String query, {bool structured = false}) async {
    final key = settings.tavilyKey;
    if (key.isEmpty) return null;
    final client = clientFactory();
    try {
      final res = await client
          .post(
            Uri.parse('https://api.tavily.com/search'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'api_key': key,
              'query': query,
              'max_results': 5,
              'include_answer': true,
              'search_depth': 'basic',
            }),
          )
          .timeout(const Duration(seconds: 45));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(utf8.decode(res.bodyBytes));
      if (data is! Map) return null;
      final answer = '${data['answer'] ?? ''}'.trim();
      final results = (data['results'] as List? ?? const [])
          .whereType<Map>()
          .map((r) => (
                title: '${r['title'] ?? ''}'.trim(),
                url: '${r['url'] ?? ''}'.trim(),
                content:
                    '${r['content'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim(),
              ))
          .where((r) => r.url.isNotEmpty)
          .toList();
      if (answer.isEmpty && results.isEmpty) return null;
      final buf = StringBuffer();
      if (answer.isNotEmpty) buf.writeln(answer);
      if (structured) {
        for (final r in results.take(4)) {
          if (r.content.isEmpty) continue;
          buf.writeln('• ${r.title.isEmpty ? r.url : r.title}: '
              '${_shorten(r.content, 220)}');
        }
      }
      return (
        text: buf.toString().trim(),
        sources: [
          for (final r in results)
            (title: r.title.isEmpty ? r.url : r.title, url: r.url)
        ],
      );
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  static String _shorten(String s, int max) => s.length <= max ? s : '${s.substring(0, max - 1)}…';

  Future<({String text, List<({String title, String url})> sources})> search(
      String query,
      {bool structured = false}) async {
    // Сначала сервер: он умеет искать без ключа пользователя и уже отдаёт
    // отфильтрованный короткий ответ (Tavily + кэш на сутки в R2).
    if (settings.searchProvider == 'tavily') {
      final own = await _searchTavily(query, structured: structured);
      if (own != null) return own;
    }
    final server = await serverProvider?.call();
    if (server != null) {
      final viaServer = await _searchServer(server, query, structured: structured);
      if (viaServer != null) return viaServer;
    }
    if (!configured) throw StateError('no key');
    Object? lastError;
    for (final model in models) {
      final client = clientFactory();
      try {
        final res = await client
            .post(
              Uri.parse(
                  'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent'),
              headers: {
                'Content-Type': 'application/json',
                'x-goog-api-key': settings.geminiKey
              },
              body: jsonEncode({
                'systemInstruction': {
                  'parts': [
                    {
                      'text': 'You search the web and answer the user question based on what you find. '
                          'Answer in the language of the question, to the point, without padding; if the sources disagree — say so.'
                          '${structured ? ' Format: first line — a short title; then 3-7 short bullet points starting with "• " (facts, numbers, dates); '
                              'then, if useful, one line "Коротко:" with the takeaway. No long paragraphs, no markdown headings.' : ''}',
                    }
                  ],
                },
                'contents': [
                  {
                    'role': 'user',
                    'parts': [
                      {'text': query},
                    ],
                  },
                ],
                'tools': [
                  {'google_search': {}},
                ],
              }),
            )
            .timeout(const Duration(seconds: 60));
        if (res.statusCode == 404) {
          lastError = 'HTTP 404 ($model)';
          continue;
        }
        if (res.statusCode >= 400) {
          throw Exception(
              'HTTP ${res.statusCode}: ${utf8.decode(res.bodyBytes).split('\n').take(3).join(' ')}');
        }
        return parse(jsonDecode(utf8.decode(res.bodyBytes)));
      } finally {
        client.close();
      }
    }
    throw Exception('$lastError');
  }

  /// Отдельно от сети — чтобы разбор ответа проверялся тестом.
  static ({String text, List<({String title, String url})> sources}) parse(
      dynamic json) {
    final cands =
        (json is Map ? json['candidates'] : null) as List? ?? const [];
    if (cands.isEmpty) throw Exception(tr('Пустой ответ поиска'));
    final cand = cands.first as Map;
    final parts = ((cand['content'] as Map?)?['parts'] as List?) ?? const [];
    final text = parts.map((p) => (p as Map)['text'] ?? '').join().trim();
    final chunks =
        ((cand['groundingMetadata'] as Map?)?['groundingChunks'] as List?) ??
            const [];
    final seen = <String>{};
    final sources = <({String title, String url})>[];
    for (final c in chunks) {
      final web = (c as Map)['web'] as Map?;
      final url = '${web?['uri'] ?? ''}';
      if (url.isEmpty || !seen.add(url)) continue;
      sources.add((title: '${web?['title'] ?? url}', url: url));
    }
    if (text.isEmpty) throw Exception(tr('Поиск не вернул текст'));
    return (text: text, sources: sources);
  }
}

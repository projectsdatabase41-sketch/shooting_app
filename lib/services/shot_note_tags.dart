import 'local_db_service.dart';

/// Теги-подсказки для заметок к выстрелу (запрос 26.12.2026): самые
/// частые фразы из прошлых заметок уровня «выстрел». Тег — просто
/// предлагаемый текст, отдельной сущности-тега нет.

/// Нормализация фразы для подсчёта частоты: trim, lower-case,
/// схлопывание пробелов.
String normalizeShotNoteTag(String text) =>
    text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Топ-[limit] фраз из заметок к выстрелам (comments, level = 'shot')
/// с частотой не меньше [minCount], по убыванию частоты. Возвращает
/// пары (текст как написал пользователь в первый раз, частота).
/// Синхронно: чтение из локальной БД.
List<(String, int)> shotNoteTags(LocalDbService db,
    {int limit = 12, int minCount = 2}) {
  final rows = db.db.select("SELECT text FROM comments WHERE level = 'shot'");
  final counts = <String, int>{};
  final originals = <String, String>{};
  for (final r in rows) {
    final raw = '${r['text'] ?? ''}';
    final norm = normalizeShotNoteTag(raw);
    if (norm.isEmpty) continue;
    counts.update(norm, (c) => c + 1, ifAbsent: () => 1);
    originals.putIfAbsent(norm, () => raw.trim());
  }
  final frequent = counts.entries.where((e) => e.value >= minCount).toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return [
    for (final e in frequent.take(limit)) (originals[e.key]!, e.value)
  ];
}

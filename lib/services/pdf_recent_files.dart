import 'dart:convert';

import 'local_db_service.dart';

/// Имена недавно выбранных PDF-файлов: ИИ видит список, но не содержимое
/// (отзыв 04.12). Сами байты не сохраняются.
class PdfRecentFiles {
  PdfRecentFiles._();
  static const _key = 'pdf_recent_files';

  static List<String> list(LocalDbService db) {
    final rows =
        db.db.select('SELECT hex FROM color_prefs WHERE key = ?', [_key]);
    if (rows.isEmpty) return const [];
    try {
      return [for (final e in jsonDecode('${rows.first['hex']}') as List) '$e'];
    } catch (_) {
      return const [];
    }
  }

  static void remember(LocalDbService db, Iterable<String> names) {
    final merged = <String>[
      for (final n in names)
        if (n.trim().isNotEmpty) n.trim(),
      ...list(db),
    ];
    final unique = <String>[];
    for (final n in merged) {
      if (!unique.contains(n)) unique.add(n);
    }
    final tail = unique.take(20).toList();
    db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [_key, jsonEncode(tail)],
    );
  }
}

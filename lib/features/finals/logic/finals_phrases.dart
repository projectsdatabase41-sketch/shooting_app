import 'dart:convert';

import '../../../services/local_db_service.dart';

/// Свои фразы озвучки этапов финала (отзыв 03.12): «Пристрелка», «Старт»,
/// «Стоп», «Финал окончен» и т.п. Хранятся в color_prefs, применяются в
/// PhaseAnnouncer.
class FinalsPhrases {
  FinalsPhrases._();
  static const _key = 'finals_custom_phrases';

  static const phases = ['sighting', 'loading', 'shooting', 'grace', 'finished'];

  static String label(String phase) => switch (phase) {
        'sighting' => 'Пристрелка',
        'loading' => 'Заряжай',
        'shooting' => 'Старт',
        'grace' => 'Стоп',
        'finished' => 'Финал окончен',
        _ => phase,
      };

  static Map<String, String> load(LocalDbService db) {
    final rows =
        db.db.select('SELECT hex FROM color_prefs WHERE key = ?', [_key]);
    if (rows.isEmpty) return const {};
    try {
      final j = jsonDecode('${rows.first['hex']}') as Map;
      return {
        for (final e in j.entries)
          if ('${e.value}'.trim().isNotEmpty) '${e.key}': '${e.value}'.trim()
      };
    } catch (_) {
      return const {};
    }
  }

  static void save(LocalDbService db, Map<String, String> phrases) {
    db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [_key, jsonEncode(phrases)],
    );
  }
}

import 'local_db_service.dart';

/// SQL-инструмент ассистента (отзыв 30: «дать возможность писать запросы на
/// мат. вычисления в SQL»).
///
/// Ассистент в ответе пишет блок ```sql ... ``` с ОДНИМ SELECT-запросом к
/// локальной SQLite. Приложение выполняет его только на чтение (никаких
/// INSERT/UPDATE/DELETE/DDL/PRAGMA/ATTACH и нескольких операторов), возвращает
/// результат обратно в диалог и просит продолжить ответ.
class AiSqlTool {
  static final RegExp block =
      RegExp(r'```sql\s*([\s\S]*?)```', caseSensitive: false);

  /// Инструкция + упрощённая схема данных тренировок для системного промпта.
  static const String guide = '''
SQL-ИНСТРУМЕНТ (локальная SQLite пользователя, только чтение):
Если для ответа нужен точный расчёт по данным — напиши отдельным блоком:
```sql
SELECT ...
```
Внутри — ОДИН SELECT (или WITH ... SELECT), без параметров и без «;» между операторами.
Приложение выполнит запрос и следующим сообщением пришлёт результат (до 60 строк) — тогда продолжи ответ.
Не придумывай числа, которых не видишь.

Упрощённая схема тренировок:
- training_sessions(id, exercise_id, target_face_code, status, started_at, finished_at, created_at, extra) — тренировки; status='finished'.
- shots(id, session_id, shot_number, series_no, x_mm, y_mm, score, time, counts, is_trashed, extra) — выстрелы. x_mm, y_mm — от центра мишени в мм; score — результат; counts=0 — пристрелка/вне зачёта; is_trashed=1 — удалён.
- exercises(id, code, name, target_face_code, total_shots, series_size, series) — упражнения (series — JSON-описание серий).
- target_faces(code, name) — мишени.
- comments(session_id, level, shot_id, series_no, text, created_at) — заметки/комментарии.
- training_notes(topic, body, is_favorite, is_trashed, created_at) — заметки к тренировкам.
- self_reports(date, mood, energy, sleep, stress, pain, appetite, focus) — самочувствие по дням (1..5).
- fitness_workouts, nutrition_meals, health_records, test_results — нагрузка, питание, медкарта, тесты.

Зачётные выстрелы: shots.counts=1 AND shots.is_trashed=0.
Пример — сумма зачётных выстрелов по завершённым тренировкам:
```sql
SELECT s.id, s.started_at, SUM(sh.score) AS total FROM training_sessions s JOIN shots sh ON sh.session_id = s.id WHERE sh.counts = 1 AND sh.is_trashed = 0 AND s.status = 'finished' GROUP BY s.id ORDER BY s.started_at DESC LIMIT 20
```
''';

  /// Первый блок ```sql в ответе ассистента (или null).
  static String? query(String replyText) {
    final m = block.firstMatch(replyText);
    final q = m?.group(1)?.trim();
    return (q == null || q.isEmpty) ? null : q;
  }

  static const _forbidden = 'insert|update|delete|drop|alter|create|replace|pragma|attach|detach|vacuum|reindex|sqlite_';

  /// Выполнить SELECT и вернуть текстовый результат для ассистента.
  static String run(LocalDbService db, String rawSql) {
    var sql = rawSql.trim();
    while (sql.endsWith(';')) {
      sql = sql.substring(0, sql.length - 1).trim();
    }
    final lower = sql.toLowerCase();
    final singleSelect = RegExp(r'^\s*(select|with)\b').hasMatch(lower) &&
        !sql.contains(';') &&
        !RegExp('\\b($_forbidden)\\b').hasMatch(lower);
    if (!singleSelect) {
      return 'SQL отклонён: разрешён только один SELECT-запрос на чтение '
          '(без INSERT/UPDATE/DELETE/DDL/PRAGMA/ATTACH и без «;»).';
    }
    try {
      final rows = db.db.select(sql).take(61).toList();
      if (rows.isEmpty) return 'Запрос выполнен, строк 0.';
      final shown = rows.length > 60 ? rows.take(60).toList() : rows;
      final b = StringBuffer('Колонки: ${shown.first.keys.join(', ')}\n');
      for (final r in shown) {
        b.writeln(r.values.map(_cell).join(' | '));
      }
      if (rows.length > 60) {
        b.writeln('… показаны первые 60 строк — добавьте LIMIT или агрегацию.');
      }
      final out = b.toString();
      return out.length > 4000 ? '${out.substring(0, 4000)}\n… (обрезано)' : out;
    } catch (e) {
      return 'Ошибка SQL: $e. Проверь имена таблиц/колонок по схеме.';
    }
  }

  static String _cell(Object? v) {
    if (v == null) return 'NULL';
    final s = '$v';
    return s.length > 80 ? '${s.substring(0, 80)}…' : s;
  }
}

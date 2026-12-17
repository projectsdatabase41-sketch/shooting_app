import 'dart:async';
import 'dart:convert';

import 'package:uuid/uuid.dart';

import 'ai_service.dart';
import 'ai_settings.dart';
import 'local_db_service.dart';
import 'personal_health_sync.dart';

/// Отзыв 21: готовый шаблон отзыва к выстрелу — короткая фраза-причина
/// ошибки. [direction] — куда уходит выстрел из-за этой ошибки: right/left/
/// up/down; пусто — универсальная фраза.
class ShotNoteTemplate {
  final String id;
  final String text;
  final String direction;
  final int usageCount;
  final String source;

  const ShotNoteTemplate({
    required this.id,
    required this.text,
    this.direction = '',
    this.usageCount = 0,
    this.source = 'builtin',
  });

  factory ShotNoteTemplate.fromMap(Map<String, Object?> m) => ShotNoteTemplate(
        id: '${m['id']}',
        text: '${m['text'] ?? ''}',
        direction: '${m['direction'] ?? ''}',
        usageCount: (m['usage_count'] as num?)?.toInt() ?? 0,
        source: '${m['source'] ?? 'builtin'}',
      );
}

/// Шаблоны отзывов к выстрелам: хранение в локальной БД, подбор под
/// направление выстрела и пополнение ИИ по истории заметок (отзыв 21).
class ShotNoteTemplatesService {
  final LocalDbService db;
  const ShotNoteTemplatesService(this.db);

  String get _now => DateTime.now().toUtc().toIso8601String();

  List<ShotNoteTemplate> list() {
    final rows = db.db.select(
      'SELECT * FROM shot_note_templates WHERE deleted_at IS NULL '
      'ORDER BY usage_count DESC, created_at ASC',
    );
    return [for (final r in rows) ShotNoteTemplate.fromMap(Map<String, Object?>.from(r))];
  }

  /// Один раз наполняет пустую таблицу стартовым набором коротких фраз, чтобы
  /// кнопки были сразу, даже до первого обращения к ИИ.
  void seedBuiltins() {
    final n = db.db.select('SELECT COUNT(*) AS c FROM shot_note_templates');
    if (((n.first['c'] as num?)?.toInt() ?? 0) > 0) return;
    const builtins = <(String, String)>[
      ('Стою правее мишени', 'right'),
      ('Стою левее мишени', 'left'),
      ('Плавнее нажим', ''),
      ('Задержал дыхание', ''),
      ('Резкий спуск', ''),
      ('Дёрнул спуск', ''),
      ('Сбился ритм', ''),
      ('Напряглась кисть', ''),
      ('Долго целился', ''),
      ('Поторопился с выстрелом', ''),
    ];
    final now = _now;
    var i = 0;
    for (final b in builtins) {
      db.db.execute(
        'INSERT OR IGNORE INTO shot_note_templates '
        '(id, text, direction, usage_count, source, created_at) VALUES (?, ?, ?, 0, ?, ?)',
        ['tpl_builtin_${i++}', b.$1, b.$2, 'builtin', now],
      );
    }
  }

  /// Добавить шаблон (пользовательский или созданный ИИ). Дубли по тексту
  /// не плодим.
  bool add({required String text, String direction = '', String source = 'user'}) {
    final t = text.trim();
    if (t.isEmpty) return false;
    // Стартовый набор должен быть в базе и при прямом добавлении (например,
    // первым действием после установки), иначе дубль «Плавнее нажим» пролезет.
    seedBuiltins();
    final d = _normDirection(direction);
    final exists = db.db.select(
      'SELECT id FROM shot_note_templates WHERE lower(text) = lower(?) AND deleted_at IS NULL LIMIT 1',
      [t],
    );
    if (exists.isNotEmpty) return false;
    db.db.execute(
      'INSERT INTO shot_note_templates (id, text, direction, usage_count, source, created_at) '
      'VALUES (?, ?, ?, 0, ?, ?)',
      [const Uuid().v4(), t, d, source, _now],
    );
    return true;
  }

  void registerUse(String id) {
    db.db.execute(
      'UPDATE shot_note_templates SET usage_count = usage_count + 1, updated_at = ? WHERE id = ?',
      [_now, id],
    );
  }

  /// Отправить локальные шаблоны в личную базу (если она подключена и есть
  /// вход). При отсутствии сети/таблицы таблица остаётся в очереди
  /// `health_sync_pending` и уйдёт при следующем запуске/синхронизации.
  Future<String?> syncTemplates() => PersonalHealthSync(db)
      .pushNowOrQueue(tables: [PersonalHealthSync.noteTemplates]);

  static String _normDirection(String raw) {
    final d = raw.trim().toLowerCase();
    if (d.contains('right') || d == 'вправо' || d == 'право') return 'right';
    if (d.contains('left') || d == 'влево' || d == 'лево') return 'left';
    if (d == 'up' || d == 'вверх') return 'up';
    if (d == 'down' || d == 'вниз') return 'down';
    return '';
  }

  /// Направление ошибки по координатам выстрела (мм от центра; ось X вправо,
  /// ось Y вверх). Горизонталь важнее вертикали: владелец приводил пример
  /// «стою правее мишени → выстрелы вправо».
  static String directionForShot(double xMm, double yMm) {
    const threshold = 5.0; // меньше 5 мм от центра — не выраженное направление
    if (xMm.abs() < threshold && yMm.abs() < threshold) return '';
    if (xMm.abs() >= yMm.abs()) return xMm > 0 ? 'right' : 'left';
    return yMm > 0 ? 'up' : 'down';
  }

  /// Кнопки для заметки: сначала шаблоны под направление выстрела, затем
  /// универсальные; чаще использованные — выше. Не больше [limit] (10).
  List<ShotNoteTemplate> suggestions({String direction = '', int limit = 10}) {
    seedBuiltins();
    final dir = _normDirection(direction);
    final all = list();
    final matched = <ShotNoteTemplate>[];
    final rest = <ShotNoteTemplate>[];
    for (final t in all) {
      if (dir.isNotEmpty && t.direction == dir) {
        matched.add(t);
      } else if (t.direction.isEmpty) {
        rest.add(t);
      }
    }
    return [...matched, ...rest].take(limit).toList();
  }

  static const _systemPrompt = 'Ты — тренер по пулевой стрельбе. По коротким '
      'заметкам спортсмена к выстрелам (история ошибок) составь до 10 коротких '
      'шаблонных фраз-причин ошибок. Пиши кратко, но понятно, от первого лица, '
      '2–5 слов, так чтобы похожие ошибки описывались одной и той же фразой. '
      'Фразу можно привязать к направлению, куда из-за неё уходит выстрел: '
      'например, если спортсмен стоит правее мишени, выстрелы уходят вправо — '
      'фраза «Стою правее мишени» получает direction right; для «левее» — left. '
      'Верни ТОЛЬКО JSON без markdown: {"templates":[{"text":"...",'
      '"direction":"right|left|up|down|"}]}. Не повторяй уже существующие '
      'шаблоны, не выдумывай того, чего нет в заметках.';

  /// Пополняет шаблоны по истории заметок к выстрелам (отзыв 21).
  /// Возвращает число добавленных шаблонов.
  Future<int> generateFromHistory({int limit = 10}) async {
    final rows = db.db.select(
      "SELECT text FROM comments WHERE level = 'shot' ORDER BY created_at DESC LIMIT 120",
    );
    final history = [
      for (final r in rows)
        if ('${r['text'] ?? ''}'.trim().isNotEmpty) '${r['text']}'.trim()
    ];
    if (history.isEmpty) {
      throw Exception(
          'Пока нет заметок к выстрелам — шаблоны появятся, когда наберётся история ошибок');
    }
    seedBuiltins();
    final known = list().map((t) => t.text.toLowerCase()).toSet();
    final reply = await AiService(AiSettings(db))
        .ask(
          systemPrompt: _systemPrompt,
          contextBlock: 'Заметки спортсмена к выстрелам (свежие сверху):\n- '
              '${history.take(80).join('\n- ')}\n\n'
              'Уже есть шаблоны: ${known.join('; ')}',
          history: const [],
          json: true,
        )
        .timeout(const Duration(seconds: 45), onTimeout: () {
      throw Exception('ИИ не ответил за 45 секунд — попробуйте ещё раз позже');
    });
    final data = _decode(reply.text);
    final raw = data?['templates'];
    if (raw is! List) {
      throw Exception('ИИ ответил не по схеме — шаблоны не добавлены');
    }
    var added = 0;
    for (final item in raw) {
      if (added >= limit) break;
      String text = '';
      String direction = '';
      if (item is Map) {
        text = '${item['text'] ?? ''}'.trim();
        direction = '${item['direction'] ?? ''}';
      } else if (item is String) {
        text = item.trim();
      }
      if (text.isEmpty || text.length > 80) continue;
      if (add(text: text, direction: direction, source: 'ai')) added++;
    }
    if (added > 0) unawaited(syncTemplates());
    return added;
  }

  static Map<String, dynamic>? _decode(String raw) {
    var s = raw.trim();
    if (s.startsWith('```')) {
      s = s.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
      final end = s.lastIndexOf('```');
      if (end >= 0) s = s.substring(0, end);
      s = s.trim();
    }
    try {
      final d = jsonDecode(s);
      if (d is Map<String, dynamic>) return d;
    } catch (_) {}
    final start = s.indexOf('{');
    final end = s.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        final d = jsonDecode(s.substring(start, end + 1));
        if (d is Map<String, dynamic>) return d;
      } catch (_) {}
    }
    return null;
  }
}

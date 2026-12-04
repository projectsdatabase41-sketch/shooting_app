import 'dart:convert';
import '../i18n/i18n.dart';

/// Режим пристрелки для первой серии упражнения.
enum SightingMode {
  /// Без пристрелки — первая серия сразу зачётная.
  none,

  /// Пристрелка по времени (минуты).
  byTime,

  /// Пристрелка по выстрелам (число выстрелов).
  byShots,

  /// Пристрелка по готовности — без границ, стрелок нажимает «К зачёту».
  byReadiness,
}

/// Одна серия в описании упражнения.
///
/// Упражнение перестало быть парой «сколько всего выстрелов» и «по
/// скольку в серии»: реальное задание выглядит иначе — пристрелка,
/// потом лёжа, потом стоя, и у каждой части свои правила. Отсюда три
/// вещи, которых раньше не было.
///
/// **Название.** Свободный текст с готовыми вариантами на выбор. Нужно
/// не для красоты: ассистент по нему понимает, ЧТО стрелок делал в этот
/// момент, и может сравнить «лёжа против стоя» — по номеру серии такое
/// не сопоставить.
///
/// **Зачёт.** Пристрелка пишется и видна на мишени, но в сумму и
/// статистику не идёт. Решение пользователя: выстрел учитывается
/// всегда, просто помечается системой.
///
/// **Граница серии.** Либо по числу выстрелов, либо по времени
/// (пристрелка 15 минут). Когда время вышло, приложение предупреждает,
/// но стрелять не запрещает и «опоздание» не помечает — выстрел мог
/// уйти за последнюю секунду, и клеймо было бы враньём.
class SeriesSpec {
  final String name;

  /// Сколько выстрелов в серии. `null` — серия ограничена временем.
  final int? shotCount;

  /// Сколько времени отведено. `null` — серия ограничена выстрелами.
  final Duration? timeLimit;

  /// Идёт ли в зачёт: в сумму, средние и статистику.
  final bool counts;

  /// Изготовка серии: `prone` / `kneeling` / `standing`; пусто — не задана.
  /// Нужна малокалиберной винтовке, где серии идут из разных положений.
  final String stance;

  /// Режим пристрелки для первой серии. Используется только для серии
  /// с name == 'Пристрелка' и counts == false. Для остальных серий
  /// игнорируется (по умолчанию none).
  final SightingMode sightingMode;

  const SeriesSpec({
    required this.name,
    this.shotCount,
    this.timeLimit,
    this.counts = true,
    this.sightingMode = SightingMode.none,
    this.stance = '',
  });

  /// Серия ограничена временем, а не числом выстрелов.
  bool get isTimed => shotCount == null && timeLimit != null;

  /// Пристрелка по готовности — серия без границ, завершается вручную.
  bool get isSightingByReadiness =>
      sightingMode == SightingMode.byReadiness && counts == false;

  /// Подпись для списков: «Лёжа · 10 выстрелов» / «Пристрелка · 15 мин».
  String get label {
    final limit = shotCount != null
        ? '$shotCount ${_shotsWord(shotCount!)}'
        : timeLimit != null
            ? tr('{p} мин', {'p': timeLimit!.inMinutes})
            : tr('без границы');
    return counts ? '$name · $limit' : tr('{name} · {limit} · без зачёта', {'name': name, 'limit': limit});
  }

  static String _shotsWord(int n) {
    final n100 = n % 100;
    if (n100 >= 11 && n100 <= 14) return tr('выстрелов');
    return switch (n % 10) {
      1 => tr('выстрел'),
      2 || 3 || 4 => tr('выстрела'),
      _ => tr('выстрелов'),
    };
  }

  SeriesSpec copyWith({
    String? name,
    int? shotCount,
    Duration? timeLimit,
    bool? counts,
    SightingMode? sightingMode,
    String? stance,
    bool clearShotCount = false,
    bool clearTimeLimit = false,
    bool clearSightingMode = false,
  }) {
    return SeriesSpec(
      name: name ?? this.name,
      // Явные флаги очистки, потому что `null` в copyWith означает «не
      // менять»: без них нельзя было бы переключить серию с выстрелов
      // на время.
      shotCount: clearShotCount ? null : (shotCount ?? this.shotCount),
      timeLimit: clearTimeLimit ? null : (timeLimit ?? this.timeLimit),
      counts: counts ?? this.counts,
      sightingMode: clearSightingMode ? SightingMode.none : (sightingMode ?? this.sightingMode),
      stance: stance ?? this.stance,
    );
  }

  factory SeriesSpec.fromJson(Map<String, dynamic> json) => SeriesSpec(
        name: '${json['name'] ?? 'Серия'}',
        shotCount: (json['shot_count'] as num?)?.toInt(),
        timeLimit: json['time_limit_s'] == null
            ? null
            : Duration(seconds: (json['time_limit_s'] as num).toInt()),
        counts: json['counts'] != false && json['counts'] != 0,
        sightingMode: SightingMode.values.byName(json['sighting_mode'] as String? ?? 'none'),
        stance: '${json['stance'] ?? ''}',
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'shot_count': shotCount,
        'time_limit_s': timeLimit?.inSeconds,
        'counts': counts,
        'sighting_mode': sightingMode.name,
        'stance': stance,
      };

  @override
  bool operator ==(Object other) =>
      other is SeriesSpec &&
      other.name == name &&
      other.shotCount == shotCount &&
      other.timeLimit == timeLimit &&
      other.counts == counts &&
      other.sightingMode == sightingMode &&
      other.stance == stance;

  @override
  int get hashCode =>
      Object.hash(name, shotCount, timeLimit, counts, sightingMode, stance);
}

/// Разбор списка серий: из JSON-строки базы или из уже готового списка.
///
/// Битую строку считаем отсутствием серий — упражнение тогда работает
/// по старому правилу «столько-то выстрелов по столько-то в серии».
/// Ронять из-за неё открытие тренировки нельзя.
List<SeriesSpec> seriesFromJson(Object? value) {
  if (value == null) return const [];
  Object? decoded = value;
  if (value is String) {
    if (value.trim().isEmpty) return const [];
    try {
      decoded = jsonDecode(value);
    } catch (_) {
      return const [];
    }
  }
  if (decoded is! List) return const [];
  final out = <SeriesSpec>[];
  for (final e in decoded) {
    if (e is Map) out.add(SeriesSpec.fromJson(e.map((k, v) => MapEntry('$k', v))));
  }
  return out;
}

String seriesToJson(List<SeriesSpec> series) =>
    jsonEncode([for (final s in series) s.toJson()]);

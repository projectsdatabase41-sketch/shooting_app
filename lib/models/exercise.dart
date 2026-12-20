import 'series_spec.dart';
import '../i18n/i18n.dart';

enum ExerciseGender { male, female, mixed }

/// Упражнение-шаблон. Создаётся пользователем — приложение стартует
/// полностью пустым, без предустановленного набора (раздел 10 ТЗ).
class Exercise {
  final String id;
  final String name;
  final String targetFaceCode;
  final int totalShots;
  final int seriesSize;
  final ExerciseGender gender;

  /// Когда упражнение удалили. `null` — обычное, живое упражнение.
  ///
  /// Удаление мягкое: строку нельзя убрать физически, на неё ссылаются
  /// тренировки, а терять их пользователь не просил — наоборот, просил
  /// прямо обратного. Помеченное упражнение исчезает из выбора при
  /// создании тренировки, но история и ассистент по-прежнему видят его
  /// название.
  final DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;

  /// Упражнение учитывается в расчёте сложности ботов в финале (решение
  /// владельца 10.12). Помечается эмблемой у самого упражнения: раз оно
  /// стреляется по правилам (изготовка, дистанция, калибр, экипировка), его
  /// результаты показывают настоящий уровень. Самодельные упражнения
  /// («стрельба на одной ноге») не отмечаются, иначе боты в финале
  /// подстроятся под них.
  final bool calcForBots;

  /// Официальное упражнение ISSF/нормативов: его нельзя переименовывать,
  /// сливать или удалять, чтобы боты и нормативы не теряли эталон (отзыв 02.12).
  bool get isOfficial {
    final n = shownName.trim().toLowerCase();
    return n.startsWith('issf') ||
        n.startsWith('№') ||
        RegExp(r'^[а-яёa-z]{1,3}-?\d').hasMatch(n) && n.contains('винтовк') ||
        n.contains('3 положения') ||
        n.contains('пневматическая винтовка 10 м');
  }

  /// Описание серий. Пустой список — упражнение старого вида, где все
  /// серии одинаковы и заданы парой totalShots/seriesSize.
  final List<SeriesSpec> series;

  /// Подпись для истории и для ассистента.
  ///
  /// Кода у упражнения больше нет: он дублировал название, и в списках
  /// выходило «234 234» либо голое «234» без смысла.
  String get label => isDeleted ? tr('{name} (удалено)', {'name': shownName}) : shownName;

  /// Название для показа: стартовые и импортированные упражнения хранятся русскими и переводятся
  /// по словарю; свои названия (которых в словаре нет) показываются как есть.
  String get shownName => tr(stripGender(name));

  /// Пол задан в профиле и фильтрует упражнения, поэтому в названии он только мешает и множит похожие
  /// строки: «ВП-60, мужчины» показывается как «ВП-60». В хранилище название не меняется.
  static String stripGender(String name) {
    final s = name.replaceAll(RegExp(r'\s*[,(/-]?\s*\(?\s*(мужчины|женщины|муж\.?|жен\.?)\s*\)?\s*$', caseSensitive: false), '').trim();
    return s.isEmpty ? name : s;
  }

  /// Описание серии по её номеру (нумерация с единицы). За пределами
  /// списка — `null`: серия обычная, идёт в зачёт.
  SeriesSpec? specFor(int seriesNo) {
    final i = seriesNo - 1;
    if (i < 0 || i >= series.length) return null;
    return series[i];
  }

  /// Идёт ли серия в зачёт. Для упражнений без описания — да.
  bool countsSeries(int seriesNo) => specFor(seriesNo)?.counts ?? true;

  /// Номер зачётной серии для отображения (28.11): пристрелка не занимает
  /// номер, поэтому первая зачётная серия — «Серия 1», а не «Серия 2».
  int displaySeriesNo(int seriesNo) {
    var n = 0;
    for (var i = 0; i < seriesNo && i < series.length; i++) {
      if (series[i].counts) n++;
    }
    return n;
  }

  /// Подпись серии в интерфейсе: «Пристрелка» или «Серия N» без сдвига из-за
  /// пристрелки.
  String displaySeriesLabel(int seriesNo) {
    final spec = specFor(seriesNo);
    if (spec != null && !spec.counts) {
      return spec.name.isEmpty ? tr('Пристрелка') : tr(spec.name);
    }
    final n = displaySeriesNo(seriesNo);
    return tr('Серия {n}', {'n': n == 0 ? 1 : n});
  }

  /// Подпись [i]-й ЗАЧЁТНОЙ серии (i с нуля) по описанию упражнения.
  ///
  /// Индекс — номер зачётной серии в [SeriesLayout], а не позиция в
  /// [series]: при пристрелке первой (counts:false) позиция i+1 указывает на
  /// неё, и первая зачётная серия называлась «Пристрелка», а следующие
  /// сдвигались на единицу. Для упражнений без описания — «Серия i+1».
  String countingSeriesLabel(int i) {
    if (series.isEmpty) return tr('Серия {n}', {'n': i + 1});
    final counting = <int>[
      for (var k = 0; k < series.length; k++)
        if (series[k].counts) k,
    ];
    if (i < 0 || i >= counting.length) return tr('Серия {n}', {'n': i + 1});
    return displaySeriesLabel(counting[i] + 1);
  }

  const Exercise({
    required this.id,
    required this.name,
    required this.targetFaceCode,
    required this.totalShots,
    required this.seriesSize,
    this.gender = ExerciseGender.mixed,
    this.deletedAt,
    this.series = const [],
    this.calcForBots = false,
  });

  Exercise copyWith({
    String? id,
    String? name,
    String? targetFaceCode,
    int? totalShots,
    int? seriesSize,
    ExerciseGender? gender,
    DateTime? deletedAt,
    List<SeriesSpec>? series,
    bool? calcForBots,
  }) {
    return Exercise(
      id: id ?? this.id,
      name: name ?? this.name,
      targetFaceCode: targetFaceCode ?? this.targetFaceCode,
      totalShots: totalShots ?? this.totalShots,
      seriesSize: seriesSize ?? this.seriesSize,
      gender: gender ?? this.gender,
      deletedAt: deletedAt ?? this.deletedAt,
      series: series ?? this.series,
      calcForBots: calcForBots ?? this.calcForBots,
    );
  }

  factory Exercise.fromJson(Map<String, dynamic> json) => Exercise(
        id: json['id'] as String,
        name: json['name'] as String,
        targetFaceCode: json['target_face_code'] as String,
        totalShots: json['total_shots'] as int,
        seriesSize: json['series_size'] as int,
        gender: ExerciseGender.values.firstWhere(
          (g) => g.name == (json['gender'] as String? ?? 'mixed'),
          orElse: () => ExerciseGender.mixed,
        ),
        deletedAt: json['deleted_at'] == null
            ? null
            : DateTime.parse(json['deleted_at'] as String),
        series: seriesFromJson(json['series']),
        calcForBots: json['calc_for_bots'] == true || json['calc_for_bots'] == 1,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'target_face_code': targetFaceCode,
        'total_shots': totalShots,
        'series_size': seriesSize,
        'gender': gender.name,
        'deleted_at': deletedAt?.toIso8601String(),
        'series': [for (final s in series) s.toJson()],
        'calc_for_bots': calcForBots,
      };
}

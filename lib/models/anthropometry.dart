/// Антропометрические параметры тела (модули fitness и medical).
///
/// Гибкий шаблон: пользователь сам добавляет параметры (рост, вес,
/// обхваты — или любые свои), а ИИ потом может заполнять их по
/// фото/файлам. Одна запись — одно измерение одного параметра.
class AnthropometryEntry {
  final String id;
  final DateTime measuredAt; // когда измерено
  final String name; // «Рост», «Вес», «Талия» …
  final double value;
  final String unit; // см, кг, % …
  final String grp; // группа параметра: «Длина тела», «Обхваты» …
  final String note;
  final String source; // 'user' — пользователь, 'ai' — заполнил ИИ

  const AnthropometryEntry({
    required this.id,
    required this.measuredAt,
    required this.name,
    required this.value,
    this.unit = '',
    this.grp = '',
    this.note = '',
    this.source = 'user',
  });

  Map<String, Object?> toMap() => {
        'id': id,
        'measured_at': measuredAt.toUtc().toIso8601String(),
        'name': name,
        'value': value,
        'unit': unit,
        'grp': grp,
        'note': note,
        'source': source,
      };

  static AnthropometryEntry fromMap(Map<String, Object?> m) =>
      AnthropometryEntry(
        id: '${m['id']}',
        measuredAt: DateTime.tryParse('${m['measured_at']}')?.toLocal() ??
            DateTime.now(),
        name: '${m['name']}',
        value: (m['value'] as num?)?.toDouble() ?? 0,
        unit: '${m['unit'] ?? ''}',
        grp: '${m['grp'] ?? ''}',
        note: '${m['note'] ?? ''}',
        source: '${m['source'] ?? 'user'}',
      );

  AnthropometryEntry copyWith({
    String? name,
    double? value,
    String? unit,
    String? grp,
    DateTime? measuredAt,
    String? note,
  }) =>
      AnthropometryEntry(
        id: id,
        measuredAt: measuredAt ?? this.measuredAt,
        name: name ?? this.name,
        value: value ?? this.value,
        unit: unit ?? this.unit,
        grp: grp ?? this.grp,
        note: note ?? this.note,
        source: source,
      );
}

/// Пресет параметра: название, единица и группа по умолчанию.
class AnthropometryPreset {
  final String name;
  final String unit;
  final String grp;

  const AnthropometryPreset(this.name, this.unit, this.grp);
}

/// Готовые параметры, чтобы не вводить всё с нуля. Пользователь может
/// ввести и своё название — пресеты лишь подсказка.
const anthropometryPresets = <AnthropometryPreset>[
  AnthropometryPreset('Рост', 'см', 'Длина тела'),
  AnthropometryPreset('Вес', 'кг', 'Состав тела'),
  AnthropometryPreset('Обхват груди', 'см', 'Обхваты'),
  AnthropometryPreset('Талия', 'см', 'Обхваты'),
  AnthropometryPreset('Бёдра', 'см', 'Обхваты'),
  AnthropometryPreset('Шея', 'см', 'Обхваты'),
  AnthropometryPreset('Плечо', 'см', 'Обхваты'),
  AnthropometryPreset('Предплечье', 'см', 'Обхваты'),
  AnthropometryPreset('Запястье', 'см', 'Обхваты'),
  AnthropometryPreset('Бедро', 'см', 'Обхваты'),
  AnthropometryPreset('Голень', 'см', 'Обхваты'),
  AnthropometryPreset('Жировая масса', '%', 'Состав тела'),
  AnthropometryPreset('Мышечная масса', 'кг', 'Состав тела'),
];

/// Своя норма пользователя для вида теста (приоритетнее ГТО и справочной).
class UserTestNorm {
  final String id;
  final String kind;
  final String label;
  final double value;
  final String unit;
  final String gender;
  final int? ageFrom;
  final int? ageTo;
  final String note;

  const UserTestNorm({
    required this.id,
    required this.kind,
    this.label = '',
    required this.value,
    this.unit = '',
    this.gender = '',
    this.ageFrom,
    this.ageTo,
    this.note = '',
  });

  Map<String, Object?> toMap() => {
        'id': id,
        'kind': kind,
        'label': label,
        'value': value,
        'unit': unit,
        'gender': gender,
        'age_from': ageFrom,
        'age_to': ageTo,
        'note': note,
      };

  factory UserTestNorm.fromMap(Map<String, Object?> m) => UserTestNorm(
        id: '${m['id']}',
        kind: '${m['kind']}',
        label: '${m['label'] ?? ''}',
        value: (m['value'] as num?)?.toDouble() ?? 0,
        unit: '${m['unit'] ?? ''}',
        gender: '${m['gender'] ?? ''}',
        ageFrom: (m['age_from'] as num?)?.toInt(),
        ageTo: (m['age_to'] as num?)?.toInt(),
        note: '${m['note'] ?? ''}',
      );
}

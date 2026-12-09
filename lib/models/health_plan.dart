/// План по здоровью: набор массы, похудение или поддержание. Создаётся
/// вручную, без автоматических рекомендаций ИИ — это дневник цели.
class HealthPlan {
  final String id;
  final String kind; // gain | loss | maintain
  final DateTime start;
  final DateTime? end;
  final String target; // свободное описание цели
  final bool done;
  final DateTime createdAt;

  const HealthPlan({
    required this.id,
    required this.kind,
    required this.start,
    this.end,
    this.target = '',
    this.done = false,
    required this.createdAt,
  });

  static const kinds = <String, String>{
    'gain': 'Набор массы',
    'loss': 'Похудение',
    'maintain': 'Поддержание',
  };

  String get kindTitle => kinds[kind] ?? kind;

  Map<String, Object?> toMap() => {
        'id': id,
        'kind': kind,
        'start': start.toUtc().toIso8601String(),
        'end': end?.toUtc().toIso8601String(),
        'target': target,
        'done': done ? 1 : 0,
        'created_at': createdAt.toUtc().toIso8601String(),
      };

  static HealthPlan fromMap(Map<String, Object?> m) => HealthPlan(
        id: '${m['id']}',
        kind: '${m['kind'] ?? 'maintain'}',
        start: DateTime.tryParse('${m['start']}')?.toLocal() ?? DateTime.now(),
        end: DateTime.tryParse('${m['end'] ?? ''}')?.toLocal(),
        target: '${m['target'] ?? ''}',
        done: (m['done'] as num?)?.toInt() == 1,
        createdAt: DateTime.tryParse('${m['created_at']}')?.toLocal() ??
            DateTime.now(),
      );
}

/// Результат теста (ГТО-подобные): планка, подтягивания, приседания и т.п.
/// Вид теста — из закрытого списка, значение и единица свободные, чтобы
/// можно было записать «максимум с весом».
class TestResult {
  final String id;
  final String kind;
  final double value;
  final String unit;
  final DateTime occurredAt;
  final String note;

  const TestResult({
    required this.id,
    required this.kind,
    required this.value,
    required this.unit,
    required this.occurredAt,
    this.note = '',
  });

  /// Закрытый список видов; «другое» позволяет вписать свой.
  static const kinds = <String>[
    'Планка',
    'Подтягивания',
    'Приседания',
    'Отжимания',
    'Жим',
    'Другое',
  ];

  Map<String, Object?> toMap() => {
        'id': id,
        'kind': kind,
        'value': value,
        'unit': unit,
        'occurred_at': occurredAt.toUtc().toIso8601String(),
        'note': note,
      };

  static TestResult fromMap(Map<String, Object?> m) => TestResult(
        id: '${m['id']}',
        kind: '${m['kind'] ?? 'Другое'}',
        value: (m['value'] as num?)?.toDouble() ?? 0,
        unit: '${m['unit'] ?? ''}',
        occurredAt: DateTime.tryParse('${m['occurred_at']}')?.toLocal() ??
            DateTime.now(),
        note: '${m['note'] ?? ''}',
      );
}

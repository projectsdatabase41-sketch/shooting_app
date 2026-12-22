/// Дисциплина медкарты. Закрытый список — значения по умолчанию; источник
/// правды для пользовательских дисциплин — таблица (см. документ дизайна).
enum MedicalDiscipline {
  gastroenterology('gastroenterology', 'Гастроэнтерология'),
  psychology('psychology', 'Психология'),
  cardiology('cardiology', 'Кардиология'),
  neurology('neurology', 'Неврология'),
  endocrinology('endocrinology', 'Эндокринология'),
  pulmonology('pulmonology', 'Пульмонология'),
  orthopedics('orthopedics', 'Ортопедия'),
  dermatology('dermatology', 'Дерматология'),
  urology('urology', 'Урология'),
  gynecology('gynecology', 'Гинекология'),
  dentistry('dentistry', 'Стоматология'),
  ophthalmology('ophthalmology', 'Офтальмология'),
  general('general', 'Общие анализы'),
  other('other', 'Другое');

  final String key;
  final String title;
  const MedicalDiscipline(this.key, this.title);

  static MedicalDiscipline byKey(String key) => values.firstWhere(
        (d) => d.key == key,
        orElse: () => MedicalDiscipline.other,
      );
}

/// Тип записи медкарты. «Приём врача» отдельным типом не делаем: приём — это
/// событие, а не вид данных; диагноз/назначение фиксируются своими записями.
enum MedicalKind {
  complaint('complaint', 'Жалоба'),
  diagnosis('diagnosis', 'Заключение / диагноз'),
  medication('medication', 'Назначение'),
  vital('vital', 'Показатель');

  final String key;
  final String title;
  const MedicalKind(this.key, this.title);

  static MedicalKind byKey(String key) => values.firstWhere(
        (k) => k.key == key,
        orElse: () => MedicalKind.complaint,
      );
}

/// Запись медкарты. Хранится на устройстве; копия в **свою** базу Supabase
/// (BYOS) — только по явному действию пользователя, см. HealthSyncService.
///
/// Для показателей есть структурные поля (давление, пульс), для назначений —
/// дозировка и частота, для диагноза — код МКБ-10 (необязательный). Иначе это
/// был бы просто текст, который нельзя ни агрегировать, ни сравнить.
class HealthRecord {
  static const int maxTitle = 200;
  static const int maxNote = 5000;

  final String id;
  final DateTime occurredAt;
  final MedicalDiscipline discipline;
  final MedicalKind kind;
  final String title;
  final String note;
  final String source;

  /// Диагноз: необязательный код МКБ-10.
  final String? icd10;

  /// Показатель: давление и пульс.
  final int? systolic;
  final int? diastolic;
  final int? pulse;

  /// Назначение: дозировка, частота, длительность в днях.
  final String? dose;
  final String? frequency;
  final int? durationDays;

  const HealthRecord({
    required this.id,
    required this.occurredAt,
    required this.discipline,
    required this.kind,
    required this.title,
    this.note = '',
    this.source = 'owner',
    this.icd10,
    this.systolic,
    this.diastolic,
    this.pulse,
    this.dose,
    this.frequency,
    this.durationDays,
  });

  /// Проверка перед сохранением: пустой заголовок и превышение лимитов
  /// недопустимы. Возвращает текст ошибки или null.
  String? validate() {
    if (title.trim().isEmpty) return 'Заголовок не может быть пустым';
    if (title.length > maxTitle) return 'Заголовок длиннее $maxTitle символов';
    if (note.length > maxNote) return 'Заметка длиннее $maxNote символов';
    if (kind == MedicalKind.vital &&
        systolic == null &&
        diastolic == null &&
        pulse == null) {
      return 'Укажите хотя бы одно значение показателя';
    }
    return null;
  }

  HealthRecord copyWith({
    DateTime? occurredAt,
    MedicalDiscipline? discipline,
    MedicalKind? kind,
    String? title,
    String? note,
    String? icd10,
    int? systolic,
    int? diastolic,
    int? pulse,
    String? dose,
    String? frequency,
    int? durationDays,
  }) =>
      HealthRecord(
        id: id,
        occurredAt: occurredAt ?? this.occurredAt,
        discipline: discipline ?? this.discipline,
        kind: kind ?? this.kind,
        title: title ?? this.title,
        note: note ?? this.note,
        source: source,
        icd10: icd10 ?? this.icd10,
        systolic: systolic ?? this.systolic,
        diastolic: diastolic ?? this.diastolic,
        pulse: pulse ?? this.pulse,
        dose: dose ?? this.dose,
        frequency: frequency ?? this.frequency,
        durationDays: durationDays ?? this.durationDays,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'occurred_at': occurredAt.toUtc().toIso8601String(),
        'discipline': discipline.key,
        'kind': kind.key,
        'title': title,
        'note': note,
        'source': source,
        'icd10': icd10,
        'sys': systolic,
        'dia': diastolic,
        'pulse': pulse,
        'dose': dose,
        'frequency': frequency,
        'days': durationDays,
      };

  static HealthRecord fromMap(Map<String, Object?> m) => HealthRecord(
        id: '${m['id']}',
        occurredAt: DateTime.parse('${m['occurred_at']}').toLocal(),
        discipline: MedicalDiscipline.byKey('${m['discipline']}'),
        kind: MedicalKind.byKey('${m['kind']}'),
        title: '${m['title'] ?? ''}',
        note: '${m['note'] ?? ''}',
        source: '${m['source'] ?? 'owner'}',
        icd10: m['icd10'] == null ? null : '${m['icd10']}',
        systolic: (m['sys'] as num?)?.toInt(),
        diastolic: (m['dia'] as num?)?.toInt(),
        pulse: (m['pulse'] as num?)?.toInt(),
        dose: m['dose'] == null ? null : '${m['dose']}',
        frequency: m['frequency'] == null ? null : '${m['frequency']}',
        durationDays: (m['days'] as num?)?.toInt(),
      );
}

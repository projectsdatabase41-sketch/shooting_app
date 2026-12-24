/// Ежедневное напоминание: «пора поесть», «утренняя зарядка» и т.п.
/// Пользователь создаёт сам; приложение не придумывает режим.
///
/// Отзыв 34: напоминалка может быть и просто заметкой — с темой (title),
/// текстом (text) и точной датой-временем (remindAt); режим «напомнить
/// о заметке» помечается флагом [custom]. Повторяемое расписание
/// (hour/minute/weekdays) сохранено как было.
class Reminder {
  static const List<String> weekdayShort = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];

  final String id;
  final String title;

  /// Текст напоминалки (заметка). Может быть пустым.
  final String text;

  /// Точная дата-время разового напоминания (push в этот момент).
  /// null — только повторяемое расписание.
  final DateTime? remindAt;

  /// Режим «напомнить о заметке» (пришедшая из простых заметок).
  final bool custom;

  final int hour;
  final int minute;
  final bool enabled;

  /// Дни недели (1 — понедельник … 7 — воскресенье, как `DateTime.weekday`).
  /// Пусто — каждый день.
  final Set<int> weekdays;

  const Reminder({
    required this.id,
    required this.title,
    this.text = '',
    this.remindAt,
    this.custom = false,
    required this.hour,
    required this.minute,
    this.enabled = true,
    this.weekdays = const {},
  });

  String get time =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  /// Каждый день.
  bool get daily => weekdays.isEmpty;

  /// Подпись дней: «каждый день» или «Пн, Ср, Пт».
  String get daysLabel {
    if (daily) return 'каждый день';
    final sorted = weekdays.toList()..sort();
    return [for (final d in sorted) weekdayShort[(d - 1).clamp(0, 6)]].join(', ');
  }

  /// Дни, на которые реально надо ставить будильник (пусто → все семь).
  List<int> get scheduleDays =>
      daily ? const [1, 2, 3, 4, 5, 6, 7] : (weekdays.toList()..sort());

  Reminder copyWith({
    String? title,
    String? text,
    DateTime? remindAt,
    bool? custom,
    int? hour,
    int? minute,
    bool? enabled,
    Set<int>? weekdays,
  }) =>
      Reminder(
        id: id,
        title: title ?? this.title,
        text: text ?? this.text,
        remindAt: remindAt ?? this.remindAt,
        custom: custom ?? this.custom,
        hour: hour ?? this.hour,
        minute: minute ?? this.minute,
        enabled: enabled ?? this.enabled,
        weekdays: weekdays ?? this.weekdays,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'text': text,
        'remind_at': remindAt?.toUtc().toIso8601String(),
        'custom': custom ? 1 : 0,
        'hour': hour,
        'minute': minute,
        'enabled': enabled ? 1 : 0,
        'weekdays': weekdays.isEmpty ? null : (weekdays.toList()..sort()).join(','),
      };

  /// Разобрать строку дней: «1,3,5». Мусор и числа вне 1–7 отбрасываются.
  static Set<int> parseWeekdays(Object? raw) {
    final s = '${raw ?? ''}'.trim();
    if (s.isEmpty) return const {};
    final out = <int>{};
    for (final part in s.split(',')) {
      final n = int.tryParse(part.trim());
      if (n != null && n >= 1 && n <= 7) out.add(n);
    }
    return out;
  }

  static Reminder fromMap(Map<String, Object?> m) => Reminder(
        id: '${m['id']}',
        title: '${m['title'] ?? ''}',
        text: '${m['text'] ?? ''}',
        remindAt: m['remind_at'] == null
            ? null
            : DateTime.tryParse('${m['remind_at']}'),
        custom: (m['custom'] as num?)?.toInt() == 1,
        hour: (m['hour'] as num?)?.toInt() ?? 8,
        minute: (m['minute'] as num?)?.toInt() ?? 0,
        enabled: (m['enabled'] as num?)?.toInt() != 0,
        weekdays: parseWeekdays(m['weekdays']),
      );
}

/// Ежедневное напоминание: «пора поесть», «утренняя зарядка» и т.п.
/// Пользователь создаёт сам; приложение не придумывает режим.
class Reminder {
  final String id;
  final String title;
  final int hour;
  final int minute;
  final bool enabled;

  const Reminder({
    required this.id,
    required this.title,
    required this.hour,
    required this.minute,
    this.enabled = true,
  });

  String get time =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'hour': hour,
        'minute': minute,
        'enabled': enabled ? 1 : 0,
      };

  static Reminder fromMap(Map<String, Object?> m) => Reminder(
        id: '${m['id']}',
        title: '${m['title'] ?? ''}',
        hour: (m['hour'] as num?)?.toInt() ?? 8,
        minute: (m['minute'] as num?)?.toInt() ?? 0,
        enabled: (m['enabled'] as num?)?.toInt() != 0,
      );
}

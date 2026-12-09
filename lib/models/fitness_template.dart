import 'dart:convert';

import 'fitness_workout.dart';

/// Шаблон тренировки: набор упражнений и тип нагрузки. Сами упражнения —
/// просто названия; готовые библиотеки из интернета не подключаем, шаблоны
/// создаёт пользователь под себя.
class FitnessTemplate {
  final String id;
  final String name;
  final FitnessActivityType activityType;
  final List<String> exercises;
  final DateTime createdAt;

  const FitnessTemplate({
    required this.id,
    required this.name,
    required this.activityType,
    required this.exercises,
    required this.createdAt,
  });

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'activity': activityType.key,
        'exercises': jsonEncode(exercises),
        'created_at': createdAt.toUtc().toIso8601String(),
      };

  static FitnessTemplate fromMap(Map<String, Object?> m) {
    List<String> list;
    try {
      final raw = jsonDecode('${m['exercises'] ?? '[]'}');
      list = raw is List ? [for (final e in raw) '$e'] : const [];
    } catch (_) {
      list = const [];
    }
    return FitnessTemplate(
      id: '${m['id']}',
      name: '${m['name'] ?? ''}',
      activityType: FitnessActivityType.byKey('${m['activity'] ?? 'strength'}'),
      exercises: list,
      createdAt: DateTime.tryParse('${m['created_at']}')?.toLocal() ??
          DateTime.now(),
    );
  }
}

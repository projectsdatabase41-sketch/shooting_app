import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/health_inbox.dart';

void main() {
  test('заметка переживает toMap/fromMap', () {
    final n = InboxNote(
      id: 'in1',
      createdAt: DateTime(2026, 12, 9, 12, 30),
      source: 'text',
      rawText: 'Бегал 20 минут, потом омлет',
      filePath: '/tmp/blood.pdf',
    );
    final back = InboxNote.fromMap(n.toMap());
    expect(back.rawText, 'Бегал 20 минут, потом омлет');
    expect(back.isNew, isTrue);
    expect(back.failed, isFalse);
    expect(back.filePath, '/tmp/blood.pdf');
  });

  test('предложение хранит цель, уверенность и решение', () {
    final s = InboxSuggestion(
      id: 's1',
      inboxId: 'in1',
      targetType: 'nutrition_meal',
      payload: const {'description': 'Омлет', 'kcal': 250},
      confidence: 0.7,
    );
    final back = InboxSuggestion.fromMap(s.toMap());
    expect(back.targetType, 'nutrition_meal');
    expect(back.title, 'Приём пищи');
    expect(back.payload['kcal'], 250);
    expect(back.decision, 'pending');
  });

  test('«ничего» — валидная цель и без данных', () {
    final s = InboxSuggestion(
      id: 's2',
      inboxId: 'in1',
      targetType: 'nothing',
      payload: const {},
    );
    expect(s.title, 'Не относится к здоровью');
    expect(s.summary, 'Заметка останется в инбоксе');
  });

  test('битый payload_json не роняет разбор', () {
    final back = InboxSuggestion.fromMap({
      'id': 's3',
      'inbox_id': 'in1',
      'target_type': 'fitness_workout',
      'payload_json': 'не json',
      'confidence': 0.4,
      'decision': 'pending',
    });
    expect(back.payload, isEmpty);
    expect(back.title, 'Тренировка');
  });
}

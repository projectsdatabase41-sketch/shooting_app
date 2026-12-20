import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/health_inbox.dart';
import 'package:shooting_app/services/health_inbox_repository.dart';
import 'package:shooting_app/services/local_db_service.dart';

void main() {
  test('несколько фото к одной записи переживают toMap/fromMap', () {
    final n = InboxNote(
      id: 'in_multi',
      createdAt: DateTime(2026, 12, 20, 18),
      source: 'file',
      rawText: 'Три фото анализа',
      filePath: '/tmp/1.jpg',
      extraFiles: const ['/tmp/2.jpg', '/tmp/3.jpg'],
    );
    final back = InboxNote.fromMap(n.toMap());
    expect(back.extraFiles, ['/tmp/2.jpg', '/tmp/3.jpg']);
    expect(back.allFiles, ['/tmp/1.jpg', '/tmp/2.jpg', '/tmp/3.jpg']);
  });

  test('несколько фото сохраняются в локальной базе (files_json)', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final repo = HealthInboxRepository(db);
    repo.saveNote(InboxNote(
      id: 'in_multi_db',
      createdAt: DateTime(2026, 12, 20, 18, 5),
      source: 'file',
      rawText: '',
      filePath: '/tmp/a.jpg',
      extraFiles: const ['/tmp/b.jpg', '/tmp/c.jpg'],
    ));
    final loaded = repo.notes().firstWhere((n) => n.id == 'in_multi_db');
    expect(loaded.filePath, '/tmp/a.jpg');
    expect(loaded.extraFiles, ['/tmp/b.jpg', '/tmp/c.jpg']);
    expect(loaded.allFiles.length, 3);
    db.close();
  });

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

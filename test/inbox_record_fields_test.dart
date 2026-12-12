import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/health_inbox.dart';
import 'package:shooting_app/services/health_inbox_repository.dart';
import 'package:shooting_app/services/local_db_service.dart';

void main() {
  // Отзыв 13: у записи появились тип, пространство, расшифровка и закрепление.
  test('новые поля записи сохраняются и читаются', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final repo = HealthInboxRepository(db);
    repo.saveNote(InboxNote(
      id: 'n1',
      createdAt: DateTime(2026, 12, 12, 9),
      source: 'voice',
      rawText: 'audio.m4a',
      kind: 'thought',
      space: 'shooting',
      transcript: 'надо попробовать хват ниже',
      pinned: true,
    ));
    final n = repo.notes().single;
    expect(n.kind, 'thought');
    expect(n.kindTitle, 'Мысль');
    expect(n.space, 'shooting');
    expect(n.transcript, 'надо попробовать хват ниже');
    expect(n.pinned, isTrue);
  });

  test('закреплённые записи идут первыми', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final repo = HealthInboxRepository(db);
    repo.saveNote(InboxNote(
        id: 'old',
        createdAt: DateTime(2026, 12, 10),
        source: 'text',
        rawText: 'старая',
        pinned: true));
    repo.saveNote(InboxNote(
        id: 'new',
        createdAt: DateTime(2026, 12, 12),
        source: 'text',
        rawText: 'новая'));
    expect(repo.notes().map((n) => n.id).toList(), ['old', 'new']);
  });

  test('смена закрепления и расшифровки работают точечно', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final repo = HealthInboxRepository(db);
    repo.saveNote(InboxNote(
        id: 'n1',
        createdAt: DateTime(2026, 12, 12),
        source: 'voice',
        rawText: 'audio.m4a'));
    repo.setPinned('n1', true);
    repo.setTranscript('n1', 'текст расшифровки');
    final n = repo.notes().single;
    expect(n.pinned, isTrue);
    expect(n.transcript, 'текст расшифровки');
  });
}

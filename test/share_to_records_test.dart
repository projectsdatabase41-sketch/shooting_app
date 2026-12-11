import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/health_inbox.dart';
import 'package:shooting_app/services/health_inbox_repository.dart';
import 'package:shooting_app/services/local_db_service.dart';

void main() {
  // Решение владельца 11.12: файл из «Поделиться» можно положить в записи,
  // откуда ИИ разложит его по пространствам (раньше — только в мессенджер).
  test('файл, положенный в записи, сохраняется как вложение со статусом new',
      () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final repo = HealthInboxRepository(db);
    repo.saveNote(InboxNote(
      id: 'in_1',
      createdAt: DateTime(2026, 12, 11, 10),
      source: 'file',
      rawText: 'заключение.pdf',
      status: 'new',
      filePath: '/tmp/заключение.pdf',
    ));
    final note = repo.notes().single;
    expect(note.source, 'file');
    expect(note.status, 'new');
    expect(note.filePath, '/tmp/заключение.pdf');
    expect(note.rawText, 'заключение.pdf');
  });

  test('запись без файла (файл убран из памяти) сохраняется с пустым путём',
      () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final repo = HealthInboxRepository(db);
    repo.saveNote(InboxNote(
      id: 'in_2',
      createdAt: DateTime(2026, 12, 11, 10),
      source: 'file',
      rawText: 'снимок.png (файл уже убран из памяти телефона)',
      status: 'new',
      filePath: '',
    ));
    final note = repo.notes().single;
    expect(note.filePath, '');
    expect(note.rawText, contains('убран'));
  });
}

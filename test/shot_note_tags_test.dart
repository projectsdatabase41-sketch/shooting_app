import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/models/comment.dart';
import 'package:shooting_app/services/comments_repository.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/shot_note_tags.dart';

void main() {
  test('нормализация фразы: trim, lower-case, схлопывание пробелов', () {
    expect(normalizeShotNoteTag('  Дёрнул   Влево  '), 'дёрнул влево');
    expect(normalizeShotNoteTag('   '), isEmpty);
  });

  test('теги заметок: топ по частоте, порог >= 2, только уровень shot', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final repo = CommentsRepository(db);
    var seq = 0;
    void add(String text, {String level = 'shot'}) {
      repo.add(Comment(
        id: 'c${seq++}',
        sessionId: 'sess1',
        level: CommentLevel.values.byName(level),
        shotId: level == 'shot' ? 'shot1' : null,
        seriesNo: level == 'series' ? 1 : null,
        authorRole: AuthorRole.athlete,
        text: text,
        createdAt: DateTime.now(),
      ));
    }

    // «Дёрнул влево» — 3 раза с разным регистром/пробелами.
    add('Дёрнул влево');
    add(' дёрнул  ВЛЕВО ');
    add('Дёрнул влево');
    // «Рано нажал» — 2 раза.
    add('Рано нажал');
    add('рано нажал');
    // Одиночка — ниже порога, не попадёт в теги.
    add('Плавнее нажим');
    // Пустые/пробельные заметки игнорируются.
    add('   ');
    // Заметки других уровней не учитываются.
    add('Дёрнул влево', level: 'session');
    add('Рано нажал', level: 'series');

    final tags = shotNoteTags(db);
    expect(tags, hasLength(2));
    expect(tags[0], ('Дёрнул влево', 3));
    expect(tags[1], ('Рано нажал', 2));

    // minCount = 1 возвращает и одиночку.
    final all = shotNoteTags(db, minCount: 1);
    expect(all, hasLength(3));
    expect(all[2], ('Плавнее нажим', 1));

    // limit обрезает список.
    expect(shotNoteTags(db, minCount: 1, limit: 2), hasLength(2));

    db.close();
  });

  test('тегов нет — пустой список', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    expect(shotNoteTags(db), isEmpty);
    db.close();
  });
}

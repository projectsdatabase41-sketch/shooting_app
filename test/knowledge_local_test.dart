import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/features/knowledge/services/knowledge_local.dart';
import 'package:shooting_app/services/local_db_service.dart';

void main() {
  test('локальная база знаний: сохранение, поиск, удаление', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final id = LocalKnowledge.addDocument(
      db,
      title: 'Книга',
      fileName: 'book.pdf',
      chunks: ['техника стрельбы стоя и дыхание', 'разбор мишени и кучность'],
    );
    expect(LocalKnowledge.documents(db), hasLength(1));
    final hits = LocalKnowledge.search(db, 'дыхание стрельбы');
    expect(hits, isNotEmpty);
    expect(hits.first['content'], contains('дыхание'));
    LocalKnowledge.delete(db, id);
    expect(LocalKnowledge.documents(db), isEmpty);
    db.close();
  });
}

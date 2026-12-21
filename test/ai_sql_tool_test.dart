import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/services/ai_sql_tool.dart';
import 'package:shooting_app/services/local_db_service.dart';

void main() {
  test('SQL-инструмент: SELECT выполняется, опасные запросы отклоняются', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final r = AiSqlTool.run(db, 'SELECT 1 AS one, 2 AS two');
    expect(r, contains('one'));
    expect(r, contains('1 | 2'));
    expect(AiSqlTool.run(db, 'DELETE FROM shots'), contains('отклонён'));
    expect(AiSqlTool.run(db, 'SELECT 1; DROP TABLE shots'), contains('отклонён'));
    expect(AiSqlTool.run(db, 'PRAGMA table_info(shots)'), contains('отклонён'));
  });

  test('query извлекает блок sql из ответа', () {
    expect(AiSqlTool.query('текст\n```sql\nSELECT 1\n```\nещё'), 'SELECT 1');
    expect(AiSqlTool.query('нет блока'), isNull);
  });
}

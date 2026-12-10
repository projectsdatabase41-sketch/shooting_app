import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/services/health_repository.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/modules_settings.dart';

void main() {
  // Отзыв 12, пункт 7: «медкарта пропала, но существует какая-то невидимая
  // кнопка». Невидимая кнопка была в нижней навигации: вкладка без описания
  // рисовалась прозрачной нажимаемой областью. Теперь `HomeTabsBar` и
  // `HomeTileGrid` на неизвестный id возвращают `SizedBox.shrink()`, а карточка
  // медкарты в обзоре показывается только при включённом модуле. Здесь —
  // проверка данных и настройки, экранная проверка карточки сделана вручную на
  // сборке; виджетный тест нижней панели в этом окружении зависает на её
  // анимации, поэтому его не добавляем.

  test('медкарта хранится на устройстве: репозиторий открывается пустым',
      () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    expect(HealthRepository(db).list(), isEmpty);
  });

  test('медицинский модуль выключается и включается настройкой', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    ModulesSettings.ensureInitialized(db);
    ModulesSettings.set(db, AppModule.medical, false);
    expect(ModulesSettings.isOn(db, AppModule.medical), isFalse);
    ModulesSettings.set(db, AppModule.medical, true);
    expect(ModulesSettings.isOn(db, AppModule.medical), isTrue);
  });

  test('выключенный модуль не стирает уже записанные медицинские данные',
      () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    ModulesSettings.ensureInitialized(db);
    ModulesSettings.set(db, AppModule.medical, true);
    // Строка-пустышка: проверяем, что выключение модуля не трогает таблицу.
    db.db.execute(
      "INSERT INTO health_records (id, occurred_at, discipline, kind, title, note, source) "
      "VALUES ('r1', '2026-12-10T06:00:00Z', 'other', 'complaint', 'Проверка', '', 'owner')",
    );
    ModulesSettings.set(db, AppModule.medical, false);
    expect(HealthRepository(db).list().length, 1);
    ModulesSettings.set(db, AppModule.medical, true);
    expect(HealthRepository(db).list().length, 1);
  });
}

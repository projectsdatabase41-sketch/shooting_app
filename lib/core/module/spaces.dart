import '../../services/local_db_service.dart';
import '../../services/modules_settings.dart';

/// Пространства продукта: то, что видит пользователь, в отличие от
/// технических флагов модулей. Стрельба пока остаётся ядром приложения и
/// отдельным флагом не выключается; остальные пространства — наборы модулей.
enum AppSpace {
  shooting('Стрельба'),
  communication('Общение'),
  ai('ИИ'),
  knowledge('Знания'),
  health('Здоровье');

  final String title;
  const AppSpace(this.title);

  /// Возможности пространства, которые уже встроены в приложение и не
  /// выключаются отдельным флагом (тренировки — ядро). Показываются в
  /// пространстве как «работает», чтобы было видно, из чего оно состоит.
  List<String> get builtIn => switch (this) {
        AppSpace.shooting => const [
            'Тренировки и мишень',
            'Упражнения',
            'Статистика и разбор',
            'Спортсмены и тренер',
            'Задания и дневник',
          ],
        AppSpace.communication => const [
            'Чаты и группы',
            'Звонки и видеозвонки',
            'Приглашение тренера по токену',
          ],
        AppSpace.ai => const [
            'Ассистент по тренировкам',
            'Память и сводки',
          ],
        AppSpace.knowledge => const [
            'Справочник и книги',
          ],
        AppSpace.health => const [
            'Дневник нагрузки',
            'Анализатор калорий',
            'Медкарта с дисциплинами',
          ],
      };

  List<AppModule> get modules => switch (this) {
        AppSpace.shooting => const [AppModule.finals, AppModule.voice],
        AppSpace.communication => const [AppModule.messenger, AppModule.news],
        AppSpace.ai => const [AppModule.assistant],
        AppSpace.health => const [
            AppModule.fitness,
            AppModule.nutrition,
            AppModule.medical,
          ],
        AppSpace.knowledge => const [
            AppModule.services,
            AppModule.notes,
            AppModule.drive,
            AppModule.pdf,
            AppModule.viewer,
          ],
      };
}

/// Готовые наборы для первого запуска и настроек. Пресет меняет только
/// видимость/гейты, данные выключенных модулей не удаляются.
enum SpacePreset {
  athlete('Спортсмен'),
  coach('Тренер'),
  regular('Обычный'),
  everything('Всё');

  final String title;
  const SpacePreset(this.title);

  /// Включённые модули пресета. «Стрельба» — ядро и не входит в список.
  Set<AppModule> get modules => switch (this) {
        SpacePreset.athlete => {
            AppModule.finals,
            AppModule.notes,
            AppModule.pdf,
            AppModule.viewer,
          },
        SpacePreset.coach => {
            AppModule.finals,
            AppModule.messenger,
            AppModule.assistant,
            AppModule.services,
            AppModule.notes,
            AppModule.drive,
            AppModule.pdf,
            AppModule.viewer,
            AppModule.news,
          },
        SpacePreset.regular => {
            AppModule.messenger,
            AppModule.assistant,
            AppModule.services,
            AppModule.notes,
            AppModule.drive,
            AppModule.pdf,
            AppModule.viewer,
            AppModule.news,
          },
        SpacePreset.everything => AppModule.values.toSet(),
      };

  String get description => switch (this) {
        SpacePreset.athlete =>
          'Тренировки, финалы, заметки, PDF и 3D. Общение и лишние сервисы выключены.',
        SpacePreset.coach =>
          'Стрельба плюс связь с учениками: чат, задания, ИИ, знания и Диск.',
        SpacePreset.regular =>
          'Мессенджер, новости, ИИ и знания. Стрельба остаётся доступной, но не мешает.',
        SpacePreset.everything => 'Включить все модули: ничего не скрыто.',
      };
}

/// Применяет пресет: все модули выставляются по набору, данные не трогаются.
void applySpacePreset(LocalDbService db, SpacePreset preset) {
  final on = preset.modules;
  for (final m in AppModule.values) {
    ModulesSettings.set(db, m, on.contains(m));
  }
  ModulesSettings.revision.value++;
}

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../models/fitness_workout.dart';
import '../models/nutrition_meal.dart';
import '../models/self_report.dart';
import '../services/ai_service.dart';
import '../services/ai_settings.dart';
import '../services/fitness_repository.dart';
import '../services/health_repository.dart';
import '../services/nutrition_service.dart';
import '../services/self_report_repository.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';

/// Ассистент по здоровью: отвечает на вопросы по **своей** локальной сводке
/// (сколько тренировок, ккал, как самочувствие). Медзаписи в контекст не
/// уходят — только их число. Это не медицинский совет и не диагноз.
class HealthAssistantScreen extends StatefulWidget {
  const HealthAssistantScreen({super.key});

  @override
  State<HealthAssistantScreen> createState() => _HealthAssistantScreenState();
}

class _HealthAssistantScreenState extends State<HealthAssistantScreen> {
  late String _context;
  final _q = TextEditingController();
  String _answer = '';
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final db = context.read<AppDataStore>().db;
    final week = FitnessWeekSummary.of(FitnessRepository(db).list(),
        from: DateTime.now().subtract(const Duration(days: 6)));
    final food = NutritionWeekSummary.of(NutritionService(db).list(),
        from: DateTime.now().subtract(const Duration(days: 6)));
    final self7 = SelfReportRepository(db).averages(7);
    final medical = HealthRepository(db).counts().values.fold<int>(0, (a, b) => a + b);
    _context = [
      'Нагрузка за 7 дней: записей ${week.workouts}, подходов ${week.sets}, '
          'объём ${week.volumeKg.toStringAsFixed(0)} кг'
          '${week.byType.isEmpty ? '' : ', по типам: ${week.byType.entries.map((e) => '${e.key.title} ${e.value}').join(', ')}'}.',
      'Питание за 7 дней: приёмов ${food.meals}, ккал ${food.kcal.toStringAsFixed(0)}, '
          'в среднем ${food.kcalPerDay.toStringAsFixed(0)}/день, Б ${food.proteinG.toStringAsFixed(0)} '
          'Ж ${food.fatG.toStringAsFixed(0)} У ${food.carbsG.toStringAsFixed(0)}.',
      self7.days == 0
          ? 'Самочувствие: отметок нет.'
          : 'Самочувствие за ${self7.days} дн.: ${self7.byScale.entries.map((e) => '${SelfReport.scaleTitles[e.key] ?? e.key} ${e.value.toStringAsFixed(1)}/5').join(', ')}.',
      'Медицинских записей в дневнике: $medical (содержимое недоступно ассистенту).',
    ].join('\n');
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _ask() async {
    final question = _q.text.trim();
    if (question.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      const prompt = '''
Ты помощник по дневнику здоровья. Отвечай кратко и по делу, опираясь
ТОЛЬКО на сводку ниже. Не ставь диагнозы, не назначай лечение и лекарства,
не комментируй медицинские записи. Если данных мало, скажи об этом прямо.
В конце ответа одной строкой напомни, что это не медицинский совет.
''';
      final reply = await AiService(AiSettings(context.read<AppDataStore>().db))
          .ask(
        systemPrompt: prompt,
        contextBlock: 'Сводка пользователя:\n$_context\n\nВопрос: $question',
        history: const [],
      );
      if (mounted) setState(() => _answer = reply.text.trim());
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(title: Text(tr('ИИ о здоровье'))),
      body: AppBackdrop(
        kind: 'settings',
        child: ListView(
          padding: EdgeInsets.fromLTRB(
              16,
              MediaQuery.paddingOf(context).top + GlassHeader.height + 12,
              16,
              32),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_context,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant)),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _q,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: tr('Вопрос'),
                hintText: tr('Достаточно ли я тренируюсь и ем?'),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _busy ? null : _ask,
              icon: const Icon(Icons.auto_awesome),
              label: Text(tr('Спросить')),
            ),
            if (_busy) const Padding(
              padding: EdgeInsets.only(top: 12),
              child: LinearProgressIndicator(minHeight: 2),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_error!,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: cs.error)),
              ),
            if (_answer.isNotEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(_answer, style: theme.textTheme.bodyMedium),
                ),
              ),
            const SizedBox(height: 10),
            Text(
              tr('Ассистент видит только цифры вашей сводки. Это не '
                  'медицинский совет и не замена врачу.'),
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

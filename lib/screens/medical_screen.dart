import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../models/health_record.dart';
import '../services/health_repository.dart';
import '../services/health_sync_service.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';
import 'anthropometry_screen.dart';

/// «Медкарта» (модуль `medical`): жалобы, диагнозы, назначения, показатели и
/// приёмы врача с фильтром по дисциплине.
///
/// Данные хранятся только на устройстве и не синхронизируются с личной базой.
/// Это не медицинское заключение и не замена врачу.
class MedicalScreen extends StatefulWidget {
  const MedicalScreen({super.key});

  @override
  State<MedicalScreen> createState() => _MedicalScreenState();
}

class _MedicalScreenState extends State<MedicalScreen> {
  late HealthRepository _repo;
  MedicalDiscipline? _filter;
  List<HealthRecord> _items = const [];
  List<HealthRecord> _all = const [];
  Map<MedicalDiscipline, int> _counts = const {};

  @override
  void initState() {
    super.initState();
    _repo = HealthRepository(context.read<AppDataStore>().db);
    _reload();
  }

  void _reload() {
    setState(() {
      _items = _repo.list(discipline: _filter);
      _all = _repo.list();
      _counts = _repo.counts();
    });
  }

  void _setFilter(MedicalDiscipline? d) {
    setState(() => _filter = d);
    _reload();
  }

  /// Минимальный экспорт: JSON всех записей в буфер обмена. Локальное
  /// хранение без экспорта = потеря истории при удалении приложения.
  Future<void> _export() async {
    final all = _repo.list();
    final json = const JsonEncoder.withIndent(' ').convert({
      'format': 'nexus.health_records',
      'version': 1,
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'records': [for (final r in all) r.toMap()],
    });
    await Clipboard.setData(ClipboardData(text: json));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('JSON скопирован: {n} записей', {'n': all.length}))));
  }

  /// Обмен с **личной** базой пользователя (BYOS): только по явному
  /// действию, с подтверждением и без нашего сервера в цепочке.
  Future<void> _sync(bool push) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(push
            ? tr('Отправить медкарту в личную базу?')
            : tr('Загрузить медкарту из личной базы?')),
        content: Text(tr(
            'Данные уйдут с этого устройства прямо в ваш проект Supabase. '
            'Наш сервер в этом не участвует. Это не медицинская услуга. '
            'Заметки, диагноз и назначения в облаке лежат зашифрованными, '
            'но ключ — только на этом устройстве: потеряете его, и облачную '
            'копию заметок не восстановить.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Отмена'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Продолжить'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final sync = HealthSyncService(context.read<AppDataStore>().db);
    final error = push ? await sync.push() : await sync.pull();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(error ??
          (push ? tr('Отправлено в личную базу') : tr('Загружено из личной базы'))),
    ));
    _reload();
  }

  Future<void> _edit([HealthRecord? record]) async {
    final result = await showDialog<HealthRecord>(
      context: context,
      builder: (_) => _RecordDialog(initial: record),
    );
    if (result == null) return;
    _repo.save(result);
    // Отзыв 21: ручная запись медкарты сразу уходит в личную базу (только
    // таблица health_records). Нет сети — встанет в очередь и дошлётся позже.
    unawaited(HealthSyncService(context.read<AppDataStore>().db).pushNowOrQueue());
    _reload();
  }

  Future<void> _delete(HealthRecord record) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Удалить запись медкарты?')),
        content: Text(record.title),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Отмена'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Удалить'))),
        ],
      ),
    );
    if (ok != true) return;
    _repo.delete(record.id);
    unawaited(HealthSyncService(context.read<AppDataStore>().db).pushNowOrQueue());
    _reload();
  }

  /// Отзыв 31: тап по карточке открывает read-only просмотр записи;
  /// редактирование — отдельным действием из этого окна.
  Future<void> _viewRecord(HealthRecord r) async {
    final edit = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final dim = theme.textTheme.labelMedium
            ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
        final t = r.occurredAt;
        return AlertDialog(
          title: Text(r.title),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_fmtDate(t)} · ${t.hour.toString().padLeft(2, '0')}:'
                  '${t.minute.toString().padLeft(2, '0')}',
                  style: dim,
                ),
                const SizedBox(height: 6),
                Text('${tr('Дисциплина')}: ${tr(r.discipline.title)}',
                    style: theme.textTheme.labelMedium),
                Text('${tr('Тип')}: ${tr(r.kind.title)}',
                    style: theme.textTheme.labelMedium),
                ..._viewFields(r, theme),
                if (r.note.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(tr('Заметка'), style: dim),
                  SelectableText(r.note,
                      style: theme.textTheme.labelMedium),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Закрыть')),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.edit_outlined),
              label: Text(tr('Редактировать')),
            ),
          ],
        );
      },
    );
    if (edit == true) _edit(r);
  }

  /// Структурные поля записи по её типу (read-only просмотр, отзыв 31).
  List<Widget> _viewFields(HealthRecord r, ThemeData theme) {
    final rows = <String>[];
    if (r.kind == MedicalKind.vital) {
      if (r.systolic != null || r.diastolic != null) {
        rows.add('${tr('АД')} ${r.systolic ?? '—'}/${r.diastolic ?? '—'}');
      }
      if (r.pulse != null) rows.add('${tr('Пульс')}: ${r.pulse}');
    } else if (r.kind == MedicalKind.medication) {
      if (r.dose != null) rows.add('${tr('Доза')}: ${r.dose}');
      if (r.frequency != null) {
        rows.add('${tr('Частота')}: ${r.frequency}');
      }
      if (r.durationDays != null) {
        rows.add('${tr('Длительность')}: ${r.durationDays} дн.');
      }
    } else if (r.kind == MedicalKind.diagnosis) {
      final code = r.icd10?.trim();
      if (code != null && code.isNotEmpty) {
        rows.add('${tr('Код МКБ-10')}: $code');
      }
    }
    return [
      for (final row in rows)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(row, style: theme.textTheme.labelMedium),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final total = _counts.values.fold<int>(0, (a, b) => a + b);
    final hasVitals = _all.any((r) =>
        r.kind == MedicalKind.vital &&
        (r.systolic != null || r.diastolic != null || r.pulse != null));
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(tr('Медкарта')),
        actions: [
          PopupMenuButton<String>(
            tooltip: tr('Личная база'),
            icon: const Icon(Icons.cloud_sync_outlined),
            onSelected: (v) => _sync(v == 'push'),
            itemBuilder: (_) => [
              PopupMenuItem(value: 'push', child: Text(tr('Отправить в личную базу'))),
              PopupMenuItem(value: 'pull', child: Text(tr('Загрузить из личной базы'))),
            ],
          ),
          IconButton(
            tooltip: tr('Скопировать JSON'),
            onPressed: _export,
            icon: const Icon(Icons.copy_all_outlined),
          ),
          IconButton(
            tooltip: tr('Добавить запись'),
            onPressed: () => _edit(),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: AppBackdrop(
        kind: 'settings',
        child: ListView(
          padding: EdgeInsets.fromLTRB(
              16,
              MediaQuery.paddingOf(context).top + GlassHeader.height + 12,
              16,
              32),
          children: [
            _privacyBanner(theme, cs),
            const SizedBox(height: 10),
            Card(
              child: ListTile(
                leading: const Icon(Icons.straighten),
                title: Text(tr('Антропометрия')),
                subtitle: Text(
                    tr('Рост, вес, обхваты — гибкий шаблон параметров')),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const AnthropometryScreen()),
                ),
              ),
            ),
            const SizedBox(height: 10),
            // Сводки по всем записям медкарты (не только отфильтрованным).
            if (_all.isNotEmpty) ...[
              _MedicalNowCards(items: _all, theme: theme, cs: cs),
              const SizedBox(height: 10),
              if (hasVitals) ...[
                _VitalChartCard(items: _all, theme: theme, cs: cs),
                const SizedBox(height: 10),
              ],
              _BpScatterCard(items: _all, theme: theme, cs: cs),
              const SizedBox(height: 10),
              _MedicalHeatmapCard(items: _all, theme: theme, cs: cs),
              const SizedBox(height: 10),
              _MedicationGanttCard(items: _all, theme: theme, cs: cs),
              const SizedBox(height: 10),
              _IcdFrequencyCard(items: _all, theme: theme, cs: cs),
              const SizedBox(height: 10),
              _DisciplineTimelineCard(items: _all, theme: theme, cs: cs),
              const SizedBox(height: 10),
              _MedicationDisciplineCard(items: _all, theme: theme, cs: cs),
              const SizedBox(height: 10),
              _PulsePressureCard(items: _all, theme: theme, cs: cs),
              const SizedBox(height: 10),
              _VitalMovingAvgCard(items: _all, theme: theme, cs: cs),
              const SizedBox(height: 10),
              _DisciplineFrequencyCard(items: _all, theme: theme, cs: cs),
              const SizedBox(height: 10),
              if (hasVitals) ...[
                _LastVitalCard(items: _all, theme: theme, cs: cs),
                const SizedBox(height: 10),
                _VitalDeviationCard(items: _all, theme: theme, cs: cs),
                const SizedBox(height: 10),
              ],
              _Last30DaysCard(items: _all, theme: theme, cs: cs),
              const SizedBox(height: 10),
            ],
            if (total == 0)
              _empty(theme, cs)
            else ...[
              _filterRow(theme, cs, total),
              const SizedBox(height: 10),
              if (_items.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text(
                    tr('По этой дисциплине записей нет.'),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                )
              else
                for (final r in _items) ...[
                  _recordCard(theme, cs, r),
                  const SizedBox(height: 10),
                ],
            ],
            const SizedBox(height: 10),
            Text(
              tr('Визуализация для самонаблюдения. Не заменяет консультацию врача.'),
              style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _privacyBanner(ThemeData theme, ColorScheme cs) => Card(
        color: cs.surfaceContainerHighest,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline, size: 18, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  // Отзыв 15: записи могут уходить в личную базу (BYOS), а не
                  // жить только на устройстве — прежний текст вводил в
                  // заблуждение.
                  tr('Медицинские записи хранятся на устройстве и, если личная '
                      'база подключена, синхронизируются с ней. Это не '
                      'заключение врача.'),
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      );

  Widget _filterRow(ThemeData theme, ColorScheme cs, int total) => SizedBox(
        height: 40,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text('${tr('Все')} · $total'),
                selected: _filter == null,
                onSelected: (_) => _setFilter(null),
              ),
            ),
            for (final d in MedicalDiscipline.values)
              if ((_counts[d] ?? 0) > 0)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text('${d.title} · ${_counts[d]}'),
                    selected: _filter == d,
                    onSelected: (_) => _setFilter(d),
                  ),
                ),
          ],
        ),
      );

  Widget _recordCard(ThemeData theme, ColorScheme cs, HealthRecord r) {
    final df = '${r.occurredAt.day.toString().padLeft(2, '0')}.'
        '${r.occurredAt.month.toString().padLeft(2, '0')}.'
        '${r.occurredAt.year}';
    return Card(
      child: ListTile(
        title: Text(r.title,
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$df · ${r.kind.title} · ${r.discipline.title}'),
            if (r.note.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(r.note,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: cs.onSurfaceVariant)),
              ),
          ],
        ),
        isThreeLine: r.note.isNotEmpty,
        onTap: () => _viewRecord(r),
        trailing: IconButton(
          tooltip: tr('Удалить'),
          icon: Icon(Icons.delete_outline, color: cs.onSurfaceVariant),
          onPressed: () => _delete(r),
        ),
      ),
    );
  }

  Widget _empty(ThemeData theme, ColorScheme cs) => Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.medical_information_outlined,
                  size: 40, color: cs.primary),
              const SizedBox(height: 10),
              Text(tr('Медкарта пуста'),
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(
                tr('Запишите жалобу, диагноз, назначение или показатель и '
                    'выберите дисциплину — например, гастроэнтерологию или '
                    'психологию.'),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => _edit(),
                icon: const Icon(Icons.add),
                label: Text(tr('Добавить запись')),
              ),
            ],
          ),
        ),
      );
}

/// Дата dd.MM.yyyy для сводных карточек.
String _fmtDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

/// Дата dd.MM для подписей оси X графиков.
String _fmtDayMonth(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}';

/// Сводные карточки «сейчас» по всем записям медкарты: активные назначения
/// («Сейчас принимаю») и курсы, которые заканчиваются в ближайшие 14 дней.
class _MedicalNowCards extends StatelessWidget {
  final List<HealthRecord> items;
  final ThemeData theme;
  final ColorScheme cs;

  const _MedicalNowCards({
    required this.items,
    required this.theme,
    required this.cs,
  });

  static bool _isActive(HealthRecord r, DateTime now) {
    if (r.kind != MedicalKind.medication) return false;
    if (r.occurredAt.isAfter(now)) return false;
    final days = r.durationDays;
    if (days == null) return true;
    return !now.isAfter(r.occurredAt.add(Duration(days: days)));
  }

  /// Дней до окончания курса в календарных днях (без усечения часов).
  static int _daysLeft(HealthRecord r, DateTime now) {
    final start = DateTime(r.occurredAt.year, r.occurredAt.month, r.occurredAt.day);
    final today = DateTime(now.year, now.month, now.day);
    final end = start.add(Duration(days: r.durationDays!));
    final d = end.difference(today).inDays;
    return d < 0 ? 0 : d;
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final active = items.where((r) => _isActive(r, now)).toList()
      ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
    final endings = active.where((r) {
      final days = r.durationDays;
      if (days == null) return false;
      final end = r.occurredAt.add(Duration(days: days));
      return !end.isBefore(now) &&
          !end.isAfter(now.add(const Duration(days: 14)));
    }).toList()
      ..sort((a, b) => a.occurredAt
          .add(Duration(days: a.durationDays!))
          .compareTo(b.occurredAt.add(Duration(days: b.durationDays!))));

    TextStyle titleStyle() => theme.textTheme.titleSmall!
        .copyWith(fontWeight: FontWeight.w700);
    TextStyle dimStyle() =>
        theme.textTheme.labelSmall!.copyWith(color: cs.onSurfaceVariant);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          color: cs.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Сейчас принимаю'), style: titleStyle()),
                const SizedBox(height: 6),
                if (active.isEmpty)
                  Text(
                    tr('Активных назначений нет'),
                    style:
                        theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  )
                else
                  for (final r in active) ...[
                    Text(
                      r.title,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    if (r.dose != null || r.frequency != null)
                      Text(
                        [if (r.dose != null) r.dose!, if (r.frequency != null) r.frequency!]
                            .join(' · '),
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    Text(
                      r.durationDays == null
                          ? tr('Длительность не указана')
                          : tr('Осталось {n} дн.', {'n': _daysLeft(r, now)}),
                      style: dimStyle(),
                    ),
                    const SizedBox(height: 6),
                  ],
              ],
            ),
          ),
        ),
        if (endings.isNotEmpty) ...[
          const SizedBox(height: 10),
          Card(
            color: cs.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('Ближайшие окончания курсов'), style: titleStyle()),
                  const SizedBox(height: 6),
                  for (final r in endings)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        tr('{title} — {date} (осталось {n} дн.)', {
                          'title': r.title,
                          'date': _fmtDate(
                              r.occurredAt.add(Duration(days: r.durationDays!))),
                          'n': _daysLeft(r, now),
                        }),
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// «Последний замер»: свежие АД/пульс с мягкой справочной пометкой.
/// Без диагнозов и тревожных цветов — только самонаблюдение.
class _LastVitalCard extends StatelessWidget {
  final List<HealthRecord> items;
  final ThemeData theme;
  final ColorScheme cs;

  const _LastVitalCard({
    required this.items,
    required this.theme,
    required this.cs,
  });

  /// Ключ справочного статуса по порогам из плана (без диагнозов).
  static String _statusKey(HealthRecord r) {
    final s = r.systolic;
    final d = r.diastolic;
    final p = r.pulse;
    if ((s != null && s >= 140) || (d != null && d >= 90)) return 'severe';
    if ((s != null && s >= 130) || (d != null && d >= 85)) return 'high';
    if ((s != null && s < 90) || (d != null && d < 60)) return 'low';
    if (p != null && (p < 60 || p > 100)) return 'pulse';
    return 'ok';
  }

  @override
  Widget build(BuildContext context) {
    final vitals = items
        .where((r) =>
            r.kind == MedicalKind.vital &&
            (r.systolic != null || r.diastolic != null || r.pulse != null))
        .toList()
      ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    if (vitals.isEmpty) return const SizedBox.shrink();
    final last = vitals.first;
    final values = <String>[
      if (last.systolic != null || last.diastolic != null)
        'АД ${last.systolic ?? '—'}/${last.diastolic ?? '—'}',
      if (last.pulse != null) 'пульс ${last.pulse}',
    ];
    final status = _statusKey(last);
    final dim = theme.textTheme.labelSmall!.copyWith(color: cs.onSurfaceVariant);
    return Card(
      color: cs.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Последний замер'),
              style: theme.textTheme.titleSmall!
                  .copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text('${_fmtDate(last.occurredAt)} · ${values.join(', ')}',
                style: theme.textTheme.bodyMedium),
            const SizedBox(height: 4),
            Text(
              switch (status) {
                'ok' => tr(
                    'Справочный диапазон: сист. 90–129 / диаст. 60–84 / пульс 60–100'),
                'high' => tr('Выше справочного'),
                'severe' => tr('Существенно выше справочного'),
                'low' => tr('Ниже справочного'),
                _ => tr('Пульс вне справочного диапазона'),
              },
              style: dim,
            ),
            if (status != 'ok') ...[
              const SizedBox(height: 2),
              Text(
                tr('Справочно, не диагноз. Если повторяется — обсудите с врачом.'),
                style: dim,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// «Последние 30 дней»: короткая строка-сводка по всем записям.
class _Last30DaysCard extends StatelessWidget {
  final List<HealthRecord> items;
  final ThemeData theme;
  final ColorScheme cs;

  const _Last30DaysCard({
    required this.items,
    required this.theme,
    required this.cs,
  });

  @override
  Widget build(BuildContext context) {
    final since = DateTime.now().subtract(const Duration(days: 30));
    var vitals = 0;
    var complaints = 0;
    var total = 0;
    for (final r in items) {
      if (r.occurredAt.isBefore(since)) continue;
      total++;
      if (r.kind == MedicalKind.vital) vitals++;
      if (r.kind == MedicalKind.complaint) complaints++;
    }
    return Card(
      color: cs.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          tr('За 30 дней: {n} записей · {m} замеров · {k} жалоб', {
            'n': total,
            'm': vitals,
            'k': complaints,
          }),
          style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      ),
    );
  }
}

/// «Частота по дисциплинам»: жалобы и заключения по дисциплинам,
/// топ-13 + «прочее». Только самонаблюдение, без диагнозов.
class _DisciplineFrequencyCard extends StatelessWidget {
  final List<HealthRecord> items;
  final ThemeData theme;
  final ColorScheme cs;

  const _DisciplineFrequencyCard({
    required this.items,
    required this.theme,
    required this.cs,
  });

  @override
  Widget build(BuildContext context) {
    final counts = <MedicalDiscipline, int>{};
    for (final r in items) {
      if (r.kind != MedicalKind.complaint && r.kind != MedicalKind.diagnosis) {
        continue;
      }
      counts.update(r.discipline, (v) => v + 1, ifAbsent: () => 1);
    }
    final total = counts.values.fold<int>(0, (a, b) => a + b);
    if (total == 0) return const SizedBox.shrink();

    final titleStyle = theme.textTheme.titleSmall!
        .copyWith(fontWeight: FontWeight.w700);
    final dimStyle =
        theme.textTheme.labelSmall!.copyWith(color: cs.onSurfaceVariant);
    final bodyDim =
        theme.textTheme.bodySmall!.copyWith(color: cs.onSurfaceVariant);

    // Топ-13 по убыванию + «прочее» за остаток (в enum ровно 13
    // дисциплин, но код остаётся корректным при расширении списка).
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top = sorted.take(13).toList();
    final rest = sorted.skip(13).fold<int>(0, (a, e) => a + e.value);
    final max = top.first.value;

    // Карточка без переопределения color: стандартный тон Card
    // (surfaceContainerLowest/Low) контрастирует с треком полосы
    // surfaceContainerHighest, иначе фон полосы был бы невидим.
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Частота по дисциплинам'), style: titleStyle),
            const SizedBox(height: 2),
            Text(tr('Жалобы и заключения'), style: dimStyle),
            const SizedBox(height: 10),
            if (total < 5)
              Text(
                tr('Мало данных ({n}). Нужно минимум 5 записей.', {'n': total}),
                style: bodyDim,
              )
            else ...[
              for (var i = 0; i < top.length; i++) ...[
                _barRow(tr(top[i].key.title), top[i].value, max),
                if (i < top.length - 1 || rest > 0) const SizedBox(height: 6),
              ],
              if (rest > 0) _barRow(tr('Прочее'), rest, max),
            ],
          ],
        ),
      ),
    );
  }

  /// Строка дисциплины: название (ellipsis), полоса пропорциональной
  /// ширины на треке и число записей справа.
  Widget _barRow(String name, int count, int max) => Row(
        children: [
          SizedBox(
            width: 118,
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              height: 20,
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(4),
              ),
              child: FractionallySizedBox(
                widthFactor: count / max,
                alignment: Alignment.centerLeft,
                child: Container(
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$count',
            style: theme.textTheme.bodySmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
        ],
      );
}

/// План Синего (медкарта, фаза 2, п. 2.5): «Назначения по дисциплинам» —
/// горизонтальные полосы по дисциплинам только для назначений (kind ==
/// medication), топ-13 + «прочее». Меньше 5 назначений — заглушка
/// «Мало данных»; когда назначений нет вообще — карточка скрыта.
/// Только самонаблюдение, не диагноз.
class _MedicationDisciplineCard extends StatelessWidget {
  final List<HealthRecord> items;
  final ThemeData theme;
  final ColorScheme cs;

  const _MedicationDisciplineCard({
    required this.items,
    required this.theme,
    required this.cs,
  });

  @override
  Widget build(BuildContext context) {
    final counts = <MedicalDiscipline, int>{};
    for (final r in items) {
      if (r.kind != MedicalKind.medication) continue;
      counts.update(r.discipline, (v) => v + 1, ifAbsent: () => 1);
    }
    final total = counts.values.fold<int>(0, (a, b) => a + b);
    if (total == 0) return const SizedBox.shrink();

    final titleStyle = theme.textTheme.titleSmall!
        .copyWith(fontWeight: FontWeight.w700);
    final dimStyle =
        theme.textTheme.labelSmall!.copyWith(color: cs.onSurfaceVariant);
    final bodyDim =
        theme.textTheme.bodySmall!.copyWith(color: cs.onSurfaceVariant);

    // Топ-13 по убыванию + «прочее» за остаток (в enum ровно 13
    // дисциплин, но код остаётся корректным при расширении списка).
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top = sorted.take(13).toList();
    final rest = sorted.skip(13).fold<int>(0, (a, e) => a + e.value);
    final max = top.first.value;

    // Карточка без переопределения color: стандартный тон Card
    // (surfaceContainerLowest/Low) контрастирует с треком полосы
    // surfaceContainerHighest, иначе фон полосы был бы невидим.
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Назначения по дисциплинам'), style: titleStyle),
            const SizedBox(height: 2),
            Text(tr('Куда уходит лечение'), style: dimStyle),
            const SizedBox(height: 10),
            if (total < 5)
              Text(
                tr('Мало данных ({n}). Нужно минимум 5 назначений.',
                    {'n': total}),
                style: bodyDim,
              )
            else ...[
              for (var i = 0; i < top.length; i++) ...[
                _barRow(tr(top[i].key.title), top[i].value, max),
                if (i < top.length - 1 || rest > 0) const SizedBox(height: 6),
              ],
              if (rest > 0) _barRow(tr('Прочее'), rest, max),
            ],
          ],
        ),
      ),
    );
  }

  /// Строка дисциплины: название (ellipsis), полоса пропорциональной
  /// ширины на треке и число назначений справа — как в
  /// _DisciplineFrequencyCard.
  Widget _barRow(String name, int count, int max) => Row(
        children: [
          SizedBox(
            width: 118,
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              height: 20,
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(4),
              ),
              child: FractionallySizedBox(
                widthFactor: count / max,
                alignment: Alignment.centerLeft,
                child: Container(
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$count',
            style: theme.textTheme.bodySmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
        ],
      );
}

/// План Синего (медкарта, фаза 2, п. 3.2): «Частота по МКБ-10» —
/// горизонтальные полосы по кодам МКБ-10 (trim, верхний регистр), топ-10 +
/// «прочее». Записи без кода — отдельная строка «без кода» (не теряются),
/// но в порог не входят. Меньше 5 записей с кодом — заглушка; когда записей
/// нет вообще — карточка скрыта. Только самонаблюдение, не диагноз.
class _IcdFrequencyCard extends StatelessWidget {
  final List<HealthRecord> items;
  final ThemeData theme;
  final ColorScheme cs;

  const _IcdFrequencyCard({
    required this.items,
    required this.theme,
    required this.cs,
  });

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();

    final counts = <String, int>{};
    var withCode = 0;
    var noCode = 0;
    for (final r in items) {
      final code = r.icd10?.trim();
      if (code == null || code.isEmpty) {
        noCode++;
        continue;
      }
      withCode++;
      final key = code.toUpperCase();
      counts.update(key, (v) => v + 1, ifAbsent: () => 1);
    }

    final titleStyle = theme.textTheme.titleSmall!
        .copyWith(fontWeight: FontWeight.w700);
    final dimStyle =
        theme.textTheme.labelSmall!.copyWith(color: cs.onSurfaceVariant);
    final bodyDim =
        theme.textTheme.bodySmall!.copyWith(color: cs.onSurfaceVariant);

    // Топ-10 по убыванию + «прочее» за остаток; «без кода» — отдельная
    // строка в том же списке (свой столбец, записи не выбрасываются).
    final entries = counts.entries.toList();
    if (noCode > 0) entries.add(MapEntry(tr('без кода'), noCode));
    entries.sort((a, b) => b.value.compareTo(a.value));
    final top = entries.take(10).toList();
    final rest = entries.skip(10).fold<int>(0, (a, e) => a + e.value);
    // Максимум среди всех видимых строк, включая «прочее», иначе полоса
    // «прочего» (сумма остатка) могла бы превысить ширину трека.
    var max = entries.isEmpty ? 0 : entries.first.value;
    if (rest > max) max = rest;

    // Карточка без переопределения color: стандартный тон Card
    // контрастирует с треком полосы surfaceContainerHighest (как в
    // _DisciplineFrequencyCard).
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Частота по МКБ-10'), style: titleStyle),
            const SizedBox(height: 2),
            Text(tr('Диагнозы и заключения с кодом и без'), style: dimStyle),
            const SizedBox(height: 10),
            if (withCode < 5)
              Text(
                tr(
                    'Мало данных ({n}). Нужно минимум 5 записей с кодом МКБ-10.',
                    {'n': withCode}),
                style: bodyDim,
              )
            else ...[
              for (var i = 0; i < top.length; i++) ...[
                _barRow(top[i].key, top[i].value, max),
                if (i < top.length - 1 || rest > 0) const SizedBox(height: 6),
              ],
              if (rest > 0) _barRow(tr('Прочее'), rest, max),
            ],
          ],
        ),
      ),
    );
  }

  /// Строка кода МКБ-10 (или «без кода»): название (ellipsis), полоса
  /// пропорциональной ширины на треке и число записей справа — как в
  /// _DisciplineFrequencyCard.
  Widget _barRow(String name, int count, int max) => Row(
        children: [
          SizedBox(
            width: 118,
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              height: 20,
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(4),
              ),
              child: FractionallySizedBox(
                widthFactor: max == 0 ? 0 : count / max,
                alignment: Alignment.centerLeft,
                child: Container(
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$count',
            style: theme.textTheme.bodySmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
        ],
      );
}

/// «Давление и пульс во времени»: графики АД и пульса с справочными зонами.
/// Только самонаблюдение, без диагнозов.
class _VitalChartCard extends StatelessWidget {
  final List<HealthRecord> items;
  final ThemeData theme;
  final ColorScheme cs;

  const _VitalChartCard({
    required this.items,
    required this.theme,
    required this.cs,
  });

  @override
  Widget build(BuildContext context) {
    final vitals = items
        .where((r) =>
            r.kind == MedicalKind.vital &&
            (r.systolic != null || r.diastolic != null || r.pulse != null))
        .toList()
      ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
    if (vitals.isEmpty) return const SizedBox.shrink();

    final bpItems = vitals
        .where((r) => r.systolic != null || r.diastolic != null)
        .toList();
    final pulseItems = vitals.where((r) => r.pulse != null).toList();

    final titleStyle = theme.textTheme.titleSmall!
        .copyWith(fontWeight: FontWeight.w700);
    final dimStyle =
        theme.textTheme.labelSmall!.copyWith(color: cs.onSurfaceVariant);
    final bodyDim = theme.textTheme.bodySmall!
        .copyWith(color: cs.onSurfaceVariant);

    return Card(
      color: cs.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Давление и пульс во времени'), style: titleStyle),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                _legendDot(cs.primary, tr('Систолическое')),
                _legendDot(cs.tertiary, tr('Диастолическое')),
                _legendDot(cs.secondary, tr('Пульс')),
              ],
            ),
            const SizedBox(height: 12),
            // График АД: систолическое + диастолическое, справочные зоны.
            if (bpItems.length >= 3) ...[
              SizedBox(
                height: 160,
                child: CustomPaint(
                  painter: _VitalChartPainter(
                    items: bpItems,
                    cs: cs,
                    pulseMode: false,
                    minY: 50,
                    maxY: 200,
                    yLabels: const [60, 120, 180],
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(tr('Справочные зоны — не диагноз'), style: dimStyle),
            ] else ...[
              Text(
                tr('Мало данных ({n}). График появится с 3 точками.',
                    {'n': bpItems.length}),
                style: bodyDim,
              ),
            ],
            // График пульса (только если есть замеры пульса).
            if (pulseItems.isNotEmpty) ...[
              const SizedBox(height: 12),
              if (pulseItems.length >= 3) ...[
                SizedBox(
                  height: 70,
                  child: CustomPaint(
                    painter: _VitalChartPainter(
                      items: pulseItems,
                      cs: cs,
                      pulseMode: true,
                      minY: 40,
                      maxY: 120,
                      yLabels: const [60, 80, 100],
                    ),
                  ),
                ),
              ] else ...[
                Text(
                  tr('Мало данных ({n}). График появится с 3 точками.',
                      {'n': pulseItems.length}),
                  style: bodyDim,
                ),
              ],
            ],
            const SizedBox(height: 8),
            Text(
              tr('Справочно, не диагноз. При отклонениях — обсудите с врачом.'),
              style: dimStyle,
            ),
          ],
        ),
      ),
    );
  }

  Widget _legendDot(Color color, String label) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 4),
          Text(label, style: theme.textTheme.labelSmall),
        ],
      );
}

/// Painter для графиков АД (pulseMode=false) и пульса (pulseMode=true).
/// Справочные зоны — полупрозрачные горизонтальные полосы.
class _VitalChartPainter extends CustomPainter {
  final List<HealthRecord> items;
  final ColorScheme cs;
  final bool pulseMode;
  final double minY;
  final double maxY;
  final List<double> yLabels;

  const _VitalChartPainter({
    required this.items,
    required this.cs,
    required this.pulseMode,
    required this.minY,
    required this.maxY,
    required this.yLabels,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 34.0;
    const rightPad = 8.0;
    const topPad = 6.0;
    const bottomPad = 18.0;
    final chartW = size.width - leftPad - rightPad;
    final chartH = size.height - topPad - bottomPad;
    if (chartW <= 0 || chartH <= 0) return;
    final rect = Rect.fromLTWH(leftPad, topPad, chartW, chartH);

    double yFor(double v) {
      final t = ((v - minY) / (maxY - minY)).clamp(0.0, 1.0);
      return rect.bottom - t * rect.height;
    }

    final firstMs = items.first.occurredAt.millisecondsSinceEpoch;
    final lastMs = items.last.occurredAt.millisecondsSinceEpoch;
    final spanMs = lastMs - firstMs;
    final effectiveSpan = spanMs == 0 ? 1 : spanMs;
    double xFor(DateTime t) {
      final dt = t.millisecondsSinceEpoch - firstMs;
      return rect.left + (dt / effectiveSpan) * rect.width;
    }

    // Справочные зоны (полосы по Y).
    if (!pulseMode) {
      _band(canvas, rect, yFor, 50, 60, Colors.blue.withValues(alpha: 0.07));
      _band(canvas, rect, yFor, 60, 84, Colors.green.withValues(alpha: 0.07));
      _band(canvas, rect, yFor, 85, 89, Colors.orange.withValues(alpha: 0.09));
      _band(canvas, rect, yFor, 90, 129, Colors.green.withValues(alpha: 0.07));
      _band(canvas, rect, yFor, 130, 139, Colors.orange.withValues(alpha: 0.09));
      _band(canvas, rect, yFor, 140, 200, Colors.red.withValues(alpha: 0.07));
    } else {
      _band(canvas, rect, yFor, 60, 100, cs.secondary.withValues(alpha: 0.10));
    }

    // Подписи оси Y.
    final labelStyle =
        TextStyle(color: cs.onSurfaceVariant, fontSize: 9, height: 1);
    for (final v in yLabels) {
      final y = yFor(v);
      if (y < rect.top - 2 || y > rect.bottom + 2) continue;
      final tp = TextPainter(
        text: TextSpan(text: '$v', style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(rect.left - tp.width - 4, y - tp.height / 2));
    }

    // Подписи дат внизу: первая и последняя (dd.MM).
    final dateStyle =
        TextStyle(color: cs.onSurfaceVariant, fontSize: 9, height: 1);
    final firstTp = TextPainter(
      text: TextSpan(
          text: _fmtDayMonth(items.first.occurredAt), style: dateStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    firstTp.paint(canvas, Offset(rect.left, rect.bottom + 4));
    final lastTp = TextPainter(
      text: TextSpan(
          text: _fmtDayMonth(items.last.occurredAt), style: dateStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    lastTp.paint(canvas, Offset(rect.right - lastTp.width, rect.bottom + 4));

    // Линии и точки.
    if (!pulseMode) {
      _drawSeries(canvas, yFor, xFor,
          items.where((r) => r.systolic != null).toList(),
          (r) => r.systolic!.toDouble(), cs.primary);
      _drawSeries(canvas, yFor, xFor,
          items.where((r) => r.diastolic != null).toList(),
          (r) => r.diastolic!.toDouble(), cs.tertiary);
      // Вертикальная скобка между сист/диаст одной даты.
      final barPaint = Paint()
        ..color = cs.onSurfaceVariant.withValues(alpha: 0.35)
        ..strokeWidth = 1.5;
      for (final r in items) {
        final s = r.systolic;
        final d = r.diastolic;
        if (s == null || d == null) continue;
        final x = xFor(r.occurredAt);
        canvas.drawLine(Offset(x, yFor(s.toDouble())),
            Offset(x, yFor(d.toDouble())), barPaint);
      }
    } else {
      _drawSeries(canvas, yFor, xFor, items,
          (r) => r.pulse!.toDouble(), cs.secondary);
    }
  }

  void _band(Canvas canvas, Rect rect, double Function(double) yFor,
      double from, double to, Color color) {
    canvas.drawRect(
      Rect.fromLTRB(rect.left, yFor(to), rect.right, yFor(from)),
      Paint()..color = color,
    );
  }

  void _drawSeries(
    Canvas canvas,
    double Function(double) yFor,
    double Function(DateTime) xFor,
    List<HealthRecord> points,
    double Function(HealthRecord) valueOf,
    Color color,
  ) {
    if (points.isEmpty) return;
    final linePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final pointPaint = Paint()..color = color;
    final path = Path();
    var first = true;
    for (final r in points) {
      final x = xFor(r.occurredAt);
      final y = yFor(valueOf(r));
      if (first) {
        path.moveTo(x, y);
        first = false;
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, linePaint);
    for (final r in points) {
      canvas.drawCircle(
          Offset(xFor(r.occurredAt), yFor(valueOf(r))), 3, pointPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _VitalChartPainter old) => true;
}

/// «Облако АД»: scatter систолическое (X) × диастолическое (Y).
/// Ориентиры 140/90 — нейтральные, без диагнозов. Только самонаблюдение.
class _BpScatterCard extends StatelessWidget {
  final List<HealthRecord> items;
  final ThemeData theme;
  final ColorScheme cs;

  const _BpScatterCard({
    required this.items,
    required this.theme,
    required this.cs,
  });

  @override
  Widget build(BuildContext context) {
    final points = items
        .where((r) =>
            r.kind == MedicalKind.vital &&
            r.systolic != null &&
            r.systolic! > 0 &&
            r.diastolic != null &&
            r.diastolic! > 0)
        .toList();
    if (points.isEmpty) return const SizedBox.shrink();

    final titleStyle = theme.textTheme.titleSmall!
        .copyWith(fontWeight: FontWeight.w700);
    final dimStyle =
        theme.textTheme.labelSmall!.copyWith(color: cs.onSurfaceVariant);
    final bodyDim =
        theme.textTheme.bodySmall!.copyWith(color: cs.onSurfaceVariant);

    return Card(
      color: cs.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Облако АД: систолическое / диастолическое'),
                style: titleStyle),
            const SizedBox(height: 8),
            if (points.length < 5) ...[
              Text(
                tr('Мало данных ({n}). График появится с 5 точками.',
                    {'n': points.length}),
                style: bodyDim,
              ),
            ] else ...[
              SizedBox(
                height: 180,
                child: CustomPaint(
                  painter: _BpScatterPainter(
                    items: points,
                    cs: cs,
                    minX: 80,
                    maxX: 200,
                    minY: 40,
                    maxY: 130,
                    xLabel: tr('сист.'),
                    yLabel: tr('диаст.'),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(tr('Справочно, не диагноз.'), style: dimStyle),
            ],
          ],
        ),
      ),
    );
  }
}

/// Painter для scatter АД: X — систолическое, Y — диастолическое.
/// Ориентиры X=140, Y=90 — тонкие пунктирные линии, квадранты нейтральные.
class _BpScatterPainter extends CustomPainter {
  final List<HealthRecord> items;
  final ColorScheme cs;
  final double minX;
  final double maxX;
  final double minY;
  final double maxY;
  final String xLabel;
  final String yLabel;

  const _BpScatterPainter({
    required this.items,
    required this.cs,
    required this.minX,
    required this.maxX,
    required this.minY,
    required this.maxY,
    required this.xLabel,
    required this.yLabel,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 34.0;
    const rightPad = 8.0;
    const topPad = 14.0;
    const bottomPad = 26.0;
    final chartW = size.width - leftPad - rightPad;
    final chartH = size.height - topPad - bottomPad;
    if (chartW <= 0 || chartH <= 0) return;
    final rect = Rect.fromLTWH(leftPad, topPad, chartW, chartH);

    double xFor(double v) {
      final t = ((v - minX) / (maxX - minX)).clamp(0.0, 1.0);
      return rect.left + t * rect.width;
    }

    double yFor(double v) {
      final t = ((v - minY) / (maxY - minY)).clamp(0.0, 1.0);
      return rect.bottom - t * rect.height;
    }

    // Ориентиры: X=140 (вертикальная), Y=90 (горизонтальная) — пунктир.
    final guidePaint = Paint()
      ..color = cs.onSurfaceVariant.withValues(alpha: 0.35)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    _dashedLine(canvas, guidePaint, Offset(xFor(140), rect.top),
        Offset(xFor(140), rect.bottom));
    _dashedLine(canvas, guidePaint, Offset(rect.left, yFor(90)),
        Offset(rect.right, yFor(90)));

    // Подписи «140» и «90» у осей.
    final labelStyle =
        TextStyle(color: cs.onSurfaceVariant, fontSize: 9, height: 1);
    final tp140 = TextPainter(
      text: TextSpan(text: '140', style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    tp140.paint(canvas, Offset(xFor(140) - tp140.width / 2, rect.bottom + 4));

    final tp90 = TextPainter(
      text: TextSpan(text: '90', style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    tp90.paint(
        canvas, Offset(rect.left - tp90.width - 4, yFor(90) - tp90.height / 2));

    // Подписи осей: «сист.» (X, справа внизу), «диаст.» (Y, слева вверху).
    final tpX = TextPainter(
      text: TextSpan(text: xLabel, style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    tpX.paint(canvas, Offset(rect.right - tpX.width, rect.bottom + 14));

    final tpY = TextPainter(
      text: TextSpan(text: yLabel, style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    tpY.paint(canvas, Offset(rect.left - tpY.width - 4, rect.top - 12));

    // Точки: кружки 4.5 px, cs.primary с alpha 0.8.
    final pointPaint = Paint()..color = cs.primary.withValues(alpha: 0.8);
    for (final r in items) {
      final x = xFor(r.systolic!.toDouble());
      final y = yFor(r.diastolic!.toDouble());
      canvas.drawCircle(Offset(x, y), 4.5, pointPaint);
    }
  }

  /// Пунктирная линия между двумя точками.
  void _dashedLine(Canvas canvas, Paint paint, Offset a, Offset b,
      {double dash = 4, double gap = 3}) {
    final total = (b - a).distance;
    if (total <= 0) return;
    final dir = (b - a) / total;
    var d = 0.0;
    while (d < total) {
      final start = a + dir * d;
      final end = a + dir * ((d + dash) < total ? (d + dash) : total);
      canvas.drawLine(start, end, paint);
      d += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _BpScatterPainter old) => true;
}

/// Диалог записи медкарты: дисциплина, тип, заголовок, заметка.
class _RecordDialog extends StatefulWidget {
  final HealthRecord? initial;
  const _RecordDialog({this.initial});

  @override
  State<_RecordDialog> createState() => _RecordDialogState();
}

class _RecordDialogState extends State<_RecordDialog> {
  late final TextEditingController _title;
  late final TextEditingController _note;
  late final TextEditingController _icd10;
  late final TextEditingController _sys;
  late final TextEditingController _dia;
  late final TextEditingController _pulse;
  late final TextEditingController _dose;
  late final TextEditingController _freq;
  late final TextEditingController _days;
  late MedicalKind _kind;
  late MedicalDiscipline _discipline;
  String? _error;

  @override
  void initState() {
    super.initState();
    final r = widget.initial;
    _title = TextEditingController(text: r?.title ?? '');
    _note = TextEditingController(text: r?.note ?? '');
    _icd10 = TextEditingController(text: r?.icd10 ?? '');
    _sys = TextEditingController(text: r?.systolic?.toString() ?? '');
    _dia = TextEditingController(text: r?.diastolic?.toString() ?? '');
    _pulse = TextEditingController(text: r?.pulse?.toString() ?? '');
    _dose = TextEditingController(text: r?.dose ?? '');
    _freq = TextEditingController(text: r?.frequency ?? '');
    _days = TextEditingController(text: r?.durationDays?.toString() ?? '');
    _kind = r?.kind ?? MedicalKind.complaint;
    _discipline = r?.discipline ?? MedicalDiscipline.gastroenterology;
  }

  @override
  void dispose() {
    for (final c in [
      _title, _note, _icd10, _sys, _dia, _pulse, _dose, _freq, _days
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  int? _int(TextEditingController c) => int.tryParse(c.text.trim());

  void _save() {
    final initial = widget.initial;
    final record = HealthRecord(
      id: initial?.id ?? HealthRepository.newId(),
      occurredAt: initial?.occurredAt ?? DateTime.now(),
      discipline: _discipline,
      kind: _kind,
      title: _title.text.trim(),
      note: _note.text.trim(),
      icd10: _kind == MedicalKind.diagnosis && _icd10.text.trim().isNotEmpty
          ? _icd10.text.trim()
          : null,
      systolic: _kind == MedicalKind.vital ? _int(_sys) : null,
      diastolic: _kind == MedicalKind.vital ? _int(_dia) : null,
      pulse: _kind == MedicalKind.vital ? _int(_pulse) : null,
      dose: _kind == MedicalKind.medication && _dose.text.trim().isNotEmpty
          ? _dose.text.trim()
          : null,
      frequency:
          _kind == MedicalKind.medication && _freq.text.trim().isNotEmpty
              ? _freq.text.trim()
              : null,
      durationDays: _kind == MedicalKind.medication ? _int(_days) : null,
    );
    final error = record.validate();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(context, record);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(widget.initial == null
          ? tr('Новая запись медкарты')
          : tr('Изменить запись')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<MedicalKind>(
              initialValue: _kind,
              decoration: InputDecoration(labelText: tr('Тип записи')),
              items: [
                for (final k in MedicalKind.values)
                  DropdownMenuItem(value: k, child: Text(k.title)),
              ],
              onChanged: (v) => setState(() => _kind = v ?? _kind),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<MedicalDiscipline>(
              initialValue: _discipline,
              decoration: InputDecoration(labelText: tr('Дисциплина')),
              items: [
                for (final d in MedicalDiscipline.values)
                  DropdownMenuItem(value: d, child: Text(d.title)),
              ],
              onChanged: (v) => setState(() => _discipline = v ?? _discipline),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _title,
              autofocus: true,
              maxLength: HealthRecord.maxTitle,
              decoration: InputDecoration(
                  labelText: tr('Коротко'), hintText: tr('Боль в желудке')),
            ),
            if (_kind == MedicalKind.diagnosis) ...[
              const SizedBox(height: 4),
              TextField(
                controller: _icd10,
                decoration: InputDecoration(
                    labelText: tr('Код МКБ-10 (необязательно)'),
                    hintText: 'K29.7'),
              ),
            ],
            if (_kind == MedicalKind.vital) ...[
              const SizedBox(height: 4),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _sys,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                        labelText: tr('Систолическое'), hintText: '120'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _dia,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                        labelText: tr('Диастолическое'), hintText: '80'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _pulse,
                    keyboardType: TextInputType.number,
                    decoration:
                        InputDecoration(labelText: tr('Пульс'), hintText: '68'),
                  ),
                ),
              ]),
            ],
            if (_kind == MedicalKind.medication) ...[
              const SizedBox(height: 4),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _dose,
                    decoration:
                        InputDecoration(labelText: tr('Доза'), hintText: tr('1 таб')),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _freq,
                    decoration: InputDecoration(
                        labelText: tr('Частота'), hintText: tr('2 раза в день')),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _days,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                        labelText: tr('Дней'), hintText: '10'),
                  ),
                ),
              ]),
            ],
            const SizedBox(height: 4),
            TextField(
              controller: _note,
              minLines: 2,
              maxLines: 4,
              maxLength: HealthRecord.maxNote,
              decoration: InputDecoration(
                  labelText: tr('Заметка'),
                  hintText: tr('Что, когда, чем закончилось')),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(_error!,
                    style: TextStyle(color: theme.colorScheme.error)),
              ),
            const SizedBox(height: 4),
            Text(
              tr('Хранится только на устройстве. Не медицинское заключение и '
                  'не заменяет врача. При острых симптомах звоните в скорую.'),
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(tr('Отмена'))),
        FilledButton(onPressed: _save, child: Text(tr('Сохранить'))),
      ],
    );
  }
}

/// План Синего (медкарта, фаза 2, п. 3.4): heatmap-календарь активности
/// за 8 недель — столбцы = недели (пн сверху, 7 строк), цвет ячейки =
/// число записей медкарты за день (все типы). Только самонаблюдение.
class _MedicalHeatmapCard extends StatelessWidget {
  final List<HealthRecord> items;
  final ThemeData theme;
  final ColorScheme cs;

  const _MedicalHeatmapCard({
    required this.items,
    required this.theme,
    required this.cs,
  });

  /// Градации primary: 1 запись — alpha 0.25; 2–3 — 0.5; 4+ — 0.85→1
  /// (4 → 0.85, 5 → 0.90, 6 → 0.95, 7+ → 1).
  static double _alphaFor(int v) {
    if (v == 1) return 0.25;
    if (v <= 3) return 0.5;
    final t = (v - 4) / 3;
    return 0.85 + 0.15 * (t > 1 ? 1.0 : t);
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final total = items.length;
    final titleStyle = theme.textTheme.titleSmall!
        .copyWith(fontWeight: FontWeight.w700);
    final dimStyle =
        theme.textTheme.labelSmall!.copyWith(color: cs.onSurfaceVariant);
    final bodyDim =
        theme.textTheme.bodySmall!.copyWith(color: cs.onSurfaceVariant);

    return Card(
      color: cs.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Активность медкарты за 8 недель'), style: titleStyle),
            const SizedBox(height: 8),
            if (total < 10)
              Text(
                tr('Мало данных ({n}) для календаря — нужно минимум 10 записей.',
                    {'n': total}),
                style: bodyDim,
              )
            else ...[
              _grid(),
              const SizedBox(height: 4),
              Text(
                tr('Серый — нет записей; светлее → ярче — меньше → больше'),
                style: dimStyle,
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Сетка 8 недель × 7 дней: столбцы — недели, заканчивая текущей;
  /// строка 0 — понедельник. Будущие дни не рисуются (цвет surface).
  Widget _grid() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final monday =
        DateTime(today.year, today.month, today.day - (today.weekday - 1));
    const weeks = 8;
    final start =
        DateTime(monday.year, monday.month, monday.day - (weeks - 1) * 7);
    final byDay = <int, int>{};
    for (final r in items) {
      final t = r.occurredAt;
      final d = DateTime(t.year, t.month, t.day);
      if (d.isBefore(start) || d.isAfter(today)) continue;
      final key = d.difference(start).inDays;
      byDay[key] = (byDay[key] ?? 0) + 1;
    }
    final columns = <Widget>[
      for (var col = 0; col < weeks; col++)
        Column(children: [
          for (var row = 0; row < 7; row++)
            Padding(
              padding: const EdgeInsets.all(1.5),
              child: Builder(builder: (_) {
                final idx = col * 7 + row;
                final d = DateTime(start.year, start.month, start.day + idx);
                final future = d.isAfter(today);
                final v = byDay[idx] ?? 0;
                final color = future
                    ? cs.surface
                    : v == 0
                        ? cs.outlineVariant.withValues(alpha: 0.35)
                        : cs.primary.withValues(alpha: _alphaFor(v));
                return Container(
                  width: 13,
                  height: 13,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(3),
                  ),
                );
              }),
            ),
        ]),
    ];
    return Row(children: columns);
  }
}

/// Курс назначений для Gantt-таймлайна: группа записей с одинаковыми
/// title + dose. Начало — самая ранняя occurredAt, длительность —
/// максимальный durationDays среди записей группы (null, если ни одна
/// запись длительность не указала).
class _Course {
  final String label;
  DateTime start;
  int? durationDays;

  _Course({
    required this.label,
    required this.start,
    this.durationDays,
  });
}

/// План Синего (медкарта, фаза 2, п. 2.1): карточка «Курсы назначений» —
/// Gantt-таймлайн курсов приёма (kind == medication). Группировка по
/// title + dose: одинаковые строки — один курс. Если курсов < 2 —
/// карточка не рисуется (список назначений уже есть в медкарте).
/// Только самонаблюдение, не диагноз.
class _MedicationGanttCard extends StatelessWidget {
  final List<HealthRecord> items;
  final ThemeData theme;
  final ColorScheme cs;

  const _MedicationGanttCard({
    required this.items,
    required this.theme,
    required this.cs,
  });

  static List<_Course> _courses(List<HealthRecord> items) {
    final map = <String, _Course>{};
    for (final r in items) {
      if (r.kind != MedicalKind.medication) continue;
      final key = '${r.title}\u0001${r.dose ?? ''}';
      final label = (r.dose == null || r.dose!.isEmpty)
          ? r.title
          : '${r.title} · ${r.dose}';
      final existing = map[key];
      if (existing == null) {
        map[key] = _Course(
          label: label,
          start: r.occurredAt,
          durationDays: r.durationDays,
        );
      } else {
        if (r.occurredAt.isBefore(existing.start)) {
          existing.start = r.occurredAt;
        }
        final d = r.durationDays;
        if (d != null &&
            (existing.durationDays == null || d > existing.durationDays!)) {
          existing.durationDays = d;
        }
      }
    }
    final result = map.values.toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final courses = _courses(items);
    if (courses.length < 2) return const SizedBox.shrink();

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    // Диапазон оси X: от самой ранней occurredAt до max(сегодня,
    // конец курса) + запас пару дней.
    var minDate = courses.first.start;
    var maxDate = today;
    for (final c in courses) {
      if (c.start.isBefore(minDate)) minDate = c.start;
      if (c.start.isAfter(maxDate)) maxDate = c.start;
      final d = c.durationDays;
      if (d != null) {
        final end = c.start.add(Duration(days: d));
        if (end.isAfter(maxDate)) maxDate = end;
      }
    }
    maxDate = maxDate.add(const Duration(days: 2));
    final startDate = DateTime(minDate.year, minDate.month, minDate.day);
    final endDate = DateTime(maxDate.year, maxDate.month, maxDate.day);

    final titleStyle = theme.textTheme.titleSmall!
        .copyWith(fontWeight: FontWeight.w700);
    final dimStyle =
        theme.textTheme.labelSmall!.copyWith(color: cs.onSurfaceVariant);

    const rowHeight = 26.0;
    const topPad = 16.0; // место для подписи «сегодня» над линией
    const bottomPad = 20.0; // подписи дат dd.MM под осью
    final chartHeight = topPad + courses.length * rowHeight + bottomPad;

    final hasNoDuration = courses.any((c) => c.durationDays == null);

    return Card(
      color: cs.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Курсы назначений'), style: titleStyle),
            const SizedBox(height: 2),
            Text(tr('Справочно, не диагноз.'), style: dimStyle),
            const SizedBox(height: 10),
            SizedBox(
              height: chartHeight,
              child: CustomPaint(
                painter: _MedicationGanttPainter(
                  courses: courses,
                  cs: cs,
                  startDate: startDate,
                  endDate: endDate,
                  today: today,
                  rowHeight: rowHeight,
                  topPad: topPad,
                  bottomPad: bottomPad,
                ),
              ),
            ),
            if (hasNoDuration) ...[
              const SizedBox(height: 4),
              Text(tr('Кружок — длительность не указана'), style: dimStyle),
            ],
          ],
        ),
      ),
    );
  }
}

/// Painter для Gantt-таймлайна курсов назначений: X — дата, Y — строки
/// курсов (подпись слева, ellipsis). Полоса от начала до начала +
/// durationDays: активный курс (сегодня внутри) — насыщенный cs.primary,
/// завершённый — alpha 0.35. durationDays == null — кружок в дате начала.
/// Вертикальная линия «сегодня» — тонкая, cs.error alpha 0.4.
class _MedicationGanttPainter extends CustomPainter {
  final List<_Course> courses;
  final ColorScheme cs;
  final DateTime startDate;
  final DateTime endDate;
  final DateTime today;
  final double rowHeight;
  final double topPad;
  final double bottomPad;

  const _MedicationGanttPainter({
    required this.courses,
    required this.cs,
    required this.startDate,
    required this.endDate,
    required this.today,
    required this.rowHeight,
    required this.topPad,
    required this.bottomPad,
  });

  static const double labelWidth = 116;
  static const double rightPad = 8;
  static const double barHeight = 12;

  @override
  void paint(Canvas canvas, Size size) {
    const chartLeft = labelWidth;
    final chartW = size.width - labelWidth - rightPad;
    final chartH = size.height - topPad - bottomPad;
    if (chartW <= 0 || chartH <= 0 || courses.isEmpty) return;
    final rect = Rect.fromLTWH(chartLeft, topPad, chartW, chartH);

    double clampX(double x) {
      if (x < rect.left) return rect.left;
      if (x > rect.right) return rect.right;
      return x;
    }

    final firstMs = startDate.millisecondsSinceEpoch;
    final lastMs = endDate.millisecondsSinceEpoch;
    final spanMs = lastMs - firstMs;
    final effectiveSpan = spanMs == 0 ? 1 : spanMs;
    double xFor(DateTime t) {
      final dt = t.millisecondsSinceEpoch - firstMs;
      return rect.left + (dt / effectiveSpan) * rect.width;
    }

    // Вертикальная линия «сегодня» + подпись сверху.
    final todayX = xFor(today);
    if (todayX >= rect.left && todayX <= rect.right) {
      final todayPaint = Paint()
        ..color = cs.error.withValues(alpha: 0.4)
        ..strokeWidth = 1;
      canvas.drawLine(
          Offset(todayX, rect.top), Offset(todayX, rect.bottom), todayPaint);
      final todayStyle = TextStyle(
          color: cs.error.withValues(alpha: 0.7), fontSize: 9, height: 1);
      final todayTp = TextPainter(
        text: TextSpan(text: tr('сегодня'), style: todayStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      var labelX = todayX - todayTp.width / 2;
      if (labelX < rect.left) labelX = rect.left;
      if (labelX + todayTp.width > rect.right) {
        labelX = rect.right - todayTp.width;
      }
      todayTp.paint(canvas, Offset(labelX, rect.top - todayTp.height - 2));
    }

    final labelStyle =
        TextStyle(color: cs.onSurfaceVariant, fontSize: 10, height: 1);
    final barActive = Paint()..color = cs.primary;
    final barDim = Paint()..color = cs.primary.withValues(alpha: 0.35);
    final dotPaint = Paint()..color = cs.primary.withValues(alpha: 0.7);

    final n = courses.length;
    for (var i = 0; i < n; i++) {
      final c = courses[i];
      final rowCenterY = rect.top + rowHeight * i + rowHeight / 2;

      // Подпись строки слева (ellipsis).
      final tp = TextPainter(
        text: TextSpan(text: c.label, style: labelStyle),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: labelWidth - 8);
      tp.paint(canvas, Offset(0, rowCenterY - tp.height / 2));

      final d = c.durationDays;
      if (d == null) {
        // Кружок — длительность не указана.
        final x = clampX(xFor(c.start));
        canvas.drawCircle(Offset(x, rowCenterY), 4, dotPaint);
      } else {
        final start = DateTime(c.start.year, c.start.month, c.start.day);
        final end = start.add(Duration(days: d));
        final x1 = clampX(xFor(start));
        var x2 = clampX(xFor(end));
        if (x2 - x1 < 2) x2 = x1 + 2; // минимальная видимая ширина
        final isActive = !today.isBefore(start) && !today.isAfter(end);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(x1, rowCenterY - barHeight / 2,
                x2, rowCenterY + barHeight / 2),
            const Radius.circular(4),
          ),
          isActive ? barActive : barDim,
        );
      }
    }

    // Подписи дат под осью: первая и последняя (dd.MM).
    final dateStyle =
        TextStyle(color: cs.onSurfaceVariant, fontSize: 9, height: 1);
    final firstTp = TextPainter(
      text: TextSpan(text: _fmtDayMonth(startDate), style: dateStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    firstTp.paint(canvas, Offset(rect.left, rect.bottom + 4));
    final lastTp = TextPainter(
      text: TextSpan(text: _fmtDayMonth(endDate), style: dateStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    lastTp.paint(canvas, Offset(rect.right - lastTp.width, rect.bottom + 4));
  }

  @override
  bool shouldRepaint(covariant _MedicationGanttPainter old) => true;
}

/// План Синего (медкарта, фаза 2, п. 3.3): «Таймлайн событий по
/// дисциплинам» — горизонтальные дорожки по дисциплинам (только те, у
/// кого есть события), X — дата. Точки: жалобы — cs.tertiary,
/// заключения/диагнозы — cs.primary. Дорожки отсортированы по числу
/// событий (при равенстве — по алфавиту). Нет событий — карточка
/// скрыта; меньше 3 событий — заглушка «Мало данных». Только
/// самонаблюдение, не диагноз.
class _DisciplineTimelineCard extends StatelessWidget {
  final List<HealthRecord> items;
  final ThemeData theme;
  final ColorScheme cs;

  const _DisciplineTimelineCard({
    required this.items,
    required this.theme,
    required this.cs,
  });

  @override
  Widget build(BuildContext context) {
    final events = items
        .where((r) =>
            r.kind == MedicalKind.complaint ||
            r.kind == MedicalKind.diagnosis)
        .toList();
    if (events.isEmpty) return const SizedBox.shrink();

    final byDiscipline = <MedicalDiscipline, List<HealthRecord>>{};
    for (final r in events) {
      byDiscipline.putIfAbsent(r.discipline, () => []).add(r);
    }
    // Дорожки: по убыванию числа событий, при равенстве — по алфавиту.
    final disciplines = byDiscipline.keys.toList()
      ..sort((a, b) {
        final byCount =
            byDiscipline[b]!.length.compareTo(byDiscipline[a]!.length);
        if (byCount != 0) return byCount;
        return tr(a.title).compareTo(tr(b.title));
      });

    var minMs = events.first.occurredAt.millisecondsSinceEpoch;
    var maxMs = minMs;
    for (final r in events) {
      final ms = r.occurredAt.millisecondsSinceEpoch;
      if (ms < minMs) minMs = ms;
      if (ms > maxMs) maxMs = ms;
    }
    final minDate = DateTime.fromMillisecondsSinceEpoch(minMs);
    final maxDate = DateTime.fromMillisecondsSinceEpoch(maxMs);
    // Ось X: от самой ранней до самой поздней даты + небольшой запас.
    final startDate =
        DateTime(minDate.year, minDate.month, minDate.day)
            .subtract(const Duration(days: 1));
    final endDate = DateTime(maxDate.year, maxDate.month, maxDate.day)
        .add(const Duration(days: 2));

    final titleStyle = theme.textTheme.titleSmall!
        .copyWith(fontWeight: FontWeight.w700);
    final dimStyle =
        theme.textTheme.labelSmall!.copyWith(color: cs.onSurfaceVariant);
    final bodyDim =
        theme.textTheme.bodySmall!.copyWith(color: cs.onSurfaceVariant);

    const rowHeight = 26.0;
    const topPad = 6.0;
    const bottomPad = 20.0; // подписи дат dd.MM под осью
    final chartHeight = topPad + disciplines.length * rowHeight + bottomPad;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Таймлайн событий по дисциплинам'), style: titleStyle),
            const SizedBox(height: 2),
            Text(tr('Справочно, не диагноз.'), style: dimStyle),
            const SizedBox(height: 10),
            if (events.length < 3)
              Text(
                tr('Мало данных ({n}).', {'n': events.length}),
                style: bodyDim,
              )
            else ...[
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  _legendDot(cs.tertiary, tr('Жалоба')),
                  _legendDot(cs.primary, tr('Заключение')),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: chartHeight,
                child: CustomPaint(
                  painter: _DisciplineTimelinePainter(
                    disciplines: disciplines,
                    byDiscipline: byDiscipline,
                    cs: cs,
                    startDate: startDate,
                    endDate: endDate,
                    rowHeight: rowHeight,
                    topPad: topPad,
                    bottomPad: bottomPad,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _legendDot(Color color, String label) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 4),
          Text(label, style: theme.textTheme.labelSmall),
        ],
      );
}

/// Painter для таймлайна событий по дисциплинам: Y — дорожки дисциплин
/// (подпись слева через tr, ellipsis), X — дата. Точки: жалобы —
/// cs.tertiary, заключения/диагнозы — cs.primary, радиус 4.5 px.
/// Вертикальные тонкие линии сетки — по первому дню каждого месяца;
/// под осью — первая и последняя даты (dd.MM).
class _DisciplineTimelinePainter extends CustomPainter {
  final List<MedicalDiscipline> disciplines;
  final Map<MedicalDiscipline, List<HealthRecord>> byDiscipline;
  final ColorScheme cs;
  final DateTime startDate;
  final DateTime endDate;
  final double rowHeight;
  final double topPad;
  final double bottomPad;

  const _DisciplineTimelinePainter({
    required this.disciplines,
    required this.byDiscipline,
    required this.cs,
    required this.startDate,
    required this.endDate,
    required this.rowHeight,
    required this.topPad,
    required this.bottomPad,
  });

  static const double labelWidth = 116;
  static const double rightPad = 8;

  @override
  void paint(Canvas canvas, Size size) {
    final chartW = size.width - labelWidth - rightPad;
    final chartH = size.height - topPad - bottomPad;
    if (chartW <= 0 || chartH <= 0 || disciplines.isEmpty) return;
    final rect = Rect.fromLTWH(labelWidth, topPad, chartW, chartH);

    final firstMs = startDate.millisecondsSinceEpoch;
    final lastMs = endDate.millisecondsSinceEpoch;
    final spanMs = lastMs - firstMs;
    final effectiveSpan = spanMs == 0 ? 1 : spanMs;
    double xFor(DateTime t) {
      final dt = t.millisecondsSinceEpoch - firstMs;
      return rect.left + (dt / effectiveSpan) * rect.width;
    }

    // Вертикальные линии сетки — по первому дню каждого месяца.
    final gridPaint = Paint()
      ..color = cs.onSurfaceVariant.withValues(alpha: 0.15)
      ..strokeWidth = 1;
    var cursor = DateTime(startDate.year, startDate.month, 1);
    while (!cursor.isAfter(endDate)) {
      if (!cursor.isBefore(startDate)) {
        final x = xFor(cursor);
        canvas.drawLine(
            Offset(x, rect.top), Offset(x, rect.bottom), gridPaint);
      }
      cursor = DateTime(cursor.year, cursor.month + 1, 1);
    }

    final labelStyle =
        TextStyle(color: cs.onSurfaceVariant, fontSize: 10, height: 1);
    final complaintPaint = Paint()..color = cs.tertiary;
    final diagnosisPaint = Paint()..color = cs.primary;

    for (var i = 0; i < disciplines.length; i++) {
      final d = disciplines[i];
      final rowCenterY = rect.top + rowHeight * i + rowHeight / 2;

      // Подпись дорожки слева (ellipsis).
      final tp = TextPainter(
        text: TextSpan(text: tr(d.title), style: labelStyle),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: labelWidth - 8);
      tp.paint(canvas, Offset(0, rowCenterY - tp.height / 2));

      // Точки событий на дорожке.
      for (final r in byDiscipline[d]!) {
        final x = xFor(r.occurredAt);
        final paint = r.kind == MedicalKind.complaint
            ? complaintPaint
            : diagnosisPaint;
        canvas.drawCircle(Offset(x, rowCenterY), 4.5, paint);
      }
    }

    // Подписи дат под осью: первая и последняя (dd.MM).
    final dateStyle =
        TextStyle(color: cs.onSurfaceVariant, fontSize: 9, height: 1);
    final firstTp = TextPainter(
      text: TextSpan(text: _fmtDayMonth(startDate), style: dateStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    firstTp.paint(canvas, Offset(rect.left, rect.bottom + 4));
    final lastTp = TextPainter(
      text: TextSpan(text: _fmtDayMonth(endDate), style: dateStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    lastTp.paint(canvas, Offset(rect.right - lastTp.width, rect.bottom + 4));
  }

  @override
  bool shouldRepaint(covariant _DisciplineTimelinePainter old) => true;
}

/// План Синего (медкарта, фаза 3, п. 1.6): «Пульсовое давление» —
/// производный показатель сист. − диаст. по парам АД (kind == vital,
/// оба значения > 0), точки + ломаная по датам occurredAt. Меньше 5 пар —
/// заглушка «Мало данных»; когда пар нет — карточка скрыта.
/// Справочно, не диагноз.
class _PulsePressureCard extends StatelessWidget {
  final List<HealthRecord> items;
  final ThemeData theme;
  final ColorScheme cs;

  const _PulsePressureCard({
    required this.items,
    required this.theme,
    required this.cs,
  });

  @override
  Widget build(BuildContext context) {
    final pairs = items
        .where((r) =>
            r.kind == MedicalKind.vital &&
            r.systolic != null &&
            r.systolic! > 0 &&
            r.diastolic != null &&
            r.diastolic! > 0)
        .toList()
      ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
    if (pairs.isEmpty) return const SizedBox.shrink();

    final titleStyle = theme.textTheme.titleSmall!
        .copyWith(fontWeight: FontWeight.w700);
    final dimStyle =
        theme.textTheme.labelSmall!.copyWith(color: cs.onSurfaceVariant);
    final bodyDim =
        theme.textTheme.bodySmall!.copyWith(color: cs.onSurfaceVariant);

    // Y-диапазон по данным с запасом 10 мм рт. ст. (минимум 0),
    // минимальный размах 20, чтобы линия не была плоской.
    var minV = double.infinity;
    var maxV = double.negativeInfinity;
    for (final r in pairs) {
      final v = (r.systolic! - r.diastolic!).toDouble();
      if (v < minV) minV = v;
      if (v > maxV) maxV = v;
    }
    var minY = minV - 10;
    if (minY < 0) minY = 0;
    var maxY = maxV + 10;
    if (maxY - minY < 20) maxY = minY + 20;

    return Card(
      color: cs.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Пульсовое давление (сист. − диаст.)'), style: titleStyle),
            const SizedBox(height: 2),
            Text(tr('Производный показатель, справочно. Не диагноз.'),
                style: dimStyle),
            const SizedBox(height: 10),
            if (pairs.length < 5)
              Text(
                tr('Мало данных ({n}). График появится с 5 парами АД.',
                    {'n': pairs.length}),
                style: bodyDim,
              )
            else ...[
              SizedBox(
                height: 160,
                child: CustomPaint(
                  painter: _PulsePressurePainter(
                    items: pairs,
                    cs: cs,
                    minY: minY,
                    maxY: maxY,
                    yLabels: [minY, maxY],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Painter для графика пульсового давления: X — дата occurredAt,
/// Y — значение (сист. − диаст., мм рт. ст.). Ломаная + точки,
/// как в _VitalChartPainter. Подписи Y — min/max диапазона,
/// подписи X — первая и последняя даты (dd.MM).
class _PulsePressurePainter extends CustomPainter {
  final List<HealthRecord> items;
  final ColorScheme cs;
  final double minY;
  final double maxY;
  final List<double> yLabels;

  const _PulsePressurePainter({
    required this.items,
    required this.cs,
    required this.minY,
    required this.maxY,
    required this.yLabels,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 34.0;
    const rightPad = 8.0;
    const topPad = 6.0;
    const bottomPad = 18.0;
    final chartW = size.width - leftPad - rightPad;
    final chartH = size.height - topPad - bottomPad;
    if (chartW <= 0 || chartH <= 0 || items.isEmpty) return;
    final rect = Rect.fromLTWH(leftPad, topPad, chartW, chartH);

    double yFor(double v) {
      final t = ((v - minY) / (maxY - minY)).clamp(0.0, 1.0);
      return rect.bottom - t * rect.height;
    }

    final firstMs = items.first.occurredAt.millisecondsSinceEpoch;
    final lastMs = items.last.occurredAt.millisecondsSinceEpoch;
    final spanMs = lastMs - firstMs;
    final effectiveSpan = spanMs == 0 ? 1 : spanMs;
    double xFor(DateTime t) {
      final dt = t.millisecondsSinceEpoch - firstMs;
      return rect.left + (dt / effectiveSpan) * rect.width;
    }

    double valueOf(HealthRecord r) => (r.systolic! - r.diastolic!).toDouble();

    // Подписи оси Y (min/max диапазона).
    final labelStyle =
        TextStyle(color: cs.onSurfaceVariant, fontSize: 9, height: 1);
    for (final v in yLabels) {
      final y = yFor(v);
      if (y < rect.top - 2 || y > rect.bottom + 2) continue;
      final tp = TextPainter(
        text: TextSpan(text: '${v.round()}', style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(rect.left - tp.width - 4, y - tp.height / 2));
    }

    // Подписи дат внизу: первая и последняя (dd.MM).
    final dateStyle =
        TextStyle(color: cs.onSurfaceVariant, fontSize: 9, height: 1);
    final firstTp = TextPainter(
      text: TextSpan(
          text: _fmtDayMonth(items.first.occurredAt), style: dateStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    firstTp.paint(canvas, Offset(rect.left, rect.bottom + 4));
    final lastTp = TextPainter(
      text: TextSpan(
          text: _fmtDayMonth(items.last.occurredAt), style: dateStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    lastTp.paint(canvas, Offset(rect.right - lastTp.width, rect.bottom + 4));

    // Ломаная + точки (cs.primary).
    final linePaint = Paint()
      ..color = cs.primary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final pointPaint = Paint()..color = cs.primary;
    final path = Path();
    var first = true;
    for (final r in items) {
      final x = xFor(r.occurredAt);
      final y = yFor(valueOf(r));
      if (first) {
        path.moveTo(x, y);
        first = false;
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, linePaint);
    for (final r in items) {
      canvas.drawCircle(
          Offset(xFor(r.occurredAt), yFor(valueOf(r))), 3, pointPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _PulsePressurePainter old) => true;
}

/// Дневные средние по замерам одного календарного дня: среднее только
/// ненулевых значений сист/диаст/пульса (null — показателя в день не было).
class _VitalDayAvg {
  final DateTime day;
  final double? systolic;
  final double? diastolic;
  final double? pulse;

  _VitalDayAvg(this.day, List<HealthRecord> records)
      : systolic = _avg(records, (r) => r.systolic),
        diastolic = _avg(records, (r) => r.diastolic),
        pulse = _avg(records, (r) => r.pulse);

  static double? _avg(
      List<HealthRecord> records, int? Function(HealthRecord) get) {
    var sum = 0.0;
    var n = 0;
    for (final r in records) {
      final v = get(r);
      if (v == null || v == 0) continue;
      sum += v;
      n++;
    }
    return n == 0 ? null : sum / n;
  }

  /// День «с данными», если есть хотя бы один показатель.
  bool get hasData => systolic != null || diastolic != null || pulse != null;
}

/// Один ряд скользящего среднего: значения параллельно списку дней
/// (null — дырка, точку не рисуем и линию в этом месте разрываем).
class _MaSeries {
  final List<double?> values;
  final Color color;
  final double width;
  final double alpha;
  final bool points;

  const _MaSeries(
      this.values, this.color, this.width, this.alpha, this.points);
}

/// План Синего (медкарта, фаза 2, п. 1.3): «Скользящие средние АД и пульса
/// (7 и 30 дней)». Сначала усреднение по календарным дням, затем скользящие
/// средние по окнам d−6..d и d−29..d только по дням с данными; в окне < 3
/// дней с данными — точка не рисуется (дырка в линии, без интерполяции).
/// Меньше 3 дней с замерами — заглушка «Мало данных»; 0 — карточка скрыта.
/// Справочно, не диагноз.
class _VitalMovingAvgCard extends StatelessWidget {
  final List<HealthRecord> items;
  final ThemeData theme;
  final ColorScheme cs;

  const _VitalMovingAvgCard({
    required this.items,
    required this.theme,
    required this.cs,
  });

  @override
  Widget build(BuildContext context) {
    // Группировка замеров по календарным дням.
    final byDay = <DateTime, List<HealthRecord>>{};
    for (final r in items) {
      if (r.kind != MedicalKind.vital) continue;
      final d = DateTime(
          r.occurredAt.year, r.occurredAt.month, r.occurredAt.day);
      byDay.putIfAbsent(d, () => []).add(r);
    }
    final days = byDay.entries
        .map((e) => _VitalDayAvg(e.key, e.value))
        .where((d) => d.hasData)
        .toList()
      ..sort((a, b) => a.day.compareTo(b.day));
    if (days.isEmpty) return const SizedBox.shrink();

    final titleStyle = theme.textTheme.titleSmall!
        .copyWith(fontWeight: FontWeight.w700);
    final dimStyle =
        theme.textTheme.labelSmall!.copyWith(color: cs.onSurfaceVariant);
    final bodyDim =
        theme.textTheme.bodySmall!.copyWith(color: cs.onSurfaceVariant);

    final charts = days.length < 3 ? const <Widget>[] : _charts(days);

    return Card(
      color: cs.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Скользящие средние АД и пульса (7 и 30 дней)'),
                style: titleStyle),
            const SizedBox(height: 2),
            Text(tr('Справочно, не диагноз.'), style: dimStyle),
            const SizedBox(height: 10),
            if (days.length < 3 || charts.isEmpty) ...[
              Text(
                tr('Мало данных ({n}). Нужно минимум 3 дня с замерами.',
                    {'n': days.length}),
                style: bodyDim,
              ),
            ] else ...[
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  _legendLine(cs.primary, 2, 1, tr('7 дней')),
                  _legendLine(cs.primary, 1, 0.45, tr('30 дней')),
                ],
              ),
              const SizedBox(height: 10),
              for (var i = 0; i < charts.length; i++) ...[
                if (i > 0) const SizedBox(height: 12),
                charts[i],
              ],
            ],
          ],
        ),
      ),
    );
  }

  /// Легенда окна: толстая линия — 7 дней, тонкая полупрозрачная — 30 дней.
  Widget _legendLine(Color color, double width, double alpha, String label) =>
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 16,
            height: width,
            color: color.withValues(alpha: alpha),
          ),
          const SizedBox(width: 4),
          Text(label, style: theme.textTheme.labelSmall),
        ],
      );

  static bool _anyNonNull(List<List<double?>> series) =>
      series.any((s) => s.any((v) => v != null));

  /// Скользящее среднее показателя для окна `window` календарных дней.
  /// Результат параллельно `days`: null — дырка (в окне < 3 дней с данными
  /// либо показателя не было ни в один из них). Усреднение — по дням окна,
  /// где показатель есть. Если `nOut` передан, туда пишется число дней с
  /// данными в окне (для подписи n=N).
  List<double?> _movingAvg(
    List<_VitalDayAvg> days,
    double? Function(_VitalDayAvg) value,
    int window, {
    List<int>? nOut,
  }) {
    final result = List<double?>.filled(days.length, null);
    for (var i = 0; i < days.length; i++) {
      final d = days[i].day;
      final from = d.subtract(Duration(days: window - 1));
      var sum = 0.0;
      var cnt = 0;
      var n = 0;
      for (final w in days) {
        if (w.day.isBefore(from) || w.day.isAfter(d)) continue;
        n++; // день с данными в окне
        final v = value(w);
        if (v == null) continue;
        sum += v;
        cnt++;
      }
      if (nOut != null) nOut[i] = n;
      if (n < 3 || cnt == 0) continue; // дырка, без интерполяции
      result[i] = sum / cnt;
    }
    return result;
  }

  /// Y-диапазон по всем значениям рядов с запасом 10 и минимальным
  /// размахом 20, чтобы линия не была плоской (как в _PulsePressureCard).
  ({double min, double max, List<double> labels}) _yRange(
      List<List<double?>> series) {
    var minV = double.infinity;
    var maxV = double.negativeInfinity;
    for (final s in series) {
      for (final v in s) {
        if (v == null) continue;
        if (v < minV) minV = v;
        if (v > maxV) maxV = v;
      }
    }
    if (minV == double.infinity) {
      minV = 0;
      maxV = 1;
    }
    var minY = minV - 10;
    if (minY < 0) minY = 0;
    var maxY = maxV + 10;
    if (maxY - minY < 20) maxY = minY + 20;
    return (min: minY, max: maxY, labels: [minY, maxY]);
  }

  /// Графики: 1 — давление (сист/диаст, ~150 px), 2 — пульс (~70 px).
  /// Каждый график показывается только если в его рядах есть точки.
  List<Widget> _charts(List<_VitalDayAvg> days) {
    final n7 = List<int>.filled(days.length, 0);
    final sys7 = _movingAvg(days, (d) => d.systolic, 7, nOut: n7);
    final sys30 = _movingAvg(days, (d) => d.systolic, 30);
    final dia7 = _movingAvg(days, (d) => d.diastolic, 7);
    final dia30 = _movingAvg(days, (d) => d.diastolic, 30);
    final pulse7 = _movingAvg(days, (d) => d.pulse, 7);
    final pulse30 = _movingAvg(days, (d) => d.pulse, 30);
    final dayList = days.map((d) => d.day).toList();

    final charts = <Widget>[];

    // График 1: давление. 7-дневные — линии+точки, 30-дневные — те же
    // цвета тоньше и с alpha 0.45.
    if (_anyNonNull([sys7, sys30, dia7, dia30])) {
      final range = _yRange([sys7, sys30, dia7, dia30]);
      charts.add(SizedBox(
        height: 150,
        child: CustomPaint(
          painter: _VitalMovingAvgPainter(
            days: dayList,
            series: [
              _MaSeries(sys7, cs.primary, 2, 1, true),
              _MaSeries(sys30, cs.primary, 1, 0.45, false),
              _MaSeries(dia7, cs.tertiary, 2, 1, true),
              _MaSeries(dia30, cs.tertiary, 1, 0.45, false),
            ],
            n7: n7,
            labelSeries: 0, // подпись n=N у последней точки сист. 7 дней
            cs: cs,
            minY: range.min,
            maxY: range.max,
            yLabels: range.labels,
          ),
        ),
      ));
    }

    // График 2: пульс. 7-дневное — cs.secondary, 30-дневное — alpha 0.45.
    if (_anyNonNull([pulse7, pulse30])) {
      final range = _yRange([pulse7, pulse30]);
      charts.add(SizedBox(
        height: 70,
        child: CustomPaint(
          painter: _VitalMovingAvgPainter(
            days: dayList,
            series: [
              _MaSeries(pulse7, cs.secondary, 2, 1, true),
              _MaSeries(pulse30, cs.secondary, 1, 0.45, false),
            ],
            n7: n7,
            labelSeries: 0, // подпись n=N у последней точки пульса 7 дней
            cs: cs,
            minY: range.min,
            maxY: range.max,
            yLabels: range.labels,
          ),
        ),
      ));
    }

    return charts;
  }
}

/// Painter для скользящих средних: X — календарный день с данными,
/// Y — среднее значение. Ломаная разрывается в дырках (окно < 3 дней с
/// данными), точки только у 7-дневных рядов. Подписи Y — min/max диапазона,
/// подписи X — первая и последняя даты (dd.MM), подпись n=N у последней
/// точки указанного 7-дневного ряда.
class _VitalMovingAvgPainter extends CustomPainter {
  final List<DateTime> days;
  final List<_MaSeries> series;
  final List<int> n7;
  final int labelSeries;
  final ColorScheme cs;
  final double minY;
  final double maxY;
  final List<double> yLabels;

  const _VitalMovingAvgPainter({
    required this.days,
    required this.series,
    required this.n7,
    required this.labelSeries,
    required this.cs,
    required this.minY,
    required this.maxY,
    required this.yLabels,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 34.0;
    const rightPad = 8.0;
    const topPad = 6.0;
    const bottomPad = 18.0;
    final chartW = size.width - leftPad - rightPad;
    final chartH = size.height - topPad - bottomPad;
    if (chartW <= 0 || chartH <= 0 || days.isEmpty) return;
    final rect = Rect.fromLTWH(leftPad, topPad, chartW, chartH);

    double yFor(double v) {
      final t = ((v - minY) / (maxY - minY)).clamp(0.0, 1.0);
      return rect.bottom - t * rect.height;
    }

    final firstMs = days.first.millisecondsSinceEpoch;
    final lastMs = days.last.millisecondsSinceEpoch;
    final spanMs = lastMs - firstMs;
    final effectiveSpan = spanMs == 0 ? 1 : spanMs;
    double xFor(DateTime t) {
      final dt = t.millisecondsSinceEpoch - firstMs;
      return rect.left + (dt / effectiveSpan) * rect.width;
    }

    // Подписи оси Y (min/max диапазона).
    final labelStyle =
        TextStyle(color: cs.onSurfaceVariant, fontSize: 9, height: 1);
    for (final v in yLabels) {
      final y = yFor(v);
      if (y < rect.top - 2 || y > rect.bottom + 2) continue;
      final tp = TextPainter(
        text: TextSpan(text: '${v.round()}', style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(rect.left - tp.width - 4, y - tp.height / 2));
    }

    // Подписи дат внизу: первая и последняя (dd.MM).
    final dateStyle =
        TextStyle(color: cs.onSurfaceVariant, fontSize: 9, height: 1);
    final firstTp = TextPainter(
      text:
          TextSpan(text: _fmtDayMonth(days.first), style: dateStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    firstTp.paint(canvas, Offset(rect.left, rect.bottom + 4));
    final lastTp = TextPainter(
      text: TextSpan(text: _fmtDayMonth(days.last), style: dateStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    lastTp.paint(canvas, Offset(rect.right - lastTp.width, rect.bottom + 4));

    // Ряды: ломаная с разрывами в дырках + точки у 7-дневных рядов.
    for (final s in series) {
      final linePaint = Paint()
        ..color = s.color.withValues(alpha: s.alpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = s.width
        ..strokeCap = StrokeCap.round;
      final path = Path();
      var penDown = false;
      for (var i = 0; i < days.length; i++) {
        final v = s.values[i];
        if (v == null) {
          penDown = false; // дырка: разрываем линию, без интерполяции
          continue;
        }
        final x = xFor(days[i]);
        final y = yFor(v);
        if (penDown) {
          path.lineTo(x, y);
        } else {
          path.moveTo(x, y);
          penDown = true;
        }
      }
      canvas.drawPath(path, linePaint);
      if (!s.points) continue;
      final pointPaint = Paint()..color = s.color.withValues(alpha: s.alpha);
      for (var i = 0; i < days.length; i++) {
        final v = s.values[i];
        if (v == null) continue;
        canvas.drawCircle(Offset(xFor(days[i]), yFor(v)), 3, pointPaint);
      }
    }

    // Подпись n=N у последней точки указанного 7-дневного ряда.
    final ls = series[labelSeries];
    for (var i = days.length - 1; i >= 0; i--) {
      final v = ls.values[i];
      if (v == null) continue;
      final x = xFor(days[i]);
      final y = yFor(v);
      final tp = TextPainter(
        text: TextSpan(text: 'n=${n7[i]}', style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      var dx = x + 6;
      if (dx + tp.width > rect.right) dx = x - tp.width - 6;
      var dy = y - tp.height - 4;
      if (dy < rect.top) dy = y + 4;
      tp.paint(canvas, Offset(dx, dy));
      break;
    }
  }

  @override
  bool shouldRepaint(covariant _VitalMovingAvgPainter old) => true;
}

/// Отзыв 31: «Отклонения от нормы» — таблица по последним замерам АД/пульса.
/// Для каждого параметра берётся последний по occurredAt замер со значением
/// > 0 (может быть из разных записей). Нормы справочные; отклонение — разница
/// с ближайшей границей. Без диагнозов и тревожных слов; при отсутствии
/// замеров карточка скрыта.
class _VitalDeviationCard extends StatelessWidget {
  final List<HealthRecord> items;
  final ThemeData theme;
  final ColorScheme cs;

  const _VitalDeviationCard({
    required this.items,
    required this.theme,
    required this.cs,
  });

  /// Последнее значение параметра > 0 среди vital-записей (по occurredAt).
  static int? _lastValue(
    List<HealthRecord> items,
    int? Function(HealthRecord) get,
  ) {
    HealthRecord? last;
    for (final r in items) {
      if (r.kind != MedicalKind.vital) continue;
      final v = get(r);
      if (v == null || v <= 0) continue;
      if (last == null || r.occurredAt.isAfter(last.occurredAt)) last = r;
    }
    return last == null ? null : get(last);
  }

  @override
  Widget build(BuildContext context) {
    final sys = _lastValue(items, (r) => r.systolic);
    final dia = _lastValue(items, (r) => r.diastolic);
    final pulse = _lastValue(items, (r) => r.pulse);
    if (sys == null && dia == null && pulse == null) {
      return const SizedBox.shrink();
    }

    final titleStyle = theme.textTheme.titleSmall!
        .copyWith(fontWeight: FontWeight.w700);
    final dimStyle =
        theme.textTheme.labelSmall!.copyWith(color: cs.onSurfaceVariant);
    final bodyStyle = theme.textTheme.bodySmall!;

    // (параметр, значение, нижняя граница нормы, верхняя граница нормы).
    final rows = <(String, int, int, int)>[
      if (sys != null) (tr('Систолическое'), sys, 90, 129),
      if (dia != null) (tr('Диастолическое'), dia, 60, 84),
      if (pulse != null) (tr('Пульс'), pulse, 60, 100),
    ];

    return Card(
      color: cs.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Отклонения от нормы (последние замеры)'),
              style: titleStyle,
            ),
            const SizedBox(height: 2),
            Text(
              tr('Справочно, не диагноз. Это не медицинское заключение.'),
              style: dimStyle,
            ),
            const SizedBox(height: 10),
            Row(children: [
              _cell(tr('Параметр'), style: dimStyle, flex: 3),
              _cell(tr('Значение'), style: dimStyle),
              _cell(tr('Норма (справочно)'), style: dimStyle),
              _cell(tr('Отклонение'), style: dimStyle, flex: 3),
            ]),
            const Divider(height: 16),
            for (final row in rows) ...[
              _deviationRow(row.$1, row.$2, row.$3, row.$4, bodyStyle),
              const SizedBox(height: 6),
            ],
          ],
        ),
      ),
    );
  }

  Widget _cell(String text, {TextStyle? style, int flex = 2}) => Expanded(
        flex: flex,
        child: Text(text, style: style ?? theme.textTheme.bodySmall),
      );

  Widget _deviationRow(
    String name,
    int value,
    int low,
    int high,
    TextStyle bodyStyle,
  ) {
    final inNorm = value >= low && value <= high;
    final deviation = inNorm
        ? tr('в норме')
        : value > high
            ? tr('выше на {n}', {'n': value - high})
            : tr('ниже на {n}', {'n': low - value});
    final devStyle = bodyStyle.copyWith(
      color: inNorm ? cs.primary : cs.error,
      fontWeight: FontWeight.w600,
    );
    return Row(children: [
      _cell(name, flex: 3),
      _cell('$value'),
      _cell('$low–$high'),
      _cell(deviation, style: devStyle, flex: 3),
    ]);
  }
}
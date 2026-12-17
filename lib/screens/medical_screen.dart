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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final total = _counts.values.fold<int>(0, (a, b) => a + b);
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
        onTap: () => _edit(r),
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
                        InputDecoration(labelText: tr('Доза'), hintText: '1 таб'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _freq,
                    decoration: InputDecoration(
                        labelText: tr('Частота'), hintText: '2 раза в день'),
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
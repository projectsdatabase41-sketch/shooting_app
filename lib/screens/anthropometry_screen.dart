import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../models/anthropometry.dart';
import '../services/anthropometry_repository.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';

String _fmtDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

String _fmtValue(double v) => v == v.roundToDouble() ? '${v.toInt()}' : '$v';

/// Антропометрия: гибкий шаблон параметров тела (рост, вес, обхваты —
/// или любые свои). Пользователь добавляет параметры сам, ИИ потом
/// может заполнять их по фото/файлам.
class AnthropometryScreen extends StatefulWidget {
  const AnthropometryScreen({super.key});

  @override
  State<AnthropometryScreen> createState() => _AnthropometryScreenState();
}

class _AnthropometryScreenState extends State<AnthropometryScreen> {
  late AnthropometryRepository _repo;
  List<AnthropometryEntry> _entries = const [];

  @override
  void initState() {
    super.initState();
    _repo = AnthropometryRepository(context.read<AppDataStore>().db);
    _reload();
  }

  void _reload() {
    setState(() => _entries = _repo.list());
  }

  /// Последнее измерение каждого параметра, сгруппированное по grp.
  Map<String, List<AnthropometryEntry>> _latestByGroup() {
    final latest = <String, AnthropometryEntry>{};
    for (final e in _entries) {
      // _entries отсортирован по measured_at DESC — первая встреча и есть latest.
      latest.putIfAbsent(e.name, () => e);
    }
    final byGrp = <String, List<AnthropometryEntry>>{};
    for (final e in latest.values) {
      byGrp
          .putIfAbsent(e.grp.isEmpty ? tr('Без группы') : e.grp, () => [])
          .add(e);
    }
    for (final group in byGrp.values) {
      group.sort((a, b) => a.name.compareTo(b.name));
    }
    return byGrp;
  }

  int _countOf(String name) => _entries.where((e) => e.name == name).length;

  Future<void> _add() async {
    final entry = await showDialog<AnthropometryEntry>(
      context: context,
      builder: (_) => const _EntryDialog(),
    );
    if (entry == null) return;
    _repo.save(entry);
    _reload();
  }

  Future<void> _edit(AnthropometryEntry entry) async {
    final updated = await showDialog<AnthropometryEntry>(
      context: context,
      builder: (_) => _EntryDialog(initial: entry),
    );
    if (updated == null) return;
    _repo.save(updated);
    _reload();
  }

  Future<void> _openHistory(String name) async {
    final history = _entries.where((e) => e.name == name).toList();
    if (history.isEmpty) return;
    final action = await showDialog<String>(
      context: context,
      builder: (_) => _HistoryDialog(name: name, history: history),
    );
    if (!mounted || action == null) return;
    if (action.startsWith('edit:')) {
      final id = action.substring('edit:'.length);
      _edit(history.firstWhere((e) => e.id == id));
      return;
    }
    if (action == 'edit') {
      _edit(history.first);
      return;
    }
    if (action == 'delete') {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Удалить параметр')),
          content:
              Text(tr('Удалить все измерения «{name}»?', {'name': name})),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Отмена')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Удалить')),
            ),
          ],
        ),
      );
      if (confirm == true) {
        for (final e in history) {
          _repo.delete(e.id);
        }
        _reload();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final groups = _latestByGroup();
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(tr('Антропометрия')),
        actions: [
          IconButton(
            tooltip: tr('Добавить'),
            icon: const Icon(Icons.add),
            onPressed: _add,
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
            32,
          ),
          children: [
            if (_entries.isEmpty)
              Text(
                tr('Добавьте параметр: рост, вес, обхваты…'),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              )
            else
              for (final groupEntry in groups.entries) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 4),
                  child: Text(
                    groupEntry.key,
                    style: theme.textTheme.titleSmall
                        ?.copyWith(color: cs.primary),
                  ),
                ),
                for (final e in groupEntry.value)
                  Card(
                    margin: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      title: Text(
                          '${e.name}: ${_fmtValue(e.value)} ${e.unit}'.trim()),
                      subtitle: Text(
                        tr('{count} изм. · {date}', {
                          'count': _countOf(e.name),
                          'date': _fmtDate(e.measuredAt),
                        }),
                      ),
                      onTap: () => _openHistory(e.name),
                    ),
                  ),
              ],
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _add,
              icon: const Icon(Icons.add),
              label: Text(tr('Добавить измерение')),
            ),
            const SizedBox(height: 16),
            Text(
              tr('Гибкий шаблон: параметры добавляете вы; ИИ может '
                  'заполнять их по фото/файлам.'),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// Диалог добавления/изменения одного измерения.
class _EntryDialog extends StatefulWidget {
  final AnthropometryEntry? initial;
  const _EntryDialog({this.initial});

  @override
  State<_EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<_EntryDialog> {
  late final TextEditingController _name;
  late final TextEditingController _value;
  late final TextEditingController _unit;
  late final TextEditingController _grp;
  late final TextEditingController _note;
  late DateTime _measuredAt;

  @override
  void initState() {
    super.initState();
    final init = widget.initial;
    _name = TextEditingController(text: init?.name ?? '');
    _value = TextEditingController(
        text: init == null ? '' : _fmtValue(init.value));
    _unit = TextEditingController(text: init?.unit ?? '');
    _grp = TextEditingController(text: init?.grp ?? '');
    _note = TextEditingController(text: init?.note ?? '');
    _measuredAt = init?.measuredAt ?? DateTime.now();
  }

  @override
  void dispose() {
    _name.dispose();
    _value.dispose();
    _unit.dispose();
    _grp.dispose();
    _note.dispose();
    super.dispose();
  }

  double? get _parsedValue =>
      double.tryParse(_value.text.trim().replaceAll(',', '.'));

  void _pickPreset(AnthropometryPreset p) {
    setState(() {
      _name.text = p.name;
      _unit.text = p.unit;
      _grp.text = p.grp;
    });
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _measuredAt,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) setState(() => _measuredAt = picked);
  }

  void _save() {
    final value = _parsedValue;
    if (_name.text.trim().isEmpty || value == null) return;
    final init = widget.initial;
    Navigator.pop(
      context,
      AnthropometryEntry(
        id: init?.id ?? AnthropometryRepository.newId(),
        measuredAt: _measuredAt,
        name: _name.text.trim(),
        value: value,
        unit: _unit.text.trim(),
        grp: _grp.text.trim(),
        note: _note.text.trim(),
        source: init?.source ?? 'user',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final valid = _name.text.trim().isNotEmpty && _parsedValue != null;
    return AlertDialog(
      scrollable: true,
      title: Text(widget.initial == null
          ? tr('Новое измерение')
          : tr('Изменить измерение')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final p in anthropometryPresets)
                ChoiceChip(
                  label: Text(tr(p.name)),
                  selected: _name.text == p.name,
                  onSelected: (_) => _pickPreset(p),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _name,
            decoration: InputDecoration(labelText: tr('Параметр')),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _value,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: tr('Значение')),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _unit,
                  decoration: InputDecoration(labelText: tr('Единица')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _grp,
                  decoration: InputDecoration(labelText: tr('Группа')),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _pickDate,
            icon: const Icon(Icons.event),
            label:
                Text('${tr('Дата')}: ${_fmtDate(_measuredAt)}'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _note,
            decoration: InputDecoration(labelText: tr('Заметка')),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Отмена')),
        ),
        FilledButton(
          onPressed: valid ? _save : null,
          child: Text(tr('Сохранить')),
        ),
      ],
    );
  }
}

/// История измерений одного параметра. Тап по строке — изменить это
/// измерение; «Изменить» — последнее, «Удалить» — весь параметр.
class _HistoryDialog extends StatelessWidget {
  final String name;
  final List<AnthropometryEntry> history;
  const _HistoryDialog({required this.name, required this.history});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(name),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final e in history)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                '${_fmtValue(e.value)} ${e.unit}'.trim(),
              ),
              subtitle: Text(
                '${_fmtDate(e.measuredAt)}'
                '${e.note.isEmpty ? '' : ' · ${e.note}'}',
              ),
              onTap: () => Navigator.pop(context, 'edit:${e.id}'),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Закрыть')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, 'edit'),
          child: Text(tr('Изменить')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, 'delete'),
          child: Text(tr('Удалить')),
        ),
      ],
    );
  }
}

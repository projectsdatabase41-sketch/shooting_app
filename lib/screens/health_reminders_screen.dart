import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../models/reminder.dart';
import '../services/reminder_service.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';

/// Напоминания здоровья: «пора есть», «утренняя зарядка». Локальные
/// уведомления по времени устройства, без сервера.
class HealthRemindersScreen extends StatefulWidget {
  const HealthRemindersScreen({super.key});

  @override
  State<HealthRemindersScreen> createState() => _HealthRemindersScreenState();
}

class _HealthRemindersScreenState extends State<HealthRemindersScreen> {
  late ReminderRepository _repo;
  late ReminderService _service;
  List<Reminder> _items = const [];

  @override
  void initState() {
    super.initState();
    final db = context.read<AppDataStore>().db;
    _repo = ReminderRepository(db);
    _service = ReminderService(db);
    _reload();
  }

  void _reload() {
    setState(() => _items = _repo.list());
    _service.rescheduleAll(_items);
  }

  Future<void> _add([Reminder? initial]) async {
    final reminder = await showDialog<Reminder>(
      context: context,
      builder: (_) => _ReminderDialog(initial: initial),
    );
    if (reminder == null) return;
    _repo.save(reminder);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(title: Text(tr('Напоминания'))),
      body: AppBackdrop(
        kind: 'settings',
        child: ListView(
          padding: EdgeInsets.fromLTRB(
              16,
              MediaQuery.paddingOf(context).top + GlassHeader.height + 12,
              16,
              32),
          children: [
            Text(
              tr('Напоминания приходят на это устройство по его времени. '
                  'Сервер в этом не участвует.'),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            if (_items.isEmpty)
              Text(tr('Пока нет напоминаний.'),
                  style: theme.textTheme.bodySmall)
            else
              for (final r in _items)
                Card(
                  margin: const EdgeInsets.only(bottom: 6),
                  child: ListTile(
                    leading: Icon(Icons.alarm,
                        color: r.enabled ? cs.primary : null),
                    title: Text(r.title),
                    // Отзыв 20: название и время напоминания можно изменить.
                    subtitle: Text('${r.time} · ${tr(r.daysLabel)}'),
                    onTap: () => _add(r),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Switch(
                        value: r.enabled,
                        onChanged: (v) {
                          _repo.save(r.copyWith(enabled: v));
                          _reload();
                        },
                      ),
                      IconButton(
                        tooltip: tr('Удалить'),
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () {
                          _repo.delete(r.id);
                          _reload();
                        },
                      ),
                    ]),
                  ),
                ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _add,
              icon: const Icon(Icons.add_alarm),
              label: Text(tr('Добавить напоминание')),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                final error = await _service.testNotification();
                if (!mounted) return;
                messenger.showSnackBar(SnackBar(
                  content: Text(error ?? tr('Уведомление показано — проверьте шторку')),
                ));
              },
              icon: const Icon(Icons.notifications_active_outlined),
              label: Text(tr('Проверить уведомление')),
            ),            if (!ReminderService.supported)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  tr('На этой платформе напоминания не поддерживаются.'),
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ReminderDialog extends StatefulWidget {
  final Reminder? initial;
  const _ReminderDialog({this.initial});

  @override
  State<_ReminderDialog> createState() => _ReminderDialogState();
}

class _ReminderDialogState extends State<_ReminderDialog> {
  late final TextEditingController _title;
  TimeOfDay _time = const TimeOfDay(hour: 12, minute: 30);

  /// Отзыв 19: по умолчанию выбраны все дни, но без выбранного дня
  /// сохранить нельзя (раньше пустой набор молча означал «каждый день»).
  late final Set<int> _days;

  @override
  void initState() {
    super.initState();
    final init = widget.initial;
    _title = TextEditingController(text: init?.title ?? 'Пора поесть');
    if (init != null) {
      _time = TimeOfDay(hour: init.hour, minute: init.minute);
      _days = init.weekdays.isEmpty ? {1, 2, 3, 4, 5, 6, 7} : init.weekdays.toSet();
    } else {
      _days = {1, 2, 3, 4, 5, 6, 7};
    }
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _toggle(int day) {
    setState(() {
      if (!_days.remove(day)) _days.add(day);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      // Отзыв 20: прокрутка спасает поле ввода от перекрытия клавиатурой и
      // смещения координат курсора при длинном тексте.
      scrollable: true,
      title: Text(widget.initial == null
          ? tr('Новое напоминание')
          : tr('Изменить напоминание')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _title,
            decoration: InputDecoration(labelText: tr('Название')),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              final t = await showTimePicker(
                  context: context, initialTime: _time);
              if (t != null) setState(() => _time = t);
            },
            icon: const Icon(Icons.schedule),
            label: Text('${_time.hour.toString().padLeft(2, '0')}:'
                '${_time.minute.toString().padLeft(2, '0')}'),
          ),
          const SizedBox(height: 12),
          Text(tr('Дни недели'), style: theme.textTheme.labelMedium),
          Text(
            _days.isEmpty
                ? tr('выберите хотя бы один день')
                : (_days.length == 7
                    ? tr('каждый день')
                    : tr('только выбранные дни')),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var d = 1; d <= 7; d++)
                FilterChip(
                  label: Text(tr(Reminder.weekdayShort[d - 1])),
                  selected: _days.contains(d),
                  onSelected: (_) => _toggle(d),
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(tr('Отмена'))),
        FilledButton(
          onPressed: _days.isEmpty
              ? null
              : () {
            final title = _title.text.trim();
            if (title.isEmpty) return;
            Navigator.pop(
              context,
              Reminder(
                id: widget.initial?.id ?? 'rm_${DateTime.now().millisecondsSinceEpoch}',
                title: title,
                hour: _time.hour,
                minute: _time.minute,
                weekdays: Set.of(_days),
              ),
            );
          },
          child: Text(tr('Сохранить')),
        ),
      ],
    );
  }
}

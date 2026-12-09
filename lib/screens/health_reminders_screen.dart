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

  Future<void> _add() async {
    final reminder = await showDialog<Reminder>(
      context: context,
      builder: (_) => const _ReminderDialog(),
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
                    subtitle: Text(r.time),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Switch(
                        value: r.enabled,
                        onChanged: (v) {
                          _repo.save(Reminder(
                            id: r.id,
                            title: r.title,
                            hour: r.hour,
                            minute: r.minute,
                            enabled: v,
                          ));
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
            if (!ReminderService.supported)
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
  const _ReminderDialog();

  @override
  State<_ReminderDialog> createState() => _ReminderDialogState();
}

class _ReminderDialogState extends State<_ReminderDialog> {
  final _title = TextEditingController(text: 'Пора поесть');
  TimeOfDay _time = const TimeOfDay(hour: 12, minute: 30);

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Новое напоминание')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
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
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(tr('Отмена'))),
        FilledButton(
          onPressed: () {
            final title = _title.text.trim();
            if (title.isEmpty) return;
            Navigator.pop(
              context,
              Reminder(
                id: 'rm_${DateTime.now().millisecondsSinceEpoch}',
                title: title,
                hour: _time.hour,
                minute: _time.minute,
              ),
            );
          },
          child: Text(tr('Сохранить')),
        ),
      ],
    );
  }
}

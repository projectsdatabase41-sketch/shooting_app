import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../models/reminder.dart';
import '../services/local_db_service.dart';
import '../services/reminder_service.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';

/// Напоминания здоровья: «пора есть», «утренняя зарядка», заметки-напоминалки
/// с точной датой-временем. Локальные уведомления по времени устройства,
/// без сервера.
///
/// Отзыв 34: шторка настроек со фильтром «все / только напоминающие»,
/// круглая кнопка «+» (FAB), бейджи непрочитанных (прочитано = открыть
/// или свайп).
class HealthRemindersScreen extends StatefulWidget {
  const HealthRemindersScreen({super.key});

  @override
  State<HealthRemindersScreen> createState() => _HealthRemindersScreenState();
}

class _HealthRemindersScreenState extends State<HealthRemindersScreen> {
  late LocalDbService _db;
  late ReminderRepository _repo;
  late ReminderService _service;
  List<Reminder> _items = const [];
  bool _dueOnly = false;

  @override
  void initState() {
    super.initState();
    _db = context.read<AppDataStore>().db;
    _repo = ReminderRepository(_db);
    _service = ReminderService(_db);
    _dueOnly = ReminderUnread.dueOnly(_db);
    _reload();
  }

  void _reload() {
    final items = _repo.list();
    setState(() => _items = items);
    _service.rescheduleAll(items);
    ReminderUnread.refreshAll(_db, items);
  }

  /// Прочитано = открыть напоминалку или свайпнуть её (отзыв 34).
  void _markRead(Reminder r) {
    ReminderUnread.markRead(_db, r.id);
    ReminderUnread.refreshAll(_db, _items);
    setState(() {});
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

  void _setDueOnly(bool v) {
    setState(() => _dueOnly = v);
    ReminderUnread.setDueOnly(_db, v);
  }

  List<Reminder> get _visible => _dueOnly
      ? [
          for (final r in _items)
            if (ReminderUnread.lastDueAt(r) != null) r
        ]
      : _items;

  /// Левая шторка: выбор отображения «все / только напоминающие».
  Widget _buildDrawer() {
    final theme = Theme.of(context);
    return Drawer(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(tr('Отображение'),
                  style: theme.textTheme.titleMedium),
            ),
            RadioListTile<bool>(
              title: Text(tr('Все')),
              value: false,
              groupValue: _dueOnly,
              onChanged: (v) => _setDueOnly(v ?? false),
            ),
            RadioListTile<bool>(
              title: Text(tr('Только напоминающие')),
              subtitle: Text(tr('Дошедшие до времени напоминания')),
              value: true,
              groupValue: _dueOnly,
              onChanged: (v) => _setDueOnly(v ?? false),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(Reminder r) {
    final cs = Theme.of(context).colorScheme;
    final unread = ReminderUnread.isUnread(_db, r);
    final when = r.remindAt != null
        ? DateFormat('dd.MM.yyyy HH:mm').format(r.remindAt!.toLocal())
        : '${r.time} · ${tr(r.daysLabel)}';
    final subtitle = [when, if (r.text.isNotEmpty) r.text].join(' · ');
    return Dismissible(
      key: ValueKey(r.id),
      direction: DismissDirection.horizontal,
      // Свайп помечает прочитанным, элемент остаётся на месте.
      confirmDismiss: (_) async {
        _markRead(r);
        return false;
      },
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: cs.primaryContainer,
        child: Icon(Icons.done, color: cs.onPrimaryContainer),
      ),
      child: Card(
        margin: const EdgeInsets.only(bottom: 6),
        child: ListTile(
          leading: Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(Icons.alarm, color: r.enabled ? cs.primary : null),
              if (unread)
                Positioned(
                  right: -2,
                  top: -2,
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration:
                        BoxDecoration(color: cs.error, shape: BoxShape.circle),
                  ),
                ),
            ],
          ),
          title: Text(r.title),
          subtitle: Text(subtitle),
          onTap: () {
            _markRead(r);
            _add(r);
          },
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      extendBodyBehindAppBar: true,
      drawer: _buildDrawer(),
      appBar: GlassHeader(
        title: Text(tr('Напоминания')),
        actions: [
          Builder(
            builder: (context) => GlassCircleButton(
              icon: const BoldIcon(Icons.settings_outlined),
              tooltip: tr('Настройки'),
              onTap: () => Scaffold.of(context).openDrawer(),
            ),
          ),
        ],
      ),
      // Отзыв 34: круглая кнопка добавления снизу справа.
      floatingActionButton: FloatingActionButton(
        onPressed: () => _add(),
        tooltip: tr('Добавить напоминалку'),
        child: const Icon(Icons.add),
      ),
      body: AppBackdrop(
        kind: 'settings',
        child: ListView(
          padding: EdgeInsets.fromLTRB(
              16,
              MediaQuery.paddingOf(context).top + GlassHeader.height + 12,
              16,
              96),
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
            else if (_visible.isEmpty)
              Text(tr('Нет напоминалок, дошедших до времени.'),
                  style: theme.textTheme.bodySmall)
            else
              for (final r in _visible) _tile(r),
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
  final Reminder? initial;
  const _ReminderDialog({this.initial});

  @override
  State<_ReminderDialog> createState() => _ReminderDialogState();
}

class _ReminderDialogState extends State<_ReminderDialog> {
  late final TextEditingController _title;
  late final TextEditingController _text;
  TimeOfDay _time = const TimeOfDay(hour: 12, minute: 30);

  /// Отзыв 34: точная дата-время разового напоминания и режим «о заметке».
  DateTime? _remindAt;
  bool _custom = false;

  /// Отзыв 19: по умолчанию выбраны все дни, но без выбранного дня
  /// сохранить нельзя (раньше пустой набор молча означал «каждый день»).
  late final Set<int> _days;

  @override
  void initState() {
    super.initState();
    final init = widget.initial;
    _title = TextEditingController(text: init?.title ?? '');
    _text = TextEditingController(text: init?.text ?? '');
    _remindAt = init?.remindAt;
    _custom = init?.custom ?? false;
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
    _text.dispose();
    super.dispose();
  }

  void _toggle(int day) {
    setState(() {
      if (!_days.remove(day)) _days.add(day);
    });
  }

  /// Выбор даты, затем времени — разовое напоминание (push на remindAt).
  Future<void> _pickRemindAt() async {
    final now = _remindAt ?? DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (date == null) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now),
    );
    if (time == null) return;
    setState(() {
      _remindAt = DateTime(
          date.year, date.month, date.day, time.hour, time.minute);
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
          ? tr('Новая напоминалка')
          : tr('Изменить напоминалку')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _title,
            decoration: InputDecoration(labelText: tr('Тема')),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _text,
            maxLines: 3,
            decoration: InputDecoration(labelText: tr('Текст напоминалки')),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(child: Text(tr('Напомнить о заметке'))),
              Switch(
                value: _custom,
                onChanged: (v) => setState(() => _custom = v),
              ),
            ],
          ),
          OutlinedButton.icon(
            onPressed: _pickRemindAt,
            icon: const Icon(Icons.event_available),
            label: Text(_remindAt == null
                ? tr('Дата и время напоминания')
                : DateFormat('dd.MM.yyyy HH:mm').format(_remindAt!.toLocal())),
          ),
          if (_remindAt != null)
            TextButton(
              onPressed: () => setState(() => _remindAt = null),
              child: Text(tr('Убрать дату и время')),
            ),
          const SizedBox(height: 12),
          Text(tr('Повторяемость'), style: theme.textTheme.labelMedium),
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
                id: widget.initial?.id ??
                    'rm_${DateTime.now().millisecondsSinceEpoch}',
                title: title,
                text: _text.text.trim(),
                remindAt: _remindAt,
                custom: _custom,
                hour: _time.hour,
                minute: _time.minute,
                enabled: widget.initial?.enabled ?? true,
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

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../models/reminder.dart';
import 'local_db_service.dart';

/// Напоминания «пора есть» и «зарядка»: репозиторий и ежедневные локальные
/// уведомления. Ничего не уходит на сервер — только будильник на устройстве.
class ReminderRepository {
  final LocalDbService db;
  const ReminderRepository(this.db);

  List<Reminder> list() {
    final rows = db.db.select(
      'SELECT * FROM reminders ORDER BY hour, minute',
    );
    return [for (final r in rows) Reminder.fromMap(Map<String, Object?>.from(r))];
  }

  void save(Reminder r) => db.db.execute(
        'INSERT INTO reminders (id, title, text, remind_at, custom, hour, minute, enabled, weekdays) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(id) DO UPDATE SET title = excluded.title, '
        'text = excluded.text, remind_at = excluded.remind_at, '
        'custom = excluded.custom, '
        'hour = excluded.hour, minute = excluded.minute, '
        'enabled = excluded.enabled, weekdays = excluded.weekdays',
        [
          r.id,
          r.title,
          r.text,
          r.remindAt?.toUtc().toIso8601String(),
          r.custom ? 1 : 0,
          r.hour,
          r.minute,
          r.enabled ? 1 : 0,
          r.weekdays.isEmpty ? null : (r.weekdays.toList()..sort()).join(','),
        ],
      );

  void delete(String id) =>
      db.db.execute('DELETE FROM reminders WHERE id = ?', [id]);
}

/// Планировщик ежедневных уведомлений. На веб и Windows у пакета нет
/// реализации — тогда просто ничего не делает.
class ReminderService {
  static const _channelId = 'health_reminders';
  static const int _baseId = 7100;

  final LocalDbService db;
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _ready = false;

  ReminderService(this.db);

  static bool get supported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  Future<void> init() async {
    if (!supported || _ready) return;
    tzdata.initializeTimeZones();
    try {
      final name = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(name));
    } catch (_) {
      // Если имя зоны не получено — остаёмся в UTC: лучше неточное время,
      // чем падение при запуске.
    }
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const ios = DarwinInitializationSettings();
    await _plugin.initialize(
      const InitializationSettings(android: android, iOS: ios),
    );
    final androidImpl = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await androidImpl?.requestNotificationsPermission();
    // Точные будильники (Android 12+): без разрешения время уведомления
    // размывается системой. Не отказ, а просьба.
    try {
      await androidImpl?.requestExactAlarmsPermission();
    } catch (_) {}
    _ready = true;
  }

  /// Проверка уведомлений (отзыв 13: «уведомления не приходят»).
  ///
  /// Показывает уведомление сразу и по пути проверяет, разрешены ли они в
  /// системе: на Android 13+ разрешение спрашивается отдельно, и без него
  /// напоминания молча не приходят. Возвращает текст ошибки или `null`.
  Future<String?> testNotification() async {
    if (!supported) return 'На этой платформе уведомления не поддержаны';
    await init();
    try {
      final impl = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (impl != null) {
        var enabled = await impl.areNotificationsEnabled() ?? true;
        if (!enabled) {
          await impl.requestNotificationsPermission();
          enabled = await impl.areNotificationsEnabled() ?? true;
        }
        if (!enabled) {
          return 'Уведомления запрещены в системе — разрешите их для приложения';
        }
      }
      await _plugin.show(
        7999,
        'Проверка напоминаний',
        'Если вы это видите, уведомления работают',
        const NotificationDetails(
          android: AndroidNotificationDetails(_channelId, 'Напоминания',
              channelDescription: 'Пора есть, зарядка и другие напоминания',
              importance: Importance.max, priority: Priority.high),
          iOS: DarwinNotificationDetails(),
        ),
      );
      return null;
    } catch (e) {
      return 'Не удалось показать уведомление: $e';
    }
  }
  /// Оформление уведомления напоминания (отзыв 17: важность max, звук,
  /// вибрация — иначе канал создавался «тихим»).
  static const NotificationDetails _details = NotificationDetails(
    android: AndroidNotificationDetails(_channelId, 'Напоминания',
        channelDescription: 'Пора есть, зарядка и другие напоминания',
        importance: Importance.max,
        priority: Priority.high,
        playSound: true,
        enableVibration: true),
    iOS: DarwinNotificationDetails(),
  );

  Future<void> rescheduleAll(List<Reminder> reminders) async {
    if (!supported) return;
    await init();
    for (var i = 0; i < reminders.length; i++) {
      final r = reminders[i];
      // По дню недели — свой будильник: у пакета нет «несколько дней сразу»,
      // поэтому на каждый выбранный день свой id и повтор по дню недели.
      for (var d = 1; d <= 7; d++) {
        await _plugin.cancel(_idFor(i, d));
      }
      await _plugin.cancel(_oneShotIdFor(i));
      if (!r.enabled) continue;
      // Отзыв 34: разовое напоминание на точную дату-время (remindAt) —
      //push в момент наступления, без повтора.
      final at = r.remindAt;
      if (at != null) {
        final local = at.isUtc ? at.toLocal() : at;
        if (local.isAfter(DateTime.now())) {
          await _plugin.zonedSchedule(
            _oneShotIdFor(i),
            r.title,
            r.text.isEmpty ? 'Напоминание' : r.text,
            tz.TZDateTime.from(local, tz.local),
            _details,
            uiLocalNotificationDateInterpretation:
                UILocalNotificationDateInterpretation.absoluteTime,
            androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
          );
        }
      }
      for (final d in r.scheduleDays) {
        await _plugin.zonedSchedule(
          _idFor(i, d),
          r.title,
          r.text.isEmpty ? 'Напоминание' : r.text,
          _next(d, r.hour, r.minute),
          _details,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
          // Точное время, если разрешено; иначе — будить в окне (отзыв 17).
          androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
          // Каждый день — по времени; выбранные дни — по дню недели и времени.
          matchDateTimeComponents: r.daily
              ? DateTimeComponents.time
              : DateTimeComponents.dayOfWeekAndTime,
        );
      }
    }
  }

  /// Уникальный id уведомления: напоминание × день недели.
  int _idFor(int reminderIndex, int weekday) =>
      _baseId + reminderIndex * 7 + (weekday - 1);

  /// Id разового уведомления на remindAt (отзыв 34).
  int _oneShotIdFor(int reminderIndex) => _baseId + 10000 + reminderIndex;

  /// Ближайший момент этого дня недели в [hour]:[minute] (не в прошлом).
  tz.TZDateTime _next(int weekday, int hour, int minute) {
    final now = tz.TZDateTime.now(tz.local);
    var at = tz.TZDateTime(tz.local, now.year, now.month, now.day, hour, minute);
    var shift = (weekday - at.weekday) % 7;
    if (shift < 0) shift += 7;
    at = at.add(Duration(days: shift));
    if (!at.isAfter(now)) at = at.add(const Duration(days: 7));
    return at;
  }
}

/// Отзыв 34: учёт прочитанных напоминалок и бейдж непрочитанных на плитке
/// страницы «Напоминания» (как у мессенджера). «Прочитано» = открыть
/// напоминалку или свайпнуть её. Время последнего прочтения и выбор фильтра
/// шторки хранятся в локальной key-value таблице color_prefs.
class ReminderUnread {
  ReminderUnread._();

  /// Суммарное число непрочитанных напоминалок (бейдж плитки).
  static final totalUnread = ValueNotifier<int>(0);

  static String _readKey(String id) => 'reminder_read_$id';
  static const _filterKey = 'reminders_due_only';

  static DateTime? getLastRead(LocalDbService db, String id) {
    final rows = db.db
        .select('SELECT hex FROM color_prefs WHERE key = ?', [_readKey(id)]);
    if (rows.isEmpty) return null;
    return DateTime.tryParse('${rows.first['hex']}');
  }

  /// Отметить напоминалку прочитанной: последнее прочтение = сейчас.
  static void markRead(LocalDbService db, String id) {
    db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [_readKey(id), DateTime.now().toUtc().toIso8601String()],
    );
  }

  /// Выбор фильтра шторки: true — «только напоминающие».
  static bool dueOnly(LocalDbService db) {
    final rows =
        db.db.select('SELECT hex FROM color_prefs WHERE key = ?', [_filterKey]);
    return rows.isNotEmpty && '${rows.first['hex']}' == '1';
  }

  static void setDueOnly(LocalDbService db, bool v) {
    db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [_filterKey, v ? '1' : '0'],
    );
  }

  /// Момент, когда напоминалка «дошла» до времени напоминания (не в будущем),
  /// или null, если ещё не дошла / выключена. Для разового reminder — remindAt,
  /// для повторяемого — последнее наступившее время по расписанию (на неделю
  /// назад, чтобы непрочитанное вчерашнее не терялось).
  static DateTime? lastDueAt(Reminder r, [DateTime? now]) {
    if (!r.enabled) return null;
    final n = now ?? DateTime.now();
    final at = r.remindAt;
    if (at != null) {
      final local = at.isUtc ? at.toLocal() : at;
      return local.isAfter(n) ? null : local;
    }
    for (var back = 0; back < 7; back++) {
      final day = n.subtract(Duration(days: back));
      final due = DateTime(day.year, day.month, day.day, r.hour, r.minute);
      if (!due.isAfter(n) && r.scheduleDays.contains(day.weekday)) return due;
    }
    return null;
  }

  /// Непрочитанная = дошла до времени напоминания и не открыта с тех пор.
  static bool isUnread(LocalDbService db, Reminder r) {
    final due = lastDueAt(r);
    if (due == null) return false;
    final read = getLastRead(db, r.id);
    return read == null || due.isAfter(read);
  }

  /// Пересчитать бейдж заново (после загрузки списка напоминалок).
  static void refreshAll(LocalDbService db, List<Reminder> reminders) {
    totalUnread.value = reminders.where((r) => isUnread(db, r)).length;
  }
}

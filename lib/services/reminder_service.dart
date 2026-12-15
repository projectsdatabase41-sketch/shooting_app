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
        'INSERT INTO reminders (id, title, hour, minute, enabled, weekdays) '
        'VALUES (?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(id) DO UPDATE SET title = excluded.title, '
        'hour = excluded.hour, minute = excluded.minute, '
        'enabled = excluded.enabled, weekdays = excluded.weekdays',
        [
          r.id,
          r.title,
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
      if (!r.enabled) continue;
      for (final d in r.scheduleDays) {
        await _plugin.zonedSchedule(
          _idFor(i, d),
          r.title,
          'Напоминание',
          _next(d, r.hour, r.minute),
          // Отзыв 17: напоминания не звенели. Важность max + высокий приоритет
          // (иначе канал создавался «тихим»), звук и вибрация включены.
          const NotificationDetails(
            android: AndroidNotificationDetails(_channelId, 'Напоминания',
                channelDescription: 'Пора есть, зарядка и другие напоминания',
                importance: Importance.max,
                priority: Priority.high,
                playSound: true,
                enableVibration: true),
            iOS: DarwinNotificationDetails(),
          ),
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

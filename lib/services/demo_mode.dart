import '../widgets/glass_route.dart';
import 'dart:convert';
import 'dart:math' as math;

import '../widgets/glass_pill.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../models/home_tab_specs.dart';
import '../voice/voice_control.dart';
import '../voice/voice_overlay.dart';
import '../widgets/fan_menu.dart';
import 'screen_buttons.dart';
import 'crash_reporter.dart';
import 'diagnostic_mode.dart';
import 'app_update_service.dart';
import '../i18n/i18n.dart';
import 'chat_settings.dart';
import 'local_db_service.dart';

/// Режим «Демо»: на каждой странице кнопка «Отзыв». Текст и название страницы
/// уходят в отдельную таблицу публичной базы (sql/app-feedback.sql) — без
/// персональных данных, без чтения из приложения и из ИИ.
class DemoMode {
  DemoMode._();

  static final ValueNotifier<bool> enabled = ValueNotifier(false);
  static const _key = 'demo_mode';

  /// Текущая вкладка главного экрана (ставит HomeShell).
  static String? tab;

  static void load(LocalDbService db) {
    final rows = db.db.select('SELECT hex FROM color_prefs WHERE key = ?', [_key]);
    if (rows.isEmpty) {
      // Отзыв владельца 26.11: у новых пользователей кнопка отзывов включена
      // по умолчанию — иначе люди не находят, как пожаловаться.
      enabled.value = true;
      db.db.execute(
          'INSERT INTO color_prefs (key, hex) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
          [_key, '1']);
    } else {
      enabled.value = '${rows.first['hex']}' == '1';
    }
    _initDiagnostics(db);
  }

  // ── Диагностика: путь по экранам и признак вылета ──────────────────────────
  static LocalDbService? _db;
  static final List<String> _crumbs = [];
  static const _kCrumbs = 'diag_crumbs', _kOpen = 'diag_open';
  /// Отзыв 25.11 (50cb01f9): последнее настоящее исключение сеанса (тип,
  /// текст, краткий стек). По нему при следующем запуске отличают вылет от
  /// ложного маркера «сеанс оборвался», который остаётся и после штатного
  /// снятия процесса системой.
  static const _kEx = 'diag_last_error';

  static String _get(String k) {
    final r = _db?.db.select('SELECT hex FROM color_prefs WHERE key = ?', [k]);
    return r == null || r.isEmpty ? '' : '${r.first['hex']}';
  }

  static void _put(String k, String v) {
    try {
      _db?.db.execute(
          'INSERT INTO color_prefs (key, hex) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET hex = excluded.hex', [k, v]);
    } catch (_) {}
  }

  /// Запоминает шаг пути (последние 15): уходит вместе с любым отчётом об ошибке и о вылете.
  static void crumb(String step) {
    final t = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    _crumbs.add('${two(t.hour)}:${two(t.minute)}:${two(t.second)} $step');
    if (_crumbs.length > 15) _crumbs.removeAt(0);
    _put(_kCrumbs, _crumbs.join('\n'));
    // Тот же шаг — в Crashlytics: при нативном падении в отчёте будет видно,
    // что происходило перед вылетом (см. services/crash_reporter.dart).
    CrashReporter.breadcrumb(step);
  }

  static void _initDiagnostics(LocalDbService db) {
    if (_db != null) return;
    _db = db;
    if (kIsWeb) return; // на вебе вкладку просто закрывают — вылет не определить
    final crashed = _get(_kOpen) == '1';
    final trail = _get(_kCrumbs);
    _put(_kOpen, '1');
    try {
      WidgetsBinding.instance.addObserver(_LifeObserver());
    } catch (_) {}
    if (crashed) {
      // Отзыв 25.11 (50cb01f9): ложный маркер без исключения не отправляем.
      // Флаг «сеанс оборвался» остаётся «1» и после штатного снятия процесса
      // системой, поэтому отчёт уходит только когда в прошлом сеансе
      // сохранено настоящее исключение; без него слот просто очищается.
      final saved = _get(_kEx);
      _put(_kEx, '');
      if (saved.isNotEmpty) {
        Future.delayed(const Duration(seconds: 6), () => _sendSavedCrash(saved, trail));
      }
    }
  }

  static void set(LocalDbService db, bool v) {
    db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [_key, v ? '1' : '0'],
    );
    enabled.value = v;
  }

  /// Название страницы для отзыва: экран верхнего маршрута (+ вкладка).
  static String currentPage() {
    final route = DemoRouteObserver.instance.top;
    String? name = route?.settings.name;
    String? title;
    if (name == '/') name = null; // стартовый маршрут безымянный
    if (route is ModalRoute) {
      final ctx = route.subtreeContext;
      if (ctx != null) {
        title = _findTitle(ctx);
        name ??= _findScreenName(ctx);
      }
    }
    name ??= route?.runtimeType.toString() ?? 'unknown';
    // В веб-сборке имена классов сжаты — читаемым остаётся заголовок экрана.
    if (title != null && title.isNotEmpty) name = name.startsWith('minified:') ? title : '$title ($name)';
    final t = tab;
    return t == null || !name.contains('HomeShell') ? name : '$name / $t';
  }

  /// Данные с экрана текстом (вместо скриншота): видимые надписи, состояние переключателей и
  /// флажков. Поля ввода не читаются (там может быть личное). Не больше [maxChars] знаков.
  static String screenSnapshot({int maxChars = 2500}) {
    // Аудит 26.11: автодиагностика отправляла ВЕСЬ видимый текст экрана, а на
    // экранах переписки и ассистента это личные сообщения и имена. Такие
    // экраны в отчёт не попадают — только пометка, что это чат.
    final pageName = currentPage();
    if (RegExp(r'Chat|AiChat|Messenger|Мессенджер|Ассистент|Переписка', caseSensitive: false)
        .hasMatch(pageName)) {
      return 'экран переписки/ассистента: текст не отправляется (личное)';
    }
    final route = DemoRouteObserver.instance.top;
    final ctx = route is ModalRoute ? route.subtreeContext : null;
    if (ctx == null) return '';
    final lines = <String>[];
    String? prev;
    var visited = 0;
    var size = 0;
    void add(String s) {
      final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (t.isEmpty || t == prev || size > maxChars) return;
      prev = t;
      size += t.length + 1;
      lines.add(t);
    }

    void walk(Element e) {
      if (visited++ > 6000 || size > maxChars) return;
      final w = e.widget;
      if (w is Offstage && w.offstage) return;
      if (w is Opacity && w.opacity == 0) return;
      if (w is EditableText) return; // поля ввода не читаем
      if (w is Text) {
        final ro = e.renderObject;
        if (ro is RenderBox && ro.hasSize && ro.size.isEmpty) return;
        add(w.data ?? w.textSpan?.toPlainText() ?? '');
      } else if (w is Switch) {
        add('[переключатель: ${w.value ? 'вкл' : 'выкл'}]');
      } else if (w is Checkbox) {
        add('[флажок: ${w.value == true ? 'да' : 'нет'}]');
      } else if (w is Slider) {
        add('[ползунок: ${w.value.toStringAsFixed(2)}]');
      }
      e.visitChildren(walk);
    }

    (ctx as Element).visitChildren(walk);
    return lines.join('\n');
  }

  /// Подробная структура экрана для отзывов: дерево виджетов с размерами и
  /// координатами. Владелец включает галочку, когда нужно показать агенту
  /// точную раскладку — тогда не приходится угадывать по тексту.
  ///
  /// Личные экраны (переписка, ассистент) не отправляются. Поля ввода и их
  /// содержимое исключены. Объём ограничен, чтобы отзыв не раздувался.
  static String detailedSnapshot({int maxChars = 8000}) {
    final pageName = currentPage();
    if (RegExp(r'Chat|AiChat|Messenger|Мессенджер|Ассистент|Переписка', caseSensitive: false)
        .hasMatch(pageName)) {
      return 'экран переписки/ассистента: структура не отправляется (личное)';
    }
    final route = DemoRouteObserver.instance.top;
    if (route is! ModalRoute) return '';
    final ctx = route.subtreeContext;
    if (ctx == null) return '';
    final mq = MediaQuery.maybeOf(ctx);
    final b = StringBuffer();
    if (mq != null) {
      b.writeln(
          'screen=${mq.size.width.round()}x${mq.size.height.round()} '
          'orientation=${mq.orientation.name} dpr=${mq.devicePixelRatio.toStringAsFixed(2)} '
          'keyboard=${mq.viewInsets.bottom.round()} '
          'brightness=${mq.platformBrightness.name}');
    }
    b.writeln('page=$pageName route=${route.settings.name ?? route.runtimeType}');
    var visited = 0;
    void walk(Element e, int depth) {
      if (visited++ > 800 || b.length > maxChars || depth > 30) return;
      final w = e.widget;
      if (w is Offstage && w.offstage) return;
      if (w is Opacity && w.opacity == 0) return;
      if (w is EditableText) return;
      final ro = e.renderObject;
      var geo = '';
      if (ro is RenderBox && ro.hasSize && !ro.size.isEmpty) {
        final off = ro.localToGlobal(Offset.zero);
        geo = ' @${off.dx.round()},${off.dy.round()} '
            '${ro.size.width.round()}x${ro.size.height.round()}';
      }
      var extra = '';
      if (w is Text) {
        final t = (w.data ?? w.textSpan?.toPlainText() ?? '')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        if (t.isNotEmpty) {
          extra = ' "${t.length > 80 ? t.substring(0, 80) : t}"';
        }
      } else if (w is Icon) {
        extra = ' icon=${w.icon?.codePoint}';
      } else if (w is Switch) {
        extra = ' value=${w.value}';
      } else if (w is Checkbox) {
        extra = ' value=${w.value}';
      } else if (w is Slider) {
        extra = ' value=${w.value.toStringAsFixed(2)}';
      }
      if (geo.isNotEmpty || extra.isNotEmpty) {
        b.writeln('${'  ' * depth}${w.runtimeType}$geo$extra');
      }
      e.visitChildren((c) => walk(c, depth + 1));
    }

    (ctx as Element).visitChildren((e) => walk(e, 0));
    return b.toString();
  }

  /// Текст заголовка экрана (AppBar / GlassHeader): первый Text внутри шапки.
  static String? _findTitle(BuildContext ctx) {
    String? result;
    var visited = 0;
    void inHeader(Element e) {
      if (result != null || visited++ > 300) return;
      final w = e.widget;
      if (w is Text && (w.data ?? '').trim().isNotEmpty) {
        result = w.data!.trim();
        return;
      }
      e.visitChildren(inHeader);
    }

    void walk(Element e) {
      if (result != null || visited++ > 1500) return;
      final n = e.widget.runtimeType.toString();
      if (e.widget is AppBar || n.contains('GlassHeader')) {
        e.visitChildren(inHeader);
        return;
      }
      e.visitChildren(walk);
    }

    (ctx as Element).visitChildren(walk);
    return result;
  }

  static String? _findScreenName(BuildContext ctx) {
    String? found;
    var visited = 0;
    bool looksLikeScreen(String n) =>
        n.endsWith('Screen') || n.endsWith('Page') || n.endsWith('Shell') || n.endsWith('Gate');
    void walk(Element e) {
      if (found != null || visited++ > 400) return;
      final n = e.widget.runtimeType.toString();
      if (looksLikeScreen(n) && !n.startsWith('_Material')) {
        found = n;
        return;
      }
      e.visitChildren(walk);
    }

    (ctx as Element).visitChildren(walk);
    return found;
  }

  /// Версия сборки: короткий SHA коммита (APK) или время сборки (веб); локально — «dev».
  static String get appVersion {
    final sha = AppUpdateService.currentSha;
    if (sha.length >= 7) return sha.substring(0, 7);
    final t = AppUpdateService.buildTime;
    return t.isEmpty ? 'dev' : t;
  }

  /// Отправка в app_feedback с версией приложения. Колонки app_version может ещё не
  /// быть в базе (sql/app-feedback-version.sql) — тогда повторяем без неё.
  static Future<http.Response> _post(http.Client client, Map<String, dynamic> body) async {
    Future<http.Response> go(Map<String, dynamic> b) => client.post(
          Uri.parse('${ChatSettings.url}/rest/v1/app_feedback'),
          headers: {
            'apikey': ChatSettings.anonKey,
            'Authorization': 'Bearer ${ChatSettings.anonKey}',
            'Content-Type': 'application/json',
            'Prefer': 'return=minimal',
          },
          body: jsonEncode(b),
        // Отзыв 32: со скриншотом (base64) на медленной сети 15 с не хватало —
        // «Нет сети» приходило, хотя сеть есть. Даём 30 с.
        ).timeout(const Duration(seconds: 30));
    // Колонки app_version и demo могут быть ещё не созданы в базе (sql/app-feedback-version.sql,
    // sql/app-feedback-demo.sql) — тогда повторяем без них.
    var res = await go({...body, 'app_version': appVersion, 'demo': enabled.value});
    if (res.statusCode == 400) res = await go({...body, 'app_version': appVersion});
    if (res.statusCode == 400) res = await go(body);
    return res;
  }

  static DateTime? _lastSent;
  static DateTime? _lastError;
  static final Set<String> _sentErrors = {};

  /// Сетевые сбои — не дефект приложения: нет связи, спящий ноутбук, сорвавшийся
  /// refresh токена. Раньше они шли в отчёты и за неделю дали 21 запись
  /// «ERROR: handled» с ClientException: Load failed / Failed to fetch, в которых
  /// тонули настоящие сбои. В отчёты такие ошибки больше не попадают.
  static bool _isNetworkNoise(Object error) {
    final type = error.runtimeType.toString();
    if (type.contains('Socket') ||
        type.contains('ClientException') ||
        type.contains('Timeout') ||
        type.contains('Handshake') ||
        type.contains('HttpException')) return true;
    const marks = [
      'Failed to fetch',
      'Load failed',
      'Connection timed out',
      'Failed host lookup',
      'Network is unreachable',
      'Connection refused',
      'Connection closed',
      'Нет сети',
      'Сеть недоступна',
    ];
    final text = '$error';
    return marks.any(text.contains);
  }

  /// Ожидаемые сообщения, которые НЕ являются ошибками приложения и не должны
  /// попадать в отчёты разработчику. Пользователь видит их в UI (снэкбары,
  /// диалоги), но в базу отзывов они не уходят.
  static bool _isExpectedUserMessage(Object error) {
    final text = '$error'.toLowerCase();
    const expected = [
      'сначала войдите в базу',
      'сначала войдите в мессенджер',
      'нет токена мессенджера',
      'не подключена база',
    ];
    return expected.any(text.contains);
  }

  /// Отчёт об ошибке в ту же таблицу отзывов: что случилось, где, технические
  /// подробности (тип ошибки, стек, платформа) — без личных данных.
  ///
  /// [type] — настоящий тип исключения при повторной отправке сохранённого
  /// сбоя (отзыв 25.11, 50cb01f9): без него в отчёте был бы «String».
  static Future<String?> sendError(String where, Object error,
      [StackTrace? stack, String? extra, String? type]) async {
    if (!ChatSettings.isConfigured) return tr('Сервер отзывов не настроен');
    if (_isNetworkNoise(error)) return null;
    if (_isExpectedUserMessage(error)) return null;
    // Отзыв 25.11 (50cb01f9): запоминаем настоящее исключение (стек и/или
    // нестроковый тип) — по нему при следующем запуске отличают вылет от
    // ложного маркера «сеанс оборвался». Повтор отправки сохранённого
    // исключения сам не пересохраняем, иначе оно никогда не «тратится».
    if (type == null) _saveLastException(error, stack);
    // Одну и ту же ошибку за сеанс шлём один раз; разные — не чаще раза в 2 с.
    final key = '$where|${'$error'.length > 160 ? '$error'.substring(0, 160) : '$error'}';
    if (!_sentErrors.add(key)) return null;
    final last = _lastError;
    if (last != null && DateTime.now().difference(last) < const Duration(seconds: 2)) return null;
    _lastError = DateTime.now();
    final st = (stack?.toString() ?? '').split('\n').take(12).join('\n');
    var screen = '';
    try {
      screen = screenSnapshot(maxChars: 1000);
    } catch (_) {}
    final text = '[ОШИБКА] $error\nТип: ${type ?? error.runtimeType}\nГде: $where'
        '${extra == null ? '' : '\n$extra'}${_crumbs.isEmpty || where == 'Crash' ? '' : '\n--- путь ---\n${_crumbs.join('\n')}'}${st.isEmpty ? '' : '\n--- стек ---\n$st'}${screen.isEmpty ? '' : '\n--- экран ---\n$screen'}';
    final client = http.Client();
    try {
      final res = await _post(client, {
        'text': text.length > 4000 ? text.substring(0, 4000) : text,
        'page': 'ERROR: ${where.length > 190 ? where.substring(0, 190) : where}',
        'platform': kIsWeb ? 'web' : defaultTargetPlatform.name,
      });
      return res.statusCode >= 300 ? tr('Не удалось отправить (код {c})', {'c': res.statusCode}) : null;
    } catch (e) {
      // Отзыв 32: показываем причину (таймаут/сеть), чтобы было понятно, что чинить.
      return tr('Нет сети ({e})', {'e': '${e.runtimeType}'});
    } finally {
      client.close();
    }
  }

  /// Отзыв 25.11 (50cb01f9): сохраняет тип, текст и краткий стек настоящего
  /// исключения. Исключение без стека и со строковым типом — не исключение,
  /// его не сохраняем: именно такие «маркеры» тонули в отзывах раньше.
  static void _saveLastException(Object error, StackTrace? stack) {
    final st = (stack?.toString() ?? '').split('\n').take(12).join('\n');
    final type = error.runtimeType.toString();
    if (type == 'String' && st.isEmpty) return;
    final msg = '$error'.replaceAll('\n', ' / ');
    _put(_kEx, '$type\n${msg.length > 200 ? '${msg.substring(0, 200)}…' : msg}\n--- стек ---\n$st');
  }

  /// Отзыв 25.11 (50cb01f9): отчёт о вылете прошлого сеанса отправляется
  /// только по сохранённому исключению. Нет стека и тип только строковый —
  /// падения не было (строковый маркер), отчёт не отправляем.
  static Future<void> _sendSavedCrash(String saved, String trail) async {
    final nl = saved.indexOf('\n');
    if (nl < 0) return;
    final type = saved.substring(0, nl);
    var rest = saved.substring(nl + 1);
    String stack = '';
    const mark = '\n--- стек ---\n';
    final si = rest.indexOf(mark);
    if (si >= 0) {
      stack = rest.substring(si + mark.length);
      rest = rest.substring(0, si);
    }
    if (stack.isEmpty && type == 'String') return;
    final thrown = rest.isEmpty ? 'Прошлый сеанс оборвался без выхода' : rest;
    final marker = '--- маркер прошлой сессии ---\nПрошлый сеанс оборвался без выхода'
        '${trail.isEmpty ? '' : '\n--- путь до вылета ---\n$trail'}';
    await sendError('Crash', thrown, stack.isEmpty ? null : StackTrace.fromString(stack),
        marker, type);
  }

  /// Показывает сообщение об ошибке и сразу сам отправляет подробности
  /// разработчику (без участия человека).
  static void reportError(BuildContext context, String message, String where, Object error, [StackTrace? stack]) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    // Отчёт уходит сам всегда (так разработчик видит сбои у всех); в режиме
    // разработчика человек видит это и в сообщении.
    sendError(where, error, stack);
    messenger?.showSnackBar(SnackBar(content: Text(message)));
  }

  /// Отправка отзыва. Возвращает текст ошибки или `null`.
  ///
  /// [ignoreThrottle] — не действует правило «не чаще раза в 10 секунд»:
  /// нужно диагностике сети, которая может отправить отчёт сразу после
  /// автопопытки (отзыв 17.11 «проблема отправки отчёта о диагностике»).
  static Future<String?> send(String text, String page, {bool ignoreThrottle = false}) async {
    final t = text.trim();
    if (t.isEmpty) return tr('Напишите текст отзыва');
    if (!ChatSettings.isConfigured) return tr('Сервер отзывов не настроен');
    final last = _lastSent;
    if (!ignoreThrottle &&
        last != null &&
        DateTime.now().difference(last) < const Duration(seconds: 10)) {
      return tr('Подождите несколько секунд перед следующим отзывом');
    }
    final client = http.Client();
    try {
      final res = await _post(client, {
        'text': t.length > 4000 ? t.substring(0, 4000) : t,
        'page': page.length > 200 ? page.substring(0, 200) : page,
        'platform': kIsWeb ? 'web' : defaultTargetPlatform.name,
      });
      if (res.statusCode >= 300) return tr('Не удалось отправить (код {c})', {'c': res.statusCode});
      _lastSent = DateTime.now();
      return null;
    } catch (_) {
      return tr('Нет сети');
    } finally {
      client.close();
    }
  }
}

/// Ставит признак «приложение открыто» на переднем плане: если он остался при следующем запуске — был вылет.
class _LifeObserver with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      DemoMode._put(DemoMode._kOpen, '1');
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      DemoMode._put(DemoMode._kOpen, '0');
    }
  }
}

/// Следит за стеком маршрутов, чтобы знать, какая страница сейчас сверху.
class DemoRouteObserver extends NavigatorObserver {
  DemoRouteObserver._();
  static final instance = DemoRouteObserver._();

  final List<Route<dynamic>> _stack = [];

  /// Верхняя страница (не диалог и не нижнее окно).
  Route<dynamic>? get top {
    for (var i = _stack.length - 1; i >= 0; i--) {
      if (_stack[i] is PageRoute) return _stack[i];
    }
    return _stack.isEmpty ? null : _stack.last;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.add(route);
    // Название страницы читаем после первого кадра: до него заголовка ещё нет.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        DemoMode.crumb(DemoMode.currentPage());
      } catch (_) {}
    });
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _stack.remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _stack.remove(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final i = oldRoute == null ? -1 : _stack.indexOf(oldRoute);
    if (i >= 0) {
      if (newRoute != null) {
        _stack[i] = newRoute;
      } else {
        _stack.removeAt(i);
      }
    } else if (newRoute != null) {
      _stack.add(newRoute);
    }
  }
}

/// Плавающая кнопка «Отзыв» поверх всего приложения (её можно перетащить).
class DemoFeedbackOverlay extends StatefulWidget {
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;
  const DemoFeedbackOverlay({super.key, required this.navigatorKey, required this.child});

  @override
  State<DemoFeedbackOverlay> createState() => _DemoFeedbackOverlayState();
}

class _DemoFeedbackOverlayState extends State<DemoFeedbackOverlay> {
  /// Недописанный отзыв сохраняется, если окно закрыли (чтобы не терять текст).
  static String _draft = '';

  Offset? _pos; // левый-верхний угол кнопки, переживает перезапуск
  Offset? _sbPos; // положение кнопки «Кнопки на экране»
  static const _kPos = 'feedback_btn_pos';
  static const _kSbPos = 'screen_btn_pos';

  /// Восстановить позицию кнопки (её можно утащить в любое место экрана).
  void _loadPos() {
    final rawSb = DemoMode._get(_kSbPos);
    if (rawSb.isNotEmpty) {
      final parts = rawSb.split(',');
      if (parts.length == 2) {
        final x = double.tryParse(parts[0]);
        final y = double.tryParse(parts[1]);
        if (x != null && y != null) _sbPos = Offset(x, y);
      }
    }
    final raw = DemoMode._get(_kPos);
    if (raw.isEmpty) return;
    final parts = raw.split(',');
    if (parts.length != 2) return;
    final x = double.tryParse(parts[0]);
    final y = double.tryParse(parts[1]);
    if (x != null && y != null) _pos = Offset(x, y);
  }

  void _savePos(Offset p) => DemoMode._put(_kPos, '${p.dx.round()},${p.dy.round()}');

  Future<void> _open() async {
    final ctx = widget.navigatorKey.currentContext;
    if (ctx == null) return;
    final page = DemoMode.currentPage();
    var screen = '';
    try {
      screen = DemoMode.screenSnapshot();
    } catch (_) {}
    var attach = screen.isNotEmpty;
    var structure = false;
    // Отзыв 05.12: к отзыву нужен скриншот экрана. Снимаем до открытия
    // диалога, иначе на кадре будет сам диалог; PNG остаётся в памяти.
    // Отзыв 33: кадр снимался слишком рано (анимации/перерисовка не успевали —
    // скриншот обрезался) — ждём 2 секунды перед снимком.
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!ctx.mounted) return;
    final shot = await DiagnosticMode.capturePng();
    if (!ctx.mounted) return;
    var attachShot = shot != null;
    final ctl = TextEditingController(text: _draft);
    await showGlassDialog<void>(
      context: ctx,
      builder: (dctx) {
        var busy = false;
        String? error;
        return StatefulBuilder(
          builder: (dctx, setS) => AlertDialog(
            title: Text(tr('Отзыв о приложении')),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('Отправляется анонимно: только текст, платформа и версия приложения, без личных данных.'),
                    style: Theme.of(dctx).textTheme.bodySmall),
                const SizedBox(height: 12),
                TextField(
                  controller: ctl,
                  autofocus: true,
                  minLines: 4,
                  maxLines: 8,
                  maxLength: 4000,
                  decoration: InputDecoration(hintText: tr('Что не так или что улучшить?')),
                ),
                if (screen.isNotEmpty)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: attach,
                    onChanged: (v) => setS(() => attach = v ?? false),
                    title: Text(tr('Приложить данные экрана (текстом, без полей ввода)'), style: Theme.of(dctx).textTheme.bodySmall),
                  ),
                if (shot != null)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: attachShot,
                    onChanged: (v) => setS(() => attachShot = v ?? false),
                    title: Text(tr('Приложить скриншот экрана'),
                        style: Theme.of(dctx).textTheme.bodySmall),
                    subtitle: Text(
                        tr('Кадр уходит в отзыв картинкой (PNG)'),
                        style: Theme.of(dctx).textTheme.labelSmall),
                  ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: structure,
                  onChanged: (v) => setS(() => structure = v ?? false),
                  title: Text(
                      tr('Приложить подробную структуру экрана (блоки, размеры, координаты)'),
                      style: Theme.of(dctx).textTheme.bodySmall),
                  subtitle: Text(
                      tr('Выключи, если на экране личные данные: имена, переписка'),
                      style: Theme.of(dctx).textTheme.labelSmall),
                ),
                if (error != null) Text(error!, style: TextStyle(color: Theme.of(dctx).colorScheme.error)),
              ]),
            ),
            actions: [
              TextButton(
                  onPressed: () {
                    // Отзыв 30 (Синий): при закрытии отзыва клавиатура оставалась
                    // висеть на главном экране — сначала снимаем фокус/прячем IME.
                    FocusScope.of(dctx).unfocus();
                    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
                    Navigator.pop(dctx);
                  },
                  child: Text(tr('Закрыть'))),
              FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        setS(() => busy = true);
                        var body = ctl.text.trim();
                        if (attachShot && shot != null) {
                          body = '$body\n\n--- скриншот ---\n'
                              'data:image/png;base64,${base64Encode(shot)}';
                        }
                        if (attach) {
                          body = '$body\n\n--- экран ---\n$screen';
                        }
                        if (structure) {
                          var detailed = '';
                          try {
                            detailed = DemoMode.detailedSnapshot();
                          } catch (_) {}
                          if (detailed.isNotEmpty) {
                            body = '$body\n\n--- структура ---\n$detailed';
                          }
                        }
                        final err = await DemoMode.send(body, page);
                        if (!dctx.mounted) return;
                        if (err == null) {
                          ctl.clear();
                          // Отзыв 05.12: сначала убираем клавиатуру, потом
                          // закрываем — иначе диалог «прыгает» вместе с
                          // экраном, и никакого «спасибо» поверх не нужно.
                          FocusScope.of(dctx).unfocus();
                          await Future<void>.delayed(
                              const Duration(milliseconds: 180));
                          if (!dctx.mounted) return;
                          Navigator.pop(dctx);
                        } else {
                          setS(() {
                            busy = false;
                            error = err;
                          });
                        }
                      },
                child: Text(tr('Отправить')),
              ),
            ],
          ),
        );
      },
    );
    // Отзыв 30: после любого закрытия диалога (крестик, тап вне, «Закрыть»)
    // убираем фокус и прячем IME — иначе клавиатура остаётся на главном экране.
    FocusManager.instance.primaryFocus?.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    _draft = ctl.text;
    ctl.dispose();
  }

  @override
  void initState() {
    super.initState();
    _loadPos();
    ScreenButtons.openFeedback = _open;
  }

  @override
  void dispose() {
    if (ScreenButtons.openFeedback == _open) ScreenButtons.openFeedback = null;
    super.dispose();
  }

  /// Единая кнопка «Кнопки на экране»: одна — работает сразу, несколько — раскрываются веером.
  Widget _screenButtons() {
    return ValueListenableBuilder<bool>(
      valueListenable: ScreenButtons.on,
      builder: (context, master, _) {
        if (!master) return const SizedBox.shrink();
        return AnimatedBuilder(
          animation: Listenable.merge([
            DemoMode.enabled,
            VoiceSettings.enabled,
            ScreenButtons.tabs,
            ScreenButtons.left,
            ScreenButtons.bottom,
            VoiceControl.instance.listening,
          ]),
          builder: (context, _) {
            final listening = VoiceControl.instance.listening.value;
            final items = <FanItem>[
              if (DemoMode.enabled.value)
                FanItem(
                    child: const Icon(Icons.rate_review_outlined), label: tr('Отзыв'), onSelect: _open),
              if (VoiceSettings.enabled.value)
                FanItem(
                  child: Icon(listening ? Icons.mic : Icons.mic_none),
                  label: tr('Голосовое управление'),
                  active: listening,
                  onSelect: () => ScreenButtons.voiceTap?.call(),
                ),
              for (final id in ScreenButtons.visibleTabs)
                FanItem(
                  child: Icon(homeTabSpecs[id]!.icon),
                  label: tr(homeTabSpecs[id]!.label),
                  onSelect: () => ScreenButtons.openTab?.call(id),
                ),
            ];
            if (items.isEmpty) return const SizedBox.shrink();
            final single = items.length == 1;
            final left = ScreenButtons.left.value;
            final size = MediaQuery.sizeOf(context);
            final base = _sbPos ??
                Offset(size.width - 80, size.height - ScreenButtons.bottom.value - 80);
            return Positioned(
              left: base.dx.clamp(4.0, math.max(4.0, size.width - 80)),
              top: base.dy.clamp(4.0, math.max(4.0, size.height - 80)),
              child: GestureDetector(
                onPanStart: (_) {
                  _sbPos ??= base;
                },
                onPanUpdate: (d) {
                  final cur = _sbPos ?? base;
                  setState(() {
                    _sbPos = Offset(
                      (cur.dx + d.delta.dx)
                          .clamp(4.0, math.max(4.0, size.width - 80)),
                      (cur.dy + d.delta.dy)
                          .clamp(4.0, math.max(4.0, size.height - 80)),
                    );
                  });
                },
                onPanEnd: (_) {
                  final p = _sbPos;
                  if (p != null) {
                    DemoMode._put(_kSbPos, '${p.dx.round()},${p.dy.round()}');
                  }
                },
                child: Material(
                color: Colors.transparent,
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: left ? CrossAxisAlignment.start : CrossAxisAlignment.end, children: [
                  if (listening)
                    ValueListenableBuilder<String>(
                      valueListenable: VoiceControl.instance.heard,
                      builder: (_, t, __) => Container(
                        constraints: const BoxConstraints(maxWidth: 240),
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(12)),
                        child: Text(t.isEmpty ? tr('Говорите…') : t, style: const TextStyle(color: Colors.white)),
                      ),
                    ),
                  // Тень под кнопкой: она читается на любом фоне.
                  DecoratedBox(
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [BoxShadow(color: Color(0x99000000), blurRadius: 22, spreadRadius: 4)],
                    ),
                    child: single
                        ? GlassCircleButton(
                            icon: BoldIcon((items.first.child as Icon).icon!),
                            color: listening ? Colors.redAccent.withValues(alpha: 0.55) : null,
                            onTap: items.first.onSelect,
                          )
                        : FanButton(
                            navigatorKey: widget.navigatorKey,
                            mirror: left,
                            icon: const GlassCircleButton(icon: BoldIcon(Icons.apps)),
                            items: items,
                          ),
                  ),
                ]),
              ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      Positioned.fill(child: VoiceOverlay(navigatorKey: widget.navigatorKey, child: widget.child)),
      _screenButtons(),
      AnimatedBuilder(
        animation: Listenable.merge([DemoMode.enabled, ScreenButtons.on]),
        builder: (context, _) {
          // Кнопка отзыва видна при включённом «Режиме Демо» (режим разработчика не нужен).
          // При включённых «Кнопках на экране» она живёт в общем веере.
          if (!DemoMode.enabled.value || ScreenButtons.on.value) return const SizedBox.shrink();
          final size = MediaQuery.sizeOf(context);
          // Отзыв владельца 26.11: кнопку можно утащить в любое место экрана
          // (она перекрывает контент), позиция запоминается между запусками.
          // Отзыв 19: сохранённая позиция могла остаться от более широкого окна —
          // прижимаем её к текущим границам, а у правого края примагничиваем.
          var pos = _pos ?? Offset(size.width - 64, 140);
          if (_pos != null) {
            final maxX = math.max(0.0, size.width - 56);
            final maxY = math.max(0.0, size.height - 56);
            final x = pos.dx.clamp(0.0, maxX);
            if (x > size.width - 110) {
              pos = Offset(math.max(0.0, size.width - 64), pos.dy.clamp(0.0, maxY));
            } else {
              pos = Offset(x, pos.dy.clamp(0.0, maxY));
            }
          }
          return Positioned(
            left: pos.dx,
            top: pos.dy,
            child: Material(
              color: Colors.transparent,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (d) => setState(() {
                  final p = _pos ?? Offset(size.width - 64, 140);
                  _pos = Offset(
                    (p.dx + d.delta.dx).clamp(0.0, math.max(0.0, size.width - 56)),
                    (p.dy + d.delta.dy).clamp(0.0, math.max(0.0, size.height - 56)),
                  );
                }),
                onPanEnd: (_) {
                  if (_pos != null) {
                    // Магнит к правому краю: кнопка отзывов всегда привязана к нему.
                    if (_pos!.dx > size.width - 110) {
                      _pos = Offset(math.max(0.0, size.width - 64), _pos!.dy);
                    }
                    _savePos(_pos!);
                    setState(() {});
                  }
                },
                // круглая, как кнопка «назад» (48 px); без tooltip — здесь нет Overlay
                child: GlassCircleButton(
                  icon: const BoldIcon(Icons.rate_review_outlined),
                  onTap: _open,
                ),
              ),
            ),
          );
        },
      ),
    ]);
  }
}

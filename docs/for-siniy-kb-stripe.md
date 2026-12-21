# Nexus (Flutter, Android): белая полоса и красная кромка при клавиатуре — код для разбора

Приложение: Flutter (Dart), Android. Пользователь включает **полноэкранный режим**
(`FullscreenMode`, immersiveSticky). По его наблюдениям:
- в диалоге «Отзыв о приложении» при выезде клавиатуры появляется широкая
  белая горизонтальная полоса на всю ширину (у верха диалога); за диалогом и
  над клавиатурой — тёмно-красный градиент фона;
- после закрытия диалога клавиатура оставалась на главном экране, а белая
  полоса «плавала» по сетке плиток; внизу над клавиатурой — толстая красная
  полоса цвета темы;
- без клавиатуры всё нормально.

Ранее уже сделано и **не помогло**:
1) `android:windowBackground` тёмный `#0B0D10` в `values` и `values-night`;
   статус/навбар прозрачные; `windowLightStatusBar` не форсится;
2) `windowSoftInputMode="adjustResize"`;
3) в `didChangeMetrics` при полноэкранном режиме заново зовём
   `SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky)`
   (сразу, через 350 и 650 мс);
4) в диалоге отзыва при закрытии снимаем фокус и зовём
   `SystemChannels.textInput.invokeMethod('TextInput.hide')` (клавиатура
   теперь закрывается, но полоса осталась);
5) в `MaterialApp.builder` при fullscreen обнуляем `MediaQuery.padding` и
   `viewPadding` (top/bottom), `systemNavigationBarContrastEnforced: false`.

Вопрос: откуда белая полоса и красная кромка и что поменять? Важно: это
Flutter, не Compose. Ниже — весь относящийся код.

---

## 1. main(): стартовая настройка

```dart
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  ...
  runApp(...);
}
```

## 2. main.dart — didChangeMetrics (в _ShootingAppState with WidgetsBindingObserver)

```dart
@override
void didChangeMetrics() {
  super.didChangeMetrics();
  if (!FullscreenMode.active.value) return;
  unawaited(FullscreenMode.reapply());
  unawaited(Future<void>.delayed(const Duration(milliseconds: 350), FullscreenMode.reapply));
  unawaited(Future<void>.delayed(const Duration(milliseconds: 650), FullscreenMode.reapply));
}
```

## 3. lib/services/fullscreen_mode.dart

```dart
class FullscreenMode {
  static const _key = 'fullscreen_mode';
  static final ValueNotifier<bool> active = ValueNotifier<bool>(false);

  static Future<void> reapply() async {
    if (!active.value || kIsWeb) return;
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } catch (_) {}
  }

  static Future<void> apply(bool on) async {
    if (kIsWeb) { await web.applyWebFullscreen(on); return; }
    try {
      await SystemChrome.setEnabledSystemUIMode(
          on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
    } catch (_) {}
    active.value = on;
  }
}
```

## 4. main.dart — MaterialApp.builder (порядок обёрток)

```dart
theme: AppTheme.light(...), darkTheme: AppTheme.dark(...), themeMode: themeMode,
builder: (context, child) => RepaintBoundary(
  key: DiagnosticMode.boundaryKey,
  child: Selector<PersonalizationViewModel, double>(
    selector: (_, vm) => vm.fontScale,
    builder: (ctx, user, _) {
      final mqRaw = MediaQuery.of(ctx);
      return ValueListenableBuilder<bool>(
        valueListenable: FullscreenMode.active,
        builder: (ctx, fullscreen, __) {
          final mq = fullscreen && !kIsWeb
              ? mqRaw.copyWith(
                  padding: mqRaw.padding.copyWith(top: 0, bottom: 0),
                  viewPadding: mqRaw.viewPadding.copyWith(top: 0, bottom: 0))
              : mqRaw;
          final system = mq.textScaler.scale(100) / 100;
          return MediaQuery(
            data: mq.copyWith(textScaler: TextScaler.linear((system * user).clamp(0.8, 1.8).toDouble())),
            child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: (Theme.of(ctx).brightness == Brightness.dark
                      ? SystemUiOverlayStyle.light
                      : SystemUiOverlayStyle.dark)
                  .copyWith(
                      statusBarColor: Colors.transparent,
                      systemStatusBarContrastEnforced: false,
                      systemNavigationBarColor: Colors.transparent,
                      systemNavigationBarContrastEnforced: false),
              child: AppLockGate(
                db: widget.db,
                child: DemoFeedbackOverlay(
                  navigatorKey: navigatorKey,
                  child: LayoutBuilder(
                    builder: (ctx, box) => box.maxWidth <= 1100
                        ? (child ?? const SizedBox.shrink())
                        : ColoredBox(
                            color: Theme.of(ctx).scaffoldBackgroundColor,
                            child: Stack(fit: StackFit.expand, children: [
                              ValueListenableBuilder<int>(
                                valueListenable: EconomyMode.revision,
                                builder: (_, __, ___) => EconomyMode.on
                                    ? const SizedBox.shrink()
                                    : ValueListenableBuilder<String>(
                                        valueListenable: AppBackdrop.active,
                                        builder: (_, kind, __) => Wallpaper(kind: kind),
                                      ),
                              ),
                              Center(child: ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 1100),
                                  child: child ?? const SizedBox.shrink())),
                            ]),
                          ),
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
  ),
),
```

`AppTheme.dark/light`:
```dart
final appBg = background ?? cs.surface;
scaffoldBackgroundColor: background ?? cs.surface,
```
`background` — выбранный пользователем цвет фона (персонализация). В тёмной
теме он тёмный (не белый).

## 5. lib/widgets/app_backdrop.dart (фон экранов)

```dart
Widget _body(BuildContext context, double w) {
  if (EconomyMode.on) {
    return Stack(fit: StackFit.expand, children: [ColoredBox(color: Theme.of(context).scaffoldBackgroundColor), widget.child]);
  }
  return Stack(fit: StackFit.expand, children: [
    Positioned.fill(
      child: OverflowBox(
        minWidth: w, maxWidth: w,
        child: SizedBox(width: w, child: Wallpaper(kind: widget.kind)),
      ),
    ),
    widget.child,
  ]);
}
```
`Wallpaper` (lib/theme/wallpaper.dart) — `Stack(fit: StackFit.expand, children: [Image.asset('$name.jpg', fit: BoxFit.cover, gaplessPlayback: true, ...), Opacity(opacity: blur, child: Image.asset('${name}_b.jpg', fit: BoxFit.cover, ...)), ...])`.
`kind`: home | messenger | settings | ai | champions и др. (берётся фон 1440×2560).

## 6. Диалог отзыва — lib/services/demo_mode.dart, DemoFeedbackOverlay._open()

```dart
Future<void> _open() async {
  final ctx = widget.navigatorKey.currentContext;
  if (ctx == null) return;
  final page = DemoMode.currentPage();
  var screen = DemoMode.screenSnapshot();
  final shot = await DiagnosticMode.capturePng();
  if (!ctx.mounted) return;
  final ctl = TextEditingController(text: _draft);
  await showGlassDialog<void>(
    context: ctx,
    builder: (dctx) {
      ...
      return StatefulBuilder(
        builder: (dctx, setS) => AlertDialog(
          title: Text(tr('Отзыв о приложении')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(...),
              TextField(controller: ctl, autofocus: true, minLines: 4, maxLines: 8, maxLength: 4000, ...),
              CheckboxListTile(...), ...
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () {
                FocusScope.of(dctx).unfocus();
                SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
                Navigator.pop(dctx);
              },
              child: Text(tr('Закрыть'))),
            FilledButton(onPressed: busy ? null : () async {
              ... final err = await DemoMode.send(body, page);
              if (err == null) {
                ctl.clear();
                FocusScope.of(dctx).unfocus();
                await Future<void>.delayed(const Duration(milliseconds: 180));
                if (!dctx.mounted) return;
                Navigator.pop(dctx);
              } else { setS(() { busy = false; error = err; }); }
            }, child: Text(tr('Отправить'))),
          ],
        ),
      );
    },
  );
  FocusManager.instance.primaryFocus?.unfocus();
  SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
  _draft = ctl.text;
  ctl.dispose();
}
```

`showGlassDialog` (lib/widgets/glass_route.dart):
```dart
Future<T?> showGlassDialog<T>({required BuildContext context, required WidgetBuilder builder,
    bool barrierDismissible = true, Color? barrierColor, bool useSafeArea = true,
    bool useRootNavigator = true, RouteSettings? routeSettings}) =>
  showDialog<T>(context: context, barrierDismissible: barrierDismissible,
    barrierColor: barrierColor, useSafeArea: useSafeArea, useRootNavigator: useRootNavigator,
    routeSettings: routeSettings,
    builder: (ctx) => GlassBlur(child: builder(ctx)));
```
`GlassBlur` — обёртка с BackdropFilter/размытием (стеклянный стиль).

## 7. Android: манифест, темы, MainActivity

AndroidManifest.xml:
```xml
<activity android:name=".MainActivity" android:theme="@style/LaunchTheme"
          android:windowSoftInputMode="adjustResize">
  <meta-data android:name="io.flutter.embedding.android.NormalTheme"
             android:resource="@style/NormalTheme"/>
  ...
</activity>
```

res/values/styles.xml (и values-night/styles.xml — то же):
```xml
<color name="nexus_window_background">#0B0D10</color>
<style name="LaunchTheme" parent="@android:style/Theme.Black.NoTitleBar">
  <item name="android:windowBackground">@drawable/launch_background</item>
</style>
<style name="NormalTheme" parent="@android:style/Theme.Black.NoTitleBar">
  <item name="android:windowBackground">@color/nexus_window_background</item>
  <item name="android:statusBarColor">@android:color/transparent</item>
  <item name="android:navigationBarColor">@android:color/transparent</item>
</style>
```

MainActivity.kt (каналы):
```kotlin
MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nexus/secure")
  .setMethodCallHandler { call, result -> ... setSecure(...) ... }
MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nexus/soft_input")
  .setMethodCallHandler { call, result ->
    when (call.method) {
      "setMode" -> {
        val nothing = call.argument<String>("mode") == "nothing"
        window.setSoftInputMode(
          if (nothing) WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING
          else WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
        result.success(true)
      }
      else -> result.notImplemented()
    }
  }
```
(`nexus/soft_input` используется только 3D-вьюером на время его экрана.)

## 8. Что ещё известно

- На главном экране сетка плиток (3+3+3+1), фон — `AppBackdrop(kind: 'home')`.
- `Scaffold.resizeToAvoidBottomInset` нигде явно не выключался (по умолчанию true).
- Клавиатура в отзыве — `TextField(autofocus: true)` внутри `AlertDialog` → `showDialog` (Dialog сам учитывает `MediaQuery.viewInsets`).
- `DiagnosticMode.capturePng()` перед открытием диалога снимает скриншот через RepaintBoundary (в отзыв уходит PNG).
- Телефон: Android, системная тёмная тема, портрет 411×914 (dpr 2.63), ВКЛЮЧЁН полноэкранный режим (immersiveSticky).

import 'glass.dart';
import 'backdrop_tint.dart';
import 'app_transitions.dart';
import 'package:flutter/material.dart';

import '../logic/contrast.dart';

/// Единая визуальная тема приложения — светлая и тёмная.
///
/// Появилась по запросу пользователя ("хорошо бы стили добавить, а то
/// как-то очень просто"): раньше на всё приложение был один
/// `ThemeData(colorSchemeSeed: Color(0xFF37474F))`, из-за чего экраны
/// выглядели как голая заготовка Material.
///
/// **Не путать с персонализацией цвета мишени.** Цвета самой мишени
/// (бумага, яблоко, кольца, пробоины) живут в `TargetColorScheme` /
/// `PersonalizationViewModel` и настраиваются пользователем отдельно
/// (часть A логики-спека, раздел 9 ТЗ). Здесь — только цвета интерфейса
/// вокруг мишени. Связывать их намеренно НЕ надо: стрелок подбирает
/// цвета мишени под свою видимость, а не под тему приложения.
///
/// Палитра: графитово-синий (спокойный "технический" цвет приборов и
/// оружейной стали) как основной + янтарный акцент для результатов и
/// активных состояний. Янтарь выбран не случайно — это же семейство,
/// что и золотой цвет выбранной пробоины на мишени, так что акцент
/// интерфейса и акцент мишени читаются как одна система.
///
/// **О совместимости с версиями Flutter.** Подтемы, которые в новых
/// версиях Flutter переименованы из `XTheme` в `XThemeData`
/// (`cardTheme`, `appBarTheme`, `dialogTheme`, `inputDecorationTheme`),
/// здесь НЕ конструируются напрямую по имени класса, а получаются через
/// `base.<подтема>.copyWith(...)`. `copyWith` возвращает тот же тип,
/// который ожидает `ThemeData` этой конкретной версии SDK, поэтому файл
/// собирается и до, и после переименования. Проект сейчас на Dart 3.11 /
/// Flutter 3.38, но правило дешёвое и стоит того.
class AppTheme {
  const AppTheme._();

  /// Радиус скругления карточек и крупных поверхностей.
  static const double radiusLarge = 16;

  /// Радиус кнопок, полей ввода, чипов.
  static const double radiusMedium = 12;

  static const Color _slate = Color(0xFF2C4A63);
  static const Color _amber = Color(0xFFC98A15);

  static ThemeData light(
          {Color? background, Color? buttonColor, Color? buttonTextColor}) =>
      _build(_scheme(Brightness.light),
          background: background,
          buttonColor: buttonColor,
          buttonTextColor: buttonTextColor);

  /// Фон по умолчанию — чистый чёрный (#000000), а не `cs.surface`: на
  /// OLED-экранах чёрный пиксель не светится вообще, экономит заряд
  /// (запрос пользователя — рабочий фон приложения по умолчанию). Любой
  /// пресет пользователя (`background`) всё равно переопределяет его.
  static ThemeData dark(
          {Color? background, Color? buttonColor, Color? buttonTextColor}) =>
      _build(_scheme(Brightness.dark),
          background: background ?? Colors.black,
          buttonColor: buttonColor,
          buttonTextColor: buttonTextColor);

  static ColorScheme _scheme(Brightness brightness) => BackdropTint.tintScheme(_baseScheme(brightness));

  static ColorScheme _baseScheme(Brightness brightness) {
    final base =
        ColorScheme.fromSeed(seedColor: _slate, brightness: brightness);
    if (brightness == Brightness.light) {
      return base.copyWith(
        primary: _slate,
        onPrimary: const Color(0xFFFFFFFF),
        primaryContainer: const Color(0xFFD6E4F2),
        onPrimaryContainer: const Color(0xFF11283C),
        // Янтарь на светлом фоне берём затемнённый — светлый янтарь на
        // белом не проходит по контрасту для текста.
        secondary: const Color(0xFF8A5D0B),
        onSecondary: const Color(0xFFFFFFFF),
        secondaryContainer: const Color(0xFFFBE6BC),
        onSecondaryContainer: const Color(0xFF2C1D00),
        tertiary: const Color(0xFF4B6650),
        onTertiary: const Color(0xFFFFFFFF),
        surface: const Color(0xFFF6F8FA),
        onSurface: const Color(0xFF161B20),
        surfaceContainerLowest: const Color(0xFFFFFFFF),
        surfaceContainerLow: const Color(0xFFF1F4F7),
        surfaceContainer: const Color(0xFFEBEFF4),
        surfaceContainerHigh: const Color(0xFFE4EAF0),
        surfaceContainerHighest: const Color(0xFFDDE4EB),
        onSurfaceVariant: const Color(0xFF525C66),
        outline: const Color(0xFF8994A0),
        outlineVariant: const Color(0xFFD2DAE2),
        error: const Color(0xFFB3261E),
        onError: const Color(0xFFFFFFFF),
      );
    }
    return base.copyWith(
      primary: const Color(0xFF9CC5E8),
      onPrimary: const Color(0xFF0A2437),
      primaryContainer: const Color(0xFF23405A),
      onPrimaryContainer: const Color(0xFFD6E4F2),
      secondary: _amberLight,
      onSecondary: const Color(0xFF2C1D00),
      secondaryContainer: const Color(0xFF503A06),
      onSecondaryContainer: const Color(0xFFFBE6BC),
      tertiary: const Color(0xFFAFCBB3),
      onTertiary: const Color(0xFF1B3421),
      surface: const Color(0xFF11161B),
      onSurface: const Color(0xFFE1E7ED),
      surfaceContainerLowest: const Color(0xFF0B0F13),
      surfaceContainerLow: const Color(0xFF161C22),
      surfaceContainer: const Color(0xFF1B222A),
      surfaceContainerHigh: const Color(0xFF232C35),
      surfaceContainerHighest: const Color(0xFF2C3640),
      onSurfaceVariant: const Color(0xFFA7B2BD),
      outline: const Color(0xFF6A747F),
      outlineVariant: const Color(0xFF39424C),
      error: const Color(0xFFF2B8B5),
      onError: const Color(0xFF601410),
    );
  }

  static const Color _amberLight = Color(0xFFE5BE68);

  /// Акцентный янтарь для крупных числовых показателей — на светлой теме
  /// затемнённый (иначе не читается), на тёмной осветлённый.
  static Color accentFor(ColorScheme cs) =>
      cs.brightness == Brightness.light ? _amber : _amberLight;

  /// `background`/`buttonColor`/`buttonTextColor` — персонализация
  /// пользователя (`PersonalizationViewModel.appBackgroundColor` и т.п.,
  /// решение пользователя: "в настройках цвета мало"), `null` — цвет по
  /// умолчанию из палитры выше, ничем не переопределён.
  static ThemeData _build(ColorScheme cs,
      {Color? background, Color? buttonColor, Color? buttonTextColor}) {
    final base = ThemeData(colorScheme: cs, fontFamily: 'Roboto'); // вшитый шрифт: см. pubspec
    final t = base.textTheme;

    // Табличные цифры — чтобы результаты (10.9 / 9.4 / 109.0) не
    // "прыгали" по ширине при обновлении и колонки чисел выравнивались.
    const tabular = [FontFeature.tabularFigures()];

    final textTheme = t.copyWith(
      displaySmall: t.displaySmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.8,
        fontFeatures: tabular,
      ),
      headlineMedium: t.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        fontFeatures: tabular,
      ),
      headlineSmall: t.headlineSmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
        fontFeatures: tabular,
      ),
      titleLarge: t.titleLarge
          ?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.2),
      titleMedium: t.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      titleSmall: t.titleSmall?.copyWith(fontWeight: FontWeight.w600),
      labelLarge: t.labelLarge
          ?.copyWith(fontWeight: FontWeight.w600, letterSpacing: 0.1),
      labelSmall: t.labelSmall?.copyWith(letterSpacing: 0.4),
      bodyMedium: t.bodyMedium?.copyWith(height: 1.35),
      bodySmall: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.3),
    );

    // Читаемость кнопок при любых цветах (готовые и свои пресеты):
    //  * текст на залитой кнопке — контраст с её цветом ≥ 4.5;
    //  * контурные/текстовые кнопки лежат на ФОНЕ приложения, а не на цвете
    //    кнопки — их текст не может быть «цветом текста на кнопке» (белый на
    //    светлом фоне), берём цвет кнопки, если он читается на фоне, иначе
    //    обычный цвет текста.
    final appBg = background ?? cs.surface;
    final filledBg = buttonColor ?? cs.primary;
    // В режиме «стекло» кнопка полупрозрачная: текст считаем по её цвету на фоне, а не по чистому цвету кнопки.
    final filledEff = GlassTheme.enabled
        ? Color.alphaBlend(filledBg.withValues(alpha: GlassTheme.buttonAlpha < 0.55 ? 0.55 : GlassTheme.buttonAlpha), appBg)
        : filledBg;
    final filledFg = readableOn(filledEff, buttonTextColor ?? cs.onPrimary);
    final linkFg =
        readableOn(appBg, buttonColor ?? cs.primary, fallback: cs.onSurface);

    return base.copyWith(
      textTheme: textTheme,
      scaffoldBackgroundColor: background ?? cs.surface,
      // Отзыв 33: выделение текста и «ухватки» были цвета темы и пропадали
      // при похожей теме — берём цвет текста (контрастен фону) и полупрозрачный.
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: cs.primary,
        selectionColor: cs.onSurface.withValues(alpha: 0.30),
        selectionHandleColor: cs.onSurface,
      ),
      splashFactory: InkSparkle.splashFactory,
      visualDensity: VisualDensity.standard,
      appBarTheme: base.appBarTheme.copyWith(
        backgroundColor: background ?? cs.surface,
        foregroundColor: cs.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle:
            textTheme.titleLarge?.copyWith(fontSize: 20, color: cs.onSurface),
        // Тонкая линия под шапкой вместо тени — тень на плоской теме
        // выглядит грязно, а граница нужна, иначе шапка сливается со
        // списком под ней.
        shape: Border(bottom: BorderSide(color: cs.outlineVariant, width: 1)),
      ),
      cardTheme: base.cardTheme.copyWith(
        // В светлой теме карточка светлее фона (белая на сером), в
        // тёмной — наоборот, чуть светлее почти чёрного фона. Один и тот
        // же токен для обеих тем дал бы в тёмной карточку ТЕМНЕЕ фона,
        // то есть провал вместо приподнятости.
        color: cs.brightness == Brightness.light
            ? cs.surfaceContainerLowest
            : cs.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusLarge),
          side: BorderSide(color: cs.outlineVariant),
        ),
      ),
      // Режим «стекло»: окна полупрозрачные (размытие за ними — в glass_route.dart), чуть мутнее плиток.
      popupMenuTheme: GlassTheme.enabled
          ? base.popupMenuTheme.copyWith(color: cs.surfaceContainerLow, surfaceTintColor: Colors.transparent)
          : base.popupMenuTheme,
      dialogTheme: base.dialogTheme.copyWith(
        // Отзыв 13: окна не должны быть полупрозрачными — читать невозможно.
        backgroundColor: cs.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusLarge + 4)),
        titleTextStyle: textTheme.titleLarge?.copyWith(color: cs.onSurface),
      ),
      inputDecorationTheme: base.inputDecorationTheme.copyWith(
        filled: true,
        fillColor: cs.surfaceContainerLow,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMedium),
          borderSide: BorderSide(color: cs.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMedium),
          borderSide: BorderSide(color: cs.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMedium),
          borderSide: BorderSide(color: cs.primary, width: 1.6),
        ),
        labelStyle: TextStyle(color: cs.onSurfaceVariant),
      ),
      // Веб на iPhone: пока идёт анимация перехода между экранами, касания
      // попадают мимо кнопок («сенсор тупит, пока страница не загрузится»).
      // Переходы между экранами настраиваются (AnimSettings, «Внешний вид»).
      pageTransitionsTheme: PageTransitionsTheme(builders: {
        for (final p in TargetPlatform.values) p: const AppTransitions(),
      }),
      navigationBarTheme: NavigationBarThemeData(
        height: 72,
        backgroundColor: cs.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        indicatorColor: cs.primaryContainer,
        indicatorShape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMedium)),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? cs.onSurface : cs.onSurfaceVariant,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 24,
            color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
          );
        }),
      ),
      filledButtonTheme:
          FilledButtonThemeData(style: _buttonStyle(buttonColor, filledFg)),
      elevatedButtonTheme:
          ElevatedButtonThemeData(style: _buttonStyle(buttonColor, filledFg)),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: _buttonStyle(null, linkFg).copyWith(
          side: WidgetStatePropertyAll(BorderSide(color: cs.outline)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: linkFg,
          minimumSize: const Size(0, 40),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radiusMedium)),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: GlassTheme.enabled ? filledBg.withValues(alpha: (GlassTheme.buttonAlpha + 0.25).clamp(0.3, 0.95).toDouble()) : filledBg,
        foregroundColor: filledFg,
        elevation: 2,
        highlightElevation: 4,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusLarge)),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: cs.onSurfaceVariant,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        titleTextStyle:
            textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500),
        subtitleTextStyle: textTheme.bodySmall,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMedium)),
      ),
      dividerTheme: DividerThemeData(
        color: cs.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: cs.surfaceContainer,
        side: BorderSide(color: cs.outlineVariant),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMedium)),
        labelStyle: textTheme.labelLarge,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: cs.inverseSurface,
        contentTextStyle:
            textTheme.bodyMedium?.copyWith(color: cs.onInverseSurface),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMedium)),
      ),
      bottomSheetTheme: base.bottomSheetTheme.copyWith(
        // Отзыв 13: окна не должны быть полупрозрачными — читать невозможно.
        backgroundColor: cs.surfaceContainerLow,
        modalBackgroundColor: GlassTheme.enabled ? cs.surfaceContainerLow.withValues(alpha: GlassTheme.windowAlpha) : null,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: const RoundedRectangleBorder(
          borderRadius:
              BorderRadius.vertical(top: Radius.circular(radiusLarge + 4)),
        ),
      ),
      sliderTheme: base.sliderTheme.copyWith(
        activeTrackColor: cs.primary,
        inactiveTrackColor: cs.surfaceContainerHighest,
        thumbColor: cs.primary,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: cs.primary,
        linearTrackColor: cs.surfaceContainerHighest,
      ),
    );
  }

  /// `color`/`textColor` — переопределение из настроек пользователя;
  /// `null` — оставить цвет по умолчанию (тема сама решает через
  /// `ColorScheme`, `color`/`textColor` здесь ничего не трогают).
  static ButtonStyle _buttonStyle([Color? color, Color? textColor]) {
    final glass = GlassTheme.enabled;
    return ButtonStyle(
      // Режим «стекло»: кнопка прозрачная, заливка и размытие рисуются фоном-построителем.
      backgroundColor: glass ? const WidgetStatePropertyAll(Colors.transparent) : (color == null ? null : WidgetStatePropertyAll(color)),
      shadowColor: glass ? const WidgetStatePropertyAll(Colors.transparent) : null,
      elevation: glass ? const WidgetStatePropertyAll(0) : null,
      backgroundBuilder: glass
          ? (context, states, child) => GlassFill(
                color: (color ?? Colors.white).withValues(
                    alpha: states.contains(WidgetState.disabled) ? 0.10 : (color == null ? 0.07 : (GlassTheme.buttonAlpha < 0.55 ? 0.55 : GlassTheme.buttonAlpha))),
                radius: radiusMedium,
                blur: 0,
                child: child,
              )
          : null,
      foregroundColor: textColor == null ? null : WidgetStatePropertyAll(textColor),
      minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 18)),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMedium)),
      ),
      textStyle: const WidgetStatePropertyAll(
        TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0.1),
      ),
    );
  }
}

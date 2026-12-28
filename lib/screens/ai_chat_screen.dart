import '../features/content/viewer/models_catalog_screen.dart';
import '../features/knowledge/screens/pdf_tools_screen.dart';
import '../features/content/viewer/step_viewer_screen.dart';
import '../services/drive_models_catalog.dart';
import '../core/module/module_gate.dart';
import '../services/modules_settings.dart';
import '../services/app_lock.dart';
import '../theme/backdrop_tint.dart';
import '../widgets/glass_route.dart';
import 'dart:async';
import '../logic/friendly_error.dart';
import '../logic/ai_space_summary.dart';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:uuid/uuid.dart';

import '../logic/ai_context.dart';
import '../services/ai_settings.dart';
import '../models/coach_note.dart';
import '../models/exercise.dart';
import '../models/series_spec.dart';
import '../models/shot.dart';
import '../models/target_face.dart';
import '../models/training_session.dart';
import '../services/chat_preferences.dart';
import '../services/coach_notes_repository.dart';
import '../services/feedback_service.dart';
import '../state/ai_chat_view_model.dart';
import '../services/chat_auth_service.dart';
import '../state/app_data_store.dart';
import '../widgets/ai_chart_view.dart';
import '../widgets/glass_pill.dart';
import '../widgets/raised_3d_button.dart';
import '../i18n/i18n.dart';
import '../voice/voice_control.dart';
import '../widgets/messenger_bubble.dart';
import '../widgets/voice_recording_indicator.dart';

/// Чат с ассистентом по результатам стрельбы.
///
/// Одна лента: графики и таблицы рисуются прямо в сообщениях. Отдельная
/// страница «Графики» была, но её убрали — её горизонтальный свайп
/// конфликтовал с листанием рабочего стола, а содержимое дублировало
/// то, что уже видно в переписке.
///
/// Экран открывается из трёх мест, и от места зависит `scope`, который
/// уходит модели: из настроек — общий разговор, с экрана мишени — вопрос
/// по идущей тренировке, из заметки к выстрелу — вопрос по выстрелу.
class AiChatScreen extends StatelessWidget {
  final AiScope scope;
  final TrainingSession? session;
  final Exercise? exercise;
  final TargetFace? face;
  final Shot? shot;

  /// Встроен ли чат в другой экран (страница рабочего стола).
  ///
  /// Тогда своей шапки у него быть не должно: заголовок и кнопки уже
  /// есть у рабочего стола, а вторая полоса сверху съедала бы место и
  /// путала — какая из них к чему относится.
  final bool embedded;

  /// Чат тренера (главный экран тренера, раздел 8 ТЗ) — вместо
  /// собственных тренировок тренера ассистенту отдаются тренировки
  /// ВЫБРАННОГО спортсмена ([sessionsOverride], уже сведённые к
  /// `TrainingSession` из RPC-ответов `CoachAccessService`), и
  /// разрешается предлагать заметку в дневник тренера (```note).
  final bool coachMode;
  final List<TrainingSession>? sessionsOverride;
  final String Function(TrainingSession)? exerciseNameOfOverride;

  /// Чьи данные в [sessionsOverride] (имя спортсмена); `null` — пользователя.
  final String? ownerLabel;

  /// Данные спортсменов тренера (общий ассистент видит всех).
  final List<AiAthleteData> athletes;

  /// Комментарии к выстрелам/сериям/сессии для режима тренера.
  final List<Map<String, dynamic>> comments;

  const AiChatScreen({
    super.key,
    this.scope = AiScope.general,
    this.session,
    this.exercise,
    this.face,
    this.shot,
    this.embedded = false,
    this.coachMode = false,
    this.sessionsOverride,
    this.exerciseNameOfOverride,
    this.ownerLabel,
    this.athletes = const [],
    this.comments = const [],
  });

  @override
  Widget build(BuildContext context) {
    final gate = DbModuleGate(context.read<AppDataStore>().db);
    // Встроенный чат в статистике/истории/тренере при выключенном модуле не
    // показывает заглушку, а просто исчезает: иначе посреди разбора стрельбы
    // появляется сообщение «модуль отключён» и выглядит как ошибка (отзыв
    // DeepSeek). Заглушка остаётся на собственных маршрутах ИИ.
    if (embedded && !gate.isEnabled(AppModule.assistant)) {
      return const SizedBox.shrink();
    }
    return ModuleGuard(
      module: AppModule.assistant,
      gate: gate,
      child: _content(context),
    );
  }

  Widget _content(BuildContext context) {
    final store = context.read<AppDataStore>();
    // Модель разговора живёт в корне приложения и переживает закрытие
    // экрана — здесь она не создаётся, а только берётся и настраивается
    // на текущий источник вопроса.
    final vm = context.read<AiChatViewModel>();
    vm.useContext(() => AiContext(
          scope: scope,
          session: session,
          exercise: exercise,
          face: face,
          shot: shot,
          allSessions: sessionsOverride ?? store.sessions,
          existingExercises: store.exercises,
          // Код в подпись обязательно: пользователь спрашивает
          // «а по упражнению 234», и это именно код, а не название.
          // Без него модель просто не находит, о чём речь.
          exerciseNameOf: exerciseNameOfOverride ??
              (s) => store.exerciseFor(s)?.label ?? tr('без упражнения'),
          coachMode: coachMode,
          ownerLabel: ownerLabel,
          athletes: athletes,
          comments: comments,
          // Решение владельца 11.12: из главного экрана ИИ видит все
          // пространства короткими строками; из тренировки — акцент на ней,
          // а про остальное честно сказано, что не загружено (токены).
          spaceNotes: scope == AiScope.general
              ? AiSpaceSummary.build(store.db)
              : const [
                  'other spaces (health, nutrition, plans) are not loaded in this '
                      'focused chat; if the question is about them, say so and ask '
                      'the user to open that section',
                ],
        ));
    return _AiChatBody(embedded: embedded, coachMode: coachMode);
  }
}

/// Ручной выбор модели чата (AiSettings.chatModelChoice): «Авто» (как
/// решают настройки ИИ), локальная (если скачана), любая из облачной
/// цепочки без перебора остальных.
class _ModelPickerButton extends StatefulWidget {
  final AiSettings settings;
  const _ModelPickerButton({required this.settings});

  @override
  State<_ModelPickerButton> createState() => _ModelPickerButtonState();
}

class _ModelPickerButtonState extends State<_ModelPickerButton> {
  String _shortLabel(String choice) {
    if (choice == 'auto') return tr('Авто');
    // Модель облака вида "vendor/name:free" — короткая часть после слэша.
    final short = choice.split('/').last.split(':').first;
    return short.length > 14 ? '${short.substring(0, 14)}…' : short;
  }

  Future<void> _open() async {
    final s = widget.settings;
    if (!mounted) return;
    final choice = await showGlassSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final current = s.chatModelChoice;
        final cs = Theme.of(ctx).colorScheme;
        Widget cardTile(String value, String title, String? subtitle, IconData ico) {
          final sel = current == value;
          return Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Material(
              color: sel
                  ? cs.primary.withValues(alpha: 0.14)
                  : cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => Navigator.of(ctx).pop(value),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(children: [
                    Icon(ico, size: 18, color: sel ? cs.primary : cs.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600, fontSize: 13)),
                            if (subtitle != null && subtitle.isNotEmpty)
                              Text(subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 11, color: cs.onSurfaceVariant)),
                          ]),
                    ),
                    if (sel) Icon(Icons.check_circle, size: 18, color: cs.primary),
                  ]),
                ),
              ),
            ),
          );
        }
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Icon(Icons.tune, size: 18, color: cs.primary),
                const SizedBox(width: 8),
                Text(tr('Модель ответа'),
                    style: Theme.of(ctx).textTheme.titleSmall),
              ]),
              const SizedBox(height: 10),
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  cardTile('auto', tr('Авто'), tr('Как решают настройки ИИ'),
                      Icons.auto_awesome),
                  if (s.models.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4, left: 2),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(tr('Модели в цепочке'),
                            style: Theme.of(ctx)
                                .textTheme
                                .labelSmall
                                ?.copyWith(color: cs.onSurfaceVariant)),
                      ),
                    ),
                    for (final m in s.models)
                      cardTile(m, _shortLabel(m), m, Icons.smart_toy_outlined),
                  ],
                ]),
              ),
            ]),
          ),
        );
      },
    );
    if (choice != null && choice != s.chatModelChoice) {
      setState(() => s.chatModelChoice = choice);
    }
  }

  @override
  Widget build(BuildContext context) {
    return GlassCircleButton(
      icon: const Icon(Icons.tune),
      tooltip: tr('Модель: {label}',
          {'label': _shortLabel(widget.settings.chatModelChoice)}),
      onTap: _open,
    );
  }
}

class _AiChatBody extends StatefulWidget {
  final bool embedded;
  final bool coachMode;

  const _AiChatBody({this.embedded = false, this.coachMode = false});

  @override
  State<_AiChatBody> createState() => _AiChatBodyState();
}

class _AiChatBodyState extends State<_AiChatBody> {
  final _input = TextEditingController();
  final _scroll = ScrollController();

  /// Фото к следующему вопросу — только пока «Модель ответа» (кнопка в
  /// шапке) реально умеет смотреть, см. `_visionAvailable`.
  Uint8List? _pendingImage;

  /// В поле ввода лежит распознанная голосом речь (отзыв 21): при отправке
  /// вопрос уйдёт модели с пояснением, что это расшифровка голоса.
  bool _voiceTranscript = false;

  // --- Голосовой ввод в композере (просьба владельца 23.11, п. 2). ---

  /// Идёт распознавание: композер заменён на панель записи.
  bool _listening = false;

  /// Секунды с начала распознавания — ведёт Timer самого экрана (требование B),
  /// а не виджет индикатора: там Timer'ов не заводят принципиально.
  Duration _voiceElapsed = Duration.zero;
  Timer? _voiceTimer;

  /// Счётчик сеансов: после отмены прослушанный listenOnce может всё ещё
  /// додумывать и вернуться с текстом — по несовпадению номера результат
  /// выбрасывается, а не попадает в поле уже после отмены.
  int _voiceGen = 0;

  /// Пользователь (или лимит 30 с) попросил остановиться: результат ещё
  /// может прийти и должен быть вставлен, поэтому это НЕ отмена.
  bool _voiceStopRequested = false;

  /// Максимум ~30 секунд на фразу (требование B): дольше системный
  /// распознаватель всё равно не держит, а экран не должен зависнуть
  /// в панели записи навсегда.
  static const _voiceMaxListen = Duration(seconds: 30);

  @override
  void dispose() {
    _voiceTimer?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Микрофон: запускает системное распознавание (speech_to_text, бесплатно;
  /// язык берётся из языка интерфейса — I18n.code, см. VoiceControl.listenOnce).
  Future<void> _startVoiceInput() async {
    if (_listening) return;
    final gen = ++_voiceGen;
    _voiceStopRequested = false;
    setState(() {
      _listening = true;
      _voiceElapsed = Duration.zero;
    });
    // Таймер на экране (требование B): тикает по секунде для индикатора
    // и следит за лимитом 30 с.
    _voiceTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (gen != _voiceGen || !mounted) {
        t.cancel();
        return;
      }
      setState(() => _voiceElapsed += const Duration(seconds: 1));
      if (!_voiceStopRequested && _voiceElapsed >= _voiceMaxListen) {
        // Лимит: не отмена (попросить «не вставлять» некто не просил) —
        // останавливаем как обычный стоп: что услышано, то вставится.
        _voiceStopRequested = true;
        unawaited(VoiceControl.instance.stop());
      }
    });
    final String? recognized;
    try {
      recognized = await VoiceControl.instance
          .listenOnce(listenFor: _voiceMaxListen, global: false);
    } finally {
      _voiceTimer?.cancel();
      _voiceTimer = null;
    }
    // Отмена (крестик) или экран закрыт — результат выбрасываем.
    if (gen != _voiceGen || !mounted) return;
    setState(() => _listening = false);
    final text = recognized?.trim() ?? '';
    if (text.isEmpty) {
      // listenOnce возвращает null и без микрофона, и без разрешения, и при
      // тишине — одна понятная подсказка вместо трёх разных (ошибки
      // различить со стороны нельзя, см. требование C).
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('Не удалось распознать речь'))));
      return;
    }
    // Вставляем в поле ввода, НЕ отправляя автоматически (требование A);
    // курсор — в конец, чтобы можно было сразу дописать руками.
    final already = _input.text;
    final merged = already.isEmpty ? text : '$already $text';
    _input.value = TextEditingValue(
      text: merged,
      selection: TextSelection.collapsed(offset: merged.length),
    );
    // отзыв 21: помечаем, что в поле — расшифровка голоса
    setState(() => _voiceTranscript = true);
  }

  /// Тап по индикатору записи: остановить, но то, что уже услышано,
  /// вставить в поле (как у голосовых в мессенджере).
  void _stopVoiceTap() {
    if (!_listening) return;
    _voiceStopRequested = true;
    unawaited(VoiceControl.instance.stop());
  }

  /// Крестик: отменить совсем — текст в поле не попадает.
  void _cancelVoiceInput() {
    _voiceGen++; // результат текущего listenOnce станет неактуальным
    _voiceStopRequested = true;
    _voiceTimer?.cancel();
    _voiceTimer = null;
    if (mounted) setState(() => _listening = false);
    unawaited(VoiceControl.instance.stop());
  }

  void _send(AiChatViewModel vm, {String? forceFormat}) {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    final image = _pendingImage;
    final fromVoice = _voiceTranscript;
    setState(() {
      _pendingImage = null;
      _voiceTranscript = false;
    });
    vm
        .send(forceFormat == null ? text : '$text ($forceFormat)',
            image: image, voice: fromVoice)
        .then((_) => _scrollToEnd());
    _scrollToEnd();
  }

  /// Долгое нажатие на отправку — явно попросить формат ответа, а не
  /// надеяться, что модель сама угадает его по тексту вопроса (решение
  /// пользователя, пункт 10 списка правок).
  Future<void> _pickFormat(AiChatViewModel vm) async {
    if (_input.text.trim().isEmpty) return;
    final format = await showGlassSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.show_chart),
            title: Text(tr('Ответить графиком')),
            onTap: () => Navigator.of(ctx).pop('ответь графиком'),
          ),
          ListTile(
            leading: const Icon(Icons.pie_chart_outline),
            title: Text(tr('Ответить круговой диаграммой')),
            onTap: () =>
                Navigator.of(ctx).pop('ответь круговой диаграммой (pie)'),
          ),
          ListTile(
            leading: const Icon(Icons.table_chart_outlined),
            title: Text(tr('Ответить таблицей')),
            onTap: () => Navigator.of(ctx).pop('ответь таблицей'),
          ),
        ]),
      ),
    );
    if (format != null && mounted) _send(vm, forceFormat: format);
  }

  /// `true` — активная модель (AiSettings.chatModelChoice) точно умеет
  /// смотреть на фото: либо явно выбрана скачанная локальная модель со
  /// зрением, либо выбрана конкретная облачная (доверяем выбору — для
  /// облака заранее неизвестно, поддерживает ли модель картинки). При
  /// «Авто» — нет: ответит могла и текстовая модель, фото потеряется зря.
  Future<bool> _visionAvailable(AiSettings s) async {
    final choice = s.chatModelChoice;
    return choice != 'auto' && choice != 'local';
  }

  Future<void> _attachImage(AiSettings s) async {
    if (!await _visionAvailable(s)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr(
              'Сначала выберите модель со зрением — кнопка ⚙ рядом с «Очистить»')),
        ));
      }
      return;
    }
    final xfile = await AppLock.external(() => ImagePicker().pickImage(
        source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85));
    if (xfile == null || !mounted) return;
    setState(() => _pendingImage =
        null); // сброс, пока читаем — не путать со старым превью при ошибке
    final bytes = await xfile.readAsBytes();
    if (mounted) setState(() => _pendingImage = bytes);
  }

  /// Поиск в интернете: вопрос уходит в Google Search через Gemini, ответ
  /// с источниками приходит прямо в чат. Без ключа Gemini (бесплатный, из
  /// aistudio.google.com — вставляется в настройках ИИ) предлагаем хотя бы
  /// открыть поиск в браузере телефона.
  Future<void> _searchWeb() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    final vm = context.read<AiChatViewModel>();
    // Серверный поиск (Tavily) работает без своего ключа: закрытый диалог
    // показываем только когда не вошли в мессенджер и своего ключа тоже нет.
    final signedIn = ChatAuthService(context.read<AppDataStore>().db).isSignedIn;
    if (vm.service.settings.geminiKey.isEmpty && !signedIn) {
      final openBrowser = await showGlassDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Поиск в интернете')),
          content: Text(tr(
              'Чтобы ответ приходил прямо сюда, вставьте бесплатный ключ Google Gemini: Настройки → ИИ Ассистент → «Поиск в интернете». Пока можно открыть поиск в браузере.')),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(tr('Закрыть'))),
            FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(tr('Открыть в браузере'))),
          ],
        ),
      );
      if (openBrowser == true) {
        await launchUrl(Uri.https('www.google.com', '/search', {'q': text}),
            mode: LaunchMode.externalApplication);
      }
      return;
    }
    _input.clear();
    _voiceTranscript = false;
    vm.searchWeb(text).then((_) => _scrollToEnd());
    _scrollToEnd();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<AiChatViewModel>();

    // Отдельной страницы «Графики» больше нет.
    //
    // Внутренний PageView перехватывал горизонтальный свайп, и с чата
    // нельзя было пролистать дальше по рабочему столу — палец уходил в
    // переключение вкладок. А сами графики и так рисуются прямо в
    // сообщениях, так что вторая страница только дублировала их.
    // Отзыв 36: пустой чат — без списка «Можно попросить»; приветствие и
    // поле ввода по центру экрана (иллюзия слегка заполненного экрана).
    final body = vm.messages.isEmpty
        ? Center(
            child: SingleChildScrollView(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    tr('Ассистент на связи — задайте вопрос ниже'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 16),
                  _buildInput(vm),
                ],
              ),
            ),
          )
        : Column(
            children: [
              Expanded(
                child: widget.embedded
                    ? _buildChat(vm)
                    : Stack(
                        children: [
                          Positioned.fill(child: _buildChat(vm)),
                          Positioned.fill(
                            child: EdgeShade(
                                top: MediaQuery.paddingOf(context).top +
                                    GlassHeader.height +
                                    16),
                          ),
                        ],
                      ),
              ),
              _buildInput(vm),
            ],
          );

    if (widget.embedded) return body;

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(tr('Ассистент'),
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w600)),
        actions: [
          // Отзыв 20: кнопка «Записать как есть» (переход к бардаку) из
          // шапки ассистента убрана — записи и так идут через чат.
          // Отзыв 21: выбор моделей вернули в шапку — кнопка была объявлена,
          // но нигде не показывалась («где теперь выбор моделей?»).
          _ModelPickerButton(settings: vm.service.settings),
          GlassCircleButton(
            icon: const Icon(Icons.delete_sweep_outlined),
            tooltip: tr('Очистить разговор'),
            onTap: vm.messages.isEmpty ? null : vm.clear,
          ),
        ],
      ),
      // resizeToAvoidBottomInset выключен намеренно — Scaffold сам иногда
      // не отыгрывает обратное схлопывание после закрытия клавиатуры
      // системным жестом "назад" (а не тапом), оставляя пустой отступ
      // (та же жалоба, что уже чинили в личном/общем чате). AnimatedPadding
      // реагирует на MediaQuery сам, на каждой перестройке, и не завязан
      // на то, как именно клавиатуру закрыли.
      resizeToAvoidBottomInset: false,
      body: AnimatedPadding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        duration: const Duration(milliseconds: 100),
        child: body,
      ),
    );
  }

  Widget _buildChat(AiChatViewModel vm) {
    if (vm.messages.isEmpty) {
      // Пустой чат: быстрые запросы — в том числе графики и таблицы по тренировкам.
      final ideas = [
        tr('Построй график моих результатов по неделям'),
        tr('Сравни упражнения по кучности столбцами'),
        tr('Таблица лучших серий за последний месяц'),
        tr('Как распределены мои выстрелы по габаритам? Покажи кругом'),
      ];
      return ListView(
        padding: EdgeInsets.fromLTRB(
            16, widget.embedded ? 12 : MediaQuery.paddingOf(context).top + GlassHeader.height + 12, 16, 12),
        children: [
          Text(tr('Можно попросить'), style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final q in ideas)
              ActionChip(
                avatar: const Icon(Icons.auto_graph, size: 16),
                label: Text(q),
                onPressed: vm.busy ? null : () => vm.send(q),
              ),
          ]),
        ],
      );
    }
    return ListView.builder(
      controller: _scroll,
      padding: EdgeInsets.fromLTRB(
          12,
          widget.embedded
              ? 12
              : MediaQuery.paddingOf(context).top + GlassHeader.height,
          12,
          12),
      itemCount: vm.messages.length + (vm.busy ? 1 : 0),
      itemBuilder: (context, i) {
        if (i >= vm.messages.length) return _ThinkingOrb(
            phase: vm.phase,
            progress: vm.phaseProgress,
            thinking: vm.service.settings.chatMode == 'think');
        final message = vm.messages[i];
        final charts = vm.chartMessages;
        return _Bubble(
          message: message,
          // Удалить свой вопрос вместе с ответом и спросить заново.
          // Важно, что модель о нём ЗАБЫВАЕТ: иначе на повтор она
          // отвечает «как я уже писал выше» — переспрашивать смысла
          // не было бы.
          onRetry: message.fromUser && !vm.busy
              ? () => vm.retryFrom(i)
              // Ошибку ассистента повторяют тем же вопросом, которым
              // она вызвана, а не собой (у ошибки нет своего текста
              // вопроса) — решение пользователя: маленькие кнопки
              // "Удалить"/"Повторить" прямо под сообщением об ошибке,
              // а не через долгое нажатие.
              : (message.isError &&
                      !vm.busy &&
                      i > 0 &&
                      vm.messages[i - 1].fromUser)
                  ? () => vm.retryFrom(i - 1)
                  : null,
          onEdit: message.fromUser && !vm.busy
              ? () => _editMessage(context, vm, i)
              : null,
          // Удаление ответа ассистента забирает с собой и СВОЙ вопрос
          // (решение пользователя) — иначе от переписки оставался вопрос
          // без ответа. Удаление своего вопроса и так тянет всё, что
          // после него, включая ответ (см. removeFrom) — здесь только
          // добиваем обратный случай.
          onDelete: vm.busy
              ? null
              : () => vm.removeFrom(
                  !message.fromUser && i > 0 && vm.messages[i - 1].fromUser
                      ? i - 1
                      : i),
          onCreateExercise:
              (message.exercise != null && !message.exerciseCreated)
                  ? () => _createExercise(context, vm, i)
                  : null,
          onSaveNote: (message.note != null && !message.noteCreated)
              ? () => _saveNote(context, vm, i)
              : null,
          // Отзыв 20: та же кнопка и возвращает оформление, если оно уже применено.
          onApplyAppearance: message.appearance == null
              ? null
              : message.appearanceApplied
                  ? () => _undoAppearance(context, vm, i)
                  : () => _applyAppearance(context, vm, i),
          onSendFeedback: (message.feedback != null && !message.feedbackSent)
              ? () => _sendFeedback(context, vm, i)
              : null,
          chartGallery:
              message.chart == null ? null : [for (final m in charts) m.chart!],
          chartGalleryIndex:
              message.chart == null ? 0 : charts.indexOf(message),
        );
      },
    );
  }

  /// Создаёт упражнение из блока, который предложил ассистент.
  ///
  /// Спецификация уже провалидирована белым списком в `AiService`
  /// (`_isValidExercise`) — здесь только раскладываем провалидированный
  /// JSON в вызов `store.createExercise`, который используется и
  /// обычным экраном создания упражнения.
  void _createExercise(BuildContext context, AiChatViewModel vm, int index) {
    final spec = vm.messages[index].exercise;
    if (spec == null) return;
    final store = context.read<AppDataStore>();

    // Дубль по названию и мишени не заводим, даже если ИИ его предложил:
    // жалоба пользователя — копятся одноимённые упражнения.
    final wantName = '${spec['name']}'.trim().toLowerCase();
    final dup = store.exercises.where((e) =>
        e.name.trim().toLowerCase() == wantName &&
        e.targetFaceCode == '${spec['target_face_code']}');
    if (dup.isNotEmpty) {
      vm.markExerciseCreated(index);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(tr('Упражнение «{name}» уже есть — новое не создано',
                {'name': dup.first.name}))));
      return;
    }

    final rawSeries = spec['series'];
    final series = rawSeries is List
        ? [
            for (final s in rawSeries.cast<Map>())
              SeriesSpec(
                name: '${s['name']}',
                shotCount: (s['shot_count'] as num?)?.toInt(),
                timeLimit: s['time_limit_min'] == null
                    ? null
                    : Duration(minutes: (s['time_limit_min'] as num).toInt()),
                counts: s['counts'] != false,
              ),
          ]
        : const <SeriesSpec>[];

    final gender = ExerciseGender.values.firstWhere(
      (g) => g.name == '${spec['gender'] ?? 'mixed'}',
      orElse: () => ExerciseGender.mixed,
    );

    final ex = store.createExercise(
      name: '${spec['name']}',
      targetFaceCode: '${spec['target_face_code']}',
      // У упражнения со своими сериями total_shots/series_size не несут
      // смысла — раскладка идёт по `series` (см. 7.2 ТЗ), но колонки в
      // базе NOT NULL, так что пишем сумму выстрелов серий и 1.
      totalShots: series.isNotEmpty
          ? series.fold<int>(0, (a, s) => a + (s.shotCount ?? 0))
          : (spec['total_shots'] as num).toInt(),
      seriesSize: series.isNotEmpty ? 1 : (spec['series_size'] as num).toInt(),
      gender: gender,
      series: series,
    );

    vm.markExerciseCreated(index);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          content: Text(tr('Упражнение «{name}» создано', {'name': ex.name}))));
  }

  /// Что было до применения каждого предложения оформления — чтобы вернуть.
  final Map<int, Map<String, dynamic>> _appearanceBefore = {};

  /// Применяет настройки оформления от ИИ по кнопке; уведомление гаснет
  /// само через 5 секунд (отзыв 20), «Отменить» остаётся в нём же.
  void _applyAppearance(BuildContext context, AiChatViewModel vm, int index) {
    final spec = vm.messages[index].appearance;
    if (spec == null) return;
    final db = context.read<AppDataStore>().db;
    final before = BackdropTint.applyAppearance(db, spec);
    _appearanceBefore[index] = before;
    vm.markAppearanceApplied(index, true);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 5),
        content: Text(tr('Оформление изменено')),
        action: SnackBarAction(
          label: tr('Отменить'),
          onPressed: () {
            BackdropTint.restoreAppearance(db, before);
            vm.markAppearanceApplied(index, false);
          },
        ),
      ));
  }

  /// Отзыв 20: вернуть оформление, которое было до предложения ИИ.
  void _undoAppearance(BuildContext context, AiChatViewModel vm, int index) {
    final before = _appearanceBefore[index];
    if (before == null) return;
    final db = context.read<AppDataStore>().db;
    BackdropTint.restoreAppearance(db, before);
    _appearanceBefore.remove(index);
    vm.markAppearanceApplied(index, false);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 5),
        content: Text(tr('Оформление возвращено')),
      ));
  }
  /// Сохраняет заметку, которую предложил ассистент, в дневник тренера —
  /// тот же принцип показа-на-подтверждение, что и у `_createExercise`.
  void _saveNote(BuildContext context, AiChatViewModel vm, int index) {
    final spec = vm.messages[index].note;
    if (spec == null) return;
    final store = context.read<AppDataStore>();
    CoachNotesRepository(store.db).add(CoachNote(
      id: const Uuid().v4(),
      topic: '${spec['topic']}',
      content: '${spec['content']}',
      createdAt: DateTime.now(),
    ));
    vm.markNoteCreated(index);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
          SnackBar(content: Text(tr('Заметка сохранена'))));
  }

  /// Правка своего вопроса перед повторной отправкой (пункт 6 списка
  /// правок) — то же удаление-и-переспрос, что и `retryFrom`, но с
  /// изменённым текстом вместо исходного.
  Future<void> _editMessage(
      BuildContext context, AiChatViewModel vm, int index) async {
    final controller = TextEditingController(text: vm.messages[index].text);
    final text = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Изменить вопрос')),
        content: TextField(
            controller: controller, autofocus: true, minLines: 1, maxLines: 6),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('Отмена'))),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: Text(tr('Спросить заново')),
          ),
        ],
      ),
    );
    if (text == null || text.isEmpty) return;
    vm.editAndRetry(index, text).then((_) => _scrollToEnd());
    _scrollToEnd();
  }

  /// Отправляет предложенный отзыв в общую базу разработчика (пункт 10
  /// списка правок) — показ-на-подтверждение, как у заметки и упражнения.
  Future<void> _sendFeedback(
      BuildContext context, AiChatViewModel vm, int index) async {
    final spec = vm.messages[index].feedback;
    if (spec == null) return;
    try {
      await FeedbackService().send('${spec['text']}');
      if (!context.mounted) return;
      vm.markFeedbackSent(index);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('Отзыв отправлен, спасибо'))));
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  /// Отзыв 21: кнопка размышления — только иконка, без текста «Размышляю»:
  /// «Размышляю» — это статус, который показывается, пока модель думает над
  /// ответом. Стоит на месте бывшего микрофона, справа от поля ввода.
  Widget _thinkingButton(AiChatViewModel vm) {
    final cs = Theme.of(context).colorScheme;
    final settings = vm.service.settings;
    final on = settings.chatMode == 'think';
    // Долгое нажатие — прежний выбор формата ответа (график/круговая/таблица):
    // раньше он висел на долгом нажатии кнопки отправки, но теперь там запись
    // голоса удержанием (отзыв 21).
    return GestureDetector(
      onLongPress: vm.busy ? null : () => _pickFormat(vm),
      child: GlassCircleButton(
        size: 50,
        tooltip: (on
                ? tr('Размышление включено: модель проверяет и объясняет ответ')
                : tr('Включить размышление: дольше, но точнее')) +
            '\n' +
            tr('Долгое нажатие — выбрать формат ответа'),
        color: on ? cs.primary.withValues(alpha: 0.85) : null,
        // Отзыв 27: «включил размышление, а выключить не могу — кнопка не
        // нажимается». Пока идёт ответ, vm.busy = true и onTap был null;
        // переключатель режима должен работать всегда — он влияет на
        // следующие запросы (текущий уже выполняется в своём режиме).
        onTap: () => setState(() => settings.chatMode = on ? 'normal' : 'think'),
        icon: Icon(Icons.psychology_outlined,
            color: on ? cs.onPrimary : cs.primary),
      ),
    );
  }

  Widget _buildInput(AiChatViewModel vm) {
    // embedded: true — экран живёт внутри PageView мишени, а не под
    // своим Scaffold, и не подвигается под клавиатуру сам (жалоба
    // пользователя: поле ввода уезжало под клавиатуру). Вне embedded
    // об этом заботится AnimatedPadding вокруг всего тела в build() —
    // дублировать отступ здесь не нужно (и на вебе `viewInsets` к тому
    // же не всегда возвращается ровно к нулю после закрытия клавиатуры).
    final keyboardInset = widget.embedded && !kIsWeb
        ? MediaQuery.of(context).viewInsets.bottom
        : 0.0;
    final cs = Theme.of(context).colorScheme;
    final settings = vm.service.settings;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(12, 0, 12, 12 + keyboardInset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_pendingImage != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6, left: 4),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.memory(_pendingImage!,
                          width: 56, height: 56, fit: BoxFit.cover),
                    ),
                    Positioned(
                      right: -6,
                      top: -6,
                      child: GestureDetector(
                        onTap: () => setState(() => _pendingImage = null),
                        child: CircleAvatar(
                          radius: 10,
                          backgroundColor: Theme.of(context).colorScheme.error,
                          child: const Icon(Icons.close,
                              size: 13, color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Бесплатная авто-модель не читает фото, а без ключа Gemini
                // поиск в чате не работает — такие кнопки только путают
                // (решение пользователя, пункт 8 второго списка правок).
                if (!_listening && settings.chatModelChoice != 'auto') ...[
                  GlassCircleButton(
                    size: 50,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    tooltip: tr('Приложить фото (нужна модель со зрением)'),
                    onTap: vm.busy ? null : () => _attachImage(settings),
                  ),
                  const SizedBox(width: 8),
                ],
                if (!_listening && settings.geminiKey.isNotEmpty) ...[
                  GlassCircleButton(
                    size: 50,
                    icon: const Icon(Icons.travel_explore_outlined),
                    tooltip: tr('Найти в интернете'),
                    onTap: vm.busy ? null : _searchWeb,
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: _listening
                      ? _buildVoiceField(vm)
                      : GlassPill(
                          radius: 25,
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          child: TextField(
                            controller: _input,
                            minLines: 1,
                            maxLines: 4,
                            // Enter — перевод строки, а не отправка (решение
                            // пользователя): сообщение уходит только по кнопке.
                            textInputAction: TextInputAction.newline,
                            decoration: InputDecoration(
                              hintText: tr('Что вас интересует?'),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              contentPadding:
                                  const EdgeInsets.symmetric(vertical: 14),
                            ),
                          ),
                        ),
                ),
                const SizedBox(width: 8),
                // Отзыв 21: размышление — на месте бывшего микрофона.
                if (_listening) ...[
                  GlassCircleButton(
                    size: 50,
                    tooltip: tr('Отмена'),
                    onTap: _cancelVoiceInput,
                    icon: Icon(Icons.close, color: cs.onSurface),
                  ),
                ] else ...[
                  _thinkingButton(vm),
                ],
                const SizedBox(width: 8),
                // Отзыв 21: голос — удержанием кнопки отправки, как в
                // мессенджере. Тап отправляет набранное; долгое нажатие
                // запускает запись, отпускание вставляет распознанное в поле.
                // Кнопка остаётся на месте и во время записи (ключ), чтобы её
                // жест не терял состояние, когда поле сменяется индикатором.
                KeyedSubtree(
                  key: const ValueKey('ai-send-button'),
                  child: GestureDetector(
                    onTap: vm.busy ? null : () => _send(vm),
                    onLongPressStart:
                        vm.busy ? null : (_) => _startVoiceInput(),
                    onLongPressEnd: (_) {
                      if (_listening) _stopVoiceTap();
                    },
                    onLongPressCancel: () {
                      if (_listening && !_voiceStopRequested) _stopVoiceTap();
                    },
                    child: GlassCircleButton(
                      size: 50,
                      color: cs.primary.withValues(alpha: 0.85),
                      icon: Icon(_listening ? Icons.mic : Icons.send,
                          color: cs.onPrimary),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Поле ввода в режиме записи: вместо текста — индикатор и «Слушаю…».
  /// Кнопка отправки рядом удерживается пальцем: отпустил — распознанное
  /// вставилось в поле (отзыв 21).
  Widget _buildVoiceField(AiChatViewModel vm) {
    final cs = Theme.of(context).colorScheme;
    return GlassPill(
      radius: 25,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SizedBox(
        height: 50,
        child: Row(
          children: [
            VoiceRecordingIndicator(
              recording: true,
              elapsed: _voiceElapsed,
              color: cs.primary,
              onTap: _stopVoiceTap,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                tr('Слушаю…'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final AiMessage message;
  final VoidCallback? onRetry;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  /// `null`, если в сообщении нет предложенного упражнения или оно уже
  /// создано — тогда карточка показывает отметку без кнопки.
  final VoidCallback? onCreateExercise;

  /// `null`, если в сообщении нет предложенной заметки в дневник или она
  /// уже сохранена.
  final VoidCallback? onSaveNote;

  /// `null`, если в сообщении нет предложенного отзыва или он уже
  /// отправлен.
  final VoidCallback? onSendFeedback;

  /// `null`, если в сообщении нет настроек оформления или они уже применены.
  final VoidCallback? onApplyAppearance;

  /// Все графики разговора и позиция графика ЭТОГО сообщения среди них —
  /// для листания в полноэкранном просмотре (`ChartGalleryScreen`).
  /// `null`/пусто, если в сообщении графика нет вовсе.
  final List<Map<String, dynamic>>? chartGallery;
  final int chartGalleryIndex;

  const _Bubble({
    required this.message,
    this.onRetry,
    this.onEdit,
    this.onDelete,
    this.onCreateExercise,
    this.onSaveNote,
    this.onSendFeedback,
    this.onApplyAppearance,
    this.chartGallery,
    this.chartGalleryIndex = 0,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final mine = message.fromUser;
    // Оформление как в мессенджере — те же цвета, скругление и тень пузырей.
    final prefs = ChatPreferences(context.read<AppDataStore>().db);
    final bg = message.isError
        ? cs.errorContainer
        : (mine ? prefs.mineBubbleColor : prefs.otherBubbleColor);
    final fg = message.isError
        ? cs.onErrorContainer
        : (mine ? prefs.mineTextColor : prefs.otherTextColor);

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: (onRetry == null && onEdit == null && onDelete == null)
            ? null
            : () => _showActions(context),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560),
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(prefs.bubbleRadius),
            gradient: bubbleGradient(bg),
            boxShadow: prefs.shadowEnabled
                ? [
                    BoxShadow(
                        color: Colors.black
                            .withValues(alpha: prefs.shadowIntensity),
                        blurRadius: 10,
                        offset: const Offset(0, 4))
                  ]
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (message.reasoning != null) ...[
                _ReasoningBlock(text: message.reasoning!, color: fg),
                const SizedBox(height: 8),
              ],
              if (message.imageBytes != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(prefs.bubbleRadius * 0.6),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 220),
                    child: Image.memory(message.imageBytes!, fit: BoxFit.cover),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              SelectableText(message.text,
                  style: theme.textTheme.bodyMedium?.copyWith(color: fg)),
              if (message.chart != null) ...[
                const SizedBox(height: 8),
                AiChartView(
                  spec: message.chart!,
                  gallery: chartGallery,
                  galleryIndex: chartGalleryIndex,
                ),
              ],
              if (message.exercise != null) ...[
                const SizedBox(height: 8),
                _ExerciseProposalCard(
                  spec: message.exercise!,
                  created: message.exerciseCreated,
                  onCreate: onCreateExercise,
                ),
              ],
              if (message.appearance != null) ...[
                const SizedBox(height: 8),
                _AppearanceProposalCard(spec: message.appearance!, applied: message.appearanceApplied, onApply: onApplyAppearance),
              ],
              if (message.model3d != null) ...[
                const SizedBox(height: 8),
                _Model3dCard(spec: message.model3d!),
              ],
              if (message.pdfAction != null) ...[
                const SizedBox(height: 8),
                _PdfActionCard(spec: message.pdfAction!),
              ],
              if (message.note != null) ...[
                const SizedBox(height: 8),
                _NoteProposalCard(
                  spec: message.note!,
                  created: message.noteCreated,
                  onSave: onSaveNote,
                ),
              ],
              if (message.feedback != null) ...[
                const SizedBox(height: 8),
                _FeedbackProposalCard(
                  spec: message.feedback!,
                  sent: message.feedbackSent,
                  onSend: onSendFeedback,
                ),
              ],
              // Отзыв 19: источники в ответах ИИ не показываем — лишний шум.

              if (message.model != null) ...[
                const SizedBox(height: 4),
                Text(
                  message.model!,
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: fg.withValues(alpha: 0.6)),
                ),
              ],
              // Маленькие кнопки прямо под сообщением об ошибке (решение
              // пользователя) — не прятать за долгим нажатием то, что
              // нужно сразу после сбоя ответа.
              if (message.isError && (onDelete != null || onRetry != null)) ...[
                const SizedBox(height: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (onRetry != null)
                      TextButton.icon(
                        onPressed: onRetry,
                        icon: const Icon(Icons.refresh, size: 16),
                        label: Text(tr('Повторить')),
                        style: TextButton.styleFrom(
                            foregroundColor: fg,
                            visualDensity: VisualDensity.compact),
                      ),
                    if (onDelete != null)
                      TextButton.icon(
                        onPressed: onDelete,
                        icon: const Icon(Icons.delete_outline, size: 16),
                        label: Text(tr('Удалить')),
                        style: TextButton.styleFrom(
                            foregroundColor: fg,
                            visualDensity: VisualDensity.compact),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _showActions(BuildContext context) {
    showGlassSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (onRetry != null)
              ListTile(
                leading: const Icon(Icons.refresh),
                title: Text(tr('Спросить заново')),
                subtitle: Text(tr('Ассистент забудет прежний вопрос и ответ')),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onRetry!();
                },
              ),
            if (onEdit != null)
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(tr('Изменить')),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onEdit!();
                },
              ),
            if (onDelete != null)
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: Text(tr('Удалить')),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onDelete!();
                },
              ),
          ],
        ),
      ),
    );
  }
}

/// Карточка предложенного ассистентом упражнения — показ результата на
/// подтверждение, а не тихое создание: пользователь видит, что именно
/// заведётся, прежде чем это попадёт в список упражнений.
/// Карточка настроек оформления от ассистента: что изменится и кнопка «Применить» (потом можно отменить).
class _AppearanceProposalCard extends StatelessWidget {
  final Map<String, dynamic> spec;
  final bool applied;
  final VoidCallback? onApply;
  const _AppearanceProposalCard({required this.spec, required this.applied, required this.onApply});

  static const _names = {
    'mode': 'Режим оттенка',
    'hue': 'Оттенок',
    'sat': 'Насыщенность',
    'blur': 'Размытость',
    'transparency': 'Прозрачность маски',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: cs.outlineVariant)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Icon(Icons.palette_outlined, size: 18, color: cs.primary),
          const SizedBox(width: 6),
          Text(tr('Изменить оформление'), style: theme.textTheme.titleSmall),
        ]),
        const SizedBox(height: 4),
        for (final e in spec.entries)
          Text('· ${tr(_names[e.key] ?? e.key)}: ${e.value is num && e.key != 'hue' ? '${((e.value as num) * 100).round()}%' : e.value}', style: theme.textTheme.bodySmall),
        const SizedBox(height: 10),
        if (applied)
          Row(children: [
            Icon(Icons.check_circle, size: 18, color: cs.primary),
            const SizedBox(width: 6),
            Text(tr('Применено'), style: theme.textTheme.bodySmall?.copyWith(color: cs.primary)),
          ])
        else
          Raised3DButton(dense: true, icon: Icons.palette_outlined, label: tr('Применить'), baseColor: cs.primary, onTap: onApply),
      ]),
    );
  }
}

class _ExerciseProposalCard extends StatelessWidget {
  final Map<String, dynamic> spec;
  final bool created;
  final VoidCallback? onCreate;

  const _ExerciseProposalCard(
      {required this.spec, required this.created, required this.onCreate});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final face = TargetFace.byCode('${spec['target_face_code']}');
    final rawSeries = spec['series'];
    final seriesList = rawSeries is List ? rawSeries.cast<Map>() : null;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.assignment_add, size: 18, color: cs.primary),
              const SizedBox(width: 6),
              Expanded(
                child:
                    Text('${spec['name']}', style: theme.textTheme.titleSmall),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(face.name, style: theme.textTheme.bodySmall),
          if (seriesList != null)
            for (final s in seriesList)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '· ${s['name']}'
                  '${s['shot_count'] != null ? ' — ${s['shot_count']} выстр.' : ''}'
                  '${s['time_limit_min'] != null ? ' — ${s['time_limit_min']} мин' : ''}'
                  '${s['counts'] == false ? ' (без зачёта)' : ''}',
                  style: theme.textTheme.bodySmall,
                ),
              )
          else
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                tr('{p} выстрелов по {p2}',
                    {'p': spec['total_shots'], 'p2': spec['series_size']}),
                style: theme.textTheme.bodySmall,
              ),
            ),
          const SizedBox(height: 10),
          if (created)
            Row(
              children: [
                Icon(Icons.check_circle, size: 18, color: cs.primary),
                const SizedBox(width: 6),
                Text(tr('Создано'),
                    style:
                        theme.textTheme.bodySmall?.copyWith(color: cs.primary)),
              ],
            )
          else
            Raised3DButton(
              dense: true,
              icon: Icons.add,
              label: tr('Создать упражнение'),
              baseColor: cs.primary,
              onTap: onCreate,
            ),
        ],
      ),
    );
  }
}

/// Карточка предложенной ассистентом заметки в дневник тренера — тот же
/// принцип, что у `_ExerciseProposalCard`: показ на подтверждение.
class _NoteProposalCard extends StatelessWidget {
  final Map<String, dynamic> spec;
  final bool created;
  final VoidCallback? onSave;

  const _NoteProposalCard(
      {required this.spec, required this.created, required this.onSave});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.menu_book_outlined, size: 18, color: cs.primary),
              const SizedBox(width: 6),
              Expanded(
                  child: Text('${spec['topic']}',
                      style: theme.textTheme.titleSmall)),
            ],
          ),
          const SizedBox(height: 4),
          Text('${spec['content']}', style: theme.textTheme.bodySmall),
          const SizedBox(height: 10),
          if (created)
            Row(
              children: [
                Icon(Icons.check_circle, size: 18, color: cs.primary),
                const SizedBox(width: 6),
                Text(tr('Сохранено'),
                    style:
                        theme.textTheme.bodySmall?.copyWith(color: cs.primary)),
              ],
            )
          else
            Raised3DButton(
              dense: true,
              icon: Icons.add,
              label: tr('Сохранить в заметки'),
              baseColor: cs.primary,
              onTap: onSave,
            ),
        ],
      ),
    );
  }
}

/// Карточка предложенного отзыва об приложении — тот же принцип, что у
/// `_NoteProposalCard`/`_ExerciseProposalCard`: показ на подтверждение.
class _FeedbackProposalCard extends StatelessWidget {
  final Map<String, dynamic> spec;
  final bool sent;
  final VoidCallback? onSend;

  const _FeedbackProposalCard(
      {required this.spec, required this.sent, required this.onSend});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.rate_review_outlined, size: 18, color: cs.primary),
              const SizedBox(width: 6),
              Text(tr('Отзыв о приложении'),
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 4),
          Text('${spec['text']}', style: theme.textTheme.bodySmall),
          const SizedBox(height: 10),
          if (sent)
            Row(
              children: [
                Icon(Icons.check_circle, size: 18, color: cs.primary),
                const SizedBox(width: 6),
                Text(tr('Отправлено'),
                    style:
                        theme.textTheme.bodySmall?.copyWith(color: cs.primary)),
              ],
            )
          else
            Raised3DButton(
              dense: true,
              icon: Icons.send,
              label: tr('Отправить отзыв'),
              baseColor: cs.primary,
              onTap: onSend,
            ),
        ],
      ),
    );
  }
}

/// Пузырь «ассистент работает»: «думающая сфера» на CustomPainter.
///
/// Референс — промпт владельца 23.11 (React-компонент
/// ai-thinking-orb-and-input.tsx): пока модель отвечает, на месте ответа
/// видна морфящая сфера — она «собирается» в шар, шар пульсирует и
/// вращается (кольца-дуги, мелкие частицы по орбитам, радиальные
/// градиенты), фазы подписаны («Thinking» → «Searching» → «Analyzing» →
/// «Composing»), затем сфера «раскрывается» в карточку ответа.
/// Сюда переносится только сама сфера: «раскрытие» в карточку делает
/// ListView, подменяющий пузырь готовым сообщением, — морфить
/// незачем, иначе лента дёргается.
class _ThinkingOrb extends StatefulWidget {
  final String phase;

  /// «2/3» в режиме Think — номер подхода.
  final String progress;

  /// Включён ли режим размышления: тогда статус — «Размышляю…» (отзыв 21:
  /// «Размышляю» — это текст, который появляется, пока ИИ думает над
  /// ответом, а не подпись кнопки).
  final bool thinking;
  const _ThinkingOrb(
      {required this.phase, this.progress = '', this.thinking = false});

  @override
  State<_ThinkingOrb> createState() => _ThinkingOrbState();
}

class _ThinkingOrbState extends State<_ThinkingOrb>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1400));
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (_still) {
      if (_c.isAnimating) _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = tr(widget.thinking ? 'Размышляю…' : 'Думаю…');
    final text = widget.progress.isEmpty ? label : '$label ${widget.progress}';
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
        ),
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, __) {
            // Отзыв 20: без сферы и колец — только «Думаю…» с плавным
            // мерцанием текста; курсив, цвет кнопок.
            final t = _still ? 1.0 : 0.45 + 0.55 * _c.value;
            return Opacity(
              opacity: t,
              child: Text(
                text,
                style: TextStyle(
                  fontStyle: FontStyle.italic,
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                  color: cs.primary,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
/// Свёрнутый блок «Завершено размышление».
///
/// Рассуждения модели не выбрасываются, а прячутся под раскрывающийся
/// заголовок: сам ответ остаётся читаемым, но при желании видно, на чём
/// модель его построила. Именно так эту проблему решают взрослые чаты —
/// и это честнее, чем молча резать текст.
class _ReasoningBlock extends StatefulWidget {
  final String text;
  final Color color;

  const _ReasoningBlock({required this.text, required this.color});

  @override
  State<_ReasoningBlock> createState() => _ReasoningBlockState();
}

class _ReasoningBlockState extends State<_ReasoningBlock> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = widget.color.withValues(alpha: 0.7);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: () => setState(() => _open = !_open),
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lightbulb_outline, size: 15, color: muted),
                const SizedBox(width: 6),
                Text(
                  tr('Завершено размышление'),
                  style: theme.textTheme.labelMedium?.copyWith(color: muted),
                ),
                Icon(_open ? Icons.expand_more : Icons.chevron_right,
                    size: 18, color: muted),
              ],
            ),
          ),
        ),
        if (_open) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: muted, width: 2)),
            ),
            child: SelectableText(
              widget.text,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: muted, height: 1.35),
            ),
          ),
        ],
      ],
    );
  }
}

Future<bool> _confirmAiAction(BuildContext context, String title) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(tr('Действие предложено ИИ. Выполнить?')),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Отмена'))),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Выполнить'))),
      ],
    ),
  );
  return ok == true;
}

class _Model3dCard extends StatelessWidget {
  final Map<String, dynamic> spec;
  const _Model3dCard({required this.spec});
  @override
  Widget build(BuildContext context) {
    final id = '${spec['id'] ?? ''}';
    final name = '${spec['name'] ?? ''}'.trim();
    return Card(
      child: ListTile(
        leading: const Icon(Icons.view_in_ar),
        title: Text(name.isEmpty ? tr('3D-модель') : name),
        subtitle: Text(tr('Открыть во вьюере')),
        trailing: IconButton(
          tooltip: tr('Показать в каталоге'),
          icon: const Icon(Icons.grid_view_outlined),
          onPressed: id.isEmpty
              ? null
              : () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ModelsCatalogScreen(focusId: id))),
        ),
        onTap: id.isEmpty
            ? null
            : () async {
                if (!await _confirmAiAction(
                    context, tr('Открыть 3D-модель?'))) {
                  return;
                }
                if (!context.mounted) return;
                await Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => StepViewerScreen(
                        modelUrl: DriveModelsCatalog.modelUrl(id))));
              },
      ),
    );
  }
}

class _PdfActionCard extends StatelessWidget {
  final Map<String, dynamic> spec;
  const _PdfActionCard({required this.spec});
  @override
  Widget build(BuildContext context) {
    final action = '${spec['action'] ?? ''}';
    final files = [for (final f in (spec['files'] as List? ?? const [])) '$f'];
    final hint = '${spec['hint'] ?? ''}'.trim();
    return Card(
      child: ListTile(
        leading: const Icon(Icons.picture_as_pdf_outlined),
        title: Text(tr('PDF: {a}', {'a': action})),
        subtitle: Text(
          files.isEmpty ? (hint.isEmpty ? tr('Открыть PDF-инструменты') : hint) : files.join(', '),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          if (!await _confirmAiAction(
              context, tr('Открыть PDF-инструменты?'))) {
            return;
          }
          if (!context.mounted) return;
          await Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const PdfToolsScreen()));
        },
      ),
    );
  }
}

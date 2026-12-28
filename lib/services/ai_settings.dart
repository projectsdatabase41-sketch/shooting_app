import 'secret_box.dart';
import 'dart:convert';

import '../services/local_db_service.dart';

/// Одна подключённая таблица базы знаний — имя (для запроса к базе),
/// название и краткое описание (чтобы ИИ понимал, что там лежит и как
/// доверять найденному — пункт 12 списка правок). Название/описание
/// необязательны: старые записи (когда хранилось только имя) читаются
/// как есть, без названия.
class KnowledgeTableConfig {
  final String name;
  final String label;
  final String description;

  /// Какая колонка содержит текст для поиска. По умолчанию `content` —
  /// так были устроены исходные shooting_rules/books, но таблица со
  /// своей структурой (например, чужая `notes`) может называть её
  /// иначе — отсюда настройка, а не жёстко зашитое имя.
  final String contentColumn;

  const KnowledgeTableConfig({
    required this.name,
    String? label,
    this.description = '',
    this.contentColumn = 'content',
  }) : label = label ?? name;

  factory KnowledgeTableConfig.fromJson(Map<String, dynamic> json) =>
      KnowledgeTableConfig(
        name: json['name'] as String,
        label: json['label'] as String?,
        description: json['description'] as String? ?? '',
        contentColumn: json['content_column'] as String? ?? 'content',
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'label': label,
        'description': description,
        'content_column': contentColumn,
      };
}

/// Настройки ИИ-ассистента: ключ OpenRouter, цепочка моделей и адрес
/// таблицы с книгами.
///
/// Хранятся в той же key-value таблице `color_prefs`, что и тема
/// интерфейса — это простое хранилище «ключ → строка», заводить ради
/// четырёх строк отдельную таблицу и миграцию избыточно.
class AiSettings {
  final LocalDbService db;

  AiSettings(this.db);

  static const String keyApiKey = 'ai_api_key';
  static const String keyModels = 'ai_models';
  static const String keyTables = 'ai_tables';
  static const String keyCustomInstructions = 'ai_custom_instructions';
  static const String keyApiBaseUrl = 'ai_api_base_url';
  static const String keyChatModelChoice = 'ai_chat_model_choice';
  static const String keyModelPriority = 'ai_model_priority';
  static const String keyBaseInstructions = 'ai_base_instructions';
  static const String keyGeminiKey = 'ai_gemini_key';
  static const String keyTavilyKey = 'ai_tavily_key';
  static const String keySearchProvider = 'ai_search_provider';
  static const String keyThinkingMode = 'ai_thinking_mode';
  static const String keyChatMode = 'ai_chat_mode';

  /// Выбранный доступ: `ownKey` — свой ключ (со своим адресом API и своей
  /// цепочкой моделей), `builtin` — бесплатный встроенный сервис (OpenRouter
  /// с ключом из сборки и бесплатной цепочкой). Настройки своего ключа при
  /// переключении на бесплатный НЕ стираются — лежат отдельно и
  /// возвращаются, когда пользователь снова выбирает «Свой ключ»
  /// (отзыв 27: «мой ключ пропал, желательно чтобы он сохранялся»).
  static const String keyAccessMode = 'ai_access_mode';

  /// Цепочка моделей бесплатного доступа (её сохраняет «Подобрать модели»).
  static const String keyBuiltinModels = 'ai_builtin_models';

  // Личный ИИ на домашнем ПК (режим A): шлюз модели на ПК.  Отдельные
  // ключи, чтобы переключение на ПК/обратно не стирало собственный ключ
  // и не подмешивало его адрес/модели.
  static const String keyPcBaseUrl = 'ai_pc_base_url';
  static const String keyPcToken = 'ai_pc_token';
  static const String keyPcModel = 'ai_pc_model';

  /// Все ключи ИИ — чтобы «сбросить все цвета» их не снесло.
  static const List<String> allKeys = [
    keyApiKey,
    keyModels,
    keyTables,
    keyCustomInstructions,
    keyApiBaseUrl,
    keyAccessMode,
    keyBuiltinModels,
    keyPcBaseUrl,
    keyPcToken,
    keyPcModel,
  ];

  /// Режим доступа. У старых установок, где режима ещё нет: есть свой ключ —
  /// значит он и использовался, иначе бесплатный.
  String get accessMode {
    final v = _read(keyAccessMode);
    if (v == 'ownKey' || v == 'builtin' || v == 'pc') return v;
    return _read(keyApiKey).isNotEmpty ? 'ownKey' : 'builtin';
  }

  set accessMode(String v) =>
      _write(keyAccessMode, v == 'ownKey' || v == 'pc' ? v : 'builtin');

  /// Сейчас реально используется свой ключ: режим ownKey И ключ сохранён.
  ///
  /// Отзыв 28 №4: если выбран «Свой ключ», но ключа нет (например, старый
  /// сбой его стёр), нельзя брать встроенные ключи OpenRouter и слать их на
  /// оставшийся адрес DeepSeek — это давало «deepseek-flash: 401 User not
  /// found». Без своего ключа работаем как бесплатный доступ: OpenRouter,
  /// встроенный ключ, бесплатная цепочка моделей.
  bool get useOwnKeyMode =>
      accessMode == 'ownKey' && _read(keyApiKey).isNotEmpty;

  String get pcBaseUrl =>
      _read(keyPcBaseUrl).trim().replaceAll(RegExp(r'/+$'), '');
  set pcBaseUrl(String v) =>
      _write(keyPcBaseUrl, v.trim().replaceAll(RegExp(r'/+$'), ''));

  String get pcToken => _read(keyPcToken).trim();
  set pcToken(String v) => _write(keyPcToken, v.trim());

  String get pcModel => _read(keyPcModel).trim();
  set pcModel(String v) => _write(keyPcModel, v.trim());

  /// Режим «Личный ИИ на ПК» активен только когда заданы адрес шлюза, токен
  /// и имя модели.  Иначе работаем как бесплатный доступ: нельзя отправлять
  /// встроенные ключи OpenRouter на произвольный URL ПК.
  bool get usePcMode =>
      accessMode == 'pc' &&
      pcBaseUrl.isNotEmpty &&
      pcToken.isNotEmpty &&
      pcModel.isNotEmpty;

  /// Свой ключ сохранён в настройках (даже если сейчас выбран бесплатный
  /// доступ) — для экрана настроек и поля ввода.
  bool get hasSavedOwnKey => _read(keyApiKey).isNotEmpty;
  String get savedOwnKey => _read(keyApiKey);
  String get savedOwnBaseUrl =>
      _read(keyApiBaseUrl, fallback: defaultApiBaseUrl);

  /// Сохранённая цепочка моделей своего ключа (для поля на экране настроек).
  String get rawOwnModels => _read(keyModels);

  /// Сохранить цепочку моделей бесплатного доступа.
  set builtinModels(List<String> v) => _write(keyBuiltinModels, v.join('\n'));

  /// Совпадает с `AiService.defaultBase` — не импортируем сам сервис
  /// сюда, чтобы не заводить встречный импорт ради одной константы.
  static const String defaultApiBaseUrl = 'https://openrouter.ai/api/v1';

  /// Адрес API OpenRouter — обычно трогать не нужно. Настраиваемый
  /// ради единственного случая: openrouter.ai заблокирован в регионе
  /// пользователя (403 без VPN, мгновенно работает с ним) — код это не
  /// чинит, но свой прокси/зеркало с тем же API подключить можно.
  /// Ручной выбор модели в чате с ИИ (AiChatScreen): `'auto'` — как
  /// раньше (localMode решает, дальше по очереди `models`); `'local'` —
  /// всегда локальная, мимо `localMode`; иначе — id конкретной облачной
  /// модели из `models`, без перебора остальных.
  String get chatModelChoice {
    final v = _read(keyChatModelChoice, fallback: 'auto');
    if (v == 'auto' || v == 'local') return v;
    // Отзыв 29: ручной выбор модели мог остаться от прошлого провайдера —
    // например «deepseek-flash» после возврата на бесплатный OpenRouter.
    // Такой модели нет в действующей цепочке, а запрос с ней уходил одним
    // onlyModel-вызовом и получал «400 deepseek-flash is not a valid model ID»
    // (без перебора остальных). Недоступный выбор игнорируем — работает «Авто».
    return models.contains(v) ? v : 'auto';
  }

  set chatModelChoice(String v) => _write(keyChatModelChoice, v);

  /// Режим чата с ассистентом (кнопки над строкой ввода):
  /// 'fast' — быстрый ответ и простой промпт; 'normal' (по умолчанию) —
  /// подробный промпт для точных ответов; 'think' — подробный промпт и три
  /// помощника (план → решение по шагам → проверка) перед ответом.
  /// У тех, кто раньше включал «Скорость» или «Режим мышления», режим
  /// определяется по старым настройкам.
  String get chatMode {
    final v = _read(keyChatMode);
    if (v == 'fast' || v == 'normal' || v == 'think') return v;
    if (_read(keyThinkingMode) == '1') return 'think';
    if (_read(keyModelPriority) == 'speed') return 'fast';
    return 'normal';
  }

  set chatMode(String v) => _write(keyChatMode, v);

  /// Порядок цепочки моделей: в быстром режиме она переворачивается (хвост,
  /// который меньше рассуждает и быстрее отвечает, идёт первым), а «Подобрать
  /// модели» просит ИИ ранжировать по скорости ответа. 'speed' | 'quality'.
  /// ponytail: грубая эвристика (разворот списка), не замер реальной
  /// скорости моделей — апгрейд, если понадобится точнее.
  String get modelPriority => chatMode == 'fast' ? 'speed' : 'quality';

  /// Пользователь переписал встроенные правила ассистента целиком —
  /// пусто, если правила не трогали (тогда действует дефолтный текст
  /// `AiContext.systemPrompt`). Решение пользователя, пункт 6 списка
  /// правок: сначала правила стали видимыми, теперь — редактируемыми.
  /// Формат ```chart/```exercise/```note/```feedback в своём тексте
  /// нужно сохранить самостоятельно — приложение его не проверяет.
  /// Режим «Think» (три помощника перед ответом).
  bool get thinkingMode => chatMode == 'think';

  /// Ключ Google Gemini для поиска в интернете (aistudio.google.com).
  String get geminiKey => _read(keyGeminiKey);
  set geminiKey(String v) => _write(keyGeminiKey, v.trim());

  /// Провайдер поиска в интернете: `gemini` (по умолчанию) или `tavily`.
  String get searchProvider => _read(keySearchProvider, fallback: 'gemini');
  set searchProvider(String v) => _write(keySearchProvider, v.trim());

  /// Свой ключ Tavily (альтернатива Gemini).
  String get tavilyKey => _read(keyTavilyKey);
  set tavilyKey(String v) => _write(keyTavilyKey, v.trim());

  String get baseInstructionsOverride => _read(keyBaseInstructions);
  set baseInstructionsOverride(String v) => _write(keyBaseInstructions, v);

  /// Действующий адрес API: у бесплатного доступа — всегда OpenRouter (свой
  /// адрес от старого переключения не должен ломать бесплатные модели:
  /// «deepseek-flash: 401 User not found», отзыв 27). У своего ключа —
  /// сохранённый адрес.
  String get apiBaseUrl => usePcMode
      ? pcBaseUrl
      : useOwnKeyMode
          ? _read(keyApiBaseUrl, fallback: defaultApiBaseUrl)
          : defaultApiBaseUrl;

  /// Сеттер всегда пишет адрес СВОЕГО ключа — он сохраняется и при
  /// переключении на бесплатный доступ.
  set apiBaseUrl(String v) =>
      _write(keyApiBaseUrl, v.trim().replaceAll(RegExp(r'/+$'), ''));

  /// Тестовый ключ OpenRouter. В исходниках его больше НЕТ — он
  /// приходит на сборку: `--dart-define=OPENROUTER_KEY=sk-or-...`.
  ///
  /// Причина ровно одна и она практическая: для бесплатного GitHub
  /// Pages репозиторий должен быть публичным, а живой ключ в публичном
  /// репозитории находят сканеры GitHub и отзывают за минуты — вместе
  /// со всеми остальными местами, где он используется.
  ///
  /// Секретным ключ от этого НЕ становится: в собранном `main.dart.js`
  /// он всё равно лежит открытым текстом, как лежал в APK и в exe.
  /// Клиентское приложение секретов хранить не умеет в принципе. Речь
  /// только о том, чтобы ключ не жил в git.
  ///
  /// Без `--dart-define` строка пустая, и приложение работает по
  /// ключу, введённому в настройках — обычный путь для любой чужой
  /// сборки.
  static const String testApiKey = String.fromEnvironment('OPENROUTER_KEY');

  /// Ещё запасные встроенные ключи — тот же принцип, что у [testApiKey]
  /// (только на сборке, в git не попадают). Если у одного кончился
  /// дневной/минутный лимit бесплатных моделей, `AiService.ask()`
  /// пробует следующий ключ целиком со своей цепочкой моделей, а не
  /// сдаётся сразу (пользователь принёс несколько ключей именно для
  /// такого автоматического переключения).
  static const String testApiKey2 = String.fromEnvironment('OPENROUTER_KEY_2');
  static const String testApiKey3 = String.fromEnvironment('OPENROUTER_KEY_3');
  static const String testApiKey4 = String.fromEnvironment('OPENROUTER_KEY_4');

  /// Все встроенные ключи по порядку — пустые (не переданные на сборке)
  /// отфильтрованы.
  static const List<String> testApiKeys = [
    if (testApiKey != '') testApiKey,
    if (testApiKey2 != '') testApiKey2,
    if (testApiKey3 != '') testApiKey3,
    if (testApiKey4 != '') testApiKey4,
  ];

  /// Модели по умолчанию — бесплатные на OpenRouter, по приоритету.
  ///
  /// Список НЕ выдуман: все бесплатные модели OpenRouter (21 штука на
  /// 02.09.2026) были прогнаны этим же ключом сначала простым «привет»,
  /// а потом настоящей задачей — системный промпт ассистента плюс
  /// контекст на 40 выстрелов и вопрос «сравни серии по среднему и
  /// кучности, покажи график». В цепочку попали только те, кто дал
  /// готовый ответ, а не обрывок рассуждения, и приложил корректный
  /// блок ```chart. Порядок — по точности арифметики и «молчаливости»
  /// (чем меньше модель рассуждает вслух, тем быстрее и дешевле ответ).
  ///
  /// Отсеяны и почему:
  /// * `thinkingmachines/inkling*` — 403, «only available on agentic
  ///   harnesses»: обычному приложению не отдаются в принципе.
  /// * `poolside/laguna-*`, `z-ai/glm-5.2` — 404, их провайдера нет в
  ///   списке разрешённых у аккаунта (настройка Privacy на OpenRouter).
  /// * `google/gemma-4-*` — 429, провайдер отдаёт отказ по нагрузке.
  /// * `nvidia/nemotron-3.5-lightning`, `openrouter/free`,
  ///   `nemotron-3-super-120b`, `nemotron-3-ultra-550b`,
  ///   `cohere/north-mini-code`, `liquid/lfm-2.5-2.6b` — на простом
  ///   «привет» отвечают, а на реальной задаче упираются в лимит
  ///   токенов ПОСРЕДИ рассуждения и до ответа не доходят вовсе.
  ///   Именно они и стояли в прежней цепочке.
  /// * `nvidia/nemotron-3.5-content-safety` — это модератор, а не
  ///   собеседник: на любой вопрос отвечает «User Safety: safe».
  /// * `minimax/minimax-m3:free`, `minimax/minimax-m2.7:free` — стояли
  ///   здесь раньше, но провайдер убрал бесплатную версию совсем (404
  ///   «unavailable for free», проверено 2026-09-11 напрямую к
  ///   OpenRouter): не временная перегрузка, а постоянно мёртвая
  ///   строка в цепочке — юзер сообщал про "403 на все модели даже
  ///   после сброса лимита", и это отчасти оно: первая же попытка в
  ///   цепочке гарантированно проваливалась.
  ///
  /// Список на OpenRouter меняется постоянно, поэтому это только
  /// стартовое значение: в настройках есть «Обновить» (тянет живой
  /// список бесплатных) и «Проверить» (прогоняет цепочку запросом).
  static const List<String> defaultModels = [
    // --- Прошли и разговор, и разбор серий, и график. ---
    // Точная арифметика, рассуждения складывает в отдельное поле.
    // Проверено 04.12: отвечает через воркер, остальные из старой
    // верхушки цепочки уже отдают 404 у OpenRouter.
    'nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free',

    // --- Ниже те, кто разговор поддерживает, а разбор данных не
    // тянет: уходят в рассуждение и упираются в лимит токенов. Держим
    // хвостом на случай, если верхние разом откажут: на «привет» и
    // «что умеешь» они отвечают нормально. ---
    // Отзыв 31: cohere/north-mini-code:free и liquid/lfm-2.5-2.6b:free
    // отдают 404 (провайдер убрал бесплатные версии) — заменены на живые
    // из списка OpenRouter (22.12.2026); gemma-4-* отдавала 429.
    'nvidia/nemotron-3.5-lightning:free',
    'nvidia/nemotron-3.5-super-vl:free',
  ];

  String _read(String key, {String fallback = ''}) {
    final rows =
        db.db.select('SELECT hex FROM color_prefs WHERE key = ?', [key]);
    if (rows.isEmpty) return fallback;
    var v = rows.first['hex'] as String?;
    if (v != null && SecretBox.prefKeys.contains(key)) v = SecretBox.open(v);
    return (v == null || v.isEmpty) ? fallback : v;
  }

  void _write(String key, String value) {
    db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [key, SecretBox.prefKeys.contains(key) ? SecretBox.seal(value) : value],
    );
  }

  /// Действующий ключ: в режиме своего ключа — сохранённый свой (если он не
  /// введён — тестовый), в бесплатном доступе — всегда ключ из сборки.
  String get apiKey => usePcMode
      ? pcToken
      : useOwnKeyMode
          ? _read(keyApiKey, fallback: testApiKey)
          : testApiKey;

  /// Сеттер всегда пишет СВОЙ ключ: переключение на бесплатный доступ его
  /// не стирает (отзыв 27).
  set apiKey(String v) => _write(keyApiKey, v.trim());

  /// Используется ли сейчас собственный ключ (а не встроенный бесплатный).
  /// От этого зависит, какими ключами перебирать модели в AiService.
  bool get hasOwnKey =>
      (useOwnKeyMode && _read(keyApiKey).isNotEmpty) || usePcMode;

  /// Модели, которые уже мертвы у провайдера (404/400): не предлагаем их
  /// даже из старой сохранённой цепочки.
  static const deadModels = {
    'nvidia/nemotron-3-super-120b-a12b:free',
    'nvidia/nemotron-3-super-120b-a12b',
    'inclusionai/ling-3.0-flash-fin:free',
    'dots-studio/dots-3-note-preview:free',
  };

  List<String> get models {
    if (usePcMode) return [pcModel];
    final fallback = modelPriority == 'speed'
        ? defaultModels.reversed.toList()
        : defaultModels;
    // Бесплатный доступ: своя цепочка (сохранённая «Подобрать модели») или
    // бесплатный список по умолчанию. Свой ключ и его модели сюда не
    // подмешиваются — и наоборот (отзыв 27: после переключения со своего
    // ключа оставалась одна чужая модель и ломался адрес API).
    if (!useOwnKeyMode) {
      final rawBuiltin = _read(keyBuiltinModels);
      if (rawBuiltin.isEmpty) return fallback;
      final list = _cleanChain(rawBuiltin);
      // Отзыв 30: в бесплатную цепочку могла затесаться модель своего
      // провайдера (например deepseek-flash) — на OpenRouter она даёт 400 и
      // срывает весь ответ. Чистим её здесь же.
      list.removeWhere((m) => m.startsWith('deepseek'));
      return list.isEmpty ? fallback : list;
    }
    final raw = _read(keyModels);
    if (raw.isEmpty) return fallback;
    final list = _cleanChain(raw);
    // Смена провайдера на DeepSeek: у него свои имена моделей, старые
    // OpenRouter-слаги дают 400. Оставляем только поддерживаемые.
    // deepseek-* модели работают только на api.deepseek.com: на OpenRouter
    // они дают 403/400 и срывают ответ (отзыв 04.12).
    final base = _read(keyApiBaseUrl, fallback: defaultApiBaseUrl);
    final deepseekNames = {'deepseek-flash', 'deepseek-v4-pro'};
    if (base.contains('openrouter.ai')) {
      list.removeWhere(deepseekNames.contains);
    }
    if (base.contains('api.deepseek.com')) {
      const supported = {'deepseek-flash', 'deepseek-v4-pro'};
      final own = list.where(supported.contains).toList();
      return own.isEmpty ? const ['deepseek-flash', 'deepseek-v4-pro'] : own;
    }
    return list.isEmpty ? fallback : list;
  }

  List<String> _cleanChain(String raw) => raw
      .split('\n')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty && !deadModels.contains(e))
      .toList();

  /// Сеттер пишет цепочку СВОЕГО ключа (она сохраняется при переключении на
  /// бесплатный доступ).
  set models(List<String> v) => _write(keyModels, v.join('\n'));

  /// Общая база разработчика — книги, правила стрельбы и прочий
  /// справочный материал, ОДИН на всех пользователей приложения, а не в
  /// личном проекте каждого (решение пользователя, пункт 2/10 списка
  /// правок: "справочные материалы вшиты и скрыты внутри приложения").
  /// Адрес и публикуемый ключ поэтому зашиты как константы — ни то, ни
  /// другое больше не редактируется в настройках.
  static const String booksUrl =
      'https://yirvomezybprdlntxyas.supabase.co/rest/v1';
  static const String booksToken =
      'sb_publishable_2nW7G7lKueMQamuFeoC3Cw_iql48Xj3';

  /// Таблицы общей базы, вшитые в приложение — всегда активны, нигде в
  /// настройках не показываются и не редактируются.
  static const List<KnowledgeTableConfig> builtInTables = [
    KnowledgeTableConfig(
        name: 'shooting_rules', label: /*tr*/ 'Правила стрельбы'),
    KnowledgeTableConfig(name: 'books', label: /*tr*/ 'Книги'),
  ];

  /// Таблицы из ЛИЧНОЙ базы пользователя (та же, что хранит тренировки —
  /// `SupabaseAuthService`), которые он сам подключил как справочник для
  /// ИИ — список заполняется в настройках учётной записи (пункт 3/8
  /// списка правок), не здесь.
  ///
  /// Хранится JSON-массивом. Старый формат (простой список имён через
  /// запятую, до появления названий/описаний) распознаётся отдельно —
  /// у существующих пользователей подключённые таблицы не должны
  /// пропасть только из-за смены формата хранения.
  List<KnowledgeTableConfig> get tables {
    List<KnowledgeTableConfig> parse() {
      final raw = _read(keyTables);
      if (raw.isEmpty) return const [];
      if (raw.trimLeft().startsWith('[')) {
        try {
          final decoded = jsonDecode(raw) as List;
          return decoded
              .cast<Map<String, dynamic>>()
              .map(KnowledgeTableConfig.fromJson)
              .toList();
        } catch (_) {
          return const [];
        }
      }
      // Старый формат — простые имена через запятую.
      final names = raw
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      return [for (final n in names) KnowledgeTableConfig(name: n)];
    }

    // Записи с именем встроенной таблицы отфильтровываются даже если уже
    // сохранены — до этой правки shooting_rules/books попадали сюда по
    // умолчанию, и у пользователей, успевших открыть и сохранить
    // настройки ассистента раньше, они застряли в списке личных таблиц
    // навсегда, хотя интерфейс их больше не добавляет.
    final builtInNames = {for (final t in builtInTables) t.name};
    return parse().where((t) => !builtInNames.contains(t.name)).toList();
  }

  set tables(List<KnowledgeTableConfig> v) =>
      _write(keyTables, jsonEncode([for (final t in v) t.toJson()]));

  /// Таблицы, которые заводит сама схема приложения (`sql/schema.sql`) в
  /// ЛИЧНОЙ базе пользователя — исключаются из списка при подключении
  /// таблиц для ИИ-справочника (пункт 8 списка правок: "фильтр на
  /// названия таблиц... имеющих отношение к работе приложения"), иначе
  /// список для подключения предлагал бы подключить тренировки/выстрелы
  /// как будто это справочный материал.
  ///
  /// ИСКЛЮЧЕНИЕ (требование владельца 24.11, п.11: «Инструкции ко всем
  /// функциям приложения — дать возможность ИИ читать их»): строки
  /// `guide:*` таблицы `table_docs` — инструкции по функциям приложения
  /// (finals/drive/messenger/…), ассистент их читает. Но исключать саму
  /// таблицу из этого списка нельзя: иначе `table_docs` вернётся в выбор
  /// «Таблицы для ИИ» как рядовой справочник, и поиск по ней пойдёт общим
  /// механизмом, без отбора только guide-строк. Поэтому здесь таблица
  /// всё же защищена, а guide-строки отдаёт отдельная выборка
  /// `KnowledgeService.tableDocsForHelp` — по вопросам вида «как
  /// настроить / подключить / инструкция».
  static const Set<String> appOwnTables = {
    'project_settings',
    'target_faces',
    'exercise_templates',
    'training_packages',
    'exercises',
    'file_assets',
    'photo_import_jobs',
    'shots',
    'remote_athlete_sources',
    'archived_packages',
    'share_grants',
    'share_events',
    'comments',
    'training_notes',
    'ai_conversation_summaries',
    // служебные таблицы установщика (lib/db/puls_install.sql)
    'keepalive_log',
    'table_docs',
    'table_protection',
  };

  /// Таблица с инструкциями приложения (владелец 24.11, п.11): только
  /// строки с ключом `guide:*` из неё идут ассистенту — отдельной выборкой
  /// `KnowledgeService.tableDocsForHelp`, а не общим поиском (см. комментарий
  /// у [appOwnTables]).
  static const String guideDocsTable = 'table_docs';

  /// Префикс ключей guide-строк (`guide:drive`, `guide:messenger`, …).
  static const String guideDocsPrefix = 'guide:';

  /// Короткая инструкция от пользователя — что ассистенту стоит знать
  /// или как себя вести, поверх общего системного промпта.
  String get customInstructions => _read(keyCustomInstructions);
  set customInstructions(String v) => _write(keyCustomInstructions, v.trim());

  /// Предел длины пользовательской инструкции, символов. Со встроенным
  /// (бесплатным) ключом контекст короче и дороже каждого лишнего
  /// токена — со своим ключом (обычно платным) модель переваривает
  /// заметно больше текста, поэтому предел там намного шире.
  static const int customInstructionsLimitBuiltIn = 300;
  static const int customInstructionsLimitOwnKey = 2000;

  int get customInstructionsLimit => hasOwnKey
      ? customInstructionsLimitOwnKey
      : customInstructionsLimitBuiltIn;
}

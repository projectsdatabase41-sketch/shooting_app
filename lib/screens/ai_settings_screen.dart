import '../core/module/module_gate.dart';
import '../services/modules_settings.dart';
import '../widgets/app_backdrop.dart';
import 'finals_voice_settings_screen.dart';
import '../logic/friendly_error.dart';
import '../widgets/glass_pill.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'ai_memory_screen.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';

import '../logic/ai_context.dart';
import '../services/ai_service.dart';
import 'package:shooting_app/features/knowledge/screens/ai_knowledge_screen.dart';
import 'package:shooting_app/features/knowledge/services/knowledge_service.dart';
import '../services/ai_data_access.dart';
import '../services/ai_settings.dart';
import '../services/local_db_service.dart';
import '../services/supabase_auth_service.dart';
import '../state/app_data_store.dart';
import '../widgets/section_header.dart';
import '../i18n/i18n.dart';

/// Настройки ассистента: ключ, цепочка моделей, справочные материалы.
class AiSettingsScreen extends StatefulWidget {
  /// Какую вкладку открыть сразу (финалы ведут в «Озвучивание»).
  final AiSettingsTab initialTab;
  const AiSettingsScreen({super.key, this.initialTab = AiSettingsTab.general});

  @override
  State<AiSettingsScreen> createState() => _AiSettingsScreenState();
}

/// Разделы настроек ИИ (отзыв владельца 26.11): у каждого свои ключ и модели.
enum AiSettingsTab { general, memory, voice, vision }

class _AiSettingsScreenState extends State<AiSettingsScreen> {
  /// Отзыв владельца 26.11: настройки ИИ разделены на страницы — общие ключи,
  /// память, озвучивание и зрение. У каждой страницы свои ключ и модели.
  AiSettingsTab _tab = AiSettingsTab.general;
  late final TextEditingController _visionKey;
  late final TextEditingController _visionModel;
  String? _visionResult;
  bool _visionBusy = false;
  late final AiSettings _settings;
  late final TextEditingController _key;
  late final TextEditingController _apiBaseUrl;
  late final TextEditingController _pcUrl;
  late final TextEditingController _pcToken;
  late final TextEditingController _pcModel;
  late final TextEditingController _models;
  late final TextEditingController _customInstructions;
  late final TextEditingController _baseInstructions;
  late final TextEditingController _geminiKey;
  bool _editingBase = false;
  late final SupabaseAuthService _personalAuth;
  late final LocalDbService _db;

  // Отзыв 25.11 (1cf86141): готовые адреса поставщиков LLM, чтобы не искать
  // вручную, и фокус поля URL для варианта «Своя ссылка».
  static const _llmProviders = <String, String>{
    'OpenRouter': 'https://openrouter.ai/api/v1',
    'DeepSeek': 'https://api.deepseek.com/v1',
    'OpenAI': 'https://api.openai.com/v1',
    'Groq': 'https://api.groq.com/openai/v1',
    'Mistral': 'https://api.mistral.ai/v1',
    'Ollama': 'http://localhost:11434/v1',
    'Gemini': 'https://generativelanguage.googleapis.com/v1beta/openai',
  };
  late final FocusNode _apiUrlFocus;

  List<String>? _available;
  bool _loading = false;
  String? _message;
  // Поиск по доступным моделям (отзыв 25.11, 1cf86141): фильтрует _shown
  // по подстроке без учёта регистра.
  late final TextEditingController _modelSearch = TextEditingController()
    ..addListener(_onSearchChanged);
  void _onSearchChanged() => setState(() {});

  /// Результаты проверки цепочки: модель → что ответил сервер.
  final Map<String, String> _probe = {};
  bool _probing = false;

  /// Состояние таблиц базы знаний: таблица → «128 записей» / «пусто».
  Map<String, String>? _books;
  bool _checkingBooks = false;

  /// Пользователь ввёл собственный ключ, а не пользуется вшитым.
  late bool _ownKey;

  /// Единый трёхпозиционный выбор источника ИИ (решение пользователя,
  /// пункт 11 списка правок) — раньше «Локальный» был отдельной плиткой
  /// сбоку, теперь это такой же равноправный третий вариант, как
  /// встроенный/свой ключ, и выбор одного выключает остальные.
  late String _mode; // 'builtin' | 'ownKey' | 'local'

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
    _db = context.read<AppDataStore>().db;
    _settings = AiSettings(_db);
    _personalAuth = SupabaseAuthService(_db);
    // Режим доступа помним отдельно от ключа: переключение на бесплатный
    // доступ не стирает свой ключ, его адрес и его цепочку моделей
    // (отзыв 27: «мой ключ пропал, желательно чтобы он сохранялся»).
    _ownKey = _settings.accessMode == 'ownKey';
    _mode =
        _settings.accessMode == 'pc' ? 'pc' : (_ownKey ? 'ownKey' : 'builtin');
    // Поле своего ключа всегда заполнено сохранённым ключом (даже когда
    // выбран бесплатный доступ) — при возврате на «Свой ключ» он на месте.
    _key = TextEditingController(text: _settings.savedOwnKey);
    // Адрес СВОЕГО ключа; по умолчанию (OpenRouter) поле пустое.
    final ownBase = _settings.savedOwnBaseUrl;
    _apiBaseUrl = TextEditingController(
        text: ownBase == AiSettings.defaultApiBaseUrl ? '' : ownBase);
    _pcUrl = TextEditingController(text: _settings.pcBaseUrl);
    _pcToken = TextEditingController(text: _settings.pcToken);
    _pcModel = TextEditingController(text: _settings.pcModel);
    // Свой ключ — своя цепочка; бесплатный доступ — своя (бесплатная) цепочка.
    _models = TextEditingController(
        text: _ownKey ? _settings.rawOwnModels : _settings.models.join('\n'));
    _customInstructions =
        TextEditingController(text: _settings.customInstructions);
    _geminiKey = TextEditingController(text: _settings.geminiKey);
    _visionKey = TextEditingController(text: _pref('ai_vision_key'));
    _visionModel =
        TextEditingController(text: _pref('ai_vision_model') ?? 'gpt-4o-mini');
    _apiUrlFocus = FocusNode();
    _baseInstructions = TextEditingController(
        text: _settings.baseInstructionsOverride.isEmpty
            ? AiContext.defaultBasePrompt
            : _settings.baseInstructionsOverride);
  }

  @override
  void dispose() {
    _key.dispose();
    _apiBaseUrl.dispose();
    _pcUrl.dispose();
    _pcToken.dispose();
    _pcModel.dispose();
    _models.dispose();
    _customInstructions.dispose();
    _baseInstructions.dispose();
    _geminiKey.dispose();
    _apiUrlFocus.dispose();
    _modelSearch.removeListener(_onSearchChanged);
    _modelSearch.dispose();
    super.dispose();
  }

  /// Со встроенным ключом предел заметно уже — экран использует ЭТОТ
  /// геттер (не `_settings.customInstructionsLimit`), чтобы предел в UI
  /// менялся сразу при переключении сегмента, не дожидаясь "Сохранить".
  int get _customInstructionsLimit => _mode == 'ownKey'
      ? AiSettings.customInstructionsLimitOwnKey
      : AiSettings.customInstructionsLimitBuiltIn;

  void _save() {
    // Отзыв 27: ключ, адрес и цепочка своего ключа сохраняются ВСЕГДА —
    // переключение на бесплатный доступ их больше не стирает.
    _settings.accessMode = _mode;
    _settings.apiKey = _key.text;
    _settings.apiBaseUrl = _apiBaseUrl.text.isEmpty
        ? AiSettings.defaultApiBaseUrl
        : _apiBaseUrl.text;
    if (_mode == 'ownKey') {
      _settings.models = _models.text.split('\n');
    } else if (_mode == 'builtin') {
      // Бесплатная цепочка хранится отдельно и не перетирает модели своего ключа.
      _settings.builtinModels = _models.text.split('\n');
    }
    if (_mode == 'pc') {
      _settings.pcBaseUrl = _pcUrl.text;
      _settings.pcToken = _pcToken.text;
      _settings.pcModel = _pcModel.text;
    }
    final rawInstructions = _customInstructions.text;
    _settings.customInstructions =
        rawInstructions.length > _customInstructionsLimit
            ? rawInstructions.substring(0, _customInstructionsLimit)
            : rawInstructions;
    _settings.geminiKey = _geminiKey.text;
    // Не храним копию дефолтного текста как «переопределение» — override
    // пустой, если пользователь его не менял (или вручную вернул как было).
    _settings.baseInstructionsOverride =
        _baseInstructions.text.trim() == AiContext.defaultBasePrompt.trim()
            ? ''
            : _baseInstructions.text;
    // "Сохранить" — это закрыть экран настроек, а не остаться на нём:
    // настройки — не рабочий экран, к которому возвращаются, а разовое
    // действие, после которого логично вернуться туда, откуда пришёл.
    Navigator.of(context).pop();
  }

  List<String> _shown = const []; // доступные модели без уже добавленных

  Future<void> _loadModels() async {
    setState(() {
      _loading = true;
      _message = null;
    });
    try {
      final list =
          await AiService(_settings).fetchFreeModels(freeOnly: !_ownKey);
      setState(() => _available = list);
    } catch (e) {
      setState(() => _message = friendlyError(e));
    } finally {
      setState(() => _loading = false);
    }
  }

  /// Прогоняет цепочку по очереди, а не разом: параллельные запросы с
  /// одного ключа провайдеры охотно встречают ответом 429, и проверка
  /// начинает врать про живые модели.
  Future<void> _probeModels() async {
    // Проверяем то, что сейчас в поле, даже если пользователь ещё не
    // нажал «Сохранить» — иначе проверка идёт не по тому списку,
    // который человек видит перед собой.
    final list = _models.text
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (list.isEmpty) return;

    setState(() {
      _probing = true;
      _probe.clear();
      _message = null;
    });

    final service = AiService(_settings);
    for (final model in list) {
      final result = await service.probeModel(model);
      if (!mounted) return;
      setState(() => _probe[model] = result);
      // Пауза между запросами (пункт 7 списка правок): без неё подряд
      // идущие запросы с одного ключа провайдеры иногда встречают сбоем
      // — не 429 явным текстом, а обрывком ответа, который выглядит как
      // "модель не ответила", хотя дело не в самой модели.
      if (model != list.last)
        await Future.delayed(const Duration(milliseconds: 400));
    }
    if (!mounted) return;
    // Рабочие модели остаются в порядке, который написал пользователь,
    // неответившие уходят в конец списка (решение пользователя, пункт 3
    // списка правок) — так цепочка сама чинится по итогам проверки, а не
    // только показывает, что где-то что-то не отвечает.
    final working = [
      for (final m in list)
        if (_probeOk(_probe[m] ?? '')) m
    ];
    final failing = [
      for (final m in list)
        if (!_probeOk(_probe[m] ?? '')) m
    ];
    setState(() {
      _models.text = [...working, ...failing].join('\n');
      _probing = false;
    });
  }

  /// Встроенный ключ: одна кнопка вместо ручного набора цепочки. Тянет
  /// список бесплатных моделей у OpenRouter и просит уже настроенную
  /// (пусть даже дефолтную) цепочку отсортировать его по пригодности для
  /// задачи ассистента — решение пользователя, пункт 3 списка правок.
  Future<void> _autoConfigureModels() async {
    setState(() {
      _loading = true;
      _message = null;
    });
    try {
      final service = AiService(_settings);
      final free = await service.fetchFreeModels(freeOnly: !_ownKey);
      if (free.isEmpty) throw AiException(tr('Бесплатных моделей сейчас нет'));
      // Без опроса ИИ: берём самые свежие бесплатные модели (список уже отсортирован по дате выхода).
      final ranked = free.take(8).toList();
      // Бесплатная цепочка — в своё хранилище, модели своего ключа не трогаем.
      if (_ownKey) {
        _settings.models = ranked;
      } else {
        _settings.builtinModels = ranked;
      }
      setState(() {
        _models.text = ranked.join('\n');
        _message = tr('Подобрано моделей: {length}', {'length': ranked.length});
      });
    } catch (e) {
      setState(() => _message = friendlyError(e));
    } finally {
      setState(() => _loading = false);
    }
  }

  /// Считает записи в подключённых таблицах — общей базе (вшита) и
  /// личных, которые пользователь выбрал в настройках учётной записи.
  Future<void> _checkBooks() async {
    setState(() {
      _checkingBooks = true;
      _books = null;
    });
    final status = await KnowledgeService(
      _settings,
      db: _db,
      aiService: AiService(_settings),
      personalAuth: _personalAuth,
    ).tableStatus();
    if (!mounted) return;
    setState(() {
      _books = status;
      _checkingBooks = false;
    });
  }

  /// Ответ проверки считаем успешным по нашему же формату строки —
  /// probeModel возвращает либо «ответила за …», либо текст ошибки.
  static bool _probeOk(String result) => result.startsWith('ответила');

  /// Раздел настроек: отдельная карточка с рамкой и компактными отступами — строки
  /// и блоки не сливаются в один длинный список.
  Widget _card(List<Widget> children) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 0,
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: children),
      ),
    );
  }

  String? _pref(String key) {
    final r = _db.db.select('SELECT hex FROM color_prefs WHERE key = ?', [key]);
    return r.isEmpty ? null : '${r.first['hex']}';
  }

  void _setPref(String key, String value) => _db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [key, value]);

  /// Проверка доступа к моделям раздела «Зрение»: запрашивает список моделей
  /// у провайдера тем же ключом (отзыв владельца 26.11 — тест в каждом разделе).
  Future<void> _checkVision() async {
    final key = _visionKey.text.trim().isNotEmpty
        ? _visionKey.text.trim()
        : _settings.apiKey;
    if (key.isEmpty) {
      setState(() => _visionResult =
          tr('Нужен ключ: свой в разделе «Зрение» или общий в «Общих»'));
      return;
    }
    setState(() {
      _visionBusy = true;
      _visionResult = null;
    });
    try {
      final base = _settings.apiBaseUrl;
      final res = await http.get(Uri.parse('$base/models'), headers: {
        'Authorization': 'Bearer $key',
      }).timeout(const Duration(seconds: 20));
      if (res.statusCode >= 400) {
        setState(() => _visionResult =
            tr('Провайдер ответил кодом {s}', {'s': res.statusCode}));
        return;
      }
      final data = jsonDecode(res.body);
      final ids = <String>[
        if (data is Map && data['data'] is List)
          for (final m in data['data'] as List)
            if (m is Map && m['id'] is String) m['id'] as String,
      ];
      final want = _visionModel.text.trim();
      final found = ids.any((id) => id == want || id.contains(want));
      setState(() => _visionResult = found
          ? tr('Модель {m} доступна на этом ключе', {'m': want})
          : tr('Модели {m} нет среди {n} доступных — выберите другую',
              {'m': want, 'n': ids.length}));
    } catch (e) {
      setState(() => _visionResult = friendlyError(e));
    } finally {
      if (mounted) setState(() => _visionBusy = false);
    }
  }

  @override
  @override
  Widget build(BuildContext context) {
    return ModuleGuard(module: AppModule.assistant, child: _content(context));
  }

  Widget _content(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final topInset = MediaQuery.paddingOf(context).top;
    // Отзыв 27: «белая полоса плавающая при открытии клавиатуры».
    // При resizeToAvoidBottomInset тело сжималось под клавиатуру, и в
    // освободившейся полосе над клавиатурой просвечивал фон Scaffold
    // (светлый). Теперь фон с обоями остаётся на весь экран, а клавиатуру
    // компенсирует нижний отступ списка — поле ввода всё так же уезжает
    // вверх прокруткой.
    final keyboardInset =
        kIsWeb ? 0.0 : MediaQuery.viewInsetsOf(context).bottom;
    return Scaffold(
      extendBodyBehindAppBar: true,
      resizeToAvoidBottomInset: false,
      appBar: GlassHeader(
        title: Text(tr('Ассистент'),
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w600)),
        actions: [
          GlassCircleButton(
              icon: const BoldIcon(Icons.check),
              tooltip: tr('Сохранить'),
              onTap: _save),
        ],
      ),
      body: AppBackdrop(
          kind: 'settings',
          child: ListView(
            padding: EdgeInsets.fromLTRB(
                16, topInset + GlassHeader.height + 8, 16, 32 + keyboardInset),
            children: [
              _card([
                SegmentedButton<AiSettingsTab>(
                  showSelectedIcon: false,
                  // Отзыв 31: вкладки не были обёрнуты в tr() — не переводились.
                  segments: [
                    ButtonSegment(
                        value: AiSettingsTab.general, label: Text(tr('Общие'))),
                    ButtonSegment(
                        value: AiSettingsTab.memory, label: Text(tr('Память'))),
                    ButtonSegment(
                        value: AiSettingsTab.voice,
                        label: Text(tr('Озвучивание'))),
                    ButtonSegment(
                        value: AiSettingsTab.vision, label: Text(tr('Зрение'))),
                  ],
                  selected: {_tab},
                  onSelectionChanged: (s) => setState(() => _tab = s.first),
                ),
              ]),
              if (_tab == AiSettingsTab.general)
                _card([
                  SectionHeader(
                    title: tr('Доступ'),
                    subtitle: switch (_mode) {
                      'ownKey' => tr(
                          'Плата взимается поставщиком услуг (возможности, скорость, расход зависят от выбранной LLM модели)'),
                      'pc' => tr(
                          'Личный ИИ на домашнем ПК: модель считает ПК, данные не уходят в облако'),
                      _ => tr('Бесплатный облачный сервис'),
                    },
                  ),
                  const SizedBox(height: 12),
                  // Один трёхпозиционный выбор вместо отдельной плитки «Локальная
                  // модель» сбоку — Локальный теперь равноправная альтернатива
                  // облаку, а не довесок (решение пользователя, пункт 11).
                  SegmentedButton<String>(
                    segments: [
                      ButtonSegment(
                          value: 'builtin', label: Text(tr('Бесплатный'))),
                      ButtonSegment(
                          value: 'ownKey', label: Text(tr('Свой ключ'))),
                      ButtonSegment(value: 'pc', label: Text(tr('ПК'))),
                    ],
                    selected: {_mode},
                    showSelectedIcon: false,
                    onSelectionChanged: (v) => setState(() {
                      _mode = v.first;
                      _ownKey = _mode == 'ownKey';
                      // Режим доступа применяем сразу: от него зависит, чей ключ,
                      // адрес API и цепочка моделей используются (в т.ч. при
                      // «Подобрать модели» до нажатия «Сохранить»).
                      _settings.accessMode = _mode;
                      // Ключ, адрес и модели своего ключа не трогаем: при
                      // переключении меняется только то, какая цепочка показана.
                      if (_mode != 'pc') {
                        _models.text = _ownKey
                            ? _settings.rawOwnModels
                            : _settings.models.join('\n');
                      }
                    }),
                  ),
                  if (_ownKey) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _key,
                      decoration: const InputDecoration(labelText: 'API Key'),
                      obscureText: true,
                    ),
                    const SizedBox(height: 12),
                    // Отзыв 25.11 (1cf86141): готовые поставщики LLM под рукой —
                    // чип подставляет адрес, ключ в поле API Key не трогается.
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final e in _llmProviders.entries)
                          ActionChip(
                            label:
                                Text(e.key, style: theme.textTheme.labelSmall),
                            tooltip: e.value,
                            onPressed: () => setState(() {
                              _apiBaseUrl.text = e.value;
                              // Не оставляем модели другого провайдера: у DeepSeek
                              // свои имена, у OpenRouter — бесплатный список.
                              if (e.key == 'OpenRouter') {
                                _models.text =
                                    AiSettings.defaultModels.join('\n');
                              } else if (e.key == 'DeepSeek') {
                                _models.text =
                                    'deepseek-flash\ndeepseek-v4-pro';
                              } else {
                                _models.clear();
                              }
                            }),
                          ),
                        ActionChip(
                          label: Text(tr('Своя ссылка'),
                              style: theme.textTheme.labelSmall),
                          onPressed: () {
                            setState(() => _apiBaseUrl.clear());
                            FocusScope.of(context).requestFocus(_apiUrlFocus);
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _apiBaseUrl,
                      focusNode: _apiUrlFocus,
                      decoration: InputDecoration(
                        labelText: 'URL',
                        helperText: tr(
                            'Адрес API вашего ИИ-сервиса: любого, который понимает формат запросов OpenAI (OpenRouter, свой сервер и другие)'),
                      ),
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                    ),
                  ] else if (_mode == 'pc') ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _pcUrl,
                      decoration: const InputDecoration(
                        labelText: 'URL шлюза на ПК',
                        helperText:
                            'Например http://192.168.1.10:11435/v1 — адрес из карточки «Личный шлюз модели» в Nexus PC',
                      ),
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _pcToken,
                      decoration: const InputDecoration(
                        labelText: 'Токен шлюза',
                        helperText:
                            'Скопируйте поле «Токен шлюза (bearer)» из настроек Nexus PC; это не API-ключ OpenRouter',
                      ),
                      autocorrect: false,
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _pcModel,
                      decoration: const InputDecoration(
                        labelText: 'Модель на ПК',
                        helperText:
                            'То же имя, что выбрано в настройках ИИ на ПК (поле модели в карточке шлюза)',
                      ),
                      autocorrect: false,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      tr('Режим A: ПК только считает модель. Диалог и память остаются в вашей базе; инструменты ПК не используются. Для сложных задач с инструментами используйте «Домашний ПК».'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ] else if (_mode == 'builtin' &&
                      AiSettings.testApiKey.isEmpty) ...[
                    // Ключ подставляется на сборке (--dart-define). Если его
                    // туда не передали, «ключ из сборки» — это пустая строка, и
                    // ассистент будет молча получать 401. Сказать об этом здесь
                    // дешевле, чем разбираться по ошибке в чате.
                    const SizedBox(height: 12),
                    Text(
                      tr('Бесплатные модели работают через сервер без входа в мессенджер. Можно также переключиться на «Свой ключ» и вставить свой.'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.error,
                          ),
                    ),
                  ],
                ]),
              // Озвучка финалов: отдельный блок и свой ключ (отзыв владельца
              // 26.11 — не у каждого ключа есть доступ к моделям озвучки).
              if (_tab == AiSettingsTab.voice)
                _card([
                  SectionHeader(
                    title: tr('Озвучка финалов'),
                    subtitle:
                        tr('Диктор голосом модели вместо голоса телефона'),
                  ),
                  const SizedBox(height: 12),
                  FinalsVoicePanel(db: _db),
                ]),
              if (_tab == AiSettingsTab.general)
                _card([
                  SectionHeader(
                    title: tr('Поиск в интернете'),
                    subtitle: tr(
                        'Провайдер поиска: Gemini (ключ Google) или свой Tavily. Ключ хранится в защищённом хранилище.'),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _settings.searchProvider,
                    decoration:
                        InputDecoration(labelText: tr('Провайдер поиска')),
                    items: const [
                      DropdownMenuItem(value: 'gemini', child: Text('Gemini')),
                      DropdownMenuItem(value: 'tavily', child: Text('Tavily')),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      _settings.searchProvider = v;
                      setState(() {});
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    initialValue: _settings.tavilyKey,
                    obscureText: true,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: 'Tavily API Key',
                      helperText: tr('Бесплатный ключ: tavily.com'),
                    ),
                    onChanged: (v) => _settings.tavilyKey = v,
                  ),
                  const SizedBox(height: 12),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _geminiKey,
                    builder: (context, v, _) => TextField(
                      controller: _geminiKey,
                      obscureText: true,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: 'Gemini API Key',
                        suffixIcon: v.text.isNotEmpty
                            ? null
                            : Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: ActionChip(
                                  visualDensity: VisualDensity.compact,
                                  avatar:
                                      const Icon(Icons.arrow_outward, size: 16),
                                  label: Text(tr('Получить')),
                                  onPressed: () => launchUrl(
                                    Uri.parse(
                                        'https://aistudio.google.com/apikey'),
                                    mode: LaunchMode.externalApplication,
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ),
                ]),
              if (_tab == AiSettingsTab.memory)
                _card([
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.psychology_outlined),
                    title: Text(tr('Память ассистента')),
                    subtitle: Text(tr(
                        'Что он помнит о прошлых разговорах: смотреть и стирать')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const AiMemoryScreen())),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.menu_book_outlined),
                    title: Text(tr('База знаний ИИ')),
                    subtitle: Text(tr(
                        'PDF и DOCX: загрузить книги и документы для ответов ассистента')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const AiKnowledgeScreen())),
                  ),
                ]),
              // Отзыв 20: доступ ИИ к данным — понятными категориями, а не сырыми таблицами.
              if (_tab == AiSettingsTab.memory)
                _card([
                  Text(tr('Доступ ИИ к моим данным'),
                      style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(
                      tr('Что ассистент может видеть. Это категории данных, а не таблицы; выключенное он не получит.'),
                      style: theme.textTheme.bodySmall),
                  for (final key in AiDataAccess.keys)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr(AiDataAccess.labels[key]!)),
                      value: AiDataAccess.isOn(_db, key),
                      onChanged: (v) =>
                          setState(() => AiDataAccess.set(_db, key, v)),
                    ),
                ]),
              if (_tab == AiSettingsTab.memory)
                _card([
                  SectionHeader(title: tr('Инструкция ассистенту')),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _customInstructions,
                    minLines: 2,
                    maxLines: 6,
                    maxLength: _customInstructionsLimit,
                    decoration: InputDecoration(
                        labelText: tr('Что ещё должен знать ИИ')),
                  ),
                  const SizedBox(height: 12),
                  // Встроенные правила ассистента — видны пользователю, а не
                  // только зашиты в коде, и их можно переписать целиком (решение
                  // пользователя, пункты 2/3/6 списка правок).
                  Theme(
                    data: theme.copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text(tr('Встроенные правила ассистента'),
                          style: theme.textTheme.bodyMedium),
                      children: [
                        if (_editingBase) ...[
                          Text(
                            tr('Осторожно: формат ```chart/```exercise/```note/```feedback должен остаться в тексте — иначе перестанут работать графики и предложения упражнений/заметок/отзыва.'),
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: theme.colorScheme.error),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _baseInstructions,
                            minLines: 6,
                            maxLines: 20,
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              TextButton(
                                onPressed: () => setState(() {
                                  _baseInstructions.text =
                                      AiContext.defaultBasePrompt;
                                }),
                                child: Text(tr('Восстановить по умолчанию')),
                              ),
                              const Spacer(),
                              TextButton(
                                onPressed: () =>
                                    setState(() => _editingBase = false),
                                child: Text(tr('Готово')),
                              ),
                            ],
                          ),
                        ] else ...[
                          SelectableText(
                            _baseInstructions.text,
                            style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant),
                          ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: () =>
                                  setState(() => _editingBase = true),
                              child: Text(tr('Редактировать')),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ]),
              // Окно выбора цепочки моделей нужно, только когда пользователь
              // сам подставляет ключ — со встроенным ключом ручной выбор
              // модели заменяет одна кнопка ниже (решение пользователя,
              // пункт 2 списка правок).
              if (_tab == AiSettingsTab.general)
                _card([
                  if (_ownKey) ...[
                    SectionHeader(
                      title: tr('Модели'),
                      subtitle: tr('Список используемых ИИ моделей'),
                      trailing: _loading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : TextButton(
                              onPressed: _loadModels,
                              child: Text(tr('Обновить'))),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _models,
                      minLines: 3,
                      maxLines: 8,
                      decoration: InputDecoration(
                          labelText: tr('ИИ модели (по одной в строке)')),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: _probing ? null : _probeModels,
                          icon: _probing
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.check_circle_outline,
                                  size: 18),
                          label: Text(tr('Тест ИИ')),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            tr('Проверка ИИ моделей'),
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                    if (_probe.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      for (final e in _probe.entries)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                _probeOk(e.value)
                                    ? Icons.check_circle
                                    : Icons.cancel_outlined,
                                size: 16,
                                color: _probeOk(e.value)
                                    ? Colors.green.shade600
                                    : cs.error,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text.rich(
                                  TextSpan(children: [
                                    TextSpan(
                                      text: '${e.key}\n',
                                      style: theme.textTheme.labelSmall,
                                    ),
                                    TextSpan(
                                      text: e.value,
                                      style:
                                          theme.textTheme.labelSmall?.copyWith(
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ]),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                    if (_available != null) ...[
                      const SizedBox(height: 12),
                      // Уже добавленные модели из списка доступных пропадают; при
                      // активном поиске остаются только совпавшие по подстроке
                      // (отзыв 25.11, 1cf86141). Список не загружен (_shown пуст) —
                      // работает как раньше.
                      Builder(builder: (_) {
                        final used = _models.text
                            .split(RegExp(r'[\r\n]+'))
                            .map((e) => e.trim())
                            .toSet();
                        final all = [
                          for (final m in _available!)
                            if (!used.contains(m)) m
                        ];
                        final q = _modelSearch.text.trim().toLowerCase();
                        _shown = q.isEmpty
                            ? all
                            : [
                                for (final m in all)
                                  if (m.toLowerCase().contains(q)) m
                              ];
                        return const SizedBox.shrink();
                      }),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _modelSearch,
                        decoration: InputDecoration(
                          labelText: tr('Поиск среди доступных моделей'),
                          prefixIcon: const Icon(Icons.search),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _modelSearch.text.trim().isEmpty
                            ? tr(
                                'Бесплатные модели сейчас ({p}) — нажмите, чтобы добавить:',
                                {
                                    'p': _shown.length
                                  })
                            : tr(
                                'Найдено по поиску ({p}) — нажмите, чтобы добавить:',
                                {'p': _shown.length}),
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final m in _shown)
                            ActionChip(
                              label: Text(m, style: theme.textTheme.labelSmall),
                              onPressed: () => setState(() {
                                final lines = _models.text
                                    .split('\n')
                                    .where((e) => e.trim().isNotEmpty)
                                    .toList();
                                if (!lines.contains(m)) lines.add(m);
                                _models.text = lines.join('\n');
                              }),
                            ),
                        ],
                      ),
                    ],
                  ] else ...[
                    SectionHeader(title: tr('Модели')),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: _loading ? null : _autoConfigureModels,
                          icon: _loading
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.auto_fix_high, size: 18),
                          label: Text(tr('Подобрать модели')),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            tr('Переподключить доступные модели'),
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      tr('Сейчас в цепочке: {length} модел{p}', {
                        'length': _settings.models.length,
                        'p': _settings.models.length == 1
                            ? tr('ь')
                            : _settings.models.length < 5
                                ? tr('и')
                                : tr('ей')
                      }),
                      style: theme.textTheme.bodySmall,
                    ),
                    // Отзыв 27: видно, КАКИЕ бесплатные модели сейчас в цепочке
                    // (раньше было только число, и после переключения со своего
                    // ключа казалось, что доступна одна модель).
                    const SizedBox(height: 6),
                    Text(
                      _settings.models.join(' · '),
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ]),
              // Справочные материалы — для всех (решение пользователя).
              if (_tab == AiSettingsTab.memory)
                _card([
                  SectionHeader(
                    title: tr('Справочные материалы'),
                    subtitle: tr(
                        'Книги и правила стрельбы встроены в приложение — подключать вручную не нужно. Свои таблицы добавляются в настройках учётной записи.'),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: _checkingBooks ? null : _checkBooks,
                        icon: _checkingBooks
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.storage_outlined, size: 18),
                        label: Text(tr('Проверить базу')),
                      ),
                      const SizedBox(width: 10),
                      if (_books != null)
                        Expanded(
                          child: Text(
                            _books!.entries
                                .map((e) => '${tr(e.key)}: ${e.value}')
                                .join(' · '),
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                    ],
                  ),
                ]),
              if (_tab == AiSettingsTab.vision)
                _card([
                  SectionHeader(
                    title: tr('ИИ-зрение, генерация и анализ изображений'),
                    subtitle: tr(
                        'Пока функции зрения не включены — здесь заранее настраиваются ключ и модель'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _visionKey,
                    obscureText: true,
                    onChanged: (v) => _setPref('ai_vision_key', v.trim()),
                    decoration: InputDecoration(
                      labelText: tr('Свой ключ для зрения (необязательно)'),
                      helperText: tr(
                          'Пусто — используется общий ключ из раздела «Общие»'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _visionModel,
                    onChanged: (v) => _setPref('ai_vision_model', v.trim()),
                    decoration: InputDecoration(
                      labelText: tr('Модель зрения'),
                      helperText: tr('Например gpt-4o-mini, qwen2.5-vl, llava'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    FilledButton.icon(
                      onPressed: _visionBusy ? null : _checkVision,
                      icon: _visionBusy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.visibility_outlined),
                      label: Text(tr('Проверить доступ')),
                    ),
                  ]),
                  if (_visionResult != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(_visionResult!,
                          style: theme.textTheme.bodySmall),
                    ),
                ]),
              if (_message != null) ...[
                const SizedBox(height: 20),
                Text(_message!, style: theme.textTheme.bodySmall),
              ],
            ],
          )),
    );
  }
}

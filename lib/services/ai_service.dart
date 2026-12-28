import '../logic/ai_context.dart';
import '../theme/backdrop_tint.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import '../i18n/i18n.dart';
import '../voice/voice_control.dart' show VoiceSettings;
import 'ai_settings.dart';

/// Ответ модели: текст плюс, если был, разобранный блок графика или
/// предложенного упражнения.
class AiReply {
  final String text;
  final Map<String, dynamic>? chart;
  final String model;

  /// Рассуждения модели, если она их выдала. Не выбрасываем, а
  /// показываем в чате отдельным свёрнутым блоком — так и ответ читаем,
  /// и видно, на чём модель основывалась.
  final String? reasoning;

  /// Предложенное упражнение (раздел 19 старого ТЗ: "создание
  /// упражнения по свободному описанию силами ассистента с показом
  /// результата на подтверждение"). Уже провалидировано белым списком —
  /// см. `AiService._splitExercise`; в интерфейсе только жмут "Создать".
  final Map<String, dynamic>? exercise;

  /// Предложенная заметка в дневник тренера (```note) — тот же принцип,
  /// что у `exercise`, только для тренерского режима чата.
  final Map<String, dynamic>? note;

  /// Модель 3D из каталога (```3d): id и имя для открытия во вьюере.
  final Map<String, dynamic>? model3d;

  /// Предложенная операция PDF (```pdf): merge/split/convert/info.
  final Map<String, dynamic>? pdfAction;

  /// Предложенный отзыв о приложении (```feedback), пункт 10 списка
  /// правок — тоже показ-на-подтверждение, не отправляется молча.
  final Map<String, dynamic>? feedback;

  /// Предложенные настройки оформления (```appearance) - применяются кнопкой, с отменой.
  final Map<String, dynamic>? appearance;

  const AiReply({
    required this.text,
    required this.model,
    this.chart,
    this.reasoning,
    this.exercise,
    this.note,
    this.feedback,
    this.appearance,
    this.model3d,
    this.pdfAction,
  });
}

class AiException implements Exception {
  final String message;
  const AiException(this.message);
  @override
  String toString() => message;
}

/// Упёрлись в лимит бесплатных моделей — общий на ВСЕ модели `:free`
/// сразу (аккаунт/ключ OpenRouter, а не конкретная модель). Отдельный
/// тип нужен, чтобы `ask()` не перебирал ещё семь моделей подряд,
/// каждая из которых упрётся в тот же самый лимит: это не только
/// бесполезно, а ЕЩЁ БЫСТРЕЕ исчерпывает и без того ограниченную
/// квоту — пользователь сообщил, что после "лимит исчерпан" ошибка не
/// проходила, даже когда лимит уже сбросился и прямой запрос к
/// OpenRouter той же моделью отвечал нормально. Корень: один вопрос в
/// чате уже бил по лимиту минимум восемь раз подряд (по одному на
/// каждую модель цепочки), и повторная попытка почти сразу набирала
/// тот же лимит заново.
class RateLimitedException extends AiException {
  const RateLimitedException(super.message);
}

/// Клиент OpenRouter с перебором моделей и чтением «книг».
///
/// Все бесплатные модели рано или поздно отвечают отказом (кончился
/// дневной лимит, модель убрали, перегруз), поэтому запрос идёт по
/// цепочке: не ответила первая — пробуем следующую. Наверх ошибка
/// уходит, только если не ответила ни одна.
class AiService {
  final AiSettings settings;
  final http.Client _client;

  AiService(this.settings, {http.Client? client})
      : _client = client ?? http.Client();

  static const String defaultBase = 'https://openrouter.ai/api/v1';

  /// Прокси через сервер звонков: ключи OpenRouter живут в секретах воркера,
  /// и приложение их больше не знает (в APK и веб-сборке ключей нет).
  /// Возвращает адрес воркера и токен входа в мессенджер; null — работаем
  /// напрямую своим ключом (старый режим, оставлен как запас).
  static Future<({String url, String token})?> Function()? proxyProvider;

  /// Настраиваемый адрес API — единственный рычаг на стороне кода
  /// против блокировки openrouter.ai в регионе (пользователь сообщил:
  /// без VPN "исчерпан лимит" на всех моделях, с VPN сразу работает —
  /// это сетевая блокировка, а не лимит, код её не обходит, но можно
  /// указать свой прокси/зеркало с тем же API).
  String get _base => settings.apiBaseUrl;
  static const Duration _timeout = Duration(seconds: 45);

  /// Список бесплатных моделей с сервера — для экрана настроек.
  Future<List<String>> fetchFreeModels({bool freeOnly = true}) async {
    // Через прокси ключей у приложения нет, а список моделей берётся из
    // настроек: нечего и спрашивать у OpenRouter напрямую.
    if (!settings.hasOwnKey && await proxyProvider?.call() != null) {
      return settings.models;
    }
    final res = await _client
        .get(Uri.parse('$_base/models'), headers: _headers())
        .timeout(_timeout);
    if (res.statusCode != 200) {
      throw AiException(
          'Не удалось получить список моделей (${res.statusCode})');
    }
    try {
      final data =
          jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      final list = (data['data'] as List?) ?? const [];
      final free = <String>[];
      final created = <String, num>{};
      for (final m in list) {
        if (m is! Map) continue;
        final id = m['id'];
        final pricing = m['pricing'];
        if (id is! String || pricing is! Map) continue;
        final prompt = double.tryParse('${pricing['prompt']}') ?? 1;
        final completion = double.tryParse('${pricing['completion']}') ?? 1;
        // Только текстовые чат-модели: музыкальные (lyria), модерация (safety) и прочие с нетекстовым выходом ассистенту не годятся.
        final out = (m['architecture'] is Map)
            ? (m['architecture'] as Map)['output_modalities']
            : null;
        final textOnly = out is! List ||
            (out.contains('text') && out.every((e) => e == 'text'));
        final isFree = prompt == 0 && completion == 0;
        if ((!freeOnly || isFree) && textOnly && !id.contains('safety')) {
          free.add(id);
          created[id] = m['created'] is num ? m['created'] as num : 0;
        }
      }
      // Самые свежие модели — первыми (по дате выхода с сервера), при равенстве — по названию.
      free.sort((a, b) {
        final c = created[b]!.compareTo(created[a]!);
        return c != 0 ? c : a.compareTo(b);
      });
      return free;
    } catch (_) {
      // Сервер ответил 200, но не тем форматом, что мы ждём (сменился
      // API, временная заглушка вместо JSON) — пользователю нужна не
      // тарабарщина из FormatException, а понятная просьба повторить.
      throw const AiException(
          'Не удалось разобрать ответ моделей — попробуйте ещё раз');
    }
  }

  /// Проверка одной модели: жива ли она вообще и доходит ли до ответа.
  ///
  /// Бесплатные модели на OpenRouter живут своей жизнью: одну убрали,
  /// вторая отдаётся только «агентным средам», у третьей провайдер не
  /// разрешён в настройках аккаунта, четвёртая отвечает «привет», но на
  /// настоящем вопросе упирается в лимит токенов посреди рассуждения.
  /// Разбираться в этом по сообщению «ни одна модель не ответила» —
  /// мучение, поэтому проверка вынесена в кнопку.
  ///
  /// Вопрос намеренно с арифметикой и просьбой построить график: модель,
  /// которая на «привет» отвечает, а здесь уходит в рассуждения, для
  /// ассистента бесполезна, и узнать это лучше заранее.
  Future<String> probeModel(String model) async {
    const system = 'You are a sport shooting assistant. Answer briefly, '
        'do not reason out loud. Shots: (0.4, -1.2), (-0.8, 0.3), (1.1, 0.9) mm from the centre.';
    const question =
        'Calculate the mean point of impact for these three shots and add a ```chart block of type bar.';

    final started = DateTime.now();
    try {
      final reply = await _askModel(
        model,
        const [
          {'role': 'system', 'content': system},
          {'role': 'user', 'content': question},
        ],
        settings.apiKey,
      );
      final ms = DateTime.now().difference(started).inMilliseconds;
      final chart = reply.chart == null ? '' : ', график';
      return 'ответила за ${(ms / 1000).toStringAsFixed(1)} с$chart';
    } on AiException catch (e) {
      return e.message;
    } catch (e) {
      return '$e';
    }
  }

  /// Один запрос к модели. `history` — уже готовые сообщения диалога
  /// (роль + текст), без системного промпта: он добавляется здесь.
  Future<AiReply> ask({
    required String systemPrompt,
    required String contextBlock,
    required List<({String role, String text})> history,
    String? booksExcerpt,
    String? task,
    bool json = false,
    bool Function(String text)? accept,

    /// Начинать с очередного ключа по кругу (режим мышления: серия запросов
    /// подряд не должна упираться в минутный лимит одного ключа).
    bool rotateKeys = false,

    /// Режим Think: сначала модели, у которых есть встроенное «мышление»
    /// (reasoning), потом остальные из цепочки; ответ ждём дольше.
    bool preferReasoning = false,

    /// Уровень усилия: fast/standard/deep. Определяет max_tokens.
    AiEffort effort = AiEffort.standard,

    /// Фото к вопросу (чат) — только когда task == 'chat' и выбрана
    /// модель со зрением (кнопка в ai_chat_screen.dart сама решает,
    /// когда её показывать). Молча игнорируется остальными задачами.
    Uint8List? image,
  }) async {
    // Со своим ключом — он один; на встроенном — целый список (пользователь
    // принёс несколько ключей именно на случай, если один упрётся в лимит:
    // "если отвалится один, запуститься другой и так до последнего").
    final system = StringBuffer(systemPrompt)
      ..writeln()
      ..writeln(contextBlock);
    if (booksExcerpt != null && booksExcerpt.isNotEmpty) {
      system
        ..writeln()
        // Заголовок блока — тоже часть промпта и уходит в каждый запрос:
        // было длинное предложение с повтором правил таблиц, стало одно
        // название (отзыв 22.11 — экономия токенов без потери смысла).
        ..writeln('KNOWLEDGE BASE + personal tables:')
        ..writeln(booksExcerpt);
    }
    // Интерфейс не на русском — ответ на языке интерфейса (инструкции
    // модели остаются русскими, это только язык ответа).
    if (I18n.code != 'ru') {
      system
        ..writeln()
        ..writeln(
            'UI language: "${I18n.code}" — reply in it unless the user writes in another language.');
    }

    // Голосовой помощник — отдельная модель (настраивается в «Голосовом управлении»), только выбор действия.
    if (task == 'voice') {
      final vm = VoiceSettings.model(settings.db);
      if (vm != 'auto')
        return _askCloud(system.toString(), history,
            onlyModel: vm, rotateKeys: rotateKeys);
    }
    // Ручной выбор модели в чате (AiSettings.chatModelChoice) — только для
    // task == 'chat'; конкретный id — конкретная облачная модель без перебора.
    final chatChoice = task == 'chat' ? settings.chatModelChoice : 'auto';
    if (chatChoice != 'auto' && chatChoice != 'local') {
      return _askCloud(system.toString(), history,
          onlyModel: chatChoice, image: image, rotateKeys: rotateKeys);
    }
    return _askCloud(system.toString(), history,
        image: image,
        rotateKeys: rotateKeys,
        preferReasoning: preferReasoning,
        effort: effort);
  }

  static final RegExp _reasoningId = RegExp(
      r'reasoning|thinking|think|(^|[/\-])r1([\-:]|$)|qwq|gpt-oss|magistral|cogito|(^|[/\-])o[134]([\-:]|$)|qwen3|deepseek-v3\.[12]|gemini-2\.5|glm-4\.[56]',
      caseSensitive: false);

  /// По названию модели: есть ли у неё встроенное «мышление».
  @visibleForTesting
  static bool looksReasoning(String id) => _reasoningId.hasMatch(id);

  static Set<String>? _reasoningIds;
  static DateTime _reasoningAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Модели, которые сам сервер помечает как умеющие reasoning (поле
  /// supported_parameters списка моделей). Кеш на 6 часов; сбой — пусто, тогда
  /// работает только догадка по названию.
  Future<Set<String>> _reasoningModels() async {
    final cached = _reasoningIds;
    if (cached != null &&
        DateTime.now().difference(_reasoningAt) < const Duration(hours: 6)) {
      return cached;
    }
    final found = <String>{};
    try {
      final res = await _client
          .get(Uri.parse('$_base/models'), headers: _headers())
          .timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final data =
            jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
        for (final m in (data['data'] as List?) ?? const []) {
          if (m is! Map || m['id'] is! String) continue;
          final params = m['supported_parameters'];
          if (params is List && params.contains('reasoning'))
            found.add(m['id'] as String);
        }
      }
    } catch (_) {}
    _reasoningIds = found;
    _reasoningAt = DateTime.now();
    return found;
  }

  /// Цепочка моделей для Think: сначала умеющие рассуждать, потом остальные
  /// (порядок внутри групп сохраняется).
  Future<List<String>> _reasoningFirst(List<String> models) async {
    final known = await _reasoningModels();
    bool r(String m) => known.contains(m) || looksReasoning(m);
    return [...models.where(r), ...models.where((m) => !r(m))];
  }

  /// Ключи, получившие лимит, пока «остывают» минуту.
  static final Map<String, DateTime> _coolUntil = {};
  static int _cursor = 0;

  @visibleForTesting
  static void markLimited(String key) =>
      _coolUntil[key] = DateTime.now().add(const Duration(seconds: 60));

  static final Map<String, DateTime> _modelCoolUntil = {};

  /// Модели, получившие лимит через прокси: раньше прокси-путь не знал
  /// об «остывании» и каждый вопрос начинал с той же залипшей модели.
  static final Map<String, DateTime> _proxyCoolUntil = {};

  @visibleForTesting
  static void markModelLimited(String key, String model) =>
      _modelCoolUntil['$key|$model'] =
          DateTime.now().add(const Duration(seconds: 60));

  /// Модели в порядке перебора: сначала не получавшие лимит за последнюю минуту.
  @visibleForTesting
  static List<String> orderModels(String key, List<String> models) {
    final now = DateTime.now();
    bool cool(String m) => _modelCoolUntil['$key|$m']?.isAfter(now) ?? false;
    return [...models.where((m) => !cool(m)), ...models.where(cool)];
  }

  /// Порядок перебора через прокси: сначала не получавшие лимит.
  @visibleForTesting
  static List<String> orderProxyModels(List<String> models) {
    final now = DateTime.now();
    bool cool(String m) => _proxyCoolUntil[m]?.isAfter(now) ?? false;
    return [...models.where((m) => !cool(m)), ...models.where(cool)];
  }

  @visibleForTesting
  static void resetKeyState() {
    _modelCoolUntil.clear();
    _coolUntil.clear();
    _proxyCoolUntil.clear();
    _cursor = 0;
  }

  /// Порядок перебора ключей: сначала не упиравшиеся в лимит, при [rotate] —
  /// со сдвигом на каждый запрос, чтобы нагрузка шла по кругу.
  @visibleForTesting
  static List<String> orderKeys(List<String> keys, {required bool rotate}) {
    if (keys.length < 2) return keys;
    final now = DateTime.now();
    var ordered = keys;
    if (rotate) {
      final k = _cursor++ % keys.length;
      ordered = [...keys.sublist(k), ...keys.sublist(0, k)];
    }
    bool cool(String k) => (_coolUntil[k]?.isAfter(now)) ?? false;
    return [...ordered.where((k) => !cool(k)), ...ordered.where(cool)];
  }

  /// [onlyModel] — не перебирать список моделей, попробовать только эту
  /// (ручной выбор в чате); `null` — обычное поведение, по очереди.
  /// [image] — прикрепляется к ПОСЛЕДНЕМУ сообщению (формат OpenRouter/
  /// OpenAI `image_url` с data URI) — модель без зрения его просто не
  /// поймёт или ответит с ошибкой, это решает вызывающий код (кнопка
  /// в чате показывается, только когда выбрана модель со зрением).
  Future<AiReply> _askCloud(
    String system,
    List<({String role, String text})> history, {
    String? onlyModel,
    Uint8List? image,
    bool rotateKeys = false,
    bool preferReasoning = false,
    AiEffort effort = AiEffort.standard,
  }) async {
    final chain = onlyModel == null && preferReasoning
        ? await _reasoningFirst(settings.models)
        : settings.models;
    final keys = orderKeys(
        settings.hasOwnKey ? [settings.apiKey] : AiSettings.testApiKeys,
        rotate: rotateKeys);
    // Режим «ПК» всегда идёт напрямую на личный шлюз: встроенный прокси
    // ключей OpenRouter тут не нужен и не должен перехватывать запрос.
    final proxy = settings.usePcMode ? null : await proxyProvider?.call();
    if (keys.isEmpty && proxy == null) {
      throw const AiException(
          'Не задан API Key — укажите его в настройках ассистента');
    }

    final messages = <Map<String, dynamic>>[
      {'role': 'system', 'content': system},
      for (final (i, m) in history.indexed)
        if (image != null && i == history.length - 1)
          {
            'role': m.role,
            'content': [
              {'type': 'text', 'text': m.text},
              {
                'type': 'image_url',
                'image_url': {
                  'url': 'data:image/jpeg;base64,${base64Encode(image)}'
                }
              },
            ],
          }
        else
          {'role': m.role, 'content': m.text},
    ];

    final errors = <String>[];
    var anyRateLimited = false;
    // Через прокси модели перебираем без «ключей»: ключи на воркере.
    // Если прокси не ответил ни одной моделью, а свои ключи есть — тихо
    // уходим на прямой путь, чтобы ассистент не «падал» из-за сервера.
    if (proxy != null) {
      final models = onlyModel != null ? [onlyModel] : orderProxyModels(chain);
      for (final model in models) {
        try {
          return await _askViaProxy(proxy, model, messages,
              timeout: preferReasoning ? const Duration(seconds: 100) : null,
              maxTokens: effort.maxTokens);
        } on RateLimitedException catch (e) {
          anyRateLimited = true;
          _proxyCoolUntil[model] =
              DateTime.now().add(const Duration(seconds: 60));
          errors.add('$model: ${e.message}');
        } on AiException catch (e) {
          errors.add('$model: ${e.message}');
        }
      }
      if (keys.isEmpty) {
        if (anyRateLimited) {
          throw RateLimitedException(
              'Лимит бесплатных моделей исчерпан. Подождите минуту и попробуйте снова — это не поломка приложения.\n${errors.join('\n')}');
        }
        throw AiException('Ни одна модель не ответила.\n${errors.join('\n')}');
      }
      // Есть запасной прямой ключ — продолжаем ниже.
    }
    for (final key in keys) {
      final models = onlyModel != null ? [onlyModel] : orderModels(key, chain);
      var limitedHere = 0;
      for (final model in models) {
        try {
          return await _askModel(model, messages, key,
              timeout: preferReasoning ? const Duration(seconds: 100) : null,
              maxTokens: effort.maxTokens);
        } on RateLimitedException catch (e) {
          // Лимит бывает и у ОДНОЙ модели (провайдер модели, минутный лимит
          // бесплатной), и у всего ключа (суточный). Поэтому модель с
          // лимитом просто «остывает» минуту и идём к следующей модели;
          // суточный лимит ключа (в тексте «per day»/«daily») — сразу
          // к следующему ключу. Раньше первый же 429 бросал весь ключ, и
          // в режиме мышления (много запросов подряд) цепочка обрывалась,
          // хотя другие модели работали.
          anyRateLimited = true;
          limitedHere++;
          markModelLimited(key, model);
          errors.add('$model: лимит (${e.message})');
          if (RegExp(r'per.?day|daily|в сутки', caseSensitive: false)
              .hasMatch(e.message)) {
            markLimited(key);
            break;
          }
          if (limitedHere == models.length) markLimited(key);
        } on AiException catch (e) {
          errors.add('$model: ${e.message}');
        } catch (e) {
          errors.add('$model: $e');
        }
      }
    }

    if (anyRateLimited) {
      throw RateLimitedException(
        'Исчерпан дневной/минутный лимит бесплатных моделей на всех доступных ключах. '
        'Подождите немного и попробуйте снова — это не поломка приложения.\n${errors.join('\n')}',
      );
    }
    throw AiException('Ни одна модель не ответила.\n${errors.join('\n')}');
  }

  /// Один запрос через воркер (`POST /ai`): воркер сам подставляет ключ
  /// OpenRouter и возвращает ответ OpenRouter как есть.
  Future<AiReply> _askViaProxy(
    ({String url, String token}) proxy,
    String model,
    List<Map<String, dynamic>> messages, {
    Duration? timeout,
    int maxTokens = 4000,
  }) async {
    final res = await _client
        .post(
          Uri.parse('${proxy.url}/ai'),
          headers: {
            'Authorization': 'Bearer ${proxy.token}',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'model': model,
            'messages': messages,
            'max_tokens': maxTokens,
            'temperature': 0.3,
            'reasoning': {'exclude': false},
          }),
        )
        .timeout(timeout ?? _timeout);

    final errorMsg = _errorFrom(res);
    final isRateLimit = res.statusCode == 429 ||
        (res.statusCode == 403 &&
            RegExp(r'rate.?limit|too many requests|quota', caseSensitive: false)
                .hasMatch(errorMsg));
    if (isRateLimit) throw RateLimitedException(errorMsg);
    if (res.statusCode != 200) throw AiException(errorMsg);

    final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final choices = data['choices'] as List?;
    if (choices == null || choices.isEmpty) {
      throw const AiException('пустой ответ');
    }
    final message = (choices.first as Map)['message'];
    final content = message?['content'];
    if (content is! String || content.trim().isEmpty) {
      throw const AiException('пустой ответ');
    }
    return _parse(content, message?['reasoning'], model);
  }

  Future<AiReply> _askModel(
    String model,
    List<Map<String, dynamic>> messages,
    String key, {
    Duration? timeout,
    int maxTokens = 4000,
  }) async {
    final res = await _client
        .post(
          Uri.parse('$_base/chat/completions'),
          headers: {..._headers(key), 'Content-Type': 'application/json'},
          body: jsonEncode({
            'model': model,
            'messages': messages,
            // Лимит подняли ДВАЖДЫ: сначала с 900 — рассуждающие модели
            // упирались в него ПОСРЕДИ размышления и до ответа не
            // доходили; затем с 2000 — ответы с графиком/таблицей (блок
            // ```chart, отчёт задания с несколькими графиками сразу)
            // обрезались на середине JSON, и график либо не рисовался,
            // либо получался урезанным (жалоба пользователя — некрасивые
            // графики в чате, почти пустой отчёт после задания).
            // Режим скорости — короче ответ, быстрее ответ модели.
            'max_tokens': maxTokens,
            'temperature': 0.3,
            // Просим отдавать рассуждения ОТДЕЛЬНЫМ полем, а не мешать
            // их в текст ответа. Поддерживают не все модели — поэтому
            // ниже есть ещё два рубежа обороны (поле reasoning и разбор
            // текста в _split).
            'reasoning': {'exclude': false},
          }),
        )
        .timeout(timeout ?? _timeout);

    // 403 бывает и НЕ про лимит (например, провайдер не разрешён в
    // настройках аккаунта) — ложно останавливать всю цепочку из-за
    // такого 403 хуже, чем показать его как обычную ошибку одной
    // модели. 429 — всегда про лимит, тут сомнений нет.
    final errorMsg = _errorFrom(res);
    final isRateLimit = res.statusCode == 429 ||
        (res.statusCode == 403 &&
            RegExp(r'rate.?limit|too many requests|quota', caseSensitive: false)
                .hasMatch(errorMsg));
    if (isRateLimit) {
      throw RateLimitedException(errorMsg);
    }
    if (res.statusCode != 200) {
      throw AiException(errorMsg);
    }
    final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final choices = data['choices'] as List?;
    if (choices == null || choices.isEmpty) {
      throw const AiException('пустой ответ');
    }
    final message = (choices.first as Map)['message'];
    final content = message?['content'];
    if (content is! String || content.trim().isEmpty) {
      throw const AiException('пустой ответ');
    }

    return _parse(content, message?['reasoning'], model);
  }

  /// Разбор текста ответа — общий для облака и локальной модели.
  AiReply _parse(String content, Object? fieldReasoning, String model) {
    // Часть моделей кладёт рассуждения в отдельное поле, часть — прямо
    // в content, а некоторые — в оба места сразу. Склеиваем, но без
    // дублей: иначе один и тот же текст показывался дважды.
    final split = splitReasoning(content.trim());
    final parts = <String>[];
    if (fieldReasoning is String && fieldReasoning.trim().isNotEmpty) {
      parts.add(fieldReasoning.trim());
    }
    final inline = split.$2;
    if (inline != null &&
        !parts.any((p) => p.contains(inline) || inline.contains(p))) {
      parts.add(inline);
    }
    final reasoning = parts.join('\n\n');

    final parsedChart = splitChart(split.$1);
    final parsedExercise = _splitExercise(parsedChart.$1);
    final parsedApp = splitAppearance(parsedExercise.$1);
    final parsedNote = _splitNote(parsedApp.$1);
    final parsedFeedback = _splitFeedback(parsedNote.$1);
    final parsedModel = _splitModel3d(parsedFeedback.$1);
    final parsedPdf = _splitPdf(parsedModel.$1);

    // Ответ может состоять ТОЛЬКО из tool-блока (например, ```exercise):
    // это нормальный ответ, а не «модель не дошла» (аудит Синего).
    final hasTool = parsedChart.$2 != null ||
        parsedExercise.$2 != null ||
        parsedNote.$2 != null ||
        parsedFeedback.$2 != null ||
        parsedApp.$2 != null ||
        parsedModel.$2 != null ||
        parsedPdf.$2 != null;
    if (parsedPdf.$1.trim().isEmpty && !hasTool) {
      throw const AiException('модель не дошла до ответа');
    }

    return AiReply(
      text: parsedPdf.$1,
      chart: parsedChart.$2,
      exercise: parsedExercise.$2,
      note: parsedNote.$2,
      feedback: parsedFeedback.$2,
      appearance: parsedApp.$2,
      model3d: parsedModel.$2,
      pdfAction: parsedPdf.$2,
      model: model,
      reasoning: reasoning.isEmpty ? null : reasoning,
    );
  }

  Map<String, String> _headers([String? key]) => {
        'Authorization': 'Bearer ${key ?? settings.apiKey}',
        // OpenRouter просит указывать источник запроса.
        'HTTP-Referer': 'https://github.com/shooting-app',
        'X-Title': 'Shooting App',
      };

  String _errorFrom(http.Response res) {
    try {
      final data = jsonDecode(utf8.decode(res.bodyBytes));
      if (data is Map && data['error'] is Map) {
        return '${res.statusCode} ${data['error']['message']}';
      }
    } catch (_) {
      // тело не JSON — покажем как есть, ниже
    }
    return 'HTTP ${res.statusCode}';
  }

  /// Допустимые типы графика. Всё остальное — мусор, который в
  /// интерфейс пускать нельзя.
  static const Set<String> chartTypes = {'line', 'bar', 'pie', 'table'};

  /// Отделяет блок ```chart от текста ответа.
  ///
  /// Берётся ПОСЛЕДНИЙ блок: если модель рассуждала вслух, она успевает
  /// набросать черновой график по дороге, и первый блок оказывается
  /// черновиком, а не итогом.
  ///
  /// Спецификация проверяется здесь же. Раньше проверки не было, и в
  /// интерфейс уезжал ответ модели, скопировавшей шаблон из промпта
  /// дословно (`"type":"line|bar|table"`), — пользователь видел нашу
  /// внутреннюю ошибку вместо графика. Теперь негодная спецификация
  /// молча отбрасывается, текст ответа остаётся.
  /// Публичный (не `_splitChart`) — переиспользуется вне модели ответа
  /// ассистента: та же проверка нужна для кнопки "AI" в общем чате
  /// (решение пользователя: график в сообщении — тот же ```chart, что и
  /// везде в приложении, "универсальный язык" вместо отдельного формата
  /// для чата).
  static (String, Map<String, dynamic>?) splitChart(String raw) {
    // Блок ```chart — как просили в промпте; а ```json, внутри которого настоящая спецификация
    // графика (модель часто так и отвечает), тоже превращается в график, а не остаётся сырым кодом.
    final all =
        RegExp(r'```(chart|json)\s*([\s\S]*?)```').allMatches(raw).toList();
    if (all.isEmpty) return (raw, null);

    Map<String, dynamic>? parse(String body) {
      try {
        final decoded = jsonDecode(body.trim());
        if (decoded is Map<String, dynamic> && _validChartSpec(decoded)) {
          return decoded;
        }
      } catch (_) {
        // некорректный JSON — не график
      }
      return null;
    }

    // Убираем из текста все ```chart и те ```json, что оказались графиком.
    final remove = <RegExpMatch>[];
    Map<String, dynamic>? last;
    for (final m in all) {
      final spec = parse(m.group(2)!);
      if (m.group(1) == 'chart') {
        remove.add(m);
        if (spec != null)
          last = spec; // последний годный блок — итог, ранние — черновики
      } else if (spec != null) {
        remove.add(m);
        last = spec;
      }
    }
    if (remove.isEmpty) return (raw, null);
    var text = raw;
    for (final m in remove.reversed) {
      text = text.replaceRange(m.start, m.end, '');
    }
    return (text.trim(), last);
  }

  /// Проверка графика до отрисовки: кривые данные (x из 5, values из 6,
  /// разные lengths, pie с одной точкой/нулём) раньше роняли экран.
  static bool _validChartSpec(Map<String, dynamic> s) {
    final type = '${s['type']}'.toLowerCase();
    if (!chartTypes.contains(type)) return false;
    final title = s['title'];
    if (title != null && title is! String) return false;
    if (type == 'table') {
      final cols = s['columns'];
      final rows = s['rows'];
      if (cols is! List || cols.isEmpty || cols.length > 4) return false;
      if (cols.any((c) => c is! String)) return false;
      if (rows is! List || rows.isEmpty || rows.length > 8) return false;
      for (final r in rows) {
        if (r is! List || r.length != cols.length) return false;
        if (r.any((v) => v is! num && v is! String)) return false;
      }
      return true;
    }
    final x = s['x'];
    final series = s['series'];
    if (x is! List || x.isEmpty || x.length > 50) return false;
    if (x.any((v) => v is! String)) return false;
    if (series is! List || series.isEmpty || series.length > 3) return false;
    for (final sr in series) {
      if (sr is! Map) return false;
      if (sr['name'] is! String) return false;
      final values = sr['values'];
      if (values is! List || values.length != x.length) return false;
      if (values.any((v) => v is! num)) return false;
      if (type == 'pie') {
        if (series.length != 1) return false;
        if (values.length > 6) return false;
        final nums = values.cast<num>();
        if (nums.any((v) => v < 0)) return false;
        if (nums.fold<num>(0, (a, b) => a + b) <= 0) return false;
      }
    }
    return true;
  }

  /// Отделяет блок ```3d {"id":"...","name":"..."} и проверяет id.
  static (String, Map<String, dynamic>?) _splitModel3d(String raw) {
    final matches = RegExp(r'```3d\s*([\s\S]*?)```').allMatches(raw).toList();
    if (matches.isEmpty) return (raw, null);
    var text = raw;
    Map<String, dynamic>? last;
    for (final m in matches) {
      try {
        final d = jsonDecode(m.group(1)!.trim()) as Map<String, dynamic>;
        final id = '${d['id'] ?? ''}'.trim();
        if (id.isNotEmpty && id.length <= 120) {
          last = {'id': id, 'name': '${d['name'] ?? ''}'.trim()};
        }
      } catch (_) {}
      text = text.replaceRange(m.start, m.end, '');
    }
    return (text.trim(), last);
  }

  /// Отделяет блок ```pdf {"action":"merge|split|convert|info","files":[...]}.
  /// Операция только предлагается: выполняет её экран PDF-инструментов.
  static (String, Map<String, dynamic>?) _splitPdf(String raw) {
    final matches = RegExp(r'```pdf\s*([\s\S]*?)```').allMatches(raw).toList();
    if (matches.isEmpty) return (raw, null);
    const allowed = {'merge', 'split', 'convert', 'info'};
    var text = raw;
    Map<String, dynamic>? last;
    for (final m in matches) {
      try {
        final d = jsonDecode(m.group(1)!.trim()) as Map<String, dynamic>;
        final action = '${d['action'] ?? ''}'.toLowerCase();
        final files = [
          for (final f in (d['files'] as List? ?? const []))
            if (f is String && f.trim().isNotEmpty) f.trim()
        ].take(10).toList();
        if (allowed.contains(action) &&
            (files.isNotEmpty || action == 'info')) {
          last = {
            'action': action,
            'files': files,
            'hint': '${d['hint'] ?? ''}'.trim(),
          };
        }
      } catch (_) {}
      text = text.replaceRange(m.start, m.end, '');
    }
    return (text.trim(), last);
  }

  /// Мишени, которые модель вправе называть в предложенном упражнении —
  /// тот же справочник, что и везде в приложении, а не выдуманные коды.
  static const Set<String> targetFaceCodes = {
    'rifle_10m',
    'pistol_10m',
    'rifle_50m',
    'pistol_25m',
  };

  static const Set<String> _genders = {'male', 'female', 'mixed'};

  /// Отделяет блок ```exercise (предложение упражнения) от текста.
  ///
  /// Тот же принцип, что у `_splitChart`: белый список проверяется в
  /// коде, а не только просьбой в промпте — модель, которую попросили
  /// "не выдумывай мишень", однажды её выдумает. Негодная спецификация
  /// молча отбрасывается, текст ответа остаётся как есть.
  static (String, Map<String, dynamic>?) _splitExercise(String raw) {
    final matches =
        RegExp(r'```exercise\s*([\s\S]*?)```').allMatches(raw).toList();
    if (matches.isEmpty) return (raw, null);

    var text = raw;
    for (final m in matches.reversed) {
      text = text.replaceRange(m.start, m.end, '');
    }
    text = text.trim();

    try {
      final decoded = jsonDecode(matches.last.group(1)!.trim());
      if (decoded is Map<String, dynamic> && _isValidExercise(decoded)) {
        return (text, decoded);
      }
    } catch (_) {
      // некорректный JSON — молча оставляем только текст
    }
    return (text, null);
  }

  static bool _isValidExercise(Map<String, dynamic> spec) {
    final name = spec['name'];
    if (name is! String || name.trim().isEmpty) return false;

    final face = spec['target_face_code'];
    if (face is! String || !targetFaceCodes.contains(face)) return false;

    final gender = spec['gender'];
    if (gender != null && !_genders.contains('$gender')) return false;

    final series = spec['series'];
    if (series != null) {
      if (series is! List || series.isEmpty) return false;
      for (final s in series) {
        if (s is! Map) return false;
        final sName = s['name'];
        if (sName is! String || sName.trim().isEmpty) return false;
        final shotCount = s['shot_count'];
        final timeLimitMin = s['time_limit_min'];
        final hasShots = shotCount is num && shotCount > 0;
        final hasTime = timeLimitMin is num && timeLimitMin > 0;
        // Ровно одна граница серии — как в SeriesSpec: и выстрелами, и
        // временем сразу серия ограничена быть не может.
        if (hasShots == hasTime) return false;
        final counts = s['counts'];
        if (counts != null && counts is! bool) return false;
      }
      return true;
    }

    // Без series — старый вид: обязательны total_shots и series_size.
    final totalShots = spec['total_shots'];
    final seriesSize = spec['series_size'];
    return totalShots is num &&
        totalShots > 0 &&
        seriesSize is num &&
        seriesSize > 0;
  }

  /// Отделяет блок ```appearance (настройки оформления) - тот же принцип, что у `_splitExercise`;
  /// ключи и диапазоны проверяет `BackdropTint.validAppearance`.
  static (String, Map<String, dynamic>?) splitAppearance(String raw) {
    final matches =
        RegExp(r'```appearance\s*([\s\S]*?)```').allMatches(raw).toList();
    if (matches.isEmpty) return (raw, null);
    var text = raw;
    for (final m in matches.reversed) {
      text = text.replaceRange(m.start, m.end, '');
    }
    text = text.trim();
    try {
      final decoded = jsonDecode(matches.last.group(1)!.trim());
      if (decoded is Map<String, dynamic> &&
          BackdropTint.validAppearance(decoded)) return (text, decoded);
    } catch (_) {}
    return (text, null);
  }

  /// Отделяет блок ```note (предложенная заметка в дневник тренера) от
  /// текста — тот же принцип, что у `_splitExercise`.
  static (String, Map<String, dynamic>?) _splitNote(String raw) {
    final matches = RegExp(r'```note\s*([\s\S]*?)```').allMatches(raw).toList();
    if (matches.isEmpty) return (raw, null);

    var text = raw;
    for (final m in matches.reversed) {
      text = text.replaceRange(m.start, m.end, '');
    }
    text = text.trim();

    try {
      final decoded = jsonDecode(matches.last.group(1)!.trim());
      if (decoded is Map<String, dynamic> && _isValidNote(decoded)) {
        return (text, decoded);
      }
    } catch (_) {
      // некорректный JSON — молча оставляем только текст
    }
    return (text, null);
  }

  static bool _isValidNote(Map<String, dynamic> spec) {
    final topic = spec['topic'];
    final content = spec['content'];
    return topic is String &&
        topic.trim().isNotEmpty &&
        content is String &&
        content.trim().isNotEmpty;
  }

  /// Отделяет блок ```feedback (предложенный отзыв о приложении) от
  /// текста — тот же принцип, что у `_splitExercise`/`_splitNote`.
  static (String, Map<String, dynamic>?) _splitFeedback(String raw) {
    final matches =
        RegExp(r'```feedback\s*([\s\S]*?)```').allMatches(raw).toList();
    if (matches.isEmpty) return (raw, null);

    var text = raw;
    for (final m in matches.reversed) {
      text = text.replaceRange(m.start, m.end, '');
    }
    text = text.trim();

    try {
      final decoded = jsonDecode(matches.last.group(1)!.trim());
      if (decoded is Map<String, dynamic> && _isValidFeedback(decoded)) {
        return (text, decoded);
      }
    } catch (_) {
      // некорректный JSON — молча оставляем только текст
    }
    return (text, null);
  }

  static bool _isValidFeedback(Map<String, dynamic> spec) {
    final text = spec['text'];
    return text is String && text.trim().isNotEmpty;
  }

  /// Отделяет рассуждения модели от собственно ответа.
  ///
  /// Три случая, по убыванию надёжности:
  /// 1. Модель обернула размышления в `<think>…</think>`.
  /// 2. Модель выполнила инструкцию из промпта и поставила разделитель
  ///    `---ОТВЕТ---` перед финальным текстом.
  /// 3. Модель вывалила рассуждение в начало текста без разметки (так
  ///    делает, например, nemotron): опознаём по характерным зачинам.
  ///
  /// Если ничего не сработало — весь текст считается ответом. Потерять
  /// ответ хуже, чем показать лишнее.
  static (String, String?) splitReasoning(String raw) {
    final think = RegExp(r'<think>([\s\S]*?)</think>', caseSensitive: false)
        .firstMatch(raw);
    if (think != null) {
      final text = raw.replaceRange(think.start, think.end, '').trim();
      return (text, think.group(1)!.trim());
    }

    final marker = RegExp(r'-{2,}\s*ОТВЕТ\s*-{2,}', caseSensitive: false);
    final markers = marker.allMatches(raw).toList();
    if (markers.isNotEmpty) {
      final last = markers.last;
      final head = raw.substring(0, last.start).trim();
      final tail = raw.substring(last.end).trim();
      if (tail.isNotEmpty) return (tail, head.isEmpty ? null : head);
    }

    final preamble = RegExp(
      r"^\s*(here'?s a thinking process|thinking process|let me think|okay,? let'?s|мысли|размышлени)",
      caseSensitive: false,
    );
    if (preamble.hasMatch(raw)) {
      // Текст начинается с размышления, а разделителя ---ОТВЕТ--- нет —
      // значит модель до ответа не добралась (обычно упёрлась в лимит
      // токенов). Раньше здесь брался последний абзац как «ответ», и
      // пользователь получал случайный кусок рассуждения. Теперь всё
      // уходит в рассуждения, ответ пустой — и вызывающий код перейдёт
      // к следующей модели.
      return ('', raw);
    }

    return (raw, null);
  }
}

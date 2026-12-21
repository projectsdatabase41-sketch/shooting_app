import '../services/pdf_recent_files.dart';
import '../services/drive_models_catalog.dart';
import '../logic/friendly_error.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../logic/ai_context.dart';
import '../models/ai_memory_summary.dart';
import '../services/ai_memory_service.dart';
import '../services/ai_service.dart';
import '../services/ai_sql_tool.dart';
import '../logic/source_quotes.dart';
import 'package:shooting_app/features/knowledge/services/knowledge_service.dart';
import '../services/web_search_service.dart';
import '../i18n/i18n.dart';

class AiMessage {
  final bool fromUser;
  final String text;
  final Map<String, dynamic>? chart;
  final String? model;
  final bool isError;

  /// Рассуждения модели — показываются в чате отдельным свёрнутым
  /// блоком, чтобы не мешали читать сам ответ.
  final String? reasoning;

  /// Из каких источников базы знаний брались материалы для ответа.
  final List<String> sources;

  /// Предложенное упражнение, если модель его предложила (уже
  /// провалидировано белым списком в `AiService`).
  final Map<String, dynamic>? exercise;

  /// Упражнение из этого сообщения уже создано — кнопка "Создать"
  /// становится отметкой, а не предложением нажать ещё раз.
  final bool exerciseCreated;

  /// Предложенная заметка в дневник тренера, если модель её предложила
  /// (только в тренерском чате — см. `AiContext.coachMode`).
  final Map<String, dynamic>? note;
  final bool noteCreated;

  /// Предложенный отзыв об приложении (пункт 10 списка правок) — тот же
  /// принцип показа-на-подтверждение.
  final Map<String, dynamic>? feedback;
  final bool feedbackSent;

  /// Предложенные настройки оформления и отметка «применено».
  final Map<String, dynamic>? appearance;
  final bool appearanceApplied;

  /// Найденная 3D-модель (```3d): id и имя для открытия.
  final Map<String, dynamic>? model3d;

  /// Предложенная PDF-операция (```pdf).
  final Map<String, dynamic>? pdfAction;

  /// Фото, приложенное к своему вопросу (только у `fromUser`) — показывается
  /// в пузыре как обычное вложение. Не сохраняется (весь разговор
  /// эфемерный, см. докстринг класса), уходит модели один раз, при отправке.
  final Uint8List? imageBytes;

  /// Вопрос надиктован голосом (распознанная речь, а не набранный текст).
  /// Видимый пузырь не меняется; модели этот вопрос уходит с пояснением,
  /// что это расшифровка голоса и в ней возможны ошибки распознавания
  /// (отзыв 21), чтобы ИИ мог логически их заметить и переспросить.
  final bool fromVoice;

  const AiMessage({
    required this.fromUser,
    required this.text,
    this.chart,
    this.model,
    this.isError = false,
    this.reasoning,
    this.sources = const [],
    this.exercise,
    this.exerciseCreated = false,
    this.note,
    this.noteCreated = false,
    this.feedback,
    this.feedbackSent = false,
    this.appearance,
    this.appearanceApplied = false,
    this.model3d,
    this.pdfAction,
    this.imageBytes,
    this.fromVoice = false,
  });

  AiMessage copyWith(
          {bool? exerciseCreated, bool? noteCreated, bool? feedbackSent, bool? appearanceApplied}) =>
      AiMessage(
        fromUser: fromUser,
        text: text,
        chart: chart,
        model: model,
        isError: isError,
        reasoning: reasoning,
        sources: sources,
        exercise: exercise,
        exerciseCreated: exerciseCreated ?? this.exerciseCreated,
        note: note,
        noteCreated: noteCreated ?? this.noteCreated,
        feedback: feedback,
        feedbackSent: feedbackSent ?? this.feedbackSent,
        appearance: appearance,
        appearanceApplied: appearanceApplied ?? this.appearanceApplied,
        model3d: model3d,
        pdfAction: pdfAction,
        imageBytes: imageBytes,
        fromVoice: fromVoice,
      );

  /// Текст вопроса для модели. Голосовой вопрос получает пояснение о
  /// расшифровке (отзыв 21), набранный — уходит как есть.
  String get textForModel => fromUser && fromVoice
      ? '[Голосовой ввод: ниже — расшифровка речи, возможны ошибки распознавания. '
          'Учитывай это, при необходимости переспроси или уточни.]\n$text'
      : text;
}

/// Состояние разговора с ассистентом.
///
/// Живёт СТОЛЬКО ЖЕ, СКОЛЬКО ЗАПУЩЕННОЕ ПРИЛОЖЕНИЕ (решение
/// пользователя: «оставить память внутри сессии, чтобы можно было
/// закрыть чат, посмотреть что-то где-то и продолжить диалог; удалять
/// только при закрытии приложения»). Раньше объект создавался прямо на
/// экране чата и умирал вместе с ним — вышел посмотреть тренировку,
/// вернулся, а разговор пустой.
///
/// В базу переписка по-прежнему не пишется: закрыл приложение —
/// разговор исчез. Модели уходит только хвост из [memoryTurns] реплик,
/// сколько бы их ни накопилось: бесплатные модели на длинном контексте
/// работают заметно хуже.
class AiChatViewModel extends ChangeNotifier {
  final AiService service;
  final KnowledgeService knowledge;

  /// Записи прошлых разговоров (пункт 10 списка правок) — читает и
  /// пишет `ai_conversation_summaries` в личной базе спортсмена: одна
  /// строка на КАЖДЫЙ обмен вопрос-ответ, находится по ключевым словам
  /// (`search`), а не слепым "последние N". Молчит сама по себе, если
  /// облако не подключено — методы `search`/`append` в этом случае
  /// просто ничего не делают, а не бросают ошибку.
  final AiMemoryService memory;

  /// Откуда брать контекст на момент отправки.
  ///
  /// Не поле-значение, а функция, и меняется при открытии экрана:
  /// объект теперь один на всё приложение, а вопрос может прийти и из
  /// общего чата, и с экрана идущей тренировки, и из заметки к
  /// выстрелу — источник каждый раз свой.
  AiContext Function() contextBuilder;

  AiChatViewModel({
    required this.service,
    required this.knowledge,
    required this.memory,
    required this.contextBuilder,
  });

  /// Переключает источник вопросов, не трогая историю разговора.
  void useContext(AiContext Function() builder) {
    contextBuilder = builder;
  }

  /// Сколько последних реплик уходит модели. Дальше — обрезаем.
  static const int memoryTurns = 8;

  final List<AiMessage> messages = [];
  bool _busy = false;
  bool get busy => _busy;

  /// Что ассистент делает сейчас (русский ключ перевода) — для анимации в чате.
  String _phase = /*tr*/ 'Ищу информацию';
  String get phase => _phase;

  /// Номер подхода в режиме Think («2/3») — дописывается к подписи шага.
  String _phaseProgress = '';
  String get phaseProgress => _phaseProgress;
  void _setPhase(String p, {String progress = ''}) {
    if (_phase == p && _phaseProgress == progress) return;
    _phase = p;
    _phaseProgress = progress;
    notifyListeners();
  }

  /// Все графики из ответов. Осталось для возможных сводок; отдельной
  /// панели графиков в чате больше нет — они рисуются в сообщениях.
  List<AiMessage> get chartMessages =>
      messages.where((m) => m.chart != null).toList();

  /// Удаляет сообщение и всё, что было после него.
  ///
  /// Именно «и всё после», а не одно сообщение: ответ без вопроса (или
  /// вопрос без ответа) превращает переписку в бессмыслицу, а модель
  /// получает рваную историю и начинает отвечать невпопад.
  void removeFrom(int index) {
    if (index < 0 || index >= messages.length) return;
    messages.removeRange(index, messages.length);
    notifyListeners();
  }

  /// Спрашивает заново, забыв прежнюю попытку.
  ///
  /// Сообщение и всё после него удаляются ДО отправки — поэтому в
  /// историю для модели прежний вопрос уже не попадает, и она не
  /// отвечает «как я писал выше». Ровно этого просил пользователь.
  Future<void> retryFrom(int index) async {
    if (index < 0 || index >= messages.length) return;
    final message = messages[index];
    if (!message.fromUser) return;
    final fromVoice = message.fromVoice;
    removeFrom(index);
    await send(message.text, voice: fromVoice);
  }

  /// Как [retryFrom], но с ИЗМЕНЁННЫМ текстом вопроса (пункт 6 списка
  /// правок — редактирование, а не только удаление и переспрос заново).
  Future<void> editAndRetry(int index, String newText) async {
    if (index < 0 || index >= messages.length) return;
    if (!messages[index].fromUser) return;
    removeFrom(index);
    await send(newText);
  }

  /// [image] — фото к вопросу (кнопка-скрепка в чате, только когда активна
  /// модель со зрением, см. `_ModelPickerButton`/`AiSettings.chatModelChoice`).
  Future<void> send(String text, {Uint8List? image, bool voice = false}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || _busy) return;

    // Просьба поискать в интернете прямо в диалоге: раньше такой вопрос
    // уходил в обычную модель, и она отвечала «не умею искать» (отзыв 19.11).
    // Отправляем в поиск, только если он реально настроен.
    final wantsSearch = RegExp(
      r'(в интернете|интернет[еа]?\s|поищи|найди в сети|whats? new|latest news)',
      caseSensitive: false,
    ).hasMatch(trimmed);
    if (wantsSearch && !_busy) {
      await searchWeb(trimmed);
      return;
    }

    messages.add(AiMessage(fromUser: true, text: trimmed, imageBytes: image, fromVoice: voice));
    _busy = true;
    // Отзыв 30: результат SQL-запроса ассистента (если попросит) отправим следующим ходом.
    String? sqlFollowUp;
    // Режим чата выбирается кнопками Fast / Normal / Think. Think начинается
    // с анализа вопроса, остальные — сразу с поиска.
    final mode = service.settings.chatMode;
    _phase = mode == 'think' ? /*tr*/ 'Анализирую' : /*tr*/ 'Ищу информацию';
    notifyListeners();

    try {
      final rawCtx = contextBuilder();
      // По ключевым словам вопроса, а не слепые "последние 20" —
      // решение пользователя (пункт 10, уточнение того же дня):
      // старая версия тянула недавние сводки независимо от темы.
      var pastSummaries = await memory.search(trimmed);
      // Просьба вспомнить — подмешиваем ПОЛНЫЕ тексты подходящих обменов
      // (до 3000 символов каждый) вместо кратких пересказов тех же записей.
      final recalled = await memory.recallDetails(trimmed);
      if (recalled.isNotEmpty) {
        final ids = {for (final r in recalled) r.id};
        pastSummaries = [
          for (final r in recalled)
            AiMemorySummary(
              id: r.id,
              periodStart: r.periodStart,
              periodEnd: r.periodEnd,
              summary: 'ПОДРОБНО: ${_gist(r.detail!, 3000)}',
              trainingPackageIds: r.trainingPackageIds,
            ),
          ...pastSummaries.where((s) => !ids.contains(s.id)),
        ];
      }
      final ctx = pastSummaries.isEmpty
          ? rawCtx
          : rawCtx.withPastSummaries(pastSummaries);
      _setPhase(/*tr*/ 'Ищу информацию');
      var chunks = await knowledge.search(trimmed);
      var extraTerms = const <String>[];
      // Поиск по базе одинаков во всех режимах (режимы — про рассуждение, а
      // не про поиск). Если по словам вопроса и синонимам нашлось мало,
      // модель подсказывает ещё термины, и поиск повторяется с ними.
      if (chunks.length < 3 &&
          trimmed.length >= 12 &&
          !KnowledgeService.isSmallTalk(trimmed)) {
        final terms = await _expandQuery(trimmed);
        if (terms.isNotEmpty) {
          extraTerms = terms;
          final more = await knowledge.search(trimmed, extraTerms: terms);
          final seen = {for (final c in chunks) c.text};
          chunks = [...chunks, ...more.where((c) => !seen.contains(c.text))];
        }
      }
      final books = KnowledgeService.asPromptBlock(chunks,
          tables: knowledge.settings.tables,
          catalog: mode == 'fast' ? const [] : await knowledge.catalogTitles());
      final history = <({String role, String text})>[
        for (final m in _recent())
          (role: m.fromUser ? 'user' : 'assistant', text: m.textForModel),
      ];
      final askedAt = DateTime.now();
      var contextBlock = ctx.buildContextBlock(askedAt);
      // Отзыв 30: SQL-инструмент + упрощённая схема данных тренировок.
      contextBlock += '\n\n${AiSqlTool.guide}';
      // Каталог 3D-моделей: имена, папки и категории — чтобы ИИ мог
      // подсказать, где лежит деталь (отзыв 04.12). Полное содержимое
      // моделей не передаём.
      if (!DriveModelsCatalog.isLoaded) {
        await DriveModelsCatalog.load();
      }
      final catalog = DriveModelsCatalog.items;
      final pdfFiles = PdfRecentFiles.list(service.settings.db);
      if (pdfFiles.isNotEmpty) {
        contextBlock += '\n\nPDF FILES (recent names, content not available):\n'
            '${pdfFiles.join('\n')}';
      }
      if (catalog.isNotEmpty) {
        final lines = [
          for (final m in catalog.take(80))
            '${m.name}|${m.category}|${m.path}'
        ];
        contextBlock += '\n\n3D CATALOG (name|category|path):\n${lines.join('\n')}';
      }
      _setPhase(/*tr*/ 'Формулирую ответ');
      final reply = await service.ask(
        task: 'chat',
        image: image,
        systemPrompt: AiContext.systemPrompt(
          customInstructions: service.settings.customInstructions,
          coachMode: rawCtx.coachMode,
          baseOverride: service.settings.baseInstructionsOverride,
          appGuide: knowledge.lastAppGuide,
          profile: mode == 'think'
              ? AiProfile.think
              : mode == 'fast'
                  ? AiProfile.fast
                  : AiProfile.normal,
        ),
        contextBlock: contextBlock,
        history: history,
        booksExcerpt: books,
        rotateKeys: mode == 'think',
        preferReasoning: mode == 'think',
        effort: mode == 'fast'
            ? AiEffort.fast
            : mode == 'think'
                ? AiEffort.deep
                : AiEffort.standard,
      );
      // Содержание книг показывает само приложение дословными цитатами (универсальное правило отбора, без модели):
      // пересказ моделью — «как я поняла прочитанное» — путает термины и выдумывает. Модель отвечает только по данным пользователя.
      final quotes = SourceQuotes.pick(
        chunks,
        KnowledgeService.withSynonyms(KnowledgeService.withExtraTerms(KnowledgeService.keywords(trimmed), extraTerms)),
        excludeTables: {for (final t in knowledge.settings.tables) t.name},
      );
      // Цитаты из книг — только когда пользователь сам просит источники:
      // в простом ответе блок «Из материалов» выглядел навязанным (отзыв 04.12).
      final wantsSources = RegExp(
              r'источник|книг|материал|цитат|откуда|по документ|в документ|литератур',
              caseSensitive: false)
          .hasMatch(trimmed);
      final quoteBlock = wantsSources
          ? SourceQuotes.render(quotes,
              heading: tr('Из материалов (дословно):'))
          : '';
      // Отзыв 20: модель иногда выплёвывает служебные рассуждения о промпте
      // («Смена оформления: … ключи appearance в CONTEXT …») — режем такие строки.
      final cleanText = _cleanReply(reply.text);
      final answerText = quoteBlock.isEmpty ? cleanText : (cleanText.trim().isEmpty ? quoteBlock : '${cleanText.trim()}\n\n$quoteBlock');
      // Отзыв 26 №11: «он ничего не выдал» — пустой ответ модели больше не
      // показывается пустым пузырём: пишем, что модель не ответила.
      final emptyReply = answerText.trim().isEmpty && reply.chart == null;
      messages.add(AiMessage(
        fromUser: false,
        text: emptyReply
            ? tr('Модель вернула пустой ответ. Попробуйте ещё раз или выберите другую модель.')
            : answerText,
        chart: reply.chart,
        model: reply.model,
        reasoning: reply.reasoning,
        sources: {for (final c in chunks) c.source}.toList(),
        exercise: reply.exercise,
        note: reply.note,
        feedback: reply.feedback,
        appearance: reply.appearance,
        model3d: reply.model3d,
        pdfAction: reply.pdfAction,
      ));
      // Отзыв 30: ассистент попросил мат. расчёт через SQL — выполняем
      // (только SELECT) и результат отправим ему следующим сообщением.
      final sqlQuery = AiSqlTool.query(reply.text);
      if (sqlQuery != null) {
        final sqlResult = AiSqlTool.run(service.settings.db, sqlQuery);
        sqlFollowUp = 'Результат SQL-запроса, выполненного приложением:\n'
            '$sqlResult\n'
            'Продолжи ответ для пользователя (не повторяй SQL-блок).';
      }
      // Пишем КАЖДЫЙ обмен как есть, без лишнего вызова модели на
      // сжатие (решение пользователя, пункт 10: "лучше в раг каждый
      // запрос записывает") — вопрос уже короткий сам по себе, а
      // дополнительный запрос к ИИ только тратил бы и без того
      // ограниченную квоту бесплатных моделей на каждое сообщение.
      unawaited(memory.append(AiMemorySummary(
        periodStart: askedAt,
        periodEnd: DateTime.now(),
        // Краткая запись — вопрос и суть ответа, для понимания хода диалога.
        summary: 'Q: ${_gist(trimmed, 300)}\nA: ${_gist(reply.text, 400)}',
        // Развёрнутая — обмен целиком, чтобы потом вспомнить подробности.
        detail: _fullRecord(trimmed, reply),
        trainingPackageIds:
            rawCtx.session != null ? [rawCtx.session!.id] : const [],
      )));
    } catch (e) {
      messages.add(
          AiMessage(fromUser: false, text: friendlyError(e), isError: true));
    } finally {
      _busy = false;
      notifyListeners();
    }
    if (sqlFollowUp != null) {
      unawaited(send(sqlFollowUp));
    }
  }

  /// Подсказка поиску: синонимы и короткие термины, которых нет среди
  /// «длинных» слов вопроса. Сбой — пусто (останется обычный поиск).
  Future<List<String>> _expandQuery(String question) async {
    try {
      final r = await service.ask(
        systemPrompt:
            'You prepare search terms for a shooting-sports knowledge base written mostly in Russian. From the question output 4-8 single words (stems, synonyms, abbreviations such as ISSF, numbers with units such as 10м) that would appear in a relevant passage. Output the words separated by commas and nothing else.',
        contextBlock: '',
        history: [(role: 'user', text: question)],
        rotateKeys: true,
      );
      return r.text
          .split(RegExp(r'[,;\n]'))
          .map((w) => w.trim())
          .where((w) => w.isNotEmpty && w.length <= 24)
          .take(8)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Режим Think — несколько помощников и несколько независимых подходов к
  /// одному вопросу:
  /// 1. планировщик предлагает 2–3 РАЗНЫХ подхода (например, по выстрелам
  ///    тренировки, по истории, по правилам из базы);
  /// 2. решатель отдельно проходит каждый подход до результата;
  /// 3. проверяющий сводит результаты: где подходы сошлись, где нет, сверяет
  ///    числа с данными и выдаёт итоговые заметки.
  /// Итоговый ответ потом пишет обычный чатовый запрос, видя эти заметки.
  /// Помощники видят и данные пользователя, и найденные куски базы знаний.
  /// Сбой планировщика или решателя — тихо возвращаем пусто (ответит как
  /// Normal); сбой проверяющего — остаются результаты подходов.
  /// ponytail: подходы идут последовательно, не параллельно — бесплатные
  /// ключи не любят пачки запросов.
  /// Вопрос идёт не в чат-модель, а в поиск Google (Gemini с Google
  /// Search): ответ приходит прямо в разговор, источники — списком под ним.
  Future<void> searchWeb(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || _busy) return;
    messages.add(AiMessage(fromUser: true, text: '🔎 $trimmed'));
    _busy = true;
    notifyListeners();
    try {
      final r = await WebSearchService(service.settings).search(trimmed);
      final links = r.sources.isEmpty
          ? ''
          : '\n\n${tr('Источники:')}\n${r.sources.take(6).map((s) => '• ${s.title} — ${s.url}').join('\n')}';
      messages.add(AiMessage(
          fromUser: false,
          text: '${r.text}$links',
          model: tr('Поиск в интернете')));
    } catch (e) {
      messages.add(
          AiMessage(fromUser: false, text: friendlyError(e), isError: true));
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Обрезает ответ до короткой выдержки для памяти — полный текст там
  /// не нужен, только чтобы потом узнать, о чём был разговор.
  static String _gist(String text, [int max = 200]) {
    final oneLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return oneLine.length <= max ? oneLine : '${oneLine.substring(0, max)}…';
  }

  /// Обмен целиком (вопрос + ответ + пометка о графике) — «развёрнутая»
  /// память; предел защищает базу от огромных ответов.
  static String _fullRecord(String question, AiReply reply) {
    final chart = reply.chart == null
        ? ''
        : '\n[график: ${reply.chart!['title'] ?? reply.chart!['type'] ?? ''}]';
    final full = 'Question:\n$question\n\nAnswer:\n${reply.text}$chart';
    return full.length <= 12000 ? full : '${full.substring(0, 12000)}…';
  }

  /// Отмечает, что упражнение из сообщения [index] уже создано —
  /// нажатая кнопка "Создать" не должна заводить дубликат при
  /// повторном нажатии или перерисовке.
  void markExerciseCreated(int index) {
    if (index < 0 || index >= messages.length) return;
    messages[index] = messages[index].copyWith(exerciseCreated: true);
    notifyListeners();
  }

  /// Отмечает, что заметка из сообщения [index] уже сохранена в дневник.
  void markNoteCreated(int index) {
    if (index < 0 || index >= messages.length) return;
    messages[index] = messages[index].copyWith(noteCreated: true);
    notifyListeners();
  }

  void markAppearanceApplied(int index, bool applied) {
    if (index < 0 || index >= messages.length) return;
    messages[index] = messages[index].copyWith(appearanceApplied: applied);
    notifyListeners();
  }

  /// Отмечает, что отзыв из сообщения [index] уже отправлен.
  void markFeedbackSent(int index) {
    if (index < 0 || index >= messages.length) return;
    messages[index] = messages[index].copyWith(feedbackSent: true);
    notifyListeners();
  }

  /// Последние реплики без ошибок — ошибки в историю модели не отдаём,
  /// иначе она начинает их обсуждать вместо стрельбы.
  List<AiMessage> _recent() {
    final clean = messages.where((m) => !m.isError).toList();
    return clean.length <= memoryTurns
        ? clean
        : clean.sublist(clean.length - memoryTurns);
  }

  void clear() {
    messages.clear();
    notifyListeners();
  }
  /// Убирает из ответа служебные рассуждения модели о промпте/контексте
  /// (отзыв 20): строки с внутренними маркерами вроде CONTEXT, «ключи
  /// appearance», «Смена оформления: …». Обычный текст ответа не трогается.
  static String _cleanReply(String raw) {
    if (raw.trim().isEmpty) return raw;
    final internal = RegExp(
      r'CONTEXT|ключи appearance|Смена оформления:|пользователь просит|AiProfile|system prompt',
      caseSensitive: false,
    );
    final lines = raw.split('\n');
    final kept = <String>[];
    for (final line in lines) {
      if (internal.hasMatch(line)) continue;
      kept.add(line);
    }
    final text = kept.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
    if (text.isEmpty) return raw;
    return text;
  }
}

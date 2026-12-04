import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../logic/ai_context.dart';
import '../../../logic/text_search.dart';
import 'package:shooting_app/services/ai_service.dart';
import 'package:shooting_app/services/ai_settings.dart';
import 'knowledge_column_discovery.dart';
import 'knowledge_local.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/supabase_auth_service.dart';
import 'package:shooting_app/services/user_profile.dart';
import '../../../i18n/i18n.dart';

/// Кусок текста из базы знаний.
class KnowledgeChunk {
  final String table;
  final String tableLabel;
  final String tableDescription;
  final String source;
  final String heading;
  final String text;

  /// Дата самой записи (не текущая дата) — если в строке нашлась
  /// колонка вроде `created_at`/`date`, или значение похоже на дату.
  /// `null`, если такой колонки не нашлось (пункт: "ИИ должен понимать
  /// даты... записи, чтобы лучше понимать пользователя").
  final String? recordDate;

  const KnowledgeChunk({
    required this.table,
    required this.tableLabel,
    this.tableDescription = '',
    required this.source,
    required this.heading,
    required this.text,
    this.recordDate,
  });
}

/// Одна подключённая таблица вместе с адресом/ключом, по которым её
/// искать — общая база разработчика (книги/правила) и личная база
/// пользователя (его собственные таблицы) физически разные проекты
/// Supabase, поэтому у каждой таблицы свой адрес.
typedef _SourceTable = (
  KnowledgeTableConfig table,
  String baseUrl,
  String token
);

/// Поиск по справочным таблицам (Supabase REST / PostgREST).
///
/// Ищем ПО КЛЮЧЕВЫМ СЛОВАМ, а не по эмбеддингам — решение пользователя.
/// В таблицах эмбеддинги есть, но чтобы ими пользоваться, нужно на каждый
/// вопрос считать вектор запроса отдельным платным вызовом; поиск
/// подстрокой по `content` даёт достаточный результат бесплатно и
/// мгновенно.
///
/// Источников теперь два (пункт 2/3/8 списка правок):
/// * `AiSettings.builtInTables` — вшитые в приложение таблицы ОБЩЕЙ базы
///   разработчика (`AiSettings.booksUrl`/`booksToken`, константы).
/// * `settings.tables` — таблицы из ЛИЧНОЙ базы пользователя
///   (`personalAuth`), которые он сам подключил в настройках учётной
///   записи.
class KnowledgeService {
  final AiSettings settings;

  /// `null` — личная база не подключена (пользователь не вошёл), тогда
  /// ищем только по общей базе разработчика.
  final SupabaseAuthService? personalAuth;

  /// Определение колонки с текстом у таблиц, где она не `content` —
  /// см. `KnowledgeColumnDiscovery`. Оба параметра нужны только для
  /// него: `db` — куда кешировать результат, `aiService` — кем спросить.
  final LocalDbService db;
  final AiService aiService;
  late final KnowledgeColumnDiscovery _discovery = KnowledgeColumnDiscovery(db);

  /// Блок APP GUIDE для текущего поиска. Экран чата передаёт его в
  /// systemPrompt явно, чтобы два параллельных вопроса не затирали друг
  /// друга через статик AiContext.appGuideBlock (аудит Синего).
  String? lastAppGuide;

  final http.Client _client;

  KnowledgeService(
    this.settings, {
    required this.db,
    required this.aiService,
    this.personalAuth,
    http.Client? client,
  }) : _client = client ?? http.Client();

  static const Duration _timeout = Duration(seconds: 20);

  /// Сколько кусков берём из каждой таблицы.
  static const int perTableLimit = 8;

  /// Предел на один кусок и на всю выдачу, символов.
  ///
  /// Куски в базе бывают под 2000 символов, а окно бесплатной модели
  /// маленькое. Режем на нашей стороне: лучше отдать модели несколько
  /// коротких фрагментов, чем один огромный и получить ошибку
  /// переполнения. Подняты с 1200/6000 (решение пользователя: "ИИ мало
  /// информации получает") — даже у самых скромных бесплатных моделей в
  /// цепочке контекст на порядки больше 14000 символов (~3500 токенов).
  static const int chunkCharLimit = 2000;
  static const int totalCharLimit = 20000;

  /// Ключевые слова и «это болтовня, не вопрос» — общая логика,
  /// см. `TextSearch` (вынесена оттуда же, где раньше жила здесь одна,
  /// чтобы `AiMemoryService` не заводил тот же стоп-лист заново).
  static List<String> keywords(String question) =>
      TextSearch.keywords(question, maxWords: 6);

  /// Близкие по смыслу основы (6 букв) предметной области: вопрос про
  /// «прицеливание» находит и места, где написано «мушка» или «диоптр».
  /// Работает в любом режиме чата и без запросов к модели.
  static const Map<String, List<String>> synonyms = {
    'прицел': ['мушка', 'диопт', 'целик'],
    'мушка': ['прицел', 'целик'],
    'спуск': ['курок', 'нажим'],
    'дыхани': ['вдох', 'выдох', 'пауза'],
    'вдох': ['дыхани', 'выдох'],
    'стойка': ['положе', 'позиц'],
    'положе': ['стойка', 'позиц'],
    'хват': ['рукоят', 'ладонь'],
    'рукоят': ['хват'],
    'кучнос': ['группа', 'рассеи'],
    'группа': ['кучнос', 'рассеи'],
    'волнен': ['нервы', 'стресс', 'психол'],
    'нервы': ['волнен', 'стресс'],
    'стресс': ['волнен', 'нервы', 'психол'],
    'разминк': ['подгото'],
    'патрон': ['боепри', 'пулька'],
    'пулька': ['пули', 'боепри'],
    'тренир': ['занят', 'подгото'],
    'отдача': ['откат'],
    'ремень': ['погон'],
    'мишень': ['мишен', 'бланк'],
    // Психология и концентрация: в книгах те же вещи названы по-разному.
    'концен': ['вниман', 'сосред', 'собран'],
    'вниман': ['концен', 'сосред', 'собран'],
    'сосред': ['концен', 'вниман'],
    'настро': ['психол', 'волнен', 'уверен'],
    'психол': ['настро', 'саморе', 'волнен'],
    'визуал': ['предст', 'образ'],
    'расслаб': ['напряж', 'дыхани'],
  };

  /// К ключевым словам вопроса добавляются синонимы (после самих слов и
  /// слов от модели), всего не больше 10.
  static List<String> withSynonyms(List<String> words) {
    final out = [...words];
    for (final w in words) {
      for (final s in synonyms[w] ?? const <String>[]) {
        if (out.length >= 10) return out;
        if (!out.contains(s)) out.add(s);
      }
    }
    return out;
  }

  /// Дополнительные поисковые слова от модели (синонимы, короткие термины
  /// вроде «ISSF», «10м»): в основу берутся первые 6 букв, слова от 3 букв,
  /// всего не больше 8 слов вместе с ключевыми словами вопроса.
  static List<String> withExtraTerms(List<String> base, List<String> extra) {
    final out = [...base];
    for (final raw in extra) {
      final w = raw
          .toLowerCase()
          .replaceAll(RegExp(r'[^\wа-яё\s]', unicode: true), '')
          .trim();
      if (w.length < 3 || w.contains(' ')) continue;
      final stem = w.length > 6 ? w.substring(0, 6) : w;
      if (!out.contains(stem)) out.add(stem);
      if (out.length >= 8) break;
    }
    return out;
  }
  static bool isSmallTalk(String question) => TextSearch.isSmallTalk(question);

  /// Короче этого вопрос считаем репликой, а не запросом к справочнику.
  static const int minQuestionLength = TextSearch.minQuestionLength;

  /// Сколько строк тянем на КАЖДОЕ ключевое слово, прежде чем отбирать
  /// лучшие. Берём с запасом: выбрать два подходящих из десяти лучше,
  /// чем взять первые два, какие отдал сервер.
  static const int perWordFetch = 15;

  /// Названия файлов (книг/методичек) общей базы — кеш на сессию. В базе
  /// около тысячи шестисот кусков, перечень уникальных названий дёшев, а
  /// он нужен дважды: ИИ должен знать, какие материалы вообще есть, и
  /// вопрос, где названа книга («методичка по изготовкам»), надо вести
  /// прямо в эту книгу, а не искать слово по всей базе наугад.
  static Map<String, List<String>>? _catalog;

  Future<Map<String, List<String>>> _loadCatalog() async {
    final cached = _catalog;
    if (cached != null) return cached;
    final out = <String, List<String>>{};
    for (final (table, baseUrl, token) in await _allTables()) {
      if (personalNames.contains(table.name)) continue;
      try {
        final res = await _client.get(
          Uri.parse('$baseUrl/${table.name}').replace(
              queryParameters: {'select': 'file_name', 'limit': '5000'}),
          headers: {
            'Accept': 'application/json',
            if (token.isNotEmpty) 'apikey': token,
            if (token.isNotEmpty) 'Authorization': 'Bearer $token',
          },
        ).timeout(_timeout);
        if (res.statusCode != 200) continue;
        final data = jsonDecode(utf8.decode(res.bodyBytes));
        if (data is! List) continue;
        final names = <String>{
          for (final r in data)
            if (r is Map && '${r['file_name'] ?? ''}'.trim().isNotEmpty)
              '${r['file_name']}'.trim(),
        }.toList()
          ..sort();
        if (names.isNotEmpty) out[table.name] = names;
      } catch (_) {
        // каталог — необязательное усиление, поиск работает и без него
      }
    }
    if (out.isNotEmpty) _catalog = out;
    return out;
  }

  Set<String> get personalNames => {for (final t in settings.tables) t.name};

  /// Все названия материалов общей базы одним списком — для подсказки модели.
  Future<List<String>> catalogTitles() async =>
      [for (final l in (await _loadCatalog()).values) ...l];

  /// Все подключённые таблицы вместе с адресом/ключом для запроса —
  /// вшитые (общая база) + личные пользователя, если она подключена.
  /// Колонка с текстом — не обязательно `content` по умолчанию, а
  /// определённая один раз через `KnowledgeColumnDiscovery` (решение
  /// пользователя: раньше "правила" и самостоятельно подключённые
  /// таблицы вроде заметок молча не находились, если их текстовая
  /// колонка называлась иначе).
  Future<List<_SourceTable>> _allTables() async {
    final out = <_SourceTable>[];
    for (final t in AiSettings.builtInTables) {
      out.add((
        await _withDiscoveredColumn(
            t, AiSettings.booksUrl, AiSettings.booksToken),
        AiSettings.booksUrl,
        AiSettings.booksToken
      ));
    }
    final auth = personalAuth;
    if (auth != null && auth.hasBase && settings.tables.isNotEmpty) {
      final token = await auth.ensureFreshToken() ?? auth.anonKey;
      final baseUrl = '${auth.url}/rest/v1';
      // Таблицы самого приложения ИИ не читает, даже если попали в список раньше.
      for (final t in settings.tables
          .where((t) => !AiSettings.appOwnTables.contains(t.name))) {
        out.add(
            (await _withDiscoveredColumn(t, baseUrl, token), baseUrl, token));
      }
    }
    return out;
  }

  Future<KnowledgeTableConfig> _withDiscoveredColumn(
      KnowledgeTableConfig t, String baseUrl, String token) async {
    final column = await _discovery.discover(
      tableName: t.name,
      baseUrl: baseUrl,
      token: token,
      aiService: aiService,
    );
    if (column == null || column == t.contentColumn) return t;
    return KnowledgeTableConfig(
        name: t.name,
        label: t.label,
        description: t.description,
        contentColumn: column);
  }

  /// Сколько записей в каждой подключённой таблице.
  ///
  /// Когда ассистент отвечает «не моя тема», причин ровно две: он сам
  /// решил отказаться, или искать было негде. Отличить их без такой
  /// проверки невозможно — отсюда и кнопка в настройках.
  ///
  /// Считаем через `Prefer: count=exact` и `Range: 0-0`: PostgREST
  /// вернёт общее число в заголовке `content-range` и всего одну
  /// строку, так что тянуть всю таблицу ради счётчика не приходится.
  Future<Map<String, String>> tableStatus() async {
    final out = <String, String>{};
    for (final (table, baseUrl, token) in await _allTables()) {
      try {
        final uri = Uri.parse('$baseUrl/${table.name}')
            .replace(queryParameters: {'select': table.contentColumn});
        final res = await _client.get(uri, headers: {
          'Accept': 'application/json',
          'Prefer': 'count=exact',
          'Range': '0-0',
          if (token.isNotEmpty) 'apikey': token,
          if (token.isNotEmpty) 'Authorization': 'Bearer $token',
        }).timeout(_timeout);

        if (res.statusCode >= 400) {
          out[table.label] =
              tr('ошибка {statusCode}', {'statusCode': res.statusCode});
          continue;
        }
        // content-range приходит в виде «0-0/128» или «*/0».
        final range = res.headers['content-range'] ?? '';
        final total = range.contains('/') ? range.split('/').last : '?';
        out[table.label] =
            total == '0' ? tr('пусто') : tr('{total} строк', {'total': total});
      } catch (e) {
        out[table.label] = tr('недоступна');
      }
    }
    return out;
  }

  /// ====== Требование владельца 24.11 (п.11): инструкции приложения ======
  ///
  /// В ЛИЧНОЙ базе пользователя таблица `AiSettings.guideDocsTable`
  /// (`table_docs`) содержит строки `guide:*` (finals/drive/messenger/…):
  /// что умеет приложение и где это настраивается. Таблица остаётся в
  /// `AiSettings.appOwnTables` (иначе вернулась бы в выбор «Таблицы для ИИ»
  /// как рядовой справочник), поэтому guide-строки отдаёт эта отдельная
  /// выборка — по ключевым словам «как настроить / подключить / инструкция».
  /// [KnowledgeService.guideDocsCache] — кэш на сессию: строки редко меняются,
  /// а запрос на каждое «как настроить…» лишний.
  static final Map<String, List<List<String>>> guideDocsCache = {};

  /// Основы слов вопроса, по которым guide-строки стоит подтягивать.
  static const List<String> _appHelpWords = [
    'настро',
    'подключ',
    'инструкц',
    'как работает',
    'как работать',
  ];

  /// Выборка guide-строк (`guide:*`) из table_docs личной базы под вопрос.
  /// Пусто — если вопрос не про настройку/подключение, базы нет или она
  /// недоступна: тогда ассистент отвечает по ассету app_guide.md (см.
  /// `AiContext.prepareAppGuide`), без запросов к базе.
  Future<List<KnowledgeChunk>> tableDocsForHelp(String question) async {
    final q = question.toLowerCase();
    if (!_appHelpWords.any(q.contains)) return const [];
    final auth = personalAuth;
    if (auth == null || !auth.hasBase) return const [];
    final baseUrl = '${auth.url}/rest/v1';
    try {
      List<List<String>> rows;
      final cached = guideDocsCache[baseUrl];
      if (cached != null) {
        rows = cached;
      } else {
        final token = await auth.ensureFreshToken() ?? auth.anonKey;
        final res = await _client
            .get(
              Uri.parse('$baseUrl/${AiSettings.guideDocsTable}').replace(
                queryParameters: {
                  'select': 'entry_key,title,body',
                  // Только guide-строки: table_docs хранит и правила схемы,
                  // которые ассистенту в этом вопросе не нужны.
                  'entry_key': 'ilike.${AiSettings.guideDocsPrefix}*',
                },
              ),
              headers: {
                'Accept': 'application/json',
                if (token.isNotEmpty) 'apikey': token,
                if (token.isNotEmpty) 'Authorization': 'Bearer $token',
              },
            )
            .timeout(_timeout);
        if (res.statusCode != 200) return const [];
        final data = jsonDecode(utf8.decode(res.bodyBytes));
        if (data is! List) return const [];
        rows = [
          for (final row in data)
            if (row is Map)
              [
                '${row['entry_key'] ?? ''}',
                '${row['title'] ?? ''}',
                '${row['body'] ?? ''}',
              ],
        ];
        guideDocsCache[baseUrl] = rows;
      }
      // Ранжирование словами вопроса: вопрос про Диск получает guide:drive,
      // а не весь список инструкций (лимит и масштаб — как у обычного поиска).
      final words = keywords(question);
      final scored = <(int, KnowledgeChunk)>[];
      for (final row in rows) {
        // Строка приходит списком [entry_key, title, body] — выше при загрузке.
        final key = row[0], title = row[1], body = row[2];
        if (key.isEmpty || body.trim().isEmpty) continue;
        final score = TextSearch.weightedRelevance(title, body, words);
        if (score <= 0) continue;
        scored.add((
          score,
          KnowledgeChunk(
            table: AiSettings.guideDocsTable,
            tableLabel: tr('Инструкции приложения'),
            tableDescription:
                tr('что умеет приложение и где это настраивается'),
            source: key,
            heading: title,
            text: _clean(body),
          )
        ));
      }
      scored.sort((a, b) => b.$1.compareTo(a.$1));
      return [for (final (_, c) in scored.take(3)) c];
    } catch (_) {
      // Инструкции — необязательное усиление: чат работает и без базы.
      return const [];
    }
  }

  /// Ищет по всем подключённым таблицам. Пустой список — не нашли, не
  /// искали или база недоступна; для чата это не ошибка, просто ответ
  /// будет без справочных материалов.
  ///
  /// Схема поиска: на каждое ключевое слово — свой запрос, потом все
  /// найденные куски ранжируются по тому, сколько РАЗНЫХ слов вопроса
  /// в них встречается.
  Future<List<KnowledgeChunk>> search(String question,
      {List<String> extraTerms = const []}) async {
    final trimmed = question.trim();
    // Требование владельца 24.11 (п.11): вопросы о функциях приложения
    // («как настроить Google Диск» и т.п.) должны приходить к ассистенту вместе
    // с разделом справочника assets/ai/app_guide.md. Экран чата передаёт
    // вопрос только сюда (systemPrompt он собирает позже, синхронно), поэтому
    // блок «ИНСТРУКЦИИ ПРИЛОЖЕНИЯ» готовится здесь: ставится ДО сборки
    // промпта и честно сбрасывается, если вопрос сменился на посторонний.
    lastAppGuide = await AiContext.prepareAppGuide(trimmed);
    // Отзыв владельца 26.11: если вопрос о приложении, книжные материалы в
    // контекст не подмешиваем — иначе на «что это за приложение» модель
    // цитировала случайные страницы книг («Приложение B…», «tags: …»).
    // Ответ берётся из инструкций приложения (APP GUIDE), а книги — только
    // если вопрос не про приложение.
    final appQuestion = AiContext.hasAppGuide;
    if (trimmed.length < minQuestionLength) return const [];
    if (isSmallTalk(trimmed)) return const [];
    final words = withSynonyms(withExtraTerms(keywords(trimmed), extraTerms));
    final personal = {for (final t in settings.tables) t.name};

    final results = <KnowledgeChunk>[];
    for (final (table, baseUrl, token) in await _allTables()) {
      // Вопрос о приложении — смотрим только инструкции приложения.
      if (appQuestion && table.name != AiSettings.guideDocsTable) continue;
      // Своя таблица пользователя, в которой по словам вопроса ничего не
      // нашлось («что у меня в заметках?» — слово «заметках» внутри самих
      // заметок не встречается): отдаём её последние записи, иначе ИИ
      // вообще не видит, что там лежит.
      if (words.isEmpty) {
        if (personal.contains(table.name))
          results.addAll(await _latest(table, baseUrl, token));
        continue;
      }
      // Запросы по словам — параллельно: это одна и та же база, и
      // ждать их по очереди значит втрое затянуть ответ в чате.
      final catalog = (await _loadCatalog())[table.name] ?? const <String>[];
      // Книга названа в вопросе — берём куски прямо из неё.
      final titled = [
        for (final n in catalog)
          if (words.any((w) => n.toLowerCase().contains(w))) n,
      ].take(3).toList();
      final batches = await Future.wait([
        for (final w in words) _searchTable(table, w, baseUrl, token),
        if (words.length >= 2)
          _searchTable(table, null, baseUrl, token,
              andWords: words.take(2).toList(), limit: perWordFetch),
        for (final n in titled)
          _searchTable(table, null, baseUrl, token,
              fileName: n, anyWords: words, limit: 6),
      ]);

      // Дедупликация по тексту: одно и то же слово в разных запросах
      // приводит к одной и той же строке.
      final unique = <String, KnowledgeChunk>{};
      for (final batch in batches) {
        for (final c in batch) {
          unique.putIfAbsent(c.text, () => c);
        }
      }

      // Вопрос про пистолет — не подсовываем куски про винтовку (и наоборот).
      // Фильтр по анкете: вид стрельбы (пистолет/винтовка/стендовая) и пол, плюс вид оружия из самого вопроса.
      final disciplines = UserProfile.disciplinesOf(db).toSet();
      final gender = UserProfile.genderOf(db);
      unique.removeWhere((_, c) {
        final t = '${c.heading} ${c.text}';
        return weaponMismatch(trimmed, t, profileDisciplines: disciplines) ||
            clayMismatch(disciplines, t) ||
            genderMismatch(gender, t);
      });
      final ranked = unique.values.toList()
        ..sort((a, b) => _relevance(b, words).compareTo(_relevance(a, words)));
      if (ranked.isEmpty && personal.contains(table.name)) {
        results.addAll(await _latest(table, baseUrl, token));
      } else {
        results.addAll(ranked.take(perTableLimit));
      }
    }
    // Требование владельца 24.11 (п.11): вопросы вида «как настроить /
    // подключить / инструкция» получают и строки guide:* из table_docs
    // личной базы (обычный поиск к этой таблице не ходит — она в appOwnTables).
    final help = await tableDocsForHelp(trimmed);
    if (help.isNotEmpty) {
      final seen = {for (final c in results) c.text};
      for (final c in help) {
        if (seen.add(c.text)) results.add(c);
      }
    }
    // RAG-база ИИ: документы пользователя (PDF/DOCX), загруженные в Supabase.
    // Ошибки/отсутствие таблиц не ломают обычный поиск по notes.
    final rag = await _ragChunks(trimmed);
    if (rag.isNotEmpty) {
      final seen = {for (final c in results) c.text};
      for (final c in rag) {
        if (seen.add(c.text)) results.add(c);
      }
    }
    return results;
  }

  /// Поиск по загруженным документам через FTS-функцию Supabase.
  Future<List<KnowledgeChunk>> _ragChunks(String question) async {
    final auth = personalAuth;
    if (auth == null || !auth.hasBase) return const [];
    final token = auth.isSignedIn ? await auth.ensureFreshToken() : null;
    final client = http.Client();
    try {
      final res = await client
          .post(
            Uri.parse('${auth.url}/rest/v1/rpc/match_knowledge_chunks'),
            headers: {
              'apikey': auth.anonKey,
              'Authorization': 'Bearer ${token ?? auth.anonKey}',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'query_text': question,
              'match_limit': 5,
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode >= 300) return _localRag(question);
      final rows = jsonDecode(utf8.decode(res.bodyBytes)) as List;
      final hits = [
        for (final r in rows)
          KnowledgeChunk(
            table: 'knowledge_chunks',
            tableLabel: tr('База знаний ИИ'),
            tableDescription: tr('Загруженные пользователем документы'),
            source: 'knowledge_documents',
            heading: tr('Фрагмент документа'),
            text: '${(r as Map)['content'] ?? ''}',
          ),
      ];
      return hits.isEmpty ? _localRag(question) : hits;
    } catch (_) {
      return _localRag(question);
    } finally {
      client.close();
    }
  }

  /// Локальный запасной поиск: документы, сохранённые на устройстве, пока
  /// облачные RAG-таблицы не созданы.
  List<KnowledgeChunk> _localRag(String question) {
    final hits = LocalKnowledge.search(db, question);
    return [
      for (final h in hits)
        KnowledgeChunk(
          table: 'ai_knowledge_local',
          tableLabel: tr('База знаний ИИ'),
          tableDescription: tr('Документы, сохранённые на устройстве'),
          source: 'local',
          heading: h['title'] ?? tr('Документ'),
          text: h['content'] ?? '',
        ),
    ];
  }

  static final _pistolRe = RegExp(r'пистолет|револьвер|pistol', caseSensitive: false);
  static final _rifleRe = RegExp(r'винтовк|карабин|rifle|приклад', caseSensitive: false);

  /// Вопрос называет оружие (пистолет ИЛИ винтовка), а кусок — только про
  /// другое. Такой кусок отбрасывается: стойка и прицеливание у пистолета
  /// (рука вытянута) и винтовки (приклад в плечо) разные, подмена даёт
  /// вредные советы.
  /// «Пистолетная рукоятка» — деталь ВИНТОВКИ (а не признак текста про пистолет):
  /// раньше куски про хват винтовки отбрасывались как «про пистолет».
  static final _pistolGripRe = RegExp(r'пистолетн[а-яё]*\s+рукоят[а-яё]*|pistol\s+grip', caseSensitive: false);

  static final _clayRe = RegExp(r'(^|[^а-яё])(тарелк|стендов|скит($|[^а-яё])|трап($|[^а-яё])|дробов|траектори[а-яё]* полёта мишени|траектори[а-яё]* полета мишени)', caseSensitive: false);

  /// Кусок про стендовую стрельбу (тарелки, ружьё), а в анкете спортсмена её нет: советы по ружью
  /// и траектории тарелки подмешивались к ответам про винтовку и пистолет (напр. «Внутренняя дисциплина»).
  /// Анкета не заполнена — ничего не отбрасываем.
  static final _womenRe = RegExp(r'(^|[^а-яё])(женщин|женск|девушк|девочк)', caseSensitive: false);
  static final _menRe = RegExp(r'(^|[^а-яё])(мужчин|мужск|юнош|мальчик)', caseSensitive: false);

  /// Кусок целиком про одну из категорий (только «женщины» или только «мужчины», например программа упражнения),
  /// а в анкете указан пол другой категории. Если в куске названы обе категории или ни одной — не отбрасываем.
  static bool genderMismatch(String gender, String text) {
    if (gender != 'm' && gender != 'f') return false;
    final low = text.toLowerCase();
    final w = _womenRe.hasMatch(low), m = _menRe.hasMatch(low);
    if (w == m) return false;
    return gender == 'm' ? w : m;
  }

  static bool clayMismatch(Set<String> disciplines, String text) {
    if (disciplines.isEmpty || disciplines.contains('shotgun')) return false;
    return _clayRe.hasMatch(text.toLowerCase());
  }

  /// Вид оружия берётся из вопроса, а если вопрос его не называет — из анкеты (только пистолет или только
  /// винтовка). Анкета с обоими видами или пустая ничего не отбрасывает.
  static bool weaponMismatch(String question, String text, {Set<String> profileDisciplines = const {}}) {
    var qp = _pistolRe.hasMatch(question), qr = _rifleRe.hasMatch(question);
    if (!qp && !qr) {
      qp = profileDisciplines.contains('pistol') && !profileDisciplines.contains('rifle');
      qr = profileDisciplines.contains('rifle') && !profileDisciplines.contains('pistol');
    }
    if (qp == qr) return false; // оружие не названо ни там, ни там или названо оба
    // нижний регистр: без флага unicode кириллица не сравнивается без учёта регистра
    final low = text.toLowerCase();
    final plain = low.replaceAll(_pistolGripRe, '');
    final tPistol = _pistolRe.hasMatch(plain), tRifle = _rifleRe.hasMatch(low);
    return qp ? (tRifle && !tPistol) : (tPistol && !tRifle);
  }

  /// Сколько последних записей своей таблицы отдаём, если поиск по словам
  /// ничего не дал.
  static const int latestLimit = 5;

  Future<List<KnowledgeChunk>> _latest(
          KnowledgeTableConfig table, String baseUrl, String token) =>
      _searchTable(table, null, baseUrl, token, limit: latestLimit);

  /// Сколько разных ключевых слов встретилось в куске. Заголовок весит
  /// столько же, сколько текст: попадание в заголовок раздела обычно
  /// значит, что раздел ровно про это.
  static int _relevance(KnowledgeChunk c, List<String> words) =>
      TextSearch.weightedRelevance(c.heading, c.text, words);

  /// [word] == null — без фильтра, самые свежие записи (по дате, если
  /// в таблице есть колонка даты).
  Future<List<KnowledgeChunk>> _searchTable(
    KnowledgeTableConfig table,
    String? word,
    String baseUrl,
    String token, {
    int limit = perWordFetch,
    List<String>? andWords,
    String? fileName,
    List<String>? anyWords,
  }) async {
    try {
      // select=* вместо конкретных имён — file_name/heading_path не
      // обязаны существовать в чужой таблице (например, notes другого
      // ассистента), а contentColumn настраивается пользователем и не
      // обязан называться "content" (пункт: "хочу, чтобы ИИ мог читать
      // и заметки, и другие таблицы, которые я подключу").
      // Таблицы вроде заметок хранят смысл не в одной колонке: у
      // `notes` часто пуст `content`, а текст лежит в `topic`/`summary`.
      // Ищем по всем текстовым колонкам из известного списка, а тяжёлые
      // векторные (`embedding`, `*_tsv`) не тянем вовсе — это тысячи
      // чисел на строку, модели они ни к чему.
      final all = _discovery.cachedAllColumns(table.name);
      final searchCols = <String>{
        table.contentColumn,
        if (all != null) ...all.where(_searchColumnNames.contains),
      };
      final safeWord = (word ?? '').replaceAll(RegExp(r'[,()*]'), '');
      final filter = word == null
          ? const <String, String>{}
          : searchCols.length == 1
              ? {table.contentColumn: 'ilike.*$safeWord*'}
              : {
                  'or':
                      '(${searchCols.map((c) => '$c.ilike.*$safeWord*').join(',')})'
                };
      final dateCol =
          all == null ? null : _dateColumnNames.where(all.contains).firstOrNull;
      String orOf(String w) {
        final sw = w.replaceAll(RegExp(r'[,()*]'), '');
        return searchCols.length == 1
            ? '${table.contentColumn}.ilike.*$sw*'
            : 'or(${searchCols.map((c) => '$c.ilike.*$sw*').join(',')})';
      }

      final extra = <String, String>{
        if (andWords != null && andWords.isNotEmpty)
          'and': '(${andWords.map(orOf).join(',')})',
        if (fileName != null) 'file_name': 'eq.$fileName',
        if (anyWords != null && anyWords.isNotEmpty)
          'or':
              '(${anyWords.map((w) => searchCols.map((c) => '$c.ilike.*${w.replaceAll(RegExp(r'[,()*]'), '')}*').join(',')).join(',')})',
      };
      final uri = Uri.parse('$baseUrl/${table.name}').replace(
        queryParameters: {
          'select': all == null
              ? '*'
              : all.where((c) => !_heavyColumn.hasMatch(c)).join(','),
          ...filter,
          ...extra,
          if (word == null && dateCol != null) 'order': '$dateCol.desc',
          'limit': '$limit',
        },
      );

      final res = await _client.get(uri, headers: {
        'Accept': 'application/json',
        if (token.isNotEmpty) 'apikey': token,
        if (token.isNotEmpty) 'Authorization': 'Bearer $token',
      }).timeout(_timeout);

      // 400 — в таблице нет колонки, указанной как contentColumn. Это
      // не повод рушить чат: просто пропускаем таблицу.
      if (res.statusCode != 200) return const [];

      final data = jsonDecode(utf8.decode(res.bodyBytes));
      if (data is! List) return const [];

      final chunks = <KnowledgeChunk>[];
      for (final row in data) {
        if (row is! Map) continue;
        final heading =
            '${row['heading_path'] ?? row['topic'] ?? row['title'] ?? ''}';
        final parts = <String>[
          for (final c in {'summary', 'description', table.contentColumn})
            if (row[c] is String && (row[c] as String).trim().isNotEmpty)
              row[c] as String,
          if (row['tags'] is List && (row['tags'] as List).isNotEmpty)
            'tags: ${(row['tags'] as List).join(', ')}',
        ];
        final text = parts.isEmpty ? heading : parts.join('\n');
        if (text.trim().isEmpty) continue;
        chunks.add(KnowledgeChunk(
          table: table.name,
          tableLabel: table.label,
          tableDescription: table.description,
          source: '${row['file_name'] ?? table.label}',
          heading: heading,
          text: _clean(text),
          recordDate: _findRecordDate(row, table.contentColumn),
        ));
      }
      return chunks;
    } catch (_) {
      return const [];
    }
  }

  static const List<String> _searchColumnNames = [
    'content',
    'topic',
    'title',
    'summary',
    'description',
    'file_name',
    'heading_path'
  ];
  static final RegExp _heavyColumn = RegExp(r'embedding|tsv|vector');

  /// Ищет дату самой записи в строке — сначала по обычным именам
  /// колонок, потом (для чужих таблиц с другими названиями) по первому
  /// строковому значению, которое парсится как дата.
  static const List<String> _dateColumnNames = [
    'created_at',
    'date',
    'created',
    'updated_at',
    'timestamp'
  ];

  static String? _findRecordDate(Map row, String contentColumn) {
    for (final key in _dateColumnNames) {
      final v = row[key];
      if (v is String && v.isNotEmpty) return v;
    }
    for (final entry in row.entries) {
      if (entry.key == contentColumn) continue;
      final v = entry.value;
      if (v is String && v.isNotEmpty && DateTime.tryParse(v) != null) return v;
    }
    return null;
  }

  /// В базе текст лежит с табуляциями вместо пробелов и переносами
  /// внутри слов — как его вытащили из PDF. В таком виде он и читается
  /// плохо, и токенов ест больше нужного.
  static String _clean(String raw) {
    final text = raw
        .replaceAll(RegExp(r'[\t\r\n]+'), ' ')
        .replaceAll(RegExp(r' {2,}'), ' ')
        .trim();
    return text.length <= chunkCharLimit
        ? text
        : '${text.substring(0, chunkCharLimit)}…';
  }

  /// Собирает найденное в блок для системного промпта, соблюдая общий
  /// лимит символов.
  ///
  /// Сжато 22.11 (отзыв владельца: «сокращения для экономии токенов»).
  /// Было: отдельная строка «Current date and time» (дубль — та же дата
  /// уже есть в блоке КОНТЕКСТ, `AiContext.buildContextBlock`) и абзац
  /// правил про каталог на ~800 знаков, который уходил в КАЖДЫЙ запрос
  /// с книгами. Стало: дата только в КОНТЕКСТ, правила — двумя короткими
  /// фразами с тем же смыслом; заголовок куска — одной строкой
  /// `[источник:файл • раздел • дата]`; каталог по-прежнему списком имён
  /// (по нему модель понимает, что книга вообще есть, но не выдумывает её
  /// содержание).
  static String? asPromptBlock(List<KnowledgeChunk> chunks,
      {List<KnowledgeTableConfig> tables = const [],
      List<String> catalog = const []}) {
    if (chunks.isEmpty && tables.isEmpty && catalog.isEmpty) return null;
    final buf = StringBuffer();
    // Какие свои таблицы подключил пользователь — ИИ должен знать о них,
    // даже если в этот раз ничего из них не нашлось.
    if (tables.isNotEmpty) {
      buf.writeln(
          'Tables connected by the user (their personal data — you can and should use them):');
      for (final t in tables) {
        buf.writeln(
            '- ${t.label}${t.description.isEmpty ? '' : ': ${t.description}'}');
      }
      buf.writeln(chunks.isEmpty
          ? '(no records from them were found for this question)'
          : '');
    }
    if (catalog.isNotEmpty) {
      // Перечень материалов: модель должна знать, что в базе вообще есть,
      // и не говорить «такой книги нет», когда она просто не попала в выдачу.
      // Одной строкой с правилом — это не содержание, только оглавление.
      buf.writeln(
          'Knowledge-base materials (file names): ${catalog.take(80).join('; ')}. A listed book IS in the base. It is a LIST of names, not content: never describe a document and never cite it unless its excerpt is given below. No relevant excerpt: say plainly that the base had no excerpt on this question, then a SHORT answer from general knowledge marked as such; no invented details, no SCATT or user data unless it is in CONTEXT; do not quote or summarise the materials unless asked.');
      buf.writeln();
    }
    for (final c in chunks) {
      // Название/описание таблицы — чтобы модель понимала, ЧТО за
      // источник перед ней (личный дневник — не то же самое, что
      // официальные правила ISSF, даже если оба совпали по слову),
      // а не только откуда файл (пункт 12 списка правок).
      final tableTag = c.tableDescription.isEmpty
          ? c.tableLabel
          : '${c.tableLabel}: ${c.tableDescription}';
      final dateTag = c.recordDate == null ? '' : ' • ${c.recordDate}';
      final piece =
          '[$tableTag — ${c.source}${c.heading.isEmpty ? '' : ' • ${c.heading}'}$dateTag]\n${c.text}\n\n';
      if (buf.length + piece.length > totalCharLimit) break;
      buf.write(piece);
    }
    final out = buf.toString().trim();
    return out.isEmpty ? null : out;
  }
}

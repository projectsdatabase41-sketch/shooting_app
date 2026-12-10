import 'dart:async';

import '../widgets/glass_route.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/app_loader.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../finals/champions_service.dart';
import '../finals/final_engine.dart';
import '../i18n/i18n.dart';
import '../services/chat_auth_service.dart';
import '../services/coach_access_service.dart';
import '../state/app_data_store.dart';
import '../widgets/glass_pill.dart';
import 'final_run_screen.dart' show FinalResultScreen;

/// Чемпионы по формату и (для тренера) записи, ждущие подписи.

/// Срок пометки на удаление истёк — запись больше не показываем никому,
/// даже если фоновая чистка ещё не прошла.
bool championsDeleteDue(Object? deleteAt) {
  final dt = DateTime.tryParse('$deleteAt');
  if (dt == null) return false;
  return !dt.isAfter(DateTime.now());
}

/// Обратный отсчёт до удаления по `delete_at`, например «через 9:41».
String championsDeleteCountdown(Object? deleteAt) {
  final dt = DateTime.tryParse('$deleteAt');
  if (dt == null) return '';
  final left = dt.difference(DateTime.now());
  if (left <= Duration.zero) return tr('удаление выполняется');
  final s = left.inSeconds % 60;
  return tr('через {t}', {'t': '${left.inMinutes}:${s.toString().padLeft(2, '0')}'});
}

class ChampionsScreen extends StatefulWidget {
  const ChampionsScreen({super.key});

  @override
  State<ChampionsScreen> createState() => _ChampionsScreenState();
}

class _ChampionsScreenState extends State<ChampionsScreen> {
  late final ChampionsService _svc;
  List<Map<String, dynamic>> _pending = [];
  String _fmt = FinalFormat.all.first.id;
  String _q = '';
  String? _gender; // 'm' | 'f' | null — все
  int? _ageMin, _ageMax; // возрастная группа (по году рождения из профиля)
  String _sort = 'result'; // result | date | starts
  final _search = TextEditingController();
  List<Map<String, dynamic>> _rows = [];
  bool _more = false;
  bool _busy = false;
  List<Map<String, dynamic>> _banned = [];
  List<Map<String, dynamic>> _appeals = [];
  List<Map<String, dynamic>> _marked = []; // мои финалы, помеченные на удаление
  String _myUid = '';
  Timer? _tick;
  bool _loading = true;
  Set<String> _myAthletes = {}; // chat-id спортсменов, подключённых к этому тренеру

  @override
  void initState() {
    super.initState();
    _svc = ChampionsService(ChatAuthService(context.read<AppDataStore>().db));
    // Раз в запуск — серверная чистка просроченных пометок на удаление.
    // Молча: нет функции или сети — список чемпионов от этого не страдает.
    _svc.purgeExpired();
    _load();
  }

  Future<void> _load() async {
    // База берётся до первого await: после него State.context может быть уже
    // недоступен (страницу закрыли), и `context.read` падал с _TypeError
    // «Null check operator used on a null value» (отзыв от 10.11, Android).
    final db = context.read<AppDataStore>().db;
    final pending = await _svc.pendingForMe();
    final banned = await _svc.myBanned();
    final appeals = await _svc.appeals();
    // Если колонка delete_at ещё не создана (SQL не выполнен), myMarked
    // вернёт пустой список — секция просто не покажется.
    final marked = await _svc.myMarked();
    final auth = ChatAuthService(db);
    final access = CoachAccessService(db);
    final mine = <String>{};
    if (pending.isNotEmpty) {
      for (final a in access.listAthletes()) {
        final link = await access.linkChat(a, chatUserId: auth.userId, nickname: auth.nickname);
        if (link != null) mine.add(link.chatUserId);
      }
    }
    await _loadChamps();
    if (mounted) {
      setState(() {
        _pending = pending;
        _banned = banned;
        _appeals = appeals;
        _marked = marked;
        _myAthletes = mine;
        _myUid = auth.userId;
        _loading = false;
      });
      _ensureTick();
    }
  }

  /// Пока есть помеченные записи — раз в секунду обновляем обратный отсчёт.
  void _ensureTick() {
    if (_marked.isEmpty) return;
    _tick ??= Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted || _marked.isEmpty) return;
      setState(() {});
    });
  }

  /// Загрузка чемпионов выбранного упражнения (с нуля или следующей страницей).
  Future<void> _loadChamps({bool more = false}) async {
    // Отзыв 25.11 (crash 66eb7239): страницу могли закрыть до первого
    // кадра — `setState` на снятом State ронял экран с «Null check
    // operator used on a null value» (framework.dart:1219).
    if (!mounted || _busy) return;
    setState(() => _busy = true);
    final page = await _svc.champions(_fmt, q: _q, offset: more ? _rows.length : 0,
        gender: _gender,
        birthFrom: _ageMax == null ? null : DateTime.now().year - _ageMax!,
        birthTo: _ageMin == null ? null : DateTime.now().year - _ageMin!);
    if (!mounted) return;
    setState(() {
      _rows = more ? [..._rows, ...page] : page;
      _more = page.length >= ChampionsService.pageSize;
      _busy = false;
    });
  }

  /// Протокол чемпиона: серии и одиночные выстрелы, как в ведомости.
  void _openProtocol(Map<String, dynamic> r, int place) {
    final shots = ((r['protocol'] as Map?)?['shots'] as List?)?.map((e) => (e as num).toDouble()).toList();
    if (shots == null || shots.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Подробный протокол этого результата не опубликован'))));
      return;
    }
    final rec = <String, dynamic>{
      'format': r['format_id'],
      'face': '',
      'standings': [
        {'id': 'p', 'name': '${r['display_name']}', 'place': place, 'total': (r['total'] as num).toDouble(), 'user': true},
      ],
      'shots': [for (var i = 0; i < shots.length; i++) {'who': 'p', 'i': i, 's': shots[i]}],
    };
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => FinalResultScreen(record: rec, readOnly: true, title: '${r['display_name']}'),
    ));
  }

  Future<void> _sign(Map<String, dynamic> r) async {
    final err = await _svc.sign(r['id'] as String);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err ?? tr('Подписано'))));
    if (err == null) _load();
  }

  Future<void> _report(Map<String, dynamic> r) async {
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Пожаловаться на результат?')),
        content: Text(tr('Используйте только если результат нечестный. При нескольких жалобах от разных людей публикация скрывается на 30 дней.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Пожаловаться'))),
        ],
      ),
    );
    if (ok != true) return;
    final err = await _svc.report(r['id'] as String);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err ?? tr('Жалоба отправлена'))));
  }

  Future<void> _act(Future<String?> f, String ok) async {
    final err = await f;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err ?? ok)));
    if (err == null) _load();
  }

  /// Пометка своего финала на удаление (или снятие пометки, если стоит).
  Future<void> _markDelete(Map<String, dynamic> r) async {
    final marked = r['delete_at'] != null;
    if (!marked) {
      final ok = await showGlassDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Пометить финал на удаление?')),
          content: Text(tr('Через 10 минут финал будет удалён из публикации. До этого пометку можно снять.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Пометить'))),
          ],
        ),
      );
      if (ok != true) return;
    }
    final err = await _svc.markDelete(r['id'] as String, cancel: marked);
    if (!mounted) return;
    if (_svc.markDeleteSupported == false) setState(() {}); // действие больше не показывать
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(err ?? tr(marked ? 'Пометка снята' : 'Финал будет удалён в течение 10 минут'))),
    );
    if (err == null) _load();
  }

  String _until(Map<String, dynamic> r) {
    final v = '${r['banned_until']}';
    return v.contains('infinity') ? tr('навсегда') : tr('до {d}', {'d': v.substring(0, 10)});
  }

  @override
  void dispose() {
    _search.dispose();
    _tick?.cancel();
    super.dispose();
  }

  /// Люди в порядке лучшего результата: у каждого — лучший старт и число стартов в выборке.
  List<({String userId, String name, double best, int count, Map<String, dynamic> bestRow})> _people() {
    final byUser = <String, List<Map<String, dynamic>>>{};
    for (final r in _rows) {
      byUser.putIfAbsent('${r['user_id'] ?? r['display_name']}', () => []).add(r);
    }
    final out = [
      for (final e in byUser.entries)
        (
          userId: e.key,
          name: '${e.value.first['display_name']}',
          best: (e.value.first['total'] as num).toDouble(), // строки уже по убыванию
          count: e.value.length,
          bestRow: e.value.first,
        )
    ];
    switch (_sort) {
      case 'date':
        DateTime last(String uid) => [
              for (final r in _rows)
                if ('${r['user_id'] ?? r['display_name']}' == uid) DateTime.tryParse('${r['created_at']}') ?? DateTime(2000)
            ].reduce((a, b) => a.isAfter(b) ? a : b);
        out.sort((a, b) => last(b.userId).compareTo(last(a.userId)));
      case 'starts':
        out.sort((a, b) => b.count != a.count ? b.count.compareTo(a.count) : b.best.compareTo(a.best));
      default:
        out.sort((a, b) => b.best.compareTo(a.best));
    }
    return out;
  }

  static const _ageGroups = <(String, int?, int?)>[
    ('Любой возраст', null, null),
    ('До 14', null, 13),
    ('14–17', 14, 17),
    ('18–20', 18, 20),
    ('21–34', 21, 34),
    ('35–49', 35, 49),
    ('50 и старше', 50, null),
  ];

  /// Сколько фильтров включено (для значка на кнопке).
  int get _activeFilters => (_gender != null ? 1 : 0) + (_ageMin != null || _ageMax != null ? 1 : 0) + (_sort != 'result' ? 1 : 0);

  /// Все фильтры и сортировка — в отдельном окне, а не россыпью на экране.
  Future<void> _openFilters() async {
    var fmt = _fmt, gender = _gender, ageMin = _ageMin, ageMax = _ageMax, sort = _sort;
    final apply = await showGlassSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final theme = Theme.of(ctx);
          Widget title(String t) => Padding(padding: const EdgeInsets.only(top: 12, bottom: 6), child: Text(t, style: theme.textTheme.labelLarge));
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('Фильтр'), style: theme.textTheme.titleMedium),
                title(tr('Упражнение')),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final f in FinalFormat.all)
                    ChoiceChip(label: Text(tr(f.nameKey)), selected: fmt == f.id, onSelected: (_) => setS(() => fmt = f.id)),
                ]),
                title(tr('Пол')),
                Wrap(spacing: 8, children: [
                  for (final g in <(String?, String)>[(null, tr('Все')), ('m', tr('Мужчины')), ('f', tr('Женщины'))])
                    ChoiceChip(label: Text(g.$2), selected: gender == g.$1, onSelected: (_) => setS(() => gender = g.$1)),
                ]),
                title(tr('Возраст (по году рождения)')),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final a in _ageGroups)
                    ChoiceChip(
                      label: Text(tr(a.$1)),
                      selected: ageMin == a.$2 && ageMax == a.$3,
                      onSelected: (_) => setS(() {
                        ageMin = a.$2;
                        ageMax = a.$3;
                      }),
                    ),
                ]),
                title(tr('Сортировка')),
                Wrap(spacing: 8, children: [
                  for (final o in <(String, String)>[('result', tr('По результату')), ('date', tr('По дате старта')), ('starts', tr('По числу стартов'))])
                    ChoiceChip(label: Text(o.$2), selected: sort == o.$1, onSelected: (_) => setS(() => sort = o.$1)),
                ]),
                const SizedBox(height: 16),
                Row(children: [
                  TextButton(
                    onPressed: () => setS(() {
                      gender = null;
                      ageMin = null;
                      ageMax = null;
                      sort = 'result';
                    }),
                    child: Text(tr('Сбросить')),
                  ),
                  const Spacer(),
                  FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Показать'))),
                ]),
              ]),
            ),
          );
        },
      ),
    );
    if (apply != true || !mounted) return;
    setState(() {
      _fmt = fmt;
      _gender = gender;
      _ageMin = ageMin;
      _ageMax = ageMax;
      _sort = sort;
    });
    _loadChamps();
  }

  Widget _filters(ThemeData theme) {
    final fmtName = tr(FinalFormat.all.firstWhere((f) => f.id == _fmt, orElse: () => FinalFormat.all.first).nameKey);
    return Row(children: [
      Expanded(child: Text(fmtName, style: theme.textTheme.titleSmall, overflow: TextOverflow.ellipsis)),
      Badge(
        isLabelVisible: _activeFilters > 0,
        label: Text('$_activeFilters'),
        child: OutlinedButton.icon(
          onPressed: _openFilters,
          icon: const Icon(Icons.tune, size: 18),
          label: Text(tr('Фильтр')),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final people = _people();
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(title: Text(tr('Чемпионы'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600))),
      body: AppBackdrop(
        kind: 'champions',
        child: _loading
          ? const AppLoader()
          : ListView(
              padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + GlassHeader.height + 8, 16, 24),
              children: [
                TextField(
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: tr('Поиск по имени'),
                    suffixIcon: _q.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _search.clear();
                              _q = '';
                              _loadChamps();
                            },
                          ),
                  ),
                  onSubmitted: (v) {
                    _q = v;
                    _loadChamps();
                  },
                ),
                const SizedBox(height: 12),
                if (_pending.isNotEmpty) ...[
                  Text(tr('Ждут вашей подписи'), style: theme.textTheme.titleSmall),
                  for (final r in _pending)
                    Card(
                      child: ListTile(
                        title: Text('${r['display_name']} · ${(r['total'] as num).toStringAsFixed(1)}'),
                        subtitle: Text(tr(FinalFormat.all.firstWhere((f) => f.id == r['format_id'], orElse: () => FinalFormat.airRifle10m).nameKey)),
                        trailing: _myAthletes.contains(r['user_id'])
                            ? FilledButton(onPressed: () => _sign(r), child: Text(tr('Подписать')))
                            : Text(tr('Не ваш спортсмен'), style: theme.textTheme.bodySmall),
                      ),
                    ),
                  const SizedBox(height: 16),
                ],
                if (_banned.isNotEmpty) ...[
                  Text(tr('Мои скрытые результаты'), style: theme.textTheme.titleSmall),
                  for (final r in _banned)
                    Card(
                      child: ListTile(
                        title: Text('${(r['total'] as num).toStringAsFixed(1)} · ${_until(r)}'),
                        subtitle: Text(tr('Жалоб: {n}', {'n': r['flag_count']})),
                        trailing: r['appeal_requested'] == true
                            ? Text(tr('Апелляция подана'), style: theme.textTheme.bodySmall)
                            : TextButton(onPressed: () => _act(_svc.requestAppeal(r['id'] as String), tr('Апелляция подана')), child: Text(tr('Обжаловать'))),
                      ),
                    ),
                  const SizedBox(height: 16),
                ],
                if (_appeals.isNotEmpty) ...[
                  Text(tr('Апелляции: поддержать возврат?'), style: theme.textTheme.titleSmall),
                  for (final r in _appeals)
                    Card(
                      child: ListTile(
                        title: Text('${r['display_name']} · ${(r['total'] as num).toStringAsFixed(1)}'),
                        subtitle: Text(tr('Жалоб: {n} · {u}', {'n': r['flag_count'], 'u': _until(r)})),
                        trailing: TextButton(onPressed: () => _act(_svc.voteAppeal(r['id'] as String), tr('Голос принят')), child: Text(tr('Вернуть'))),
                      ),
                    ),
                  const SizedBox(height: 16),
                ],
                if (_marked.isNotEmpty) ...[
                  Text(tr('Пометка на удаление'), style: theme.textTheme.titleSmall),
                  for (final r in _marked)
                    Card(
                      child: ListTile(
                        title: Text(
                          '${(r['total'] as num).toStringAsFixed(1)} · '
                          '${tr(FinalFormat.all.firstWhere((f) => f.id == r['format_id'], orElse: () => FinalFormat.airRifle10m).nameKey)}',
                        ),
                        subtitle: Text(championsDeleteCountdown(r['delete_at'])),
                        trailing: TextButton(
                          onPressed: () => _act(_svc.markDelete(r['id'] as String, cancel: true), tr('Пометка снята')),
                          child: Text(tr('Снять пометку')),
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                ],
                _filters(theme),
                const SizedBox(height: 12),
                Text(tr('Чемпионы'), style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                if (people.isEmpty && !_busy) Padding(padding: const EdgeInsets.all(12), child: Text(tr('Пока никого'))),
                for (var i = 0; i < people.length; i++)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => ChampionProfileScreen(
                          svc: _svc,
                          userId: people[i].userId,
                          name: people[i].name,
                          place: i + 1,
                          myUid: _myUid,
                          onMark: _markDelete,
                          onOpenProtocol: _openProtocol,
                          onReport: _report,
                        ),
                      )),
                      leading: CircleAvatar(
                        backgroundColor: i < 3 ? const Color(0xFFD9A441) : theme.colorScheme.surfaceContainerHigh,
                        child: Text('${i + 1}', style: const TextStyle(fontWeight: FontWeight.w800)),
                      ),
                      title: Text(people[i].name, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(tr('Стартов: {n}', {'n': people[i].count})),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(people[i].best.toStringAsFixed(1), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                        const Icon(Icons.chevron_right),
                      ]),
                    ),
                  ),
                if (_busy) const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator())),
                if (_more && !_busy) TextButton(onPressed: () => _loadChamps(more: true), child: Text(tr('Показать ещё'))),
              ],
            ),
      ),
    );
  }
}


/// Профиль чемпиона: все его опубликованные результаты, лучшие сверху.
/// Нажатие на результат — смета выстрелов (протокол).
class ChampionProfileScreen extends StatefulWidget {
  final ChampionsService svc;
  final String userId;
  final String name;
  final int place;
  final String myUid; // мой auth.uid() — свои записи можно пометить на удаление
  final void Function(Map<String, dynamic> row, int place) onOpenProtocol;
  final void Function(Map<String, dynamic> row) onReport;
  final Future<void> Function(Map<String, dynamic> row) onMark;
  const ChampionProfileScreen({
    super.key,
    required this.svc,
    required this.userId,
    required this.name,
    required this.place,
    required this.myUid,
    required this.onMark,
    required this.onOpenProtocol,
    required this.onReport,
  });

  @override
  State<ChampionProfileScreen> createState() => _ChampionProfileScreenState();
}

class _ChampionProfileScreenState extends State<ChampionProfileScreen> {
  List<Map<String, dynamic>>? _rows;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    widget.svc.resultsOf(widget.userId).then((r) {
      if (mounted) {
        setState(() => _rows =
            r.where((row) => !championsDeleteDue(row['delete_at'])).toList());
      }
    });
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (mounted && _rows?.any((r) => r['delete_at'] != null) == true) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  /// Пометить/снять пометку на своей записи, затем перезагрузить список.
  Future<void> _mark(Map<String, dynamic> r) async {
    await widget.onMark(r);
    final mine = widget.myUid == widget.userId;
    if (mounted && mine && widget.svc.markDeleteSupported) {
      widget.svc.resultsOf(widget.userId).then((rows) {
        if (mounted) {
          setState(() => _rows = rows
              .where((row) => !championsDeleteDue(row['delete_at']))
              .toList());
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rows = _rows;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(title: Text(widget.name, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600))),
      body: AppBackdrop(
        kind: 'champions',
        child: rows == null
          ? const AppLoader()
          : ListView(
              padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + GlassHeader.height + 8, 16, 24),
              children: [
                if (rows.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      tr('Лучший результат {s} · стартов: {n}', {'s': (rows.first['total'] as num).toStringAsFixed(1), 'n': rows.length}),
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                if (rows.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text(tr('Результатов нет'))),
                for (final r in rows)
                  Builder(builder: (_) {
                    final mine = '${r['user_id']}' == widget.myUid && widget.svc.markDeleteSupported;
                    final marked = r['delete_at'] != null;
                    final created = '${r['created_at']}';
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        onTap: () => widget.onOpenProtocol(r, widget.place),
                        title: Text(tr(FinalFormat.all.firstWhere((f) => f.id == r['format_id'], orElse: () => FinalFormat.airRifle10m).nameKey)),
                        subtitle: Text(marked
                            ? '${created.length >= 10 ? created.substring(0, 10) : ''} · ${tr('удаляется {t}', {'t': championsDeleteCountdown(r['delete_at'])})}'
                            : (created.length >= 10 ? created.substring(0, 10) : '')),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          Text((r['total'] as num).toStringAsFixed(1), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                          if (mine)
                            IconButton(
                              tooltip: tr(marked ? 'Снять пометку' : 'Пометить на удаление'),
                              icon: Icon(marked ? Icons.restore : Icons.delete_outline, size: 20),
                              onPressed: () => _mark(r),
                            ),
                          IconButton(
                            tooltip: tr('Пожаловаться'),
                            icon: const Icon(Icons.flag_outlined, size: 20),
                            onPressed: () => widget.onReport(r),
                          ),
                        ]),
                      ),
                    );
                  }),
              ],
            ),
      ),
    );
  }
}

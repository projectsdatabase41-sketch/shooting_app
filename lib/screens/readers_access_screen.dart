import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../i18n/i18n.dart';
import '../models/chat_contact.dart';
import '../services/chat_messages_repository.dart';
import '../services/supabase_auth_service.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';

/// «Доступ читателям»: спортсмен выдаёт тренеру или врачу временный токен,
/// который пускает только к разрешённым данным (документ
/// `docs/access-contract-2026-12-13.md`, SQL `docs/sql/2026-12-13-readers-contract.sql`).
///
/// Токен показывается один раз — в базе лежит только его хеш. Отзыв действует
/// сразу: функция чтения проверяет `revoked_at` на каждом вызове.
class ReadersAccessScreen extends StatefulWidget {
  const ReadersAccessScreen({super.key});

  @override
  State<ReadersAccessScreen> createState() => _ReadersAccessScreenState();
}

class _ReadersAccessScreenState extends State<ReadersAccessScreen> {
  late SupabaseAuthService _auth;
  List<dynamic> _readers = const [];

  /// Отзыв 32: последний выданный токен — можно закрыть окно, уйти в мессенджер
  /// и показать токен ещё раз, не теряя его (в базе только хеш).
  String? _lastToken;

  /// Отзыв 23: пространства соответствуют реальным данным приложения.
  /// «Финалы» отдельно не выдаём — это часть стрельбы; зато есть фитнес и
  /// медкарта (раньше их не было в списке). tables — что попадёт в контракт
  /// reader_data (белый список таблиц).
  static const _spaceTitles = <String, String>{
    'shooting': 'Стрельба (тренировки и финалы)',
    'health': 'Здоровье (самочувствие, питание, планы)',
    'fitness': 'Фитнес (дневник нагрузки)',
    'medical': 'Медкарта',
  };
  static const _spaceTables = <String, List<String>>{
    'shooting': [
      'training_packages', 'exercises', 'exercise_templates', 'shots', 'series',
      'shot_samples', 'comments', 'training_notes',
    ],
    'health': [
      'self_reports', 'nutrition_meals', 'nutrition_dishes', 'health_plans',
      'test_results',
    ],
    'fitness': ['fitness_workouts'],
    'medical': ['health_records'],
  };
  static String _spaceKind(String space) =>
      (space == 'health' || space == 'medical') ? 'doctor' : 'coach';

  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _auth = SupabaseAuthService(context.read<AppDataStore>().db);
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    if (_auth.url.isEmpty) {
      setState(() {
        _loading = false;
        _error = tr('Личная база не подключена: настройте её в «Данные и синхронизация»');
      });
      return;
    }
    try {
      final rows = await _auth.rest(
          'GET', 'readers?select=id,kind,label,expires_at,revoked_at&order=created_at.desc');
      if (!mounted) return;
      setState(() {
        // Отзыв 18 (2): отозванный токен из списка исчезает.
        _readers = (rows as List<dynamic>)
            .where((r) => (r as Map)['revoked_at'] == null)
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }


  /// Друзья мессенджера, кого можно позвать читателем (отзыв 17: «кому —
  /// выбор из списка друзей»).
  Future<List<ChatContact>> _loadFriends() async {
    try {
      final db = context.read<AppDataStore>().db;
      final list = ChatMessagesRepository(db).listContacts();
      return list.where((c) => !c.isGroup).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _create() async {
    final friends = await _loadFriends();
    if (!mounted) return;
    if (friends.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('Сначала добавьте друзей в мессенджере'))));
      return;
    }
    var friendId = friends.first.id;
    var space = 'shooting';
    // Отзыв 21: бессрочный доступ — отдельная галочка.
    // Отзыв 23: срок — ручной ввод числом (ползунок давал только кратные ~28
    // дням значения, и поставить 2 дня было нельзя).
    var indefinite = false;
    final daysCtl = TextEditingController(text: '90');
    var daysError = '';
    var label = TextEditingController(text: friends.first.nickname);
    var kind = 'coach';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(tr('Новый читатель')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            // Отзыв 17 (1) и 18 (2): читатель — это друг из мессенджера и
            // пространство целиком, а не ручное имя и список таблиц.
            DropdownButtonFormField<String>(
              initialValue: friendId,
              isExpanded: true,
              decoration: InputDecoration(labelText: tr('Кому')),
              items: [
                for (final f in friends)
                  DropdownMenuItem(
                      value: f.id,
                      child: Text(f.nickname, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setS(() => friendId = v ?? ''),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: space,
              decoration: InputDecoration(labelText: tr('Пространство')),
              items: [
                for (final e in _spaceTitles.entries)
                  DropdownMenuItem(value: e.key, child: Text(tr(e.value))),
              ],
              onChanged: (v) => setS(() => space = v ?? 'shooting'),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: indefinite,
              title: Text(tr('Бессрочный доступ')),
              subtitle: Text(tr('Без срока — отозвать можно в любой момент'),
                  style: Theme.of(ctx).textTheme.labelSmall),
              onChanged: (v) => setS(() {
                indefinite = v ?? false;
              }),
            ),
            if (!indefinite)
              TextField(
                controller: daysCtl,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: tr('Срок, дней'),
                  hintText: tr('Например, 2'),
                  errorText: daysError.isEmpty ? null : daysError,
                ),
                onChanged: (_) {
                  if (daysError.isNotEmpty) setS(() => daysError = '');
                },
              ),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('Отмена'))),
            FilledButton(
                onPressed: () {
                  if (!indefinite) {
                    final d = int.tryParse(daysCtl.text.trim()) ?? 0;
                    if (d < 1 || d > 3650) {
                      setS(() =>
                          daysError = tr('Введите число дней от 1 до 3650'));
                      return;
                    }
                  }
                  Navigator.pop(ctx, true);
                },
                child: Text(tr('Создать'))),
          ],
        ),
      ),
    );
    final daysParsed = int.tryParse(daysCtl.text.trim()) ?? 0;
    daysCtl.dispose();
    if (ok != true) return;
    final friend = friends.firstWhere((f) => f.id == friendId, orElse: () => friends.first);
    label.text = friend.nickname;
    kind = _spaceKind(space);

    // Токен: 32 случайных байта, в базу уходит только sha256.
    final raw = const Uuid().v4() + const Uuid().v4();
    final token = 'nxs_r_${base64Url.encode(utf8.encode(raw)).replaceAll('=', '')}';
    final hash = sha256.convert(utf8.encode(token)).toString();
    final id = const Uuid().v4();
    // Бессрочный доступ: в схеме readers.expires_at NOT NULL (SQL читателей),
    // поэтому пишем далёкую дату — для показа это «бессрочно», а reader_check
    // (expires_at < now()) её пропускает; отозвать можно в любой момент.
    final expires = indefinite
        ? DateTime.utc(9999, 12, 31, 23, 59, 59)
        : DateTime.now().toUtc().add(Duration(days: daysParsed));
    try {
      await _auth.rest('POST', 'readers', body: {
        'id': id,
        'kind': kind,
        'label': label.text.trim(),
        'token_hash': hash,
        'expires_at': expires.toIso8601String(),
      });
      await _auth.rest('POST', 'contracts', body: {
        'reader_id': id,
        'space': space,
        'tables': _spaceTables[space] ?? const <String>[],
        'period_days': 365,
        'instructions': '',
      });
      if (!mounted) return;
      _lastToken = token;
      await _showToken(token);
      _reload();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('Не удалось создать: {e}', {'e': '$e'}))));
    }
  }

  Future<void> _showToken(String token) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Токен читателя')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('В базе лежит только хеш — сам токен можно посмотреть ещё раз с этого экрана, пока он открыт.'),
              style: Theme.of(ctx).textTheme.bodySmall),
          const SizedBox(height: 8),
          SelectableText(token,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
        ]),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: token));
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text(tr('Скопировать')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Закрыть')),
          ),
        ],
      ),
    );
  }

  Future<void> _revoke(String id) async {
    try {
      await _auth.rest('PATCH', 'readers?id=eq.$id',
          body: {'revoked_at': DateTime.now().toUtc().toIso8601String()});
      _reload();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('Не удалось отозвать: {e}', {'e': '$e'}))));
    }
  }

  String _kindTitle(String k) => switch (k) {
        'coach' => tr('Тренер'),
        'doctor' => tr('Врач'),
        _ => tr('Другое'),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final topInset = MediaQuery.paddingOf(context).top;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(tr('Доступ читателям'), style: theme.textTheme.titleMedium),
      ),
      body: AppBackdrop(
        kind: 'settings',
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: EdgeInsets.fromLTRB(
                    16, topInset + GlassHeader.height + 12, 16, 32),
                children: [
                  Text(
                    tr('Выдайте временный токен тренеру или врачу: он открывает '
                        'только разрешённые данные и отзывается в один клик.'),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  // Отзыв 32: закрыл окно, чтобы отправить токен в мессенджере, —
                  // вернуться и показать его снова (не теряется до выхода с экрана).
                  if (_lastToken != null) ...[
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: Icon(Icons.key_outlined, color: cs.primary),
                        title: Text(tr('Показать последний токен')),
                        subtitle: Text(tr('Выдан в этой сессии — можно скопировать ещё раз')),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _showToken(_lastToken!),
                      ),
                    ),
                  ],
                  if (_error != null)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(_error!, style: theme.textTheme.bodySmall),
                      ),
                    ),
                  if (_readers.isEmpty && _error == null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Text(tr('Пока никому не выдан доступ'),
                          style: theme.textTheme.bodySmall),
                    ),
                  for (final r in _readers)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: Icon(
                            r['kind'] == 'doctor'
                                ? Icons.medical_information_outlined
                                : Icons.sports_outlined,
                            color: cs.primary),
                        title: Text('${r['label']}'),
                        subtitle: Text(
                            '${_kindTitle('${r['kind']}')} · ${r['revoked_at'] != null ? tr('отозван') : ((r['expires_at'] == null || (DateTime.tryParse('${r['expires_at']}')?.year ?? 0) >= 9000) ? tr('бессрочно') : tr('до {d}', {'d': '${r['expires_at']}'.split('T').first}))}'),
                        trailing: r['revoked_at'] != null
                            ? null
                            : IconButton(
                                tooltip: tr('Отозвать'),
                                icon: const Icon(Icons.block),
                                onPressed: () => _revoke('${r['id']}'),
                              ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _create,
                    icon: const Icon(Icons.person_add_alt),
                    label: Text(tr('Выдать доступ')),
                  ),
                ],
              ),
      ),
    );
  }
}

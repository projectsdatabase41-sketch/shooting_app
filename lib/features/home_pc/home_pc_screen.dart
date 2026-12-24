import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../i18n/i18n.dart';
import '../../logic/friendly_error.dart';
import '../../services/local_db_service.dart';
import '../../services/supabase_auth_service.dart';
import '../../widgets/app_backdrop.dart';
import '../../widgets/glass_pill.dart';
import 'home_pc_chat_screen.dart';
import 'home_pc_data.dart';
import 'home_pc_unread.dart';

String homePcWhen(DateTime? d) {
  if (d == null) return '—';
  final l = d.toLocal();
  final now = DateTime.now();
  final sameDay = l.year == now.year && l.month == now.month && l.day == now.day;
  return sameDay ? DateFormat('HH:mm').format(l) : DateFormat('dd.MM HH:mm').format(l);
}

/// «Домашний ПК»: подключение телефона к приложению Nexus на компьютере и
/// чаты с ним. История чатов лежит в личной базе (pc_chats/pc_messages), так
/// что её можно перечитать позже и с другого устройства.
class HomePcScreen extends StatefulWidget {
  final LocalDbService db;
  const HomePcScreen({super.key, required this.db});

  @override
  State<HomePcScreen> createState() => _HomePcScreenState();
}

class _HomePcScreenState extends State<HomePcScreen> {
  late HomePcCloud _cloud;
  List<HomePcHost> _hosts = const [];
  List<HomePcChat> _chats = const [];
  bool _loading = false;
  bool _loadedOnce = false;
  String? _error;
  bool _refreshing = false;

  bool get _signedIn => _cloud.available;

  @override
  void initState() {
    super.initState();
    _cloud = HomePcCloud(SupabaseAuthService(widget.db));
    _load();
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (_refreshing) return;
    if (!_signedIn) {
      if (mounted) {
        setState(() {
          _hosts = const [];
          _chats = const [];
          _loadedOnce = true;
          _error = null;
        });
      }
      return;
    }
    _refreshing = true;
    if (mounted && !silent) setState(() => _loading = true);
    try {
      final results = await Future.wait([_cloud.listHosts(), _cloud.listChats()]);
      if (!mounted) return;
      final chats = results[1] as List<HomePcChat>;
      // Загружаем сообщения по каждому чату для расчёта непрочитанных.
      final messagesByChat = <String, List<HomePcMessage>>{};
      for (final c in chats) {
        try {
          messagesByChat[c.id] = await _cloud.listMessages(c.id);
        } catch (_) {}
      }
      HomePcUnread.refreshAll(widget.db, chats, messagesByChat);
      setState(() {
        _hosts = results[0] as List<HomePcHost>;
        _chats = chats;
        _error = null;
        _loadedOnce = true;
      });
    } catch (e) {
      if (!mounted) return;
      final raw = '$e';
      setState(() {
        _error = raw.contains('PGRST205') || raw.contains('Could not find the table')
            ? tr('В базе нет таблиц «Домашний ПК» — выполните sql/home-pc.sql в SQL Editor вашей личной базы.')
            : friendlyError(e);
        _loadedOnce = true;
      });
    } finally {
      _refreshing = false;
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  Future<void> _startPairing() async {
    final nameCtrl = TextEditingController(text: tr('Мой компьютер'));
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Подключить ПК')),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('Название компьютера')),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('Отмена'))),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(nameCtrl.text.trim()),
              child: Text(tr('Получить код'))),
        ],
      ),
    );
    nameCtrl.dispose();
    if (name == null) return;
    try {
      final res = await _cloud.createHost(name.isEmpty ? tr('Мой компьютер') : name);
      final id = '${res['id']}';
      final code = '${res['pair_code']}';
      final blob = _cloud.connectionCode(code);
      if (!mounted) return;
      final paired = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _PairDialog(cloud: _cloud, hostId: id, name: name, shortCode: code, blob: blob),
      );
      await _load(silent: true);
      if (!mounted) return;
      if (paired == true) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(tr('ПК подключён — создайте чат и напишите задание.'))));
      } else {
        // Код так и не использовали — убираем непарный хост.
        try {
          await _cloud.deleteHost(id);
        } catch (_) {}
        await _load(silent: true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    }
  }

  Future<void> _newChat() async {
    final paired = _hosts.isNotEmpty;
    if (!paired) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Сначала подключите ПК.'))));
      return;
    }
    HomePcHost? host = _hosts.firstWhere((h) => h.paired, orElse: () => _hosts.first);
    if (_hosts.length > 1) {
      host = await showDialog<HomePcHost>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(tr('Чат с каким ПК?')),
          children: [
            for (final h in _hosts)
              SimpleDialogOption(
                onPressed: () => Navigator.of(ctx).pop(h),
                child: Row(children: [
                  const Icon(Icons.computer_outlined, size: 20),
                  const SizedBox(width: 10),
                  Expanded(child: Text(h.name)),
                  if (!h.paired)
                    Text(tr('не подключён'), style: Theme.of(ctx).textTheme.bodySmall),
                ]),
              ),
          ],
        ),
      );
      if (host == null) return;
    }
    try {
      final chat = await _cloud.createChat(host.id);
      await _load(silent: true);
      if (!mounted) return;
      _openChat(chat, host.name);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    }
  }

  void _openChat(HomePcChat chat, String hostName) {
    Navigator.of(context)
        .push(MaterialPageRoute(
            builder: (_) => HomePcChatScreen(
                  chat: chat,
                  hostName: hostName,
                  db: widget.db,
                )))
        .then((_) {
      if (mounted) _load(silent: true);
    });
  }

  Future<void> _confirmDeleteHost(HomePcHost h) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Отключить ПК?')),
        content: Text(tr(
            '«{name}» будет отключён, а все его чаты и история удалятся из базы.',
            {'name': h.name})),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(tr('Отмена'))),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(tr('Отключить'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _cloud.deleteHost(h.id);
      await _load(silent: true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    }
  }

  Future<void> _confirmDeleteChat(HomePcChat c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Удалить чат?')),
        content: Text(tr('История чата «{title}» будет удалена из базы.', {'title': c.displayTitle})),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(tr('Отмена'))),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(tr('Удалить'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _cloud.deleteChat(c.id);
      await _load(silent: true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    }
  }

  Widget _card(Widget child) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Card(child: child),
      );

  // Отзыв 34: плитка чата с бейджем непрочитанных сообщений ПК.
  Widget _chatTile(HomePcChat c, String hname) {
    final unread = HomePcUnread.getChatUnread(c.id);
    return _card(ListTile(
      leading: const Icon(Icons.chat_bubble_outline),
      title: Text(c.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('${hname.isEmpty ? '' : '$hname · '}${homePcWhen(c.updatedAt)}'),
      onTap: () => _openChat(c, hname),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (unread > 0)
          Padding(
            padding: const EdgeInsets.only(right: 2),
            child: Badge(label: Text('$unread')),
          ),
        PopupMenuButton<String>(
          tooltip: tr('Действия'),
          onSelected: (v) {
            if (v == 'delete') _confirmDeleteChat(c);
          },
          itemBuilder: (_) => [
            PopupMenuItem(value: 'delete', child: Text(tr('Удалить чат'))),
          ],
        ),
      ]),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    final hostNames = {for (final h in _hosts) h.id: h.name};
    final children = <Widget>[];

    if (_loading && !_loadedOnce) {
      children.add(const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(child: CircularProgressIndicator()),
      ));
    }

    if (!_signedIn && _loadedOnce) {
      children.add(_card(ListTile(
        leading: const Icon(Icons.info_outline),
        title: Text(tr('Нет входа в личную базу')),
        subtitle: Text(tr(
            'Настройки → Данные и синхронизация → Учётная запись. Домашний ПК работает через вашу личную базу.')),
      )));
    }

    if (_error != null) {
      children.add(_card(ListTile(
        leading: Icon(Icons.cloud_off_outlined, color: Theme.of(context).colorScheme.error),
        title: Text(tr('Не удалось загрузить')),
        subtitle: Text(_error!),
        trailing: TextButton(
            onPressed: _loading ? null : () => _load(), child: Text(tr('Повторить'))),
      )));
    }

    if (_signedIn && _loadedOnce) {
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
        child: Text(tr('Мои компьютеры'), style: Theme.of(context).textTheme.titleSmall),
      ));
      if (_hosts.isEmpty) {
        children.add(_card(ListTile(
          leading: const Icon(Icons.computer_outlined),
          title: Text(tr('Пока нет подключённых ПК')),
          subtitle: Text(tr(
              'Нажмите кнопку настроек (шестерёнка) в шапке и вставьте код в приложении Nexus на компьютере: Настройки → Домашний ПК.')),
        )));
      }
      for (final h in _hosts) {
        final sub = !h.paired
            ? tr('ожидает подключения — код действует 15 минут')
            : tr('подключён · последняя активность {when}', {'when': homePcWhen(h.lastSeenAt)});
        children.add(_card(ListTile(
          leading: Icon(Icons.computer_outlined,
              color: h.paired ? null : Theme.of(context).hintColor),
          title: Text(h.name),
          subtitle: Text(sub),
          trailing: PopupMenuButton<String>(
            tooltip: tr('Действия'),
            onSelected: (v) {
              if (v == 'delete') _confirmDeleteHost(h);
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'delete', child: Text(tr('Отключить и удалить чаты'))),
            ],
          ),
        )));
      }

      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 0),
        child: Row(children: [
          Expanded(child: Text(tr('Чаты'), style: Theme.of(context).textTheme.titleSmall)),
          TextButton.icon(
            onPressed: _newChat,
            icon: const Icon(Icons.add_comment_outlined, size: 20),
            label: Text(tr('Новый чат')),
          ),
        ]),
      ));
      if (_chats.isEmpty) {
        children.add(_card(ListTile(
          leading: const Icon(Icons.forum_outlined),
          title: Text(tr('Чатов пока нет')),
          subtitle: Text(tr(
              'Создайте чат и напишите задание для ПК. ПК выполнит его в приложении Nexus и ответит здесь; история сохранится.')),
        )));
      }
      children.add(ListenableBuilder(
        listenable: HomePcUnread.totalUnread,
        builder: (_, __) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final c in _chats)
                _chatTile(c, hostNames[c.hostId] ?? ''),
            ],
          );
        },
      ));
    }

    children.add(const SizedBox(height: 40));

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(
          tr('Домашний ПК'),
          style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        actions: [
          GlassCircleButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: tr('Подключение устройств'),
            onTap: _startPairing,
          ),
        ],
      ),
      body: AppBackdrop(
        kind: 'settings',
        child: RefreshIndicator(
          onRefresh: () => _load(),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.only(top: topInset + GlassHeader.height + 4),
            children: children,
          ),
        ),
      ),
    );
  }
}

/// Диалог ожидания подключения: показывает код (base64url) для вставки в
/// приложении Nexus на ПК и опрашивает строку pc_hosts, пока она не станет
/// paired. При подключении закрывается сам.
class _PairDialog extends StatefulWidget {
  final HomePcCloud cloud;
  final String hostId;
  final String name;
  final String shortCode;
  final String blob;

  const _PairDialog({
    required this.cloud,
    required this.hostId,
    required this.name,
    required this.shortCode,
    required this.blob,
  });

  @override
  State<_PairDialog> createState() => _PairDialogState();
}

class _PairDialogState extends State<_PairDialog> {
  Timer? _timer;
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) async {
      try {
        final hosts = await widget.cloud.listHosts();
        final me = hosts.where((h) => h.id == widget.hostId).toList();
        if (me.isNotEmpty && me.first.paired && mounted) {
          _timer?.cancel();
          Navigator.of(context).pop(true);
        }
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(tr('Подключение к ПК')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr(
                '1. Откройте Nexus на компьютере.\n2. Настройки → «Домашний ПК (телефон)».\n3. Вставьте туда код подключения и нажмите «Подключить».')),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: SelectableText(
                widget.blob,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: widget.blob));
                if (mounted) setState(() => _copied = true);
              },
              icon: Icon(_copied ? Icons.check : Icons.copy, size: 18),
              label: Text(_copied ? tr('Скопировано') : tr('Скопировать код подключения')),
            ),
            const SizedBox(height: 8),
            Text(tr('Одноразовый код: {code} (действует 15 минут)', {'code': widget.shortCode}),
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 10),
              Text(tr('Ожидаем подключение…'), style: Theme.of(context).textTheme.bodySmall),
            ]),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            _timer?.cancel();
            Navigator.of(context).pop(false);
          },
          child: Text(tr('Отмена')),
        ),
      ],
    );
  }
}

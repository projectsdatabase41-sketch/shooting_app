import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../i18n/i18n.dart';
import '../../logic/friendly_error.dart';
import '../../services/local_db_service.dart';
import '../../services/supabase_auth_service.dart';
import '../../widgets/app_backdrop.dart';
import '../../widgets/glass_pill.dart';
import 'home_pc_data.dart';
import 'home_pc_realtime.dart';

/// Чат с домашним ПК: задания уходят в `pc_messages` (status pending), ПК
/// забирает их и складывает ответ + след инструментов. Экран опрашивает
/// историю, пока открыт, — переписку можно вернуться и прочитать позже.
class HomePcChatScreen extends StatefulWidget {
  final HomePcChat chat;
  final String hostName;
  final LocalDbService db;

  const HomePcChatScreen({
    super.key,
    required this.chat,
    required this.hostName,
    required this.db,
  });

  @override
  State<HomePcChatScreen> createState() => _HomePcChatScreenState();
}

class _HomePcChatScreenState extends State<HomePcChatScreen> {
  late HomePcCloud _cloud;
  final _input = TextEditingController();
  final _scroll = ScrollController();
  List<HomePcMessage> _messages = const [];
  String _signature = '';
  bool _loading = true;
  bool _sending = false;
  bool _refreshing = false;
  String? _error;
  HomePcRealtime? _rt;
  bool _pcOnline = false;

  @override
  void initState() {
    super.initState();
    _cloud = HomePcCloud(SupabaseAuthService(widget.db));
    _load();
    _connectRealtime();
  }

  void _connectRealtime() {
    if (!_cloud.available) return;
    final rt = HomePcRealtime(
      baseUrl: _cloud.url,
      anonKey: _cloud.anonKey,
      hostId: widget.chat.hostId,
      onJoined: () {
        if (!mounted) return;
        // Догнать пропущенное, пока сокет был закрыт, и разбудить ПК, если
        // в чате лежит необработанное задание.
        _refresh();
        _rt?.wake();
      },
      onEvent: (event, payload) {
        if (event == 'reply' || event == 'message') _refresh();
      },
      onPresence: (online) {
        if (mounted) setState(() => _pcOnline = online);
      },
    );
    _rt = rt;
    rt.start();
  }

  @override
  void dispose() {
    _rt?.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_cloud.available) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      final list = await _cloud.listMessages(widget.chat.id);
      if (!mounted) return;
      _apply(list, forceScroll: true);
      setState(() {
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyError(e);
      });
    }
  }

  Future<void> _refresh() async {
    if (_refreshing || _loading || !_cloud.available) return;
    _refreshing = true;
    try {
      final list = await _cloud.listMessages(widget.chat.id);
      if (!mounted) return;
      _apply(list);
      if (_error != null) setState(() => _error = null);
    } catch (_) {
      // Тихо: следующая попытка через 2 с, история уже на экране.
    } finally {
      _refreshing = false;
    }
  }

  void _apply(List<HomePcMessage> list, {bool forceScroll = false}) {
    final sig = list.map((m) => '${m.id}:${m.status}').join('|');
    if (sig == _signature) return;
    final hadMessages = _messages.isNotEmpty;
    _signature = sig;
    setState(() => _messages = list);
    if (forceScroll || hadMessages) _scrollToBottom();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    if (!_cloud.available) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Нет входа в личную базу — задание не отправить.'))));
      return;
    }
    setState(() => _sending = true);
    try {
      await _cloud.sendMessage(widget.chat.id, text);
      _input.clear();
      _rt?.wake();
      final list = await _cloud.listMessages(widget.chat.id);
      if (mounted) _apply(list, forceScroll: true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.chat.displayTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
            if (widget.hostName.isNotEmpty)
              Text(
                _pcOnline ? '${widget.hostName} · ${tr('на связи')}' : widget.hostName,
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
      ),
      body: AppBackdrop(
        kind: 'settings',
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  _buildList(topInset),
                  // Отзыв 32: мягкое затемнение под шапкой, чтобы контент,
                  // уходящий под GlassHeader, не спорил с стеклянными плитками.
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: Container(
                        height: topInset + GlassHeader.height + 16,
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.black26, Colors.transparent],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            _buildComposer(),
          ],
        ),
      ),
    );
  }

  Widget _buildList(double topInset) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_messages.isEmpty) {
      return ListView(
        padding: EdgeInsets.fromLTRB(24, topInset + GlassHeader.height + 30, 24, 24),
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_error!, textAlign: TextAlign.center),
            ),
          Icon(Icons.computer_outlined, size: 48, color: Theme.of(context).hintColor),
          const SizedBox(height: 12),
          Text(
            tr('Напишите задание для вашего ПК'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            tr('ПК выполнит его в приложении Nexus и ответит здесь. Например: «Смени тему на ocean» или «Посчитай 1250 × 0,87 ÷ 3». История чата сохранится.'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      );
    }
    return ListView.builder(
      controller: _scroll,
      padding: EdgeInsets.fromLTRB(10, topInset + GlassHeader.height + 8, 10, 12),
      itemCount: _messages.length,
      itemBuilder: (context, i) => _MessageBubble(message: _messages[i]),
    );
  }

  Widget _buildComposer() {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: cs.surface.withValues(alpha: 0.92),
        border: Border(top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4))),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.newline,
                  decoration: InputDecoration(
                    hintText: tr('Напишите задание для ПК…'),
                    filled: true,
                    fillColor: cs.surfaceContainerHighest,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(22),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                tooltip: tr('Отправить'),
                onPressed: _sending ? null : _send,
                icon: _sending
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.send),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  final HomePcMessage message;
  const _MessageBubble({required this.message});

  String _time() {
    final d = message.createdAt;
    if (d == null) return '';
    return DateFormat('HH:mm').format(d.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final maxW = MediaQuery.sizeOf(context).width * 0.82;
    if (message.isUser) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Container(
              constraints: BoxConstraints(maxWidth: maxW),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: cs.primary,
                borderRadius: BorderRadius.circular(16),
              ),
              child: SelectableText(
                message.content,
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: cs.onPrimary),
              ),
            ),
            const SizedBox(height: 3),
            // Как в мессенджере: время + галочки статуса под пузырём.
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_time(),
                      style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                  const SizedBox(width: 6),
                  if (message.pending) ...[
                    // Одна приглушённая галочка — задание отправлено.
                    Icon(Icons.done, size: 14, color: cs.onSurfaceVariant),
                  ] else if (message.running) ...[
                    SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.5, color: cs.primary)),
                    const SizedBox(width: 5),
                    Text(tr('ПК выполняет…'), style: TextStyle(fontSize: 11, color: cs.primary)),
                  ] else if (message.status == 'error') ...[
                    Icon(Icons.error_outline, size: 14, color: cs.error),
                    const SizedBox(width: 4),
                    Text(tr('не выполнено'), style: TextStyle(fontSize: 11, color: cs.error)),
                  ] else ...[
                    // Две синие галочки — задание выполнено.
                    const Icon(Icons.done_all, size: 14, color: Color(0xFF34B7F1)),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }

    // Ответ ПК (ассистент) — слева, без аватара (как в личном чате
    // мессенджера), со следом инструментов.
    final err = message.error || message.status == 'error';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            constraints: BoxConstraints(maxWidth: maxW),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: err ? cs.errorContainer : cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(16),
            ),
            child: SelectableText(
              message.content,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: err ? cs.onErrorContainer : cs.onSurface,
                  ),
            ),
          ),
          if (message.trace.isNotEmpty) _TraceList(trace: message.trace),
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 2),
            child: Text(_time(), style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
          ),
        ],
      ),
    );
  }
}

class _TraceList extends StatelessWidget {
  final List<Map<String, dynamic>> trace;
  const _TraceList({required this.trace});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        dense: true,
        tilePadding: const EdgeInsets.symmetric(horizontal: 4),
        childrenPadding: const EdgeInsets.only(left: 6, right: 6, bottom: 6),
        visualDensity: VisualDensity.compact,
        iconColor: cs.onSurfaceVariant,
        collapsedIconColor: cs.onSurfaceVariant,
        title: Text(
          tr('Инструменты: {n}', {'n': trace.length}),
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
        ),
        children: [
          for (final t in trace)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(
                '${t['name'] ?? ''}(${t['args'] ?? ''}) → ${t['result'] ?? ''}',
                style: const TextStyle(fontSize: 11.5, height: 1.3),
              ),
            ),
        ],
      ),
    );
  }
}

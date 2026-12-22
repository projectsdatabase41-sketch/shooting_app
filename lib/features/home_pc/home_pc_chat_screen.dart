import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../../i18n/i18n.dart';
import '../../logic/friendly_error.dart';
import '../../services/local_db_service.dart';
import '../../services/supabase_auth_service.dart';
import '../../services/voice_recorder.dart';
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

  // Отзыв 32: вложения (фото/файл/голосовое), ожидающие отправки.
  final List<Map<String, dynamic>> _pending = [];
  final VoiceRecorder _voice = VoiceRecorder();
  bool _voiceRecording = false;
  int _voiceSecs = 0;
  Timer? _voiceTimer;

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
    _voiceTimer?.cancel();
    _voice.dispose();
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
    // Можно отправить и без текста, если есть вложение.
    if ((text.isEmpty && _pending.isEmpty) || _sending) return;
    if (!_cloud.available) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Нет входа в личную базу — задание не отправить.'))));
      return;
    }
    setState(() => _sending = true);
    try {
      final atts = List<Map<String, dynamic>>.from(_pending);
      final content = text.isNotEmpty ? text : '${atts.first['name'] ?? ''}';
      await _cloud.sendMessage(widget.chat.id, content, attachments: atts);
      _input.clear();
      if (mounted) setState(() => _pending.clear());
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

  void _addPending(Map<String, dynamic> attachment) {
    setState(() => _pending.add(attachment));
  }

  void _snack(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  /// Кнопка «прикрепить»: фото (image_picker) или файл (file_picker).
  /// Байты читаются в base64 — так вложение уезжает в jsonb `attachments`.
  Future<void> _pickAttachment() async {
    final mode = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: Text(tr('Фото')),
              onTap: () => Navigator.pop(ctx, 'photo'),
            ),
            ListTile(
              leading: const Icon(Icons.insert_drive_file_outlined),
              title: Text(tr('Файл')),
              onTap: () => Navigator.pop(ctx, 'file'),
            ),
          ],
        ),
      ),
    );
    if (mode == null || !mounted) return;
    try {
      if (mode == 'photo') {
        final x = await ImagePicker().pickImage(source: ImageSource.gallery);
        if (x == null) return;
        final bytes = await x.readAsBytes();
        _addPending({
          'kind': 'image',
          'name': x.name.isEmpty ? 'photo.jpg' : x.name,
          'mime': x.mimeType ?? 'image/jpeg',
          'data': base64Encode(bytes),
        });
      } else {
        final res = await FilePicker.platform.pickFiles(withData: true);
        if (res == null || res.files.isEmpty) return;
        final f = res.files.single;
        final bytes = f.bytes;
        if (bytes == null) {
          _snack(tr('Не удалось прочитать файл'));
          return;
        }
        _addPending({
          'kind': 'file',
          'name': f.name,
          'mime': 'application/octet-stream',
          'data': base64Encode(bytes),
        });
      }
    } catch (e) {
      _snack(tr('Не удалось прикрепить: {e}', {'e': friendlyError(e)}));
    }
  }

  /// Кнопка «голосовое»: по нажатию старт/стоп записи через VoiceRecorder.
  Future<void> _toggleVoice() async {
    if (_voiceRecording) {
      _voiceTimer?.cancel();
      final clip = await _voice.stop();
      if (mounted) setState(() => _voiceRecording = false);
      if (clip == null) {
        _snack(tr('Запись слишком короткая'));
        return;
      }
      try {
        final bytes = await clip.readBytes();
        _addPending({
          'kind': 'audio',
          'name': 'voice.m4a',
          'mime': 'audio/mp4',
          'data': base64Encode(bytes),
          'seconds': clip.seconds,
        });
      } catch (e) {
        _snack(tr('Не удалось записать: {e}', {'e': friendlyError(e)}));
      }
      return;
    }
    try {
      if (!await _voice.start()) {
        _snack(tr('Нет доступа к микрофону — разрешите его в настройках'));
        return;
      }
      setState(() {
        _voiceRecording = true;
        _voiceSecs = 0;
      });
      _voiceTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _voiceSecs = _voice.elapsedSeconds);
      });
    } catch (e) {
      _snack(tr('Не удалось записать: {e}', {'e': friendlyError(e)}));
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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Вложения, готовые к отправке (фото/файл/голосовое).
              if (_pending.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (var i = 0; i < _pending.length; i++)
                        _PendingChip(
                          attachment: _pending[i],
                          onDeleted: () => setState(() => _pending.removeAt(i)),
                        ),
                    ],
                  ),
                ),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  IconButton(
                    tooltip: tr('Прикрепить'),
                    onPressed: _voiceRecording ? null : _pickAttachment,
                    icon: const Icon(Icons.attach_file),
                  ),
                  const SizedBox(width: 2),
                  Expanded(
                    child: _voiceRecording
                        ? _recordingIndicator(cs)
                        : TextField(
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
                    tooltip: tr('Голосовое…'),
                    onPressed: _sending ? null : _toggleVoice,
                    style: _voiceRecording
                        ? IconButton.styleFrom(backgroundColor: cs.errorContainer, foregroundColor: cs.onErrorContainer)
                        : null,
                    icon: Icon(_voiceRecording ? Icons.stop : Icons.mic),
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
            ],
          ),
        ),
      ),
    );
  }

  /// Индикатор записи голоса вместо поля ввода: микрофон + таймер.
  Widget _recordingIndicator(ColorScheme cs) => Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: cs.errorContainer.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Row(
          children: [
            Icon(Icons.mic, size: 18, color: cs.error),
            const SizedBox(width: 8),
            Text(
              tr('Запись · {n} с', {'n': _voiceSecs}),
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
            ),
          ],
        ),
      );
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
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final a in message.attachments)
                    _AttachmentView(attachment: a, color: cs.onPrimary),
                  if (message.attachments.isNotEmpty && message.content.isNotEmpty)
                    const SizedBox(height: 6),
                  if (message.content.isNotEmpty)
                    SelectableText(
                      message.content,
                      style: Theme.of(context)
                          .textTheme
                          .bodyMedium
                          ?.copyWith(color: cs.onPrimary),
                    ),
                ],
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
    final bubbleColor = err ? cs.onErrorContainer : cs.onSurface;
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
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final a in message.attachments)
                  _AttachmentView(attachment: a, color: bubbleColor),
                if (message.attachments.isNotEmpty && message.content.isNotEmpty)
                  const SizedBox(height: 6),
                if (message.content.isNotEmpty)
                  SelectableText(
                    message.content,
                    style: Theme.of(context)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(color: bubbleColor),
                  ),
              ],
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

/// Chip в композиторе: вложение, ожидающее отправки, со крестиком удаления.
class _PendingChip extends StatelessWidget {
  final Map<String, dynamic> attachment;
  final VoidCallback onDeleted;
  const _PendingChip({required this.attachment, required this.onDeleted});

  @override
  Widget build(BuildContext context) {
    final kind = '${attachment['kind'] ?? 'file'}';
    final icon = kind == 'image'
        ? Icons.image_outlined
        : kind == 'audio' ? Icons.mic : Icons.insert_drive_file_outlined;
    final label = kind == 'audio'
        ? tr('Голосовое · {n} с', {'n': attachment['seconds'] ?? 0})
        : '${attachment['name'] ?? ''}';
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 220),
      child: InputChip(
        avatar: Icon(icon, size: 18),
        label: Text(label, overflow: TextOverflow.ellipsis),
        onDeleted: onDeleted,
      ),
    );
  }
}

/// Вложение внутри пузыря сообщения: фото 200×200, файл или голосовое строкой.
class _AttachmentView extends StatelessWidget {
  final Map<String, dynamic> attachment;
  final Color color;
  const _AttachmentView({required this.attachment, required this.color});

  @override
  Widget build(BuildContext context) {
    final kind = '${attachment['kind'] ?? 'file'}';
    final name = '${attachment['name'] ?? ''}';
    if (kind == 'image') {
      final data = '${attachment['data'] ?? ''}';
      Uint8List? bytes;
      try {
        bytes = data.isEmpty ? null : base64Decode(data);
      } catch (_) {
        bytes = null;
      }
      if (bytes != null) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(
              bytes,
              width: 200,
              height: 200,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => _fileRow(Icons.broken_image_outlined, name),
            ),
          ),
        );
      }
      return _fileRow(Icons.broken_image_outlined, name);
    }
    if (kind == 'audio') {
      return Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.mic, size: 18, color: color),
            const SizedBox(width: 6),
            Text(
              tr('Голосовое · {n} с', {'n': attachment['seconds'] ?? 0}),
              style: TextStyle(fontSize: 13, color: color),
            ),
          ],
        ),
      );
    }
    return _fileRow(Icons.insert_drive_file_outlined, name);
  }

  Widget _fileRow(IconData icon, String name) => Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 6),
            Flexible(
              child: Text(name,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: color)),
            ),
          ],
        ),
      );
}

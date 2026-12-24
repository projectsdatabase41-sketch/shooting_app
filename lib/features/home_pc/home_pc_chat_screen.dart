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
import 'home_pc_unread.dart';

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
  // Эфемерный прогресс с ПК: message_id → последний broadcast `progress`.
  final Map<String, HomePcProgress> _progress = {};
  // Задания, по которым пользователь уже нажал «Стоп» (ждём подтверждения).
  final Set<String> _stopRequested = {};
  final Map<String, Timer> _stopTimers = {};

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
        if (event == 'reply' || event == 'message') {
          _refresh();
        } else if (event == 'progress') {
          final p = HomePcProgress.fromPayload(payload, chatId: widget.chat.id);
          if (p != null) _applyProgress(p);
        }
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
    for (final t in _stopTimers.values) {
      t.cancel();
    }
    _stopTimers.clear();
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
      // Чат открыт — все ответы ПК прочитаны.
      HomePcUnread.markRead(widget.db, widget.chat.id);
      HomePcUnread.instance.cancelForChat(widget.chat.id);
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
      // Чат открыт — новые ответы ПК сразу прочитаны.
      HomePcUnread.markRead(widget.db, widget.chat.id);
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
    // Прогресс и «останавливаю…» эфемерны: как только задание стало
    // терминальным (done/error) или исчезло — забываем их.
    final alive = {
      for (final m in list)
        if (m.isUser && (m.pending || m.running)) m.id,
    };
    final dropped = [
      ..._progress.keys.where((id) => !alive.contains(id)),
      ..._stopRequested.where((id) => !alive.contains(id)),
    ];
    for (final id in dropped) {
      _progress.remove(id);
      _stopRequested.remove(id);
      _stopTimers.remove(id)?.cancel();
    }
    setState(() => _messages = list);
    if (forceScroll || hadMessages) _scrollToBottom();
  }

  void _applyProgress(HomePcProgress p) {
    if (!mounted) return;
    final idx = _messages.indexWhere((m) => m.id == p.messageId);
    if (idx >= 0) {
      final m = _messages[idx];
      if (!m.isUser || !(m.pending || m.running)) return;
    }
    setState(() {
      _progress[p.messageId] = p;
      if (p.stopping) {
        _stopRequested.add(p.messageId);
        _stopTimers.remove(p.messageId)?.cancel();
      }
    });
    // Прогресс мог опередить обновление статуса в базе — перечитываем
    // историю, чтобы кнопка «Стоп» появилась у уже выполняющегося задания.
    if (idx < 0 || !_messages[idx].running) _refresh();
  }

  void _stopTask(HomePcMessage m) {
    if (_stopRequested.contains(m.id)) return;
    final sent =
        _rt?.stopTask(chatId: widget.chat.id, messageId: m.id) ?? false;
    if (!sent) {
      _snack(tr('Нет связи с ПК — попробуйте ещё раз'));
      return;
    }
    _stopTimers.remove(m.id)?.cancel();
    setState(() => _stopRequested.add(m.id));
    // Если ПК не подтвердил остановку (не прислал progress со stopping=true
    // и задание не завершилось), через несколько секунд даём повторить.
    _stopTimers[m.id] = Timer(const Duration(seconds: 8), () {
      if (!mounted) return;
      _stopTimers.remove(m.id);
      if (_progress[m.id]?.stopping == true) return;
      if (_stopRequested.remove(m.id)) setState(() {});
    });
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
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text(tr('Нет входа в личную базу — задание не отправить.'))));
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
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
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            if (widget.hostName.isNotEmpty)
              Text(
                _pcOnline
                    ? '${widget.hostName} · ${tr('на связи')}'
                    : widget.hostName,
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
        padding:
            EdgeInsets.fromLTRB(24, topInset + GlassHeader.height + 30, 24, 24),
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_error!, textAlign: TextAlign.center),
            ),
          Icon(Icons.computer_outlined,
              size: 48, color: Theme.of(context).hintColor),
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
      padding:
          EdgeInsets.fromLTRB(10, topInset + GlassHeader.height + 8, 10, 12),
      itemCount: _messages.length,
      itemBuilder: (context, i) {
        final m = _messages[i];
        final p = _progress[m.id];
        // «Стоп» доступен, пока задание не завершено: и в очереди (pending),
        // и в работе (running), в т.ч. до первого progress от ПК.
        final active = m.pending || m.running;
        return _MessageBubble(
          message: m,
          progress: active ? p : null,
          stopRequested: _stopRequested.contains(m.id),
          onStop: active ? () => _stopTask(m) : null,
        );
      },
    );
  }

  Widget _buildComposer() {
    final cs = Theme.of(context).colorScheme;
    // Отзыв 33: стиль поля ввода как в мессенджере (chat_thread_screen) —
    // стеклянная «таблетка» GlassPill с кнопкой вложения внутри и круглые
    // кнопки микрофона/отправки справа.
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Вложения, готовые к отправке (фото/файл/голосовое).
            if (_pending.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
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
                Expanded(
                  child: GlassPill(
                    radius: 25,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        IconButton(
                          tooltip: tr('Прикрепить'),
                          onPressed: _voiceRecording ? null : _pickAttachment,
                          icon: const Icon(Icons.attach_file),
                        ),
                        Expanded(
                          child: _voiceRecording
                              ? _recordingIndicator(cs)
                              : TextField(
                                  controller: _input,
                                  minLines: 1,
                                  maxLines: 5,
                                  textInputAction: TextInputAction.newline,
                                  decoration: InputDecoration(
                                    hintText:
                                        tr('Напишите задание для ПК…'),
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    filled: false,
                                    contentPadding:
                                        const EdgeInsets.symmetric(
                                            vertical: 14),
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // Как в мессенджере: одна круглая кнопка 50 px — микрофон,
                // когда поле пустое, «отправить», когда есть текст/вложение.
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _input,
                  builder: (_, v, __) {
                    final empty =
                        v.text.trim().isEmpty && _pending.isEmpty;
                    if (_voiceRecording) {
                      return GlassCircleButton(
                        size: 50,
                        tooltip: tr('Завершить запись'),
                        color: cs.errorContainer,
                        onTap: _sending ? null : _toggleVoice,
                        icon: Icon(Icons.stop, color: cs.onErrorContainer),
                      );
                    }
                    if (empty && !_sending) {
                      return GlassCircleButton(
                        size: 50,
                        tooltip: tr('Голосовое…'),
                        color: cs.primary.withValues(alpha: 0.85),
                        onTap: _toggleVoice,
                        icon: Icon(Icons.mic, color: cs.onPrimary),
                      );
                    }
                    return GlassCircleButton(
                      size: 50,
                      tooltip: tr('Отправить'),
                      color: cs.primary.withValues(alpha: 0.85),
                      onTap: _sending ? null : _send,
                      icon: _sending
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: cs.onPrimary))
                          : Icon(Icons.send, color: cs.onPrimary),
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Индикатор записи голоса вместо поля ввода: микрофон + таймер.
  /// Рисуется внутри GlassPill composer, собственного фона не нужно.
  Widget _recordingIndicator(ColorScheme cs) => Row(
        children: [
          Icon(Icons.mic, size: 18, color: cs.error),
          const SizedBox(width: 8),
          Text(
            tr('Запись · {n} с', {'n': _voiceSecs}),
            style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
          ),
        ],
      );
}

class _MessageBubble extends StatelessWidget {
  final HomePcMessage message;
  final HomePcProgress? progress;
  final bool stopRequested;
  final VoidCallback? onStop;

  const _MessageBubble({
    required this.message,
    this.progress,
    this.stopRequested = false,
    this.onStop,
  });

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
      final active = message.pending || message.running;
      final stopping = stopRequested || (progress?.stopping ?? false);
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
                  if (message.attachments.isNotEmpty &&
                      message.content.isNotEmpty)
                    const SizedBox(height: 6),
                  if (message.content.isNotEmpty)
                    // Text, не SelectableText: тот растягивается на всю
                    // доступную ширину и раздувает пузырь (отзыв 34).
                    Text(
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
                      style:
                          TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                  const SizedBox(width: 6),
                  if (message.pending) ...[
                    // Одна приглушённая галочка — задание отправлено.
                    Icon(Icons.done, size: 14, color: cs.onSurfaceVariant),
                  ] else if (message.running) ...[
                    SizedBox(
                        width: 10,
                        height: 10,
                        child: CircularProgressIndicator(
                            strokeWidth: 1.5, color: cs.primary)),
                  ] else if (message.status == 'error') ...[
                    Icon(Icons.error_outline, size: 14, color: cs.error),
                    const SizedBox(width: 4),
                    Text(tr('не выполнено'),
                        style: TextStyle(fontSize: 11, color: cs.error)),
                  ] else ...[
                    // Две синие галочки — задание выполнено.
                    const Icon(Icons.done_all,
                        size: 14, color: Color(0xFF34B7F1)),
                  ],
                ],
              ),
            ),
            if (active)
              Padding(
                padding: const EdgeInsets.only(right: 4, top: 5),
                child: _TaskProgressLine(
                  progress: progress,
                  stopping: stopping,
                  queued: message.pending && progress == null,
                  onStop: onStop,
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
                if (message.attachments.isNotEmpty &&
                    message.content.isNotEmpty)
                  const SizedBox(height: 6),
                if (message.content.isNotEmpty)
                  Text(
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
            child: Text(_time(),
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
          ),
        ],
      ),
    );
  }
}

/// Строка статуса под заданием: что делает ПК, сколько прошло и «Стоп».
class _TaskProgressLine extends StatelessWidget {
  final HomePcProgress? progress;
  final bool stopping;
  /// Задание ещё в очереди: ПК его не взял, progress не приходил.
  final bool queued;
  final VoidCallback? onStop;

  const _TaskProgressLine({
    this.progress,
    this.stopping = false,
    this.queued = false,
    this.onStop,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final action = (progress?.action ?? '').trim();
    final elapsed = progress?.elapsedLabel ?? '';
    final String text;
    if (stopping) {
      text = tr('Останавливаю…');
    } else if (queued) {
      text = tr('В очереди у ПК…');
    } else {
      final head = action.isEmpty ? tr('ПК выполняет…') : action;
      text = elapsed.isEmpty ? head : '$head · $elapsed';
    }
    final color = stopping || queued ? cs.onSurfaceVariant : cs.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (stopping)
          Icon(Icons.hourglass_top, size: 13, color: color)
        else if (queued)
          Icon(Icons.schedule, size: 13, color: color)
        else
          SizedBox(
            width: 11,
            height: 11,
            child: CircularProgressIndicator(strokeWidth: 1.5, color: color),
          ),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: color),
          ),
        ),
        if (onStop != null) ...[
          const SizedBox(width: 4),
          // Отзыв 34: заметная кнопка — крупная иконка «стоп» с подсказкой
          // «Остановить» и подписью, а не мелкая иконка 15 px.
          Tooltip(
            message: tr('Остановить'),
            child: TextButton.icon(
              onPressed: stopping ? null : onStop,
              icon: const Icon(Icons.stop_circle, size: 22),
              label: Text(tr('Стоп')),
              style: TextButton.styleFrom(
                foregroundColor: cs.error,
                disabledForegroundColor: cs.onSurfaceVariant,
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: const Size(0, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ],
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
        : kind == 'audio'
            ? Icons.mic
            : Icons.insert_drive_file_outlined;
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
              errorBuilder: (_, __, ___) =>
                  _fileRow(Icons.broken_image_outlined, name),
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

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../i18n/i18n.dart';
import '../../../../models/chat_contact.dart';
import '../../../../models/chat_message.dart';
import '../../../../services/chat_auth_service.dart';
import '../../../../services/chat_messages_repository.dart';
import '../../../../services/chat_sync_service.dart';
import '../../../../widgets/chat_avatar.dart';
import '../../../../widgets/glass_pill.dart';

/// Мультиотправка (отзыв 30.12 G): сообщение из переписки можно отправить
/// сразу нескольким получателям — сначала выбираются чаты чекбоксами, потом
/// одним нажатием «Отправить». Подпись к вложению (или текст сообщения)
/// общая для всех получателей и editable.
class ChatForwardScreen extends StatefulWidget {
  final ChatMessagesRepository repo;
  final ChatSyncService sync;
  final ChatMessage message;

  const ChatForwardScreen({
    super.key,
    required this.repo,
    required this.sync,
    required this.message,
  });

  @override
  State<ChatForwardScreen> createState() => _ChatForwardScreenState();
}

class _ChatForwardScreenState extends State<ChatForwardScreen> {
  late final TextEditingController _caption =
      TextEditingController(text: widget.message.text);
  final Set<String> _selected = {};
  bool _sending = false;

  List<ChatContact> get _contacts => widget.repo
      .listContacts()
      .where((c) => !ChatAuthService.blockedIds.contains(c.id))
      .toList();

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final m = widget.message;
    final typed = _caption.text.trim();
    final targets = _contacts.where((c) => _selected.contains(c.id)).toList();
    if (targets.isEmpty || _sending) return;
    final isText = m.attachmentBase64 == null && m.attachmentLocalPath == null;
    final text = isText ? (typed.isNotEmpty ? typed : m.text) : null;
    if (isText && (text == null || text.isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Введите текст сообщения'))));
      return;
    }
    final caption = typed.isEmpty ? null : typed;
    setState(() => _sending = true);
    var sent = 0;
    try {
      for (final c in targets) {
        if (m.attachmentBase64 != null) {
          await widget.sync.sendAttachment(
            contactId: c.id,
            bytes: base64Decode(m.attachmentBase64!),
            fileName: m.attachmentName ?? 'file',
            mime: m.attachmentMime ?? 'application/octet-stream',
            type: m.type,
            caption: caption,
          );
        } else if (m.attachmentLocalPath != null) {
          final path = m.attachmentLocalPath!;
          await widget.sync.sendLargeAttachment(
            contactId: c.id,
            bytes: null,
            filePath: path,
            fileName: m.attachmentName ?? 'file',
            mime: m.attachmentMime ?? 'application/octet-stream',
            type: m.type,
            fileSize: m.attachmentSize ?? File(path).lengthSync(),
            caption: caption,
          );
        } else {
          await widget.sync.send(c.id, text!);
        }
        sent++;
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(tr('Не удалось отправить: {e}', {'e': '$e'}))));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Отправлено: {n}', {'n': sent}))));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final contacts = _contacts;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(tr('Поделиться'),
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w600)),
      ),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(14,
                MediaQuery.paddingOf(context).top + GlassHeader.height + 4, 14, 6),
            child: TextField(
              controller: _caption,
              minLines: 1,
              maxLines: 4,
              decoration: InputDecoration(
                labelText: tr('Подпись'),
                isDense: true,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(22),
                    borderSide: BorderSide.none),
                filled: true,
              ),
            ),
          ),
          Expanded(
            child: contacts.isEmpty
                ? Center(child: Text(tr('Нет чатов для отправки')))
                : ListView.builder(
                    itemCount: contacts.length,
                    itemBuilder: (context, i) {
                      final c = contacts[i];
                      final checked = _selected.contains(c.id);
                      return Card(
                        margin: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 4),
                        child: CheckboxListTile(
                          value: checked,
                          onChanged: (_) => setState(() {
                            if (checked) {
                              _selected.remove(c.id);
                            } else {
                              _selected.add(c.id);
                            }
                          }),
                          secondary: ChatAvatar(
                            base64: c.avatarBase64,
                            nickname: c.nickname,
                            background:
                                c.isGroup ? chatGroupColor(c.color) : null,
                          ),
                          title: Row(
                            children: [
                              if (c.isGroup) ...[
                                Icon(Icons.groups_outlined,
                                    size: 16, color: theme.hintColor),
                                const SizedBox(width: 4),
                              ],
                              Expanded(
                                child: Text(c.nickname,
                                    overflow: TextOverflow.ellipsis),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton.icon(
                onPressed: _selected.isEmpty || _sending ? null : _send,
                icon: _sending
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.send),
                label: Text(_sending
                    ? tr('Отправка…')
                    : tr('Отправить ({n})', {'n': _selected.length})),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

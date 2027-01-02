import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../../../../logic/attachment_guard.dart';
import '../../../../logic/chat_media_utils.dart';
import '../../../../models/chat_contact.dart';
import '../../../../models/chat_message.dart';
import '../../../../services/ai_service.dart';
import '../../../../services/supabase_auth_service.dart';
import 'chat_auth_service.dart';
import '../../../../services/coach_link.dart';
import 'chat_drive_service.dart';
import 'chat_messages_repository.dart';
import 'chat_personal_inbox.dart';
import 'chat_e2ee.dart';
import 'chat_settings.dart';
import '../../../../services/group_live_session.dart';
import '../../../../services/live_chat_session.dart';
import '../../../../services/demo_mode.dart';
import '../../../../i18n/i18n.dart';

/// Сетевой обмен публичного чата — общий проект как ВРЕМЕННЫЙ транзит:
/// сообщение (и вложение, если есть) попадает на сервер при отправке и
/// стирается оттуда, как только получатель его забрал (упрощение по
/// сравнению с полным циклом "доставлено → прочитано → подтверждение
/// отправителю" из обсуждения с Qwen — для MVP этого достаточно, полный
/// цикл можно добавить позже). История остаётся только в локальных
/// базах отправителя и получателя — вложение целиком, как base64 (см.
/// `ChatMessage.attachmentBase64`).
class ChatSyncService {
  final ChatAuthService auth;
  final ChatMessagesRepository repo;
  final http.Client Function() clientFactory;

  ChatSyncService(this.auth, this.repo, {http.Client Function()? clientFactory})
      : clientFactory = clientFactory ?? http.Client.new;

  /// Только для того, чтобы подтянуть ник/аватар отправителя, который
  /// ещё не в контактах (см. комментарий в `pollIncoming`) — та же
  /// RPC, что и в общем чате, отдельного клиента не заводим.

  /// Большие вложения (свыше `ChatMediaUtils.maxAttachmentBytes`) — идут
  /// не через `chat-media` в Storage, а через отдельный Google Drive
  /// (см. `ChatDriveService`).
  late final ChatDriveService drive =
      ChatDriveService(auth, clientFactory: clientFactory);

  /// Живой канал открытого диалога (см. `LiveChatSession`) — если задан и
  /// собеседник в нём, текст уходит напрямую, иначе как обычно через базу.
  LiveChatSession? live;

  /// Живой канал открытой группы (см. `GroupLiveSession`) — только
  /// ускоряет доставку присутствующим, обычная отправка через базу
  /// (fan-out) в `retry()` всё равно происходит всегда.
  GroupLiveSession? groupLive;

  /// Прогресс загрузки вложения (0..1) по `client_message_id` — пока идёт
  /// сама загрузка; ключа нет ни до, ни после (сбрасывается в finally).
  /// Экран переписки рисует по нему прогресс поверх превью фото/файла
  /// вместо мгновенного «залипания» интерфейса на время отправки.
  static final uploadProgress = ValueNotifier<Map<String, double>>({});

  /// Строка(и) для транзитной таблицы: личному собеседнику — одна, группе —
  /// по строке на каждого участника, кроме себя (группа живёт в
  /// `chat_contacts` как kind = 'group', см. `ChatContact`).
  Object _fanOut(String contactId, Map<String, dynamic> row) {
    final contact = repo.contactById(contactId);
    if (contact == null || !contact.isGroup)
      return {...row, 'recipient_id': contactId};
    return [
      for (final m in contact.members)
        if (m.id != auth.userId)
          {...row, 'recipient_id': m.id, 'group_id': contactId},
    ];
  }

  static const _uuid = Uuid();
  static const Duration _timeout = Duration(seconds: 60);
  static const _attachmentTypes = {
    ChatMessageType.image,
    ChatMessageType.video,
    ChatMessageType.audio,
    ChatMessageType.file,
  };

  /// "Позвать" — настоящее сообщение (остаётся в истории), но без
  /// текста и вложения: весь смысл в push с усиленным звуком/вибрацией
  /// (см. `chat_notify_push`/Edge Function), а не в содержимом.
  Future<ChatMessage> sendCall(String contactId) async {
    final message = ChatMessage(
      id: _uuid.v4(),
      clientMessageId: _uuid.v4(),
      contactId: contactId,
      direction: ChatMessageDirection.outgoing,
      status: ChatMessageStatus.sending,
      type: ChatMessageType.call,
      createdAt: DateTime.now(),
    );
    repo.addMessage(message);
    await retry(message);
    return message;
  }

  /// Отправляет текстовое сообщение: сохраняет локально сразу (видно в
  /// переписке немедленно), затем пытается уйти на сервер. Неудача —
  /// статус `error`, повторная отправка только вручную (решение
  /// пользователя: "отправитель сам перезапустит процесс"), без
  /// автоматических попыток.
  ///
  /// [replyTo] — сообщение, на которое отвечают (свайп по пузырю в
  /// интерфейсе) — цитата уходит собеседнику вместе с сообщением.
  Future<ChatMessage> send(String contactId, String text,
      {ChatMessage? replyTo}) async {
    final message = ChatMessage(
      id: _uuid.v4(),
      clientMessageId: _uuid.v4(),
      contactId: contactId,
      direction: ChatMessageDirection.outgoing,
      text: text,
      status: ChatMessageStatus.sending,
      replyToClientMessageId: replyTo?.clientMessageId,
      replyToPreview: replyTo == null ? null : previewOf(replyTo),
      createdAt: DateTime.now(),
    );
    repo.addMessage(message);
    await retry(message);
    return message;
  }

  /// Короткая цитата для превью "ответ на сообщение" — используется и
  /// при отправке (что уйдёт собеседнику), и в UI (полоска над полем
  /// ввода, пока идёт набор ответа).
  static String previewOf(ChatMessage m) {
    if (CoachLink.isCard(m.text)) return CoachLink.preview(m.text);
    if (m.text != null && m.text!.isNotEmpty) {
      final (caption, chart) = AiService.splitChart(m.text!);
      if (caption.isEmpty && chart != null)
        return '📊 ${chart['title'] ?? 'График'}';
      return caption.length > 80 ? '${caption.substring(0, 80)}…' : caption;
    }
    return switch (m.type) {
      ChatMessageType.image => tr('📷 Фото'),
      ChatMessageType.video => tr('🎥 Видео'),
      ChatMessageType.audio => tr('🎤 Голосовое'),
      ChatMessageType.file => '📎 ${m.attachmentName ?? 'Файл'}',
      _ => tr('Сообщение'),
    };
  }

  /// Правит уже отправленное сообщение задним числом — обновляет
  /// локальную копию сразу и рассылает собеседнику edit-сигнал (см.
  /// `msg_type = 'edit'` в `sql/chat-schema.sql`), который применяется
  /// к уже полученной у него строке, а не создаёт новую.
  Future<void> editMessage(ChatMessage original, String newText) async {
    repo.updateText(original.id, newText);
    if (!ChatSettings.isConfigured) return;
    final token = await auth.ensureFreshToken();
    if (token == null) return;
    final client = clientFactory();
    try {
      await client
          .post(
            Uri.parse('${ChatSettings.url}/rest/v1/chat_messages'),
            headers: {
              'apikey': ChatSettings.anonKey,
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
              'Prefer': 'return=minimal',
            },
            body: jsonEncode(_fanOut(original.contactId, {
              'client_message_id': _uuid.v4(),
              'sender_id': auth.userId,
              'text': newText,
              'msg_type': 'edit',
              'edit_of_client_message_id': original.clientMessageId,
            })),
          )
          .timeout(_timeout);
    } catch (_) {
      // Правка — необязательное усиление: если сигнал не дошёл, у
      // собеседника просто останется старый текст, ничего не ломается.
    } finally {
      client.close();
    }
  }

  /// Ставит или снимает свою реакцию. Локально — сразу; собеседнику — через
  /// живой канал (если он в сети) и строкой msg_type = 'reaction' в базе
  /// (нужен sql/chat-reactions.sql; без него база отклонит строку, и реакция
  /// останется только у вас — ничего не ломается).
  Future<void> react(ChatMessage m, String? emoji) async {
    repo.setReaction(m.clientMessageId, auth.userId, emoji);
    if (!ChatSettings.isConfigured) return;
    final l = live;
    if (l != null && l.contactId == m.contactId)
      l.sendReaction(m.clientMessageId, emoji);
    final token = await auth.ensureFreshToken();
    if (token == null) return;
    final client = clientFactory();
    try {
      await client
          .post(
            Uri.parse('${ChatSettings.url}/rest/v1/chat_messages'),
            headers: {
              'apikey': ChatSettings.anonKey,
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
              'Prefer': 'return=minimal',
            },
            body: jsonEncode(_fanOut(m.contactId, {
              'client_message_id': _uuid.v4(),
              'sender_id': auth.userId,
              'text': emoji ?? '-',
              'msg_type': 'reaction',
              'edit_of_client_message_id': m.clientMessageId,
            })),
          )
          .timeout(_timeout);
    } catch (_) {
      // как и правка — необязательное усиление
    } finally {
      client.close();
    }
  }

  /// Удаляет сообщение. [alsoRemote] — только для СВОИХ (outgoing)
  /// сообщений: шлёт собеседнику delete-сигнал, чтобы оно исчезло и у
  /// него. Чужое входящее можно удалить только у себя.
  Future<void> deleteMessage(ChatMessage message,
      {required bool alsoRemote}) async {
    repo.deleteMessage(message.id);
    if (!alsoRemote || !ChatSettings.isConfigured) return;
    // Мгновенно, пока собеседник в сети — рядом с обычным путём через базу
    // ниже, не вместо него.
    final l = live;
    if (l != null && l.contactId == message.contactId)
      l.sendDelete(message.clientMessageId);
    final token = await auth.ensureFreshToken();
    if (token == null) return;
    final client = clientFactory();
    try {
      await client
          .post(
            Uri.parse('${ChatSettings.url}/rest/v1/chat_messages'),
            headers: {
              'apikey': ChatSettings.anonKey,
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
              'Prefer': 'return=minimal',
            },
            body: jsonEncode(_fanOut(message.contactId, {
              'client_message_id': _uuid.v4(),
              'sender_id': auth.userId,
              'msg_type': 'delete',
              'delete_of_client_message_id': message.clientMessageId,
            })),
          )
          .timeout(_timeout);
    } catch (_) {
      // Как и с правкой — необязательное усиление, локальное удаление
      // уже случилось независимо от результата.
    } finally {
      client.close();
    }
  }

  /// Тренер жмёт "Иду" на входящем вызове — обновляет свою локальную
  /// копию сразу и шлёт спортсмену `call_ack`-сигнал (тот же принцип,
  /// что у edit/delete): у спортсмена статус вызова переключится на
  /// "тренер идёт", без этого он бы не узнал, заметили ли его вообще.
  Future<void> acknowledgeCall(ChatMessage original) async {
    repo.updateCallStatus(original.id, 'acknowledged');
    if (!ChatSettings.isConfigured) return;
    final token = await auth.ensureFreshToken();
    if (token == null) return;
    final client = clientFactory();
    try {
      await client
          .post(
            Uri.parse('${ChatSettings.url}/rest/v1/chat_messages'),
            headers: {
              'apikey': ChatSettings.anonKey,
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
              'Prefer': 'return=minimal',
            },
            body: jsonEncode(_fanOut(original.contactId, {
              'client_message_id': _uuid.v4(),
              'sender_id': auth.userId,
              'msg_type': 'call_ack',
              'ack_of_client_message_id': original.clientMessageId,
            })),
          )
          .timeout(_timeout);
    } catch (_) {
      // Необязательное усиление — своя копия уже обновлена локально.
    } finally {
      client.close();
    }
  }

  /// Спортсмен передумал/справился сам — отменяет СВОЙ уже отправленный
  /// вызов. Обновляет локальную копию сразу и шлёт тренеру `call_cancel`-
  /// сигнал, чтобы у него вызов выглядел как "пропущенный, но уже не
  /// актуальный", а не висел вечно немым ожиданием ответа.
  Future<void> cancelCall(ChatMessage original) async {
    repo.updateCallStatus(original.id, 'cancelled');
    if (!ChatSettings.isConfigured) return;
    final token = await auth.ensureFreshToken();
    if (token == null) return;
    final client = clientFactory();
    try {
      await client
          .post(
            Uri.parse('${ChatSettings.url}/rest/v1/chat_messages'),
            headers: {
              'apikey': ChatSettings.anonKey,
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
              'Prefer': 'return=minimal',
            },
            body: jsonEncode(_fanOut(original.contactId, {
              'client_message_id': _uuid.v4(),
              'sender_id': auth.userId,
              'msg_type': 'call_cancel',
              'cancel_of_client_message_id': original.clientMessageId,
            })),
          )
          .timeout(_timeout);
    } catch (_) {
      // Необязательное усиление — своя копия уже обновлена локально.
    } finally {
      client.close();
    }
  }

  /// Отправляет вложение (фото/файл — запись видео/голоса пока не
  /// реализована в интерфейсе, хотя схема и этот метод их уже
  /// поддерживают, `type` принимает любое значение). [bytes] — уже
  /// готовые к отправке байты: для фото сжатие делает вызывающий код
  /// через `ChatMediaUtils.compressImage` ДО вызова, здесь их не трогают.
  Future<ChatMessage> sendAttachment({
    required String contactId,
    required List<int> bytes,
    required String fileName,
    required String mime,
    required ChatMessageType type,
    String? caption,
    bool downloadAllowed = true,
  }) async {
    final message = ChatMessage(
      id: _uuid.v4(),
      clientMessageId: _uuid.v4(),
      contactId: contactId,
      direction: ChatMessageDirection.outgoing,
      text: caption,
      status: ChatMessageStatus.sending,
      type: type,
      attachmentBase64: base64Encode(bytes),
      attachmentName: fileName,
      attachmentMime: mime,
      attachmentSize: bytes.length,
      downloadAllowed: downloadAllowed,
      createdAt: DateTime.now(),
    );
    repo.addMessage(message);
    await retry(message);
    return message;
  }

  /// Отправляет БОЛЬШОЕ вложение (свыше `ChatMediaUtils.maxAttachmentBytes`)
  /// через Google Drive вместо Storage — [filePath] уже лежит на диске
  /// (выбран через `ChatMediaUtils.pickLargeFile`, байты в память не
  /// читаются). Дальше та же схема статусов sending/sent/error, что и у
  /// обычного вложения — `retry` умеет повторить именно эту загрузку.
  /// Файлы, ушедшие в облако из памяти (веб): повторная отправка возможна, пока открыта вкладка.
  final Map<String, Uint8List> _largeBytes = {};

  Future<ChatMessage> sendLargeAttachment({
    Uint8List? bytes,
    required String contactId,
    required String filePath,
    required String fileName,
    required String mime,
    required ChatMessageType type,
    required int fileSize,
    String? caption,
    bool downloadAllowed = true,
  }) async {
    final msgId = _uuid.v4();
    final message = ChatMessage(
      id: msgId,
      clientMessageId: _uuid.v4(),
      contactId: contactId,
      direction: ChatMessageDirection.outgoing,
      text: caption,
      status: ChatMessageStatus.sending,
      type: type,
      attachmentName: fileName,
      attachmentMime: mime,
      attachmentSize: fileSize,
      attachmentLocalPath: bytes == null ? filePath : 'mem:$msgId',
      downloadAllowed: downloadAllowed,
      createdAt: DateTime.now(),
    );
    if (bytes != null) _largeBytes[msgId] = bytes;
    repo.addMessage(message);
    await retry(message);
    return message;
  }

  /// Повторная отправка уже существующего (в статусе `error`)
  /// сообщения — текстового или с вложением, различает по `type`.
  ///
  /// Раньше любая ошибка здесь просто оседала статусом `error` на
  /// пузыре, а вызывающий код (`_send`/`_attach`/`_call` в
  /// `ChatThreadScreen`) ничего не получал обратно — их собственный
  /// catch с сообщением пользователю никогда не срабатывал. Теперь
  /// ошибка (с реальным текстом от сервера, не просто кодом) прокидывается
  /// выше — статус на пузыре выставляется всё равно, но пользователь ещё
  /// и видит, что и почему не отправилось.
  Future<void> retry(ChatMessage message) async {
    Object failure;
    try {
      await _retryOnce(message);
      return;
    } catch (e) {
      failure = e;
    }
    // 401 в чате — это обычно не «нет прав», а разошедшиеся часы или
    // устаревший кеш токена: PostgREST отвечает PGRST303 «JWT issued at
    // future» (отзыв 12.11). Просим свежий токен насильно и пробуем один
    // раз ещё, вместо того чтобы сразу показывать ошибку отправки.
    if ('$failure'.contains('401')) {
      final fresh = await auth.forceRefresh();
      if (fresh != null) {
        try {
          await _retryOnce(message);
          return;
        } catch (e) {
          failure = e;
        }
      }
    }
    // Статус на пузыре ставим здесь, чтобы «зависшее» вложение не осталось
    // навсегда в состоянии sending без кнопки повтора (отзыв 13.11: «отправил
    // фото, а оно грузится и в чате его нет, следующее отправить не могу»).
    repo.updateStatus(message.id, ChatMessageStatus.error);
    throw failure;
  }

  /// E2EE: шифрует текст сообщения для отправки. Возвращает исходный текст,
  /// если ключей всех участников ещё нет или что-то пошло не так — отправка
  /// не должна ломаться.
  /// Канонический id чата для E2EE. У лички contactId у отправителя и
  /// получателя разный (каждый видит собеседника под его id), поэтому ключ
  /// храним под симметричным id из пары отсортированных user id. У группы —
  /// id группы.
  String _e2eeChatId(String contactId) {
    try {
      final c = repo.contactById(contactId);
      if (c != null && c.isGroup) return contactId;
    } catch (_) {}
    final ids = [auth.userId, contactId]..sort();
    return 'd:${ids[0]}:${ids[1]}';
  }

  Future<String?> _e2eeWire(ChatMessage message) async {
    final text = message.text;
    if (message.type != ChatMessageType.text || text == null || text.isEmpty)
      return text;
    try {
      final e2ee = ChatE2ee(auth.db);
      await e2ee.publishKey(auth);
      final c = repo.contactById(message.contactId);
      final ids = <String>{auth.userId, message.contactId};
      if (c != null && c.isGroup) {
        for (final m in c.members) {
          ids.add(m.id);
        }
      }
      final list = ids.toList();
      if (!await e2ee.haveKeysForAll(auth, list)) return text;
      final chatId = _e2eeChatId(message.contactId);
      var key = await e2ee.chatKeyFor(auth, chatId);
      if (key == null) {
        await e2ee.ensureChatKey(auth, chatId, list);
        key = await e2ee.chatKeyFor(auth, chatId);
      }
      if (key == null) return text;
      return await ChatE2ee.encryptText(key, text);
    } catch (_) {
      return text;
    }
  }

  /// Returns true only when the message was actually delivered to a personal
  /// inbox.  A failed link lookup returns false (normal shared fallback); a
  /// failed delivery after a link was found throws, so the message is not
  /// duplicated across both transports.
  Future<bool> _trySendPersonalInbox(ChatMessage message, String? wire) async {
    final contact = repo.contactById(message.contactId);
    if (contact == null || contact.isGroup) return false;
    final personal = SupabaseAuthService(auth.db);
    if (!personal.hasBase || !personal.isSignedIn) return false;
    final inbox = ChatPersonalInbox(
      chat: auth,
      personal: personal,
      clientFactory: clientFactory,
    );
    List<ChatInboxLink> links;
    try {
      links = await inbox.linksForSending();
    } catch (_) {
      return false;
    }
    ChatInboxLink? link;
    for (final l in links) {
      if (l.recipientId == message.contactId) {
        link = l;
        break;
      }
    }
    if (link == null) {
      // Cache may predate a new friend; ask the shared broker once more.
      try {
        links = await inbox.refreshLinks();
      } catch (_) {
        return false;
      }
      for (final l in links) {
        if (l.recipientId == message.contactId) {
          link = l;
          break;
        }
      }
    }
    if (link == null) return false;
    final text = wire ?? message.text ?? '';
    if (text.isEmpty) return false;
    final body = ChatInboxPayload.encode(ChatInboxPayload(
      text: text,
      replyToClientMessageId: message.replyToClientMessageId,
      replyToPreview: message.replyToPreview,
    ));
    await inbox.sendMessage(
      link: link,
      clientMessageId: message.clientMessageId,
      ciphertext: body,
    );
    return true;
  }

  /// E2EE: расшифровка входящего текста (enc:v1:…). Старые/открытые
  /// сообщения и любые ошибки возвращаются как есть.
  /// Байты всё ещё зашифрованы (ключ не нашёлся / старый chat_id) —
  /// такое вложение не ждём вечно.
  bool _looksEncrypted(Uint8List? b) {
    if (b == null || b.length < 7) return false;
    try {
      return utf8.decode(b.sublist(0, 7), allowMalformed: true) == 'enc:v1:';
    } catch (_) {
      return false;
    }
  }


  Future<String?> _e2eePlain(String contactId, String? text) async {
    if (text == null || !text.startsWith('enc:v1:')) return text;
    try {
      final chatId = _e2eeChatId(contactId);
      final key = await ChatE2ee(auth.db).chatKeyFor(auth, chatId);
      if (key == null) {
        _e2eeDiag('no key', chatId, text);
        return text;
      }
      final p = await ChatE2ee.decryptText(key, text);
      if (p == null) {
        _e2eeDiag('decrypt failed', chatId, text);
        return text;
      }
      return p;
    } catch (e) {
      _e2eeDiag('exc $e', _e2eeChatId(contactId), text);
      return text;
    }
  }

  /// Отзыв 03.01: почему текст не расшифровался — уходит в отзывы
  /// (chat_id, длина шифртекста, группа ли). Сам текст не отправляем.
  void _e2eeDiag(String why, String chatId, String text) {
    try {
      DemoMode.sendError('E2EE decrypt failed', why, null,
          'chat=$chatId len=${text.length} group=${chatId.startsWith('d:') ? 'no' : 'yes'}');
    } catch (_) {}
  }

  /// E2EE: ключ чата для шифрования вложения. null — если ключей всех
  /// участников ещё нет или что-то пошло не так (вложение уйдёт открытым,
  /// как текст в `_e2eeWire`).
  Future<Uint8List?> _e2eeKeyFor(String contactId) async {
    try {
      final e2ee = ChatE2ee(auth.db);
      await e2ee.publishKey(auth);
      final contact = repo.contactById(contactId);
      final ids = <String>{auth.userId, contactId};
      if (contact != null && contact.isGroup) {
        for (final m in contact.members) {
          ids.add(m.id);
        }
      }
      final list = ids.toList();
      if (!await e2ee.haveKeysForAll(auth, list)) return null;
      var key = await e2ee.chatKeyFor(auth, _e2eeChatId(contactId));
      if (key == null) {
        await e2ee.ensureChatKey(auth, _e2eeChatId(contactId), list);
        key = await e2ee.chatKeyFor(auth, _e2eeChatId(contactId));
      }
      return key;
    } catch (_) {
      return null;
    }
  }

  /// E2EE: расшифровка скачанных байтов вложения. Если байты — не
  /// `enc:v1:`-блоб (открытое/старое вложение) или расшифровка не удалась —
  /// возвращаются как есть.
  Future<Uint8List?> _e2eeBytes(String contactId, Uint8List? bytes) async {
    if (bytes == null || bytes.isEmpty) return bytes;
    try {
      final s = utf8.decode(bytes, allowMalformed: true);
      if (!s.startsWith('enc:v1:')) return bytes;
      final key = await ChatE2ee(auth.db).chatKeyFor(auth, _e2eeChatId(contactId));
      if (key == null) return bytes;
      final plain = await ChatE2ee.decryptText(key, s);
      if (plain == null) return bytes;
      return Uint8List.fromList(base64Decode(plain));
    } catch (_) {
      return bytes;
    }
  }

  Future<void> _retryOnce(ChatMessage message) async {
    // Большое вложение (Google Drive) — путь на диске есть, а обычных
    // байт для Storage нет: своя ветка, см. `_retryLargeAttachment`.
    if (message.attachmentLocalPath != null &&
        _attachmentTypes.contains(message.type)) {
      return _retryLargeAttachment(message);
    }
    // E2EE: шифруем текст перед отправкой (если у всех участников есть ключи).
    final wire = await _e2eeWire(message);
    final l = live;
    // Шифртекст в live-канал не шлём: он доходит без расшифровки у получателя;
    // зашифрованные сообщения идут через базу (pollIncoming расшифрует).
    final e2eeOn = wire != message.text;
    // Preferred 1:1 path: if the friend published a personal-inbox capability,
    // deliver the (encrypted, when available) text straight to their personal
    // database.  Groups, attachments, replies, calls and edit signals still
    // use the shared transport for now.
    if (message.type == ChatMessageType.text) {
      if (await _trySendPersonalInbox(message, wire)) {
        repo.updateStatus(message.id, ChatMessageStatus.sent);
        return;
      }
    }
    if (!e2eeOn &&
        l != null &&
        l.contactId == message.contactId &&
        await l.trySend(message, wireText: wire)) return;
    // Вложение: сначала напрямую (P2P); не вышло — дальше обычная отправка через базу.
    // При E2EE (есть ключ чата) P2P-путь не используем — он шлёт байты открытыми.
    final e2eeAttachments = _attachmentTypes.contains(message.type) &&
        await _e2eeKeyFor(message.contactId) != null;
    if (!e2eeAttachments &&
        l != null &&
        l.contactId == message.contactId &&
        _attachmentTypes.contains(message.type) &&
        await l.sendAttachmentDirect(message)) {
      repo.updateStatus(message.id, ChatMessageStatus.delivered);
      return;
    }
    // Только обычный текст — вложения, правки и «позвать» идут как раньше
    // (broadcastText создаёт у получателя ТЕКСТОВОЕ входящее сообщение,
    // фото/файл так не передать).
    final gl = groupLive;
    if (!e2eeOn &&
        gl != null &&
        gl.groupId == message.contactId &&
        message.type == ChatMessageType.text) {
      gl.broadcastText(message, wireText: wire);
    }
    if (!ChatSettings.isConfigured) {
      repo.updateStatus(message.id, ChatMessageStatus.error);
      throw Exception(tr('Чат не настроен'));
    }
    final token = await auth.ensureFreshToken();
    if (token == null) {
      repo.updateStatus(message.id, ChatMessageStatus.error);
      throw Exception(tr('Сначала войдите в чат'));
    }
    final client = clientFactory();
    try {
      String? attachmentPath;
      if (_attachmentTypes.contains(message.type)) {
        final b64 = message.attachmentBase64;
        if (b64 == null) throw Exception(tr('Файл повреждён'));
        attachmentPath =
            '${auth.userId}/${message.clientMessageId}/${ChatMediaUtils.safePathSegment(message.attachmentName ?? 'file')}';
        var bytes = base64Decode(b64);
        // E2EE: шифруем байты вложения; локальная копия
        // message.attachmentBase64 остаётся открытой.
        // — локальная копия message.attachmentBase64 остаётся открытой.
        final aKey = await _e2eeKeyFor(message.contactId);
        if (aKey != null) {
          bytes = Uint8List.fromList(
              utf8.encode(await ChatE2ee.encryptText(aKey, b64)));
        }
        try {
          final request = http.StreamedRequest(
              'POST',
              Uri.parse(
                  '${ChatSettings.url}/storage/v1/object/chat-media/$attachmentPath'))
            ..headers.addAll({
              'apikey': ChatSettings.anonKey,
              'Authorization': 'Bearer $token',
              'Content-Type':
                  message.attachmentMime ?? 'application/octet-stream',
              // Без x-upsert: перезапись требует ещё и права ЧИТАТЬ файл, а
              // оно появляется только после записи сообщения — Supabase
              // отвечал «violates row-level security policy».
              'Content-Length': '${bytes.length}',
            });
          // Чанками, а не всё сразу — иначе прогресс либо 0%, либо 100%,
          // толку от него не больше, чем от обычного спиннера.
          unawaited(() async {
            try {
              const chunk = 32 * 1024;
              for (var i = 0; i < bytes.length; i += chunk) {
                final end =
                    (i + chunk < bytes.length) ? i + chunk : bytes.length;
                request.sink.add(bytes.sublist(i, end));
                uploadProgress.value = {
                  ...uploadProgress.value,
                  message.clientMessageId: end / bytes.length
                };
              }
              await request.sink.close();
            } catch (_) {
              // Соединение оборвалось раньше нас — ошибку покажет ответ ниже,
              // а необработанное исключение в этом потоке роняло отчёт.
            }
          }());
          final streamedRes = await client.send(request).timeout(_timeout);
          // Ответ читаем тоже с таймаутом: раньше `bytesToString()` мог ждать
          // вечно, сообщение оставалось «отправляется», и следующее фото уже
          // не отправлялось (отзыв 13.11).
          final uploadBody =
              await streamedRes.stream.bytesToString().timeout(_timeout);
          // «Уже существует» — это повторная отправка после сбоя: файл уже на
          // месте, дальше просто записываем сообщение.
          final duplicate = streamedRes.statusCode == 409 ||
              uploadBody.contains('Duplicate') ||
              uploadBody.contains('already exists');
          if (streamedRes.statusCode >= 300 && !duplicate) {
            throw Exception(tr(
                'Не удалось загрузить файл ({statusCode}): {body}',
                {'statusCode': streamedRes.statusCode, 'body': uploadBody}));
          }
        } finally {
          final left = {...uploadProgress.value}
            ..remove(message.clientMessageId);
          uploadProgress.value = left;
        }
      }

      final res = await client
          .post(
            Uri.parse('${ChatSettings.url}/rest/v1/chat_messages'),
            headers: {
              'apikey': ChatSettings.anonKey,
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
              // on_conflict — повторная отправка с тем же
              // client_message_id не создаёт дубль на сервере.
              'Prefer': 'return=minimal,resolution=ignore-duplicates',
            },
            body: jsonEncode(_fanOut(message.contactId, {
              'client_message_id': message.clientMessageId,
              'sender_id': auth.userId,
              'text': wire ?? message.text,
              'msg_type': message.type.name,
              if (attachmentPath != null) 'attachment_path': attachmentPath,
              if (message.attachmentName != null)
                'attachment_name': message.attachmentName,
              if (message.attachmentMime != null)
                'attachment_mime': message.attachmentMime,
              if (message.attachmentSize != null)
                'attachment_size': message.attachmentSize,
              if (message.replyToClientMessageId != null)
                'reply_to_client_message_id': message.replyToClientMessageId,
              if (message.replyToPreview != null)
                'reply_to_preview': message.replyToPreview,
              'download_allowed': message.downloadAllowed,
            })),
          )
          .timeout(_timeout);
      if (res.statusCode >= 300) {
        throw Exception(_sendError(res.statusCode, res.body));
      }
      repo.updateStatus(message.id, ChatMessageStatus.sent);
    } catch (e) {
      repo.updateStatus(message.id, ChatMessageStatus.error);
      rethrow;
    } finally {
      client.close();
    }
  }

  /// Загружает большое вложение на Drive (если ещё не загружено —
  /// `driveFileId == null`) и шлёт метаданные в `chat_messages` тем же
  /// способом, что и обычное вложение, только с `drive_file_id` вместо
  /// `attachment_path`. Повторный вызов (после ошибки) пропускает уже
  /// готовую загрузку и просто досылает строку.
  Future<void> _retryLargeAttachment(ChatMessage message) async {
    if (!ChatSettings.isConfigured) {
      repo.updateStatus(message.id, ChatMessageStatus.error);
      throw Exception(tr('Чат не настроен'));
    }
    final token = await auth.ensureFreshToken();
    if (token == null) {
      repo.updateStatus(message.id, ChatMessageStatus.error);
      throw Exception(tr('Сначала войдите в чат'));
    }
    try {
      var driveFileId = message.driveFileId;
      if (driveFileId == null) {
        final aKey = await _e2eeKeyFor(message.contactId);
        final lp = message.attachmentLocalPath!;
        if (lp.startsWith('mem:')) {
          final b = _largeBytes[message.id];
          if (b == null) {
            repo.updateStatus(message.id, ChatMessageStatus.error);
            throw Exception(
                tr('Файл больше не в памяти — выберите его заново'));
          }
          if (aKey != null) {
            final enc = Uint8List.fromList(
                utf8.encode(await ChatE2ee.encryptText(aKey, base64Encode(b))));
            driveFileId = await drive.uploadBytes(
              bytes: enc,
              fileName: message.attachmentName ?? 'file',
              mime: 'text/plain',
            );
          } else {
            driveFileId = await drive.uploadBytes(
              bytes: b,
              fileName: message.attachmentName ?? 'file',
              mime: message.attachmentMime ?? 'application/octet-stream',
            );
          }
          _largeBytes.remove(message.id);
        } else {
          if (aKey != null) {
            final rb = await File(lp).readAsBytes();
            final enc = Uint8List.fromList(
                utf8.encode(await ChatE2ee.encryptText(aKey, base64Encode(rb))));
            driveFileId = await drive.uploadBytes(
              bytes: enc,
              fileName: message.attachmentName ?? 'file',
              mime: 'text/plain',
            );
          } else {
            driveFileId = await drive.upload(
              filePath: lp,
              fileName: message.attachmentName ?? 'file',
              mime: message.attachmentMime ?? 'application/octet-stream',
            );
          }
        }
        repo.updateDriveFileId(message.id, driveFileId);
      }

      final client = clientFactory();
      try {
        final res = await client
            .post(
              Uri.parse('${ChatSettings.url}/rest/v1/chat_messages'),
              headers: {
                'apikey': ChatSettings.anonKey,
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
                'Prefer': 'return=minimal,resolution=ignore-duplicates',
              },
              body: jsonEncode(_fanOut(message.contactId, {
                'client_message_id': message.clientMessageId,
                'sender_id': auth.userId,
                'text': message.text,
                'msg_type': message.type.name,
                'drive_file_id': driveFileId,
                if (message.attachmentName != null)
                  'attachment_name': message.attachmentName,
                if (message.attachmentMime != null)
                  'attachment_mime': message.attachmentMime,
                if (message.attachmentSize != null)
                  'attachment_size': message.attachmentSize,
                if (message.replyToClientMessageId != null)
                  'reply_to_client_message_id': message.replyToClientMessageId,
                if (message.replyToPreview != null)
                  'reply_to_preview': message.replyToPreview,
                'download_allowed': message.downloadAllowed,
              })),
            )
            .timeout(_timeout);
        // 409 / 23505: строка этого сообщения уже есть на сервере (прошлая попытка дошла) — это успех.
        final already = res.statusCode == 409 && res.body.contains('23505');
        if (res.statusCode >= 300 && !already) {
          throw Exception(_sendError(res.statusCode, res.body));
        }
        repo.updateStatus(message.id, ChatMessageStatus.sent);
      } finally {
        client.close();
      }
    } catch (e) {
      repo.updateStatus(message.id, ChatMessageStatus.error);
      rethrow;
    }
  }

  /// Скачивает большое вложение (кнопка "Скачать" на пузыре в чате) —
  /// потоково в [destPath], без буферизации в памяти. После успешного
  /// скачивания стирает файл с Диска (самоочистка, как и просил
  /// пользователь) — best-effort, неудача чистки не мешает пользователю
  /// увидеть уже скачанный файл.
  Future<void> downloadLargeAttachment(ChatMessage message,
      {required String destPath, void Function(int, int?)? onProgress}) async {
    final fileId = message.driveFileId;
    if (fileId == null) throw Exception(tr('Нечего скачивать'));
    await drive.download(
        fileId: fileId, destPath: destPath, onProgress: onProgress);
    // E2EE: если файл зашифрован (enc:v1:), расшифровываем и перезаписываем.
    final downloaded = await File(destPath).readAsBytes();
    final plain = await _e2eeBytes(message.contactId, downloaded);
    if (plain != downloaded) {
      await File(destPath).writeAsBytes(plain!);
    }
    final verdict =
        await AttachmentGuard.checkFile(destPath, message.attachmentName);
    if (!verdict.ok) {
      try {
        await File(destPath).delete();
      } catch (_) {}
      unawaited(drive.deleteFile(fileId));
      throw Exception(
          tr('Файл заблокирован: {reason}', {'reason': verdict.reason}));
    }
    repo.updateAttachmentLocalPath(message.id, destPath);
    unawaited(drive.deleteFile(fileId));
  }

  /// Веб: большое вложение с Диска в память (на диск в браузере писать некуда). Проверка безопасности та же;
  /// с Диска файл здесь НЕ удаляем — иначе после закрытия вкладки он пропал бы совсем.
  Future<Uint8List> downloadLargeBytes(ChatMessage message) async {
    final fileId = message.driveFileId;
    if (fileId == null) throw Exception(tr('Нечего скачивать'));
    final raw = await drive.downloadBytes(fileId: fileId);
    final bytes = (await _e2eeBytes(message.contactId, raw)) ?? raw;
    final verdict =
        AttachmentGuard.check(bytes, message.attachmentName ?? 'file');
    if (!verdict.ok)
      throw Exception(
          tr('Файл заблокирован: {reason}', {'reason': verdict.reason}));
    return bytes;
  }

  /// Забирает новые входящие сообщения ОТ ВСЕХ контактов разом — вызывать
  /// периодически, пока открыто приложение (решение пользователя:
  /// редкий опрос вместо push, тот убран в MVP). Вложение (если есть)
  /// скачивается ЦЕЛИКОМ и кладётся в локальную базу как base64, ПОСЛЕ
  /// чего объект и строка удаляются с сервера — дальше живёт только в
  /// локальной истории получателя.
  /// Сколько НАСТОЯЩИХ новых сообщений принёс последний опрос (служебные
  /// сигналы — «прочитано», реакции, правки — не считаются): по нему играет звук.
  int lastNewMessages = 0;

  // Статический: опрос ведут РАЗНЫЕ экземпляры ChatSyncService
  // (главная, экран чата, фоновый опрос) — защита от параллельных
  // опросов должна быть общей, иначе гонка остаётся.
  static Future<int>? _pollRunning;

  /// Опрос входящих. Параллельные вызовы (таймер, экран чата, главная,
  /// фон) не запускают второй опрос: два одновременных опроса успевали
  /// оба пройти проверку `existsByClientId` до вставки и добавляли одно
  /// и то же сообщение несколько раз (отзыв: «пришло 3 сообщения»).
  Future<int> pollIncoming() {
    final running = _pollRunning;
    if (running != null) return running;
    final f = _pollIncomingSerial();
    _pollRunning = f;
    f.whenComplete(() {
      if (identical(_pollRunning, f)) _pollRunning = null;
    });
    return f;
  }

  Future<int> _pollIncomingSerial() async {
    final before = repo.messageCount();
    final r = await _pollIncomingImpl();
    final personal = await _pollPersonalInboxImpl();
    lastNewMessages = repo.messageCount() - before;
    return r + personal;
  }

  /// Incoming messages delivered directly to this user's personal database by
  /// friends who already switched to the personal inbox.  The shared
  /// transport remains the fallback for everyone else.  Decryption is the
  /// same `enc:v1:` path as in `_pollIncomingImpl`.
  Future<int> _pollPersonalInboxImpl() async {
    try {
      final personal = SupabaseAuthService(auth.db);
      if (!personal.hasBase || !personal.isSignedIn) return 0;
      final inbox = ChatPersonalInbox(
        chat: auth,
        personal: personal,
        clientFactory: clientFactory,
      );
      final rows = await inbox.fetchMessages();
      var added = 0;
      for (final row in rows) {
        final senderId = '${row['sender_id'] ?? ''}';
        final clientId = '${row['client_message_id'] ?? ''}';
        final messageId = '${row['id'] ?? ''}';
        if (senderId.isEmpty || clientId.isEmpty) continue;
        if (repo.existsByClientId(clientId)) {
          if (messageId.isNotEmpty) await inbox.markRead(messageId);
          continue;
        }
        if (repo.contactById(senderId) == null) {
          final profile = (await auth.resolveProfiles([senderId]))[senderId];
          repo.addContact(ChatContact(
            id: senderId,
            nickname: profile?.nickname ??
                ('${row['sender_name'] ?? ''}'.isEmpty
                    ? '—'
                    : '${row['sender_name']}'),
            chatCode: '',
            avatarBase64: profile?.avatarBase64,
            about: profile?.about ?? '',
            addedAt: DateTime.now(),
          ));
        }
        final incomingPayload =
            ChatInboxPayload.decode('${row['ciphertext'] ?? ''}');
        repo.addMessage(ChatMessage(
          id: _uuid.v4(),
          clientMessageId: clientId,
          contactId: senderId,
          direction: ChatMessageDirection.incoming,
          text: await _e2eePlain(senderId, incomingPayload.text),
          status: ChatMessageStatus.delivered,
          type: ChatMessageType.text,
          replyToClientMessageId: incomingPayload.replyToClientMessageId,
          replyToPreview: incomingPayload.replyToPreview,
          createdAt:
              DateTime.tryParse('${row['created_at']}') ?? DateTime.now(),
        ));
        if (messageId.isNotEmpty) await inbox.markRead(messageId);
        added++;
      }
      return added;
    } catch (_) {
      // Personal inbox SQL may not be applied or the network is down; the
      // shared transport still works.
      return 0;
    }
  }

  Future<int> _pollIncomingImpl() async {
    if (!ChatSettings.isConfigured) return 0;
    final token = await auth.ensureFreshToken();
    if (token == null) return 0;
    // Аккаунт открыт на другом устройстве — очередь не трогаем, чтобы не «съесть» чужие сообщения.
    if (!await auth.isActiveDevice()) return 0;
    final client = clientFactory();
    try {
      final res = await client.get(
        Uri.parse(
            '${ChatSettings.url}/rest/v1/chat_messages?recipient_id=eq.${auth.userId}&select=*'),
        headers: {
          'apikey': ChatSettings.anonKey,
          'Authorization': 'Bearer $token'
        },
      ).timeout(_timeout);
      if (res.statusCode >= 400) return 0;
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is! List || decoded.isEmpty) return 0;

      var added = 0;
      final doneIds = <String>[];
      // Добавление контакта — однонаправленное (кто добавил по коду/из
      // общего чата, у того он и есть). Без этого входящее от ещё не
      // добавленного отправителя сохранялось бы локально, но переписку
      // было бы негде увидеть — в списке контактов такого отправителя
      // просто нет. Поэтому первое сообщение от незнакомца заводит его
      // в контакты автоматически, как "запрос на переписку" в обычных
      // мессенджерах — если только пользователь не включил режим
      // "только по заявке" (см. ниже).
      final knownContacts = repo.listContacts().map((c) => c.id).toSet();
      // Не друзья ещё в этом опросе — их строки оставляем на сервере
      // нетронутыми (не скачиваем, не удаляем), пока заявку не примут;
      // без этого кэша каждое их сообщение слало бы отдельный запрос
      // статуса заявки на каждый цикл опроса.
      final notYetFriends = <String>{};
      final friendsOnly = auth.privacyMode == 'friends_only';
      var groupsSynced = false;
      for (final row in decoded) {
        if (row is! Map) continue;
        final senderId = '${row['sender_id']}';
        final rawType = '${row['msg_type']}';
        // Сообщение группы живёт в диалоге группы, а не в личке с автором.
        final groupId = row['group_id'] as String?;
        final threadId = groupId ?? senderId;

        if (groupId != null) {
          if (!knownContacts.contains(groupId) && !groupsSynced) {
            groupsSynced = true;
            await syncGroups();
            knownContacts.addAll(repo.listContacts().map((c) => c.id));
          }
          if (!knownContacts.contains(groupId))
            continue; // группа ещё не видна — в следующий раз
        } else if (notYetFriends.contains(senderId)) {
          continue;
        } else if (!knownContacts.contains(senderId)) {
          if (friendsOnly &&
              await auth.friendStatusWith(senderId) != 'accepted') {
            notYetFriends.add(senderId);
            continue;
          }
          final profile = (await auth.resolveProfiles([senderId]))[senderId];
          repo.addContact(ChatContact(
            id: senderId,
            nickname: profile?.nickname ?? '—',
            chatCode: '',
            avatarBase64: profile?.avatarBase64,
            about: profile?.about ?? '',
            addedAt: DateTime.now(),
          ));
          knownContacts.add(senderId);
        }

        // edit/delete — сигналы к уже полученной строке, не новые
        // сообщения: применяем и чистим транзитную строку, минуя
        // обычную дедупликацию по client_message_id (у сигнала он свой).
        if (rawType == 'edit') {
          final target =
              repo.byClientId(threadId, '${row['edit_of_client_message_id']}');
          if (target != null)
            repo.updateText(target.id, '${row['text'] ?? ''}');
          added++; // экран открытой ветки должен перерисоваться
          doneIds.add('${row['id']}');
          continue;
        }
        if (rawType == 'reaction') {
          final text = '${row['text'] ?? ''}';
          repo.setReaction('${row['edit_of_client_message_id']}', senderId,
              text == '-' || text.isEmpty || text.length > 16 ? null : text);
          added++;
          doneIds.add('${row['id']}');
          continue;
        }
        if (rawType == 'delete') {
          final target = repo.byClientId(
              threadId, '${row['delete_of_client_message_id']}');
          if (target != null) repo.deleteMessage(target.id);
          added++;
          doneIds.add('${row['id']}');
          continue;
        }
        if (rawType == 'read') {
          try {
            final ids = (jsonDecode('${row['text']}') as List)
                .map((e) => '$e')
                .toList();
            repo.markPeerRead(threadId, ids);
            // ponytail: перерисовать открытую ветку, иначе галочка «прочитано»
            // не появится, пока не придёт ещё одно обычное сообщение.
            added++;
          } catch (_) {}
          doneIds.add('${row['id']}');
          continue;
        }
        if (rawType == 'call_ack') {
          final target =
              repo.byClientId(threadId, '${row['ack_of_client_message_id']}');
          if (target != null) repo.updateCallStatus(target.id, 'acknowledged');
          added++;
          doneIds.add('${row['id']}');
          continue;
        }
        if (rawType == 'call_cancel') {
          final target = repo.byClientId(
              threadId, '${row['cancel_of_client_message_id']}');
          if (target != null) repo.updateCallStatus(target.id, 'cancelled');
          added++;
          doneIds.add('${row['id']}');
          continue;
        }

        final clientId = '${row['client_message_id']}';
        final type = ChatMessageType.values.firstWhere(
          (t) => t.name == rawType,
          orElse: () => ChatMessageType.text,
        );
        final path = row['attachment_path'] as String?;
        // drive_file_id — большое вложение: строка приезжает сразу, а
        // сам файл получатель скачивает позже вручную (кнопка
        // "Скачать" в чате, см. `downloadLargeAttachment`) — тянуть
        // гигабайты прямо тут, при обычном опросе, нельзя.
        final driveFileId = row['drive_file_id'] as String?;
        if (repo.existsByClientId(clientId)) {
          // Сообщение уже в истории. Если у него вложение ещё не скачалось
          // (раньше осталась заглушка «Загрузка…», см. ниже) — пробуем
          // забрать файл снова; серверную строку стираем только после
          // успешной загрузки, иначе вложение потеряется.
          final existing = repo.byClientId(threadId, clientId);
          final pending = existing != null &&
              path != null &&
              _attachmentTypes.contains(type) &&
              existing.attachmentBase64 == null &&
              existing.attachmentLocalPath == null;
          if (pending) {
            final bytes = await _e2eeBytes(
                threadId, await _downloadAttachment(path, token, client));
        if (_looksEncrypted(bytes)) {
          // Старое вложение зашифровано ключом, которого у нас нет (chat_id
          // до исправления) — расшифровать нельзя. Не держим «Загрузка…»
          // вечно: помечаем ошибкой и убираем серверную строку, чтобы
          // сообщение не возвращалось после удаления.
          repo.updateStatus(existing.id, ChatMessageStatus.error);
          doneIds.add('${row['id']}');
          continue;
        }
            final expected = (row['attachment_size'] as num?)?.toInt();
            if (bytes != null &&
                (expected == null ||
                    expected <= 0 ||
                    bytes.length == expected)) {
              final verdict = AttachmentGuard.check(Uint8List.fromList(bytes),
                  '${row['attachment_name'] ?? 'file'}');
              if (verdict.ok) {
                repo.updateAttachmentBase64(existing.id, base64Encode(bytes));
                if (groupId == null)
                  await _deleteAttachment(path, token, client);
                added++; // заглушка в чате станет обычным вложением
              }
              doneIds.add('${row['id']}');
            }
            // не скачалось или не целиком — строка остаётся на сервере,
            // попробуем в следующий опрос
            continue;
          }
          doneIds.add(
              '${row['id']}'); // уже приняли раньше, просто дочистим строку
          continue;
        }

        String? attachmentBase64;
        String? blockedNote;
        if (type != ChatMessageType.text && path != null) {
          final bytes = await _e2eeBytes(
              threadId, await _downloadAttachment(path, token, client));
        if (_looksEncrypted(bytes)) {
          doneIds.add('${row['id']}');
          continue;
        }
          // Файл пришёл не целиком (оборвалась загрузка отправителя или
          // скачивание) — не принимаем «пустое» вложение.
          final expected = (row['attachment_size'] as num?)?.toInt();
          if (bytes == null ||
              (expected != null && expected > 0 && bytes.length != expected)) {
            // Не теряем сообщение: кладём в чат заглушку с метаданными
            // («Загрузка…»), а серверную строку оставляем нетронутой —
            // в следующий опрос файл догрузится сам и заглушка станет
            // обычным вложением (отзыв 34: «видно в пуше, а в чате нет»).
            repo.addMessage(ChatMessage(
              id: _uuid.v4(),
              clientMessageId: clientId,
              contactId: threadId,
              senderId: groupId == null ? null : senderId,
              direction: ChatMessageDirection.incoming,
              status: ChatMessageStatus.delivered,
              type: type,
              text: await _e2eePlain(threadId, row['text'] as String?),
              attachmentName: row['attachment_name'] as String?,
              attachmentMime: row['attachment_mime'] as String?,
              attachmentSize: expected,
              replyToClientMessageId:
                  row['reply_to_client_message_id'] as String?,
              replyToPreview: row['reply_to_preview'] as String?,
              downloadAllowed: row['download_allowed'] == null ||
                  row['download_allowed'] == true,
              createdAt:
                  DateTime.tryParse('${row['created_at']}') ?? DateTime.now(),
            ));
            added++;
            continue; // строка НЕ в doneIds — догрузим в следующий опрос
          }
          // Защитный фильтр: опасный файл не сохраняем, вместо него — пометка.
          final verdict = AttachmentGuard.check(
              Uint8List.fromList(bytes), '${row['attachment_name'] ?? 'file'}');
          if (!verdict.ok) {
            blockedNote = tr('Файл «{name}» заблокирован: {reason}', {
              'name': row['attachment_name'] ?? 'file',
              'reason': verdict.reason
            });
          } else {
            attachmentBase64 = base64Encode(bytes);
          }
          // ponytail: файл группы нужен всем участникам — не удаляем его после
          // первого получателя; чистка хранилища по сроку — когда начнёт копиться.
          if (groupId == null) await _deleteAttachment(path, token, client);
        }
        // Пока качалось вложение, ту же строку мог принять параллельный опрос
        // (общий, открытый чат, push) — второй раз не сохраняем.
        if (repo.existsByClientId(clientId)) {
          doneIds.add('${row['id']}');
          continue;
        }

        repo.addMessage(ChatMessage(
          id: _uuid.v4(),
          clientMessageId: clientId,
          contactId: threadId,
          senderId: groupId == null ? null : senderId,
          direction: ChatMessageDirection.incoming,
          text: blockedNote != null
              ? '⚠️ $blockedNote'
              : await _e2eePlain(threadId, row['text'] as String?),
          status: ChatMessageStatus.delivered,
          type: blockedNote == null ? type : ChatMessageType.text,
          attachmentBase64: attachmentBase64,
          attachmentName:
              blockedNote == null ? row['attachment_name'] as String? : null,
          attachmentMime:
              blockedNote == null ? row['attachment_mime'] as String? : null,
          attachmentSize: blockedNote == null
              ? (row['attachment_size'] as num?)?.toInt()
              : null,
          driveFileId: driveFileId,
          replyToClientMessageId: row['reply_to_client_message_id'] as String?,
          replyToPreview: row['reply_to_preview'] as String?,
          downloadAllowed: row['download_allowed'] == null ||
              row['download_allowed'] == true,
          createdAt:
              DateTime.tryParse('${row['created_at']}') ?? DateTime.now(),
        ));
        added++;
        doneIds.add('${row['id']}');
      }
      if (doneIds.isNotEmpty) await _deleteMessages(doneIds, token, client);
      return added;
    } catch (_) {
      return 0;
    } finally {
      client.close();
    }
  }

  /// Сообщает собеседнику, что его сообщения прочитаны (личный чат; в
  /// группах отметки не шлём — это N сообщений на каждое прочтение).
  Future<void> reportRead(String contactId) async {
    final contact = repo.contactById(contactId);
    if (contact == null || contact.isGroup || !ChatSettings.isConfigured)
      return;
    final ids = repo.unreportedRead(contactId);
    if (ids.isEmpty) return;
    // Мгновенно, пока собеседник в сети — не дожидаясь его следующего опроса
    // базы; база всё равно идёт следом, это только ускорение.
    final l = live;
    if (l != null && l.contactId == contactId) l.sendReadReceipt(ids);
    final token = await auth.ensureFreshToken();
    if (token == null) return;
    final client = clientFactory();
    try {
      final res = await client
          .post(
            Uri.parse('${ChatSettings.url}/rest/v1/chat_messages'),
            headers: {
              'apikey': ChatSettings.anonKey,
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
              'Prefer': 'return=minimal',
            },
            body: jsonEncode({
              'client_message_id': _uuid.v4(),
              'sender_id': auth.userId,
              'recipient_id': contactId,
              'msg_type': 'read',
              'text': jsonEncode(ids),
            }),
          )
          .timeout(_timeout);
      // Сервер без типа 'read' (SQL не обновлён) ответит 400 — попробуем позже.
      if (res.statusCode < 300) repo.markReadReported(contactId, ids);
    } catch (_) {
    } finally {
      client.close();
    }
  }

  /// Мои группы с сервера → строки `chat_contacts` (kind = 'group'). Группы,
  /// из которых меня убрали, остаются локально с историей, но писать туда
  /// уже нельзя (сервер отклонит).
  Future<void> syncGroups() async {
    final groups = await auth.myGroups();
    for (final g in groups) {
      final existing = repo.contactById(g.id);
      repo.addContact(ChatContact(
        id: g.id,
        nickname: g.nickname,
        chatCode: '',
        avatarBase64: g.avatarBase64,
        about: g.about,
        addedAt: existing?.addedAt ?? DateTime.now(),
        isGroup: true,
        members: g.members,
        color: g.color,
      ));
    }
  }

  Future<Uint8List?> _downloadAttachment(
      String path, String token, http.Client client) async {
    try {
      final res = await client.get(
        Uri.parse('${ChatSettings.url}/storage/v1/object/chat-media/$path'),
        headers: {
          'apikey': ChatSettings.anonKey,
          'Authorization': 'Bearer $token'
        },
      ).timeout(_timeout);
      return res.statusCode == 200 ? res.bodyBytes : null;
    } catch (_) {
      return null;
    }
  }

  /// Объект в Storage надо стереть, пока строка `chat_messages` ещё
  /// существует — политика удаления (`chat_media_delete` в
  /// `sql/chat-schema.sql`) разрешает это только по ссылающейся строке.
  Future<void> _deleteAttachment(
      String path, String token, http.Client client) async {
    try {
      await client.delete(
        Uri.parse('${ChatSettings.url}/storage/v1/object/chat-media/$path'),
        headers: {
          'apikey': ChatSettings.anonKey,
          'Authorization': 'Bearer $token'
        },
      ).timeout(_timeout);
    } catch (_) {
      // Не страшно: осиротевший объект без строки никто больше не
      // скачает (политика на select/delete требует существующую
      // ссылающуюся строку), можно почистить вручную позже.
    }
  }

  Future<void> _deleteMessages(
      List<String> ids, String token, http.Client client) async {
    final filter = ids.map((id) => '"$id"').join(',');
    await client.delete(
      Uri.parse('${ChatSettings.url}/rest/v1/chat_messages?id=in.($filter)'),
      headers: {
        'apikey': ChatSettings.anonKey,
        'Authorization': 'Bearer $token'
      },
    ).timeout(_timeout);
  }

  /// 23503 — получателя нет на сервере: контакт остался со старого сервера
  /// мессенджера, а собеседник ещё не открывал обновлённое приложение.
  static String _sendError(int status, String body) => body.contains('23503')
      ? tr(
          'Собеседник ещё не заходил в обновлённый мессенджер. Как только он откроет приложение, контакт обновится сам.')
      : tr('Сервер ответил {status}: {body}', {'status': status, 'body': body});
}

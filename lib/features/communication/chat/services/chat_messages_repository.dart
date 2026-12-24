import 'package:flutter/foundation.dart';

import '../../../../models/chat_contact.dart';
import '../../../../models/chat_message.dart';
import '../../../../services/local_db_service.dart';

/// Локальное хранилище чата — контакты и история переписки живут ТОЛЬКО
/// на устройстве (см. `chat_settings.dart`), сервер лишь передаёт
/// сообщения транзитом.
class ChatMessagesRepository {
  /// Сколько всего непрочитанных входящих — для значка на вкладке мессенджера.
  static final totalUnread = ValueNotifier<int>(0);

  /// Версия истории: инкрементируется при любом изменении сообщений
  /// (добавление, статус, появление вложения, реакция и т.п.). Статическая —
  /// чтобы разные экземпляры репозитория (экран чата, фоновый опрос,
  /// backup) делили одно уведомление: открытый экран слушает его и
  /// перерисовывает ленту сам, без перезахода (отзыв 34).
  static final historyVersion = ValueNotifier<int>(0);

  /// Заметить изменение истории — зовётся из каждого мутирующего метода.
  static void _touch() => historyVersion.value = historyVersion.value + 1;

  final LocalDbService db;
  ChatMessagesRepository(this.db);

  /// Сколько сообщений в локальной истории — чтобы отличить настоящие новые
  /// сообщения от служебных сигналов (прочитано, реакция, правка).
  int messageCount() => db.db.select('SELECT COUNT(*) AS n FROM chat_local_messages').first['n'] as int;

  List<ChatContact> listContacts() {
    final rows = db.db.select('SELECT * FROM chat_contacts ORDER BY nickname');
    return rows.map(ChatContact.fromRow).toList();
  }

  /// Для перехода в нужную переписку по тапу на push-уведомление (см.
  /// `PushService`/`main.dart`) — там известен только id отправителя.
  ChatContact? contactById(String id) {
    final rows = db.db.select('SELECT * FROM chat_contacts WHERE id = ?', [id]);
    return rows.isEmpty ? null : ChatContact.fromRow(rows.first);
  }

  void addContact(ChatContact c) {
    db.db.execute(
      'INSERT INTO chat_contacts (id, nickname, chat_code, avatar_base64, about, kind, group_json) '
      'VALUES (?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET nickname = excluded.nickname, chat_code = excluded.chat_code, '
      'avatar_base64 = excluded.avatar_base64, about = excluded.about, kind = excluded.kind, '
      'group_json = excluded.group_json',
      [
        c.id,
        c.realNickname,
        c.chatCode,
        c.avatarBase64,
        c.about,
        c.isGroup ? 'group' : 'person',
        c.isGroup ? c.groupJson : null
      ],
    );
  }

  /// Своё имя контакта: видно только на этом устройстве, сервер не затрагивается; пусто - вернуть настоящее.
  void setAlias(String id, String alias) =>
      db.db.execute('UPDATE chat_contacts SET alias = ? WHERE id = ?', [alias.trim(), id]);

  /// Собеседник получил новый id (переезд сервера мессенджера) — переносим
  /// контакт и всю переписку на него.
  void moveContact(String oldId, String newId) {
    db.db.execute(
        'INSERT OR IGNORE INTO chat_contacts (id, nickname, chat_code, avatar_base64, about, kind, group_json, added_at) '
        'SELECT ?, nickname, chat_code, avatar_base64, about, kind, group_json, added_at FROM chat_contacts WHERE id = ?',
        [newId, oldId]);
    db.db.execute(
        'UPDATE chat_local_messages SET contact_id = ? WHERE contact_id = ?',
        [newId, oldId]);
    db.db.execute('DELETE FROM chat_contacts WHERE id = ?', [oldId]);
  }

  static bool _timesNormalized = false;

  /// Один раз: старые записи с местным временем без пояса → UTC.
  void _normalizeTimes() {
    if (_timesNormalized) return;
    _timesNormalized = true;
    final rows = db.db.select(
        "SELECT id, created_at FROM chat_local_messages WHERE created_at NOT LIKE '%Z' AND created_at NOT LIKE '%+%'");
    for (final r in rows) {
      final t = DateTime.tryParse('${r['created_at']}');
      if (t == null) continue;
      db.db.execute(
          'UPDATE chat_local_messages SET created_at = ? WHERE id = ?',
          [t.toUtc().toIso8601String(), r['id']]);
    }
  }

  /// Удалить чат целиком: сообщения и сам контакт (чёрный список).
  void deleteChat(String id) {
    db.db.execute('DELETE FROM chat_local_messages WHERE contact_id = ?', [id]);
    db.db.execute('DELETE FROM chat_contacts WHERE id = ?', [id]);
    refreshTotalUnread();
  }

  void deleteContact(String id) {
    db.db.execute('DELETE FROM chat_contacts WHERE id = ?', [id]);
  }

  /// [reuseFrom] — прошлый список этого же диалога: тело вложения (мегабайты у фото)
  /// берётся оттуда по id, а не читается из БД заново на каждую отправку/приход.
  List<ChatMessage> forContact(String contactId, {List<ChatMessage>? reuseFrom}) {
    _normalizeTimes();
    if (reuseFrom == null) {
      final rows = db.db.select(
        'SELECT * FROM chat_local_messages WHERE contact_id = ? ORDER BY created_at',
        [contactId],
      );
      return rows.map(ChatMessage.fromRow).toList();
    }
    final known = {for (final m in reuseFrom) if (m.attachmentBase64 != null) m.id: m.attachmentBase64};
    final rows = db.db.select(
      'SELECT id, client_message_id, contact_id, direction, text, status, msg_type, '
      'NULL AS attachment_base64, attachment_name, attachment_mime, attachment_size, drive_file_id, attachment_local_path, '
      'edited, reply_to_client_message_id, reply_to_preview, seen, download_allowed, call_status, sender_id, peer_read, created_at, '
      '(attachment_base64 IS NOT NULL) AS has_blob '
      'FROM chat_local_messages WHERE contact_id = ? ORDER BY created_at',
      [contactId],
    );
    return [
      for (final r in rows)
        () {
          final m = ChatMessage.fromRow(r);
          if (r['has_blob'] != 1) return m;
          var blob = known[m.id];
          blob ??= db.db
              .select('SELECT attachment_base64 AS b FROM chat_local_messages WHERE id = ?', [m.id])
              .firstOrNull?['b'] as String?;
          return blob == null ? m : m.copyWith(attachmentBase64: blob);
        }(),
    ];
  }

  /// Последнее сообщение переписки — для превью в списке контактов.
  ChatMessage? lastForContact(String contactId) {
    _normalizeTimes();
    final rows = db.db.select(
      // Без attachment_base64: для превью в списке он не нужен, а у
      // сообщения-фото это мегабайты, читаемые на КАЖДОЙ перерисовке по
      // каждому контакту (мессенджер «висел» и плохо переключался).
      'SELECT id, client_message_id, contact_id, direction, text, status, msg_type, '
      'NULL AS attachment_base64, attachment_name, attachment_mime, attachment_size, drive_file_id, attachment_local_path, '
      'edited, reply_to_client_message_id, reply_to_preview, seen, download_allowed, call_status, sender_id, peer_read, created_at '
      'FROM chat_local_messages WHERE contact_id = ? ORDER BY created_at DESC LIMIT 1',
      [contactId],
    );
    return rows.isEmpty ? null : ChatMessage.fromRow(rows.first);
  }

  void addMessage(ChatMessage m) {
    db.db.execute(
      'INSERT INTO chat_local_messages '
      '(id, client_message_id, contact_id, direction, text, status, msg_type, '
      'attachment_base64, attachment_name, attachment_mime, attachment_size, '
      'drive_file_id, attachment_local_path, '
      'reply_to_client_message_id, reply_to_preview, download_allowed, sender_id, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        m.id,
        m.clientMessageId,
        m.contactId,
        m.direction.name,
        m.text,
        m.status.name,
        m.type.name,
        m.attachmentBase64,
        m.attachmentName,
        m.attachmentMime,
        m.attachmentSize,
        m.driveFileId,
        m.attachmentLocalPath,
        m.replyToClientMessageId,
        m.replyToPreview,
        m.downloadAllowed ? 1 : 0,
        m.senderId,
        m.createdAt.toUtc().toIso8601String(),
      ],
    );
    if (m.direction == ChatMessageDirection.incoming) refreshTotalUnread();
    _touch();
  }

  void updateStatus(String id, ChatMessageStatus status) {
    db.db.execute('UPDATE chat_local_messages SET status = ? WHERE id = ?',
        [status.name, id]);
    _touch();
  }

  /// После успешной загрузки большого вложения на Drive — записать
  /// выданный id файла (см. `ChatSyncService.retryLargeAttachment`).
  void updateDriveFileId(String id, String driveFileId) {
    db.db.execute(
        'UPDATE chat_local_messages SET drive_file_id = ? WHERE id = ?',
        [driveFileId, id]);
    _touch();
  }

  /// После скачивания большого вложения получателем — путь к файлу НА
  /// УСТРОЙСТВЕ (см. `ChatSyncService.downloadLargeAttachment`).
  void updateAttachmentLocalPath(String id, String path) {
    db.db.execute(
        'UPDATE chat_local_messages SET attachment_local_path = ? WHERE id = ?',
        [path, id]);
    _touch();
  }

  /// После успешного доигрыша вложения, которое раньше не скачалось
  /// (сообщение уже висит в чате заглушкой — см. `pollIncoming`).
  void updateAttachmentBase64(String id, String base64) {
    db.db.execute(
        'UPDATE chat_local_messages SET attachment_base64 = ? WHERE id = ?',
        [base64, id]);
    _touch();
  }

  /// "Иду"/отмена вызова (см. `ChatSyncService.acknowledgeCall`/`cancelCall`) —
  /// правит уже существующую `call`-строку, ту же самую и у отправителя,
  /// и (через сигнал) у получателя.
  void updateCallStatus(String id, String status) {
    db.db.execute('UPDATE chat_local_messages SET call_status = ? WHERE id = ?',
        [status, id]);
    _touch();
  }

  /// Находит локальное сообщение этой переписки по `client_message_id` —
  /// нужно, чтобы применить входящий edit/delete-сигнал (см.
  /// `ChatSyncService.pollIncoming`) к уже сохранённой строке.
  ChatMessage? byClientId(String contactId, String clientMessageId) {
    final rows = db.db.select(
      'SELECT * FROM chat_local_messages WHERE contact_id = ? AND client_message_id = ? LIMIT 1',
      [contactId, clientMessageId],
    );
    return rows.isEmpty ? null : ChatMessage.fromRow(rows.first);
  }

  /// Правка текста задним числом — своя (сразу после отправки edit-
  /// сигнала) или пришедшая от собеседника.
  void updateText(String id, String text) {
    db.db.execute(
        'UPDATE chat_local_messages SET text = ?, edited = 1 WHERE id = ?',
        [text, id]);
    _touch();
  }

  void deleteMessage(String id) {
    db.db.execute('DELETE FROM chat_local_messages WHERE id = ?', [id]);
    refreshTotalUnread();
    _touch();
  }

  /// Ставит реакцию человека на сообщение; [emoji] == null — снять.
  void setReaction(String clientMessageId, String userId, String? emoji) {
    if (emoji == null || emoji.isEmpty) {
      db.db.execute('DELETE FROM chat_reactions WHERE client_message_id = ? AND user_id = ?',
          [clientMessageId, userId]);
    } else {
      db.db.execute(
          'INSERT INTO chat_reactions (client_message_id, user_id, emoji) VALUES (?, ?, ?) '
          'ON CONFLICT(client_message_id, user_id) DO UPDATE SET emoji = excluded.emoji',
          [clientMessageId, userId, emoji]);
    }
    _touch();
  }

  /// Сообщения диалога, вложение которых уже сохранено в папку Nexus.
  Set<String> savedFor(String contactId) => {
        for (final r in db.db.select(
            'SELECT s.client_message_id AS id FROM chat_saved_attachments s '
            'JOIN chat_local_messages m ON m.client_message_id = s.client_message_id WHERE m.contact_id = ?',
            [contactId]))
          r['id'] as String
      };

  void markSaved(String clientMessageId) {
    db.db.execute(
        'INSERT OR IGNORE INTO chat_saved_attachments (client_message_id) VALUES (?)',
        [clientMessageId]);
    _touch();
  }

  /// Реакции сообщений диалога: client_message_id -> (user_id -> emoji).
  Map<String, Map<String, String>> reactionsForContact(String contactId) {
    final rows = db.db.select(
        'SELECT r.client_message_id AS m, r.user_id AS u, r.emoji AS e FROM chat_reactions r '
        'JOIN chat_local_messages x ON x.client_message_id = r.client_message_id WHERE x.contact_id = ?',
        [contactId]);
    final out = <String, Map<String, String>>{};
    for (final r in rows) {
      (out[r['m'] as String] ??= {})[r['u'] as String] = r['e'] as String;
    }
    return out;
  }

  /// Пересчитывает [totalUnread]; зовётся после любого изменения сообщений.
  void refreshTotalUnread() {
    final rows = db.db.select(
        "SELECT COUNT(*) AS n FROM chat_local_messages WHERE direction = 'incoming' AND seen = 0");
    totalUnread.value = rows.isEmpty ? 0 : (rows.first['n'] as int);
  }

  /// Сколько непрочитанных входящих у контакта — бейдж в списке.
  int unreadCount(String contactId) {
    final rows = db.db.select(
      "SELECT COUNT(*) AS n FROM chat_local_messages WHERE contact_id = ? AND direction = 'incoming' AND seen = 0",
      [contactId],
    );
    return rows.isEmpty ? 0 : (rows.first['n'] as int);
  }

  /// Открыли ветку с контактом — все его входящие считаются прочитанными
  /// (сервер к этому моменту уже ничего не хранит, это чисто локальная
  /// отметка).
  void markThreadSeen(String contactId) {
    db.db.execute(
      "UPDATE chat_local_messages SET seen = 1 WHERE contact_id = ? AND direction = 'incoming' AND seen = 0",
      [contactId],
    );
    refreshTotalUnread();
  }

  /// Прочитанные входящие, о которых собеседник ещё не знает.
  List<String> unreportedRead(String contactId) => [
        for (final r in db.db.select(
          "SELECT client_message_id FROM chat_local_messages WHERE contact_id = ? AND direction = 'incoming' "
          'AND seen = 1 AND read_reported = 0 ORDER BY created_at DESC LIMIT 200',
          [contactId],
        ))
          r['client_message_id'] as String,
      ];

  void markReadReported(String contactId, List<String> clientIds) {
    for (final id in clientIds) {
      db.db.execute(
        'UPDATE chat_local_messages SET read_reported = 1 WHERE contact_id = ? AND client_message_id = ?',
        [contactId, id],
      );
    }
  }

  /// Собеседник прочитал мои сообщения.
  void markPeerRead(String contactId, List<String> clientIds) {
    for (final id in clientIds) {
      db.db.execute(
        "UPDATE chat_local_messages SET peer_read = 1 WHERE contact_id = ? AND direction = 'outgoing' AND client_message_id = ?",
        [contactId, id],
      );
    }
    if (clientIds.isNotEmpty) _touch();
  }

  bool existsByClientId(String clientMessageId) {
    final rows = db.db.select(
      'SELECT 1 FROM chat_local_messages WHERE client_message_id = ? LIMIT 1',
      [clientMessageId],
    );
    return rows.isNotEmpty;
  }
}

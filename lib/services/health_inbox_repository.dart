import 'dart:convert';

import '../models/health_inbox.dart';
import 'local_db_service.dart';

/// Инбокс «бардака»: заметки и предложения разбора. Ничего не применяется
/// само — только по решению пользователя.
class HealthInboxRepository {
  final LocalDbService db;
  const HealthInboxRepository(this.db);

  List<InboxNote> notes({int limit = 100}) {
    final rows = db.db.select(
      'SELECT * FROM health_inbox ORDER BY pinned DESC, created_at DESC LIMIT ?',
      [limit],
    );
    return [
      for (final r in rows) InboxNote.fromMap(Map<String, Object?>.from(r))
    ];
  }

  void saveNote(InboxNote note) => db.db.execute(
        'INSERT INTO health_inbox '
        '(id, created_at, source, raw_text, status, error, file_path, kind, space, transcript, pinned, audio_ms, wave, files_json) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(id) DO UPDATE SET status = excluded.status, '
        'error = excluded.error, raw_text = excluded.raw_text, '
        'file_path = excluded.file_path, kind = excluded.kind, '
        'space = excluded.space, transcript = excluded.transcript, '
        'pinned = excluded.pinned, audio_ms = excluded.audio_ms, '
        'wave = excluded.wave, files_json = excluded.files_json',
        [
          note.id,
          note.createdAt.toUtc().toIso8601String(),
          note.source,
          note.rawText,
          note.status,
          note.error,
          note.filePath,
          note.kind,
          note.space,
          note.transcript,
          note.pinned ? 1 : 0,
          note.audioMs,
          note.wave,
          note.extraFiles.isEmpty ? '' : jsonEncode(note.extraFiles),
        ],
      );

  /// Закрепить запись (держится сверху списка, отзыв 13).
  void setPinned(String id, bool pinned) => db.db.execute(
      'UPDATE health_inbox SET pinned = ? WHERE id = ?',
      [pinned ? 1 : 0, id]);

  /// Сменить статус записи без перезаписи остальных полей (отзыв 22, п.13:
  /// после свайп-обновления запись, распределённая в базе, становится applied).
  void setStatus(String id, String status) => db.db
      .execute('UPDATE health_inbox SET status = ? WHERE id = ?', [status, id]);

  /// Сохранить расшифровку голоса (отзыв 13).
  void setTranscript(String id, String transcript) => db.db.execute(
      'UPDATE health_inbox SET transcript = ? WHERE id = ?', [transcript, id]);

  void deleteNote(String id) {
    db.db.execute('DELETE FROM health_inbox_suggestions WHERE inbox_id = ?',
        [id]);
    db.db.execute('DELETE FROM health_inbox WHERE id = ?', [id]);
  }

  List<InboxSuggestion> suggestions(String inboxId) {
    final rows = db.db.select(
      'SELECT * FROM health_inbox_suggestions WHERE inbox_id = ? '
      'ORDER BY confidence DESC',
      [inboxId],
    );
    return [
      for (final r in rows)
        InboxSuggestion.fromMap(Map<String, Object?>.from(r))
    ];
  }

  /// Заменяет предложения заметки результатом нового разбора.
  void replaceSuggestions(String inboxId, List<InboxSuggestion> items) {
    db.db.execute(
        'DELETE FROM health_inbox_suggestions WHERE inbox_id = ?', [inboxId]);
    for (final s in items) {
      db.db.execute(
        'INSERT INTO health_inbox_suggestions '
        '(id, inbox_id, target_type, payload_json, confidence, decision) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        [
          s.id,
          s.inboxId,
          s.targetType,
          jsonEncode(s.payload),
          s.confidence,
          s.decision,
        ],
      );
    }
  }

  void decide(String suggestionId, String decision) => db.db.execute(
        'UPDATE health_inbox_suggestions SET decision = ? WHERE id = ?',
        [decision, suggestionId],
      );
}

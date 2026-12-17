import '../../../logic/friendly_error.dart';
import '../../../services/local_db_service.dart';
import '../../../services/supabase_auth_service.dart';

/// Отзыв 23: черновик задания — идея задания как есть (текст, расшифровка
/// голоса, имя приложенного файла), которую потом собирает в готовое задание
/// ИИ в редакторе приложения или внешний ИИ (ChatGPT/Kimi) через личную базу.
class TaskDraft {
  final String id;
  final DateTime createdAt;
  final String text;
  final String transcript;
  final String filePath;
  final String fileName;
  final int audioMs;
  final String wave;
  final String status;
  final String convertedTaskId;
  final String error;

  const TaskDraft({
    required this.id,
    required this.createdAt,
    this.text = '',
    this.transcript = '',
    this.filePath = '',
    this.fileName = '',
    this.audioMs = 0,
    this.wave = '',
    this.status = 'new',
    this.convertedTaskId = '',
    this.error = '',
  });

  bool get converted => status == 'converted';

  /// Что показать в списке черновиков.
  String get displayText {
    final t = text.trim();
    if (t.isNotEmpty) return t;
    final tr = transcript.trim();
    if (tr.isNotEmpty) return tr;
    if (fileName.isNotEmpty) return fileName;
    if (audioMs > 0) return 'Голосовая заметка';
    return 'Черновик';
  }

  /// Текст для редактора задания / встроенного ИИ: описание + расшифровка
  /// голоса + пометка о приложенном файле (если есть).
  String get combinedText {
    final parts = <String>[];
    final t = text.trim();
    if (t.isNotEmpty) parts.add(t);
    final tr = transcript.trim();
    if (tr.isNotEmpty && tr != t) parts.add('Расшифровка голоса: $tr');
    if (fileName.isNotEmpty) parts.add('К заданию приложен файл: $fileName');
    return parts.join('\n');
  }

  factory TaskDraft.fromMap(Map<String, Object?> m) => TaskDraft(
        id: '${m['id']}',
        createdAt:
            DateTime.tryParse('${m['created_at'] ?? ''}')?.toLocal() ??
                DateTime.now(),
        text: '${m['text'] ?? ''}',
        transcript: '${m['transcript'] ?? ''}',
        filePath: '${m['file_path'] ?? ''}',
        fileName: '${m['file_name'] ?? ''}',
        audioMs: (m['audio_ms'] as num?)?.toInt() ?? 0,
        wave: '${m['wave'] ?? ''}',
        status: '${m['status'] ?? 'new'}',
        convertedTaskId: '${m['converted_task_id'] ?? ''}',
        error: '${m['error'] ?? ''}',
      );
}

/// Локальное хранилище черновиков заданий (SQLite, таблица task_drafts).
class TaskDraftsRepository {
  final LocalDbService db;
  const TaskDraftsRepository(this.db);

  List<TaskDraft> list() {
    final rows = db.db.select(
        'SELECT * FROM task_drafts WHERE deleted_at IS NULL ORDER BY created_at DESC');
    return [
      for (final r in rows) TaskDraft.fromMap(Map<String, Object?>.from(r))
    ];
  }

  void save(TaskDraft d) {
    final now = DateTime.now().toUtc().toIso8601String();
    db.db.execute(
      'INSERT INTO task_drafts (id, created_at, text, transcript, file_path, '
      'file_name, audio_ms, wave, status, converted_task_id, error, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET text = excluded.text, '
      'transcript = excluded.transcript, file_path = excluded.file_path, '
      'file_name = excluded.file_name, audio_ms = excluded.audio_ms, '
      'wave = excluded.wave, status = excluded.status, '
      'converted_task_id = excluded.converted_task_id, error = excluded.error, '
      'updated_at = excluded.updated_at, deleted_at = NULL',
      [
        d.id,
        d.createdAt.toUtc().toIso8601String(),
        d.text,
        d.transcript,
        d.filePath,
        d.fileName,
        d.audioMs,
        d.wave,
        d.status,
        d.convertedTaskId,
        d.error,
        now,
      ],
    );
  }

  void setStatus(String id, String status,
      {String convertedTaskId = '', String error = ''}) {
    db.db.execute(
      'UPDATE task_drafts SET status = ?, converted_task_id = ?, error = ?, '
      'updated_at = ? WHERE id = ?',
      [status, convertedTaskId, error,
       DateTime.now().toUtc().toIso8601String(), id],
    );
  }

  void delete(String id) {
    final now = DateTime.now().toUtc().toIso8601String();
    db.db.execute(
        'UPDATE task_drafts SET deleted_at = ?, updated_at = ? WHERE id = ?',
        [now, now, id]);
  }
}

/// Синхронизация черновиков с личной базой (таблица task_drafts в Supabase).
/// Отправка — upsert по id (как health_inbox); загрузка — свои строки,
/// внешний ИИ мог перевести черновик в готовое задание (status='converted').
class TaskDraftsSync {
  final SupabaseAuthService auth;
  const TaskDraftsSync(this.auth);

  bool get available => auth.hasBase && auth.isSignedIn;

  Map<String, dynamic> _body(TaskDraft d) => {
        'id': d.id,
        'created_at': d.createdAt.toUtc().toIso8601String(),
        'text': d.text,
        'transcript': d.transcript,
        'file_name': d.fileName,
        'audio_ms': d.audioMs,
        'status': d.status,
        if (d.convertedTaskId.isNotEmpty) 'converted_task_id': d.convertedTaskId,
        'error': d.error,
      };

  Future<String?> push(TaskDraft d) async {
    try {
      if (!available) return null;
      await auth.rest('POST', 'task_drafts?on_conflict=id',
          body: _body(d),
          prefer: 'resolution=merge-duplicates,return=minimal');
      return null;
    } catch (e) {
      return friendlyError(e);
    }
  }

  Future<void> remove(String id) async {
    try {
      if (!available) return;
      await auth.rest('DELETE', 'task_drafts?id=eq.$id');
    } catch (_) {}
  }

  /// Забрать черновики из личной базы и слить с локальными (по id). Возвращает
  /// число добавленных/обновлённых строк.
  Future<int> pull(TaskDraftsRepository repo) async {
    try {
      if (!available) return 0;
      final rows = await auth.rest('GET',
          'task_drafts?owner_id=eq.${auth.userId}&select=*&order=created_at.desc');
      if (rows is! List) return 0;
      final local = {for (final d in repo.list()) d.id: d};
      var n = 0;
      for (final r in rows) {
        if (r is! Map) continue;
        final m = Map<String, Object?>.from(r);
        final id = '${m['id']}';
        final status = '${m['status'] ?? 'new'}';
        final conv =
            m['converted_task_id'] == null ? '' : '${m['converted_task_id']}';
        final err = '${m['error'] ?? ''}';
        final l = local[id];
        if (l == null) {
          repo.save(TaskDraft(
            id: id,
            createdAt:
                DateTime.tryParse('${m['created_at']}')?.toLocal() ??
                    DateTime.now(),
            text: '${m['text'] ?? ''}',
            transcript: '${m['transcript'] ?? ''}',
            fileName: '${m['file_name'] ?? ''}',
            audioMs: (m['audio_ms'] as num?)?.toInt() ?? 0,
            status: status,
            convertedTaskId: conv,
            error: err,
          ));
          n++;
        } else if (l.status != status ||
            l.convertedTaskId != conv ||
            l.error != err) {
          repo.setStatus(id, status, convertedTaskId: conv, error: err);
          n++;
        }
      }
      return n;
    } catch (_) {
      return 0;
    }
  }
}

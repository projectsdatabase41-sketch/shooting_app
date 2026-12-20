import 'dart:convert';

/// Заметка из «бардака»: пользователь кидает текст (голос придёт позже),
/// заметка лежит в инбоксе как есть и ничего не создаёт, пока её не разберут
/// и не подтвердят.
class InboxNote {
  final String id;
  final DateTime createdAt;
  final String source; // text | voice | file
  final String rawText;
  final String status; // new | parsed | parsed_failed | applied | discarded

  /// Локальный путь к вложению (файл остаётся на устройстве).
  final String filePath;

  /// Остальные вложения записи (отзыв 26 №14: «не могу добавить несколько
  /// фото к одной записи»). Первый файл — [filePath] (совместимость),
  /// здесь — все последующие. Хранится локальным JSON-массивом в files_json.
  final List<String> extraFiles;

  final String error;

  /// Тип записи (отзыв 13): заметка, задание, журнал, мысль, файл. ИИ может
  /// уточнить его при разборе — здесь он как подсказка для списка.
  final String kind; // note | task | log | thought | file

  static const kindTitles = <String, String>{
    'note': 'Заметка',
    'task': 'Задание',
    'log': 'Журнал',
    'thought': 'Мысль',
    'file': 'Файл',
  };

  String get kindTitle => kindTitles[kind] ?? kind;

  /// К какому пространству отнести (shooting/health/nutrition/notes/...).
  final String space;

  /// Расшифровка голоса: показываем в списке, чтобы понимать, о чём запись
  /// (отзыв 13), и чтобы ИИ не гонять аудио повторно.
  final String transcript;

  /// Закреплена: держится сверху списка (отзыв 13).
  final bool pinned;

  /// Аудио: длительность и волна (отзыв 20 — запись как в мессенджере).
  final int audioMs;
  final String wave;

  const InboxNote({
    required this.id,
    required this.createdAt,
    required this.source,
    required this.rawText,
    this.status = 'new',
    this.error = '',
    this.filePath = '',
    this.extraFiles = const [],
    this.kind = 'note',
    this.space = '',
    this.transcript = '',
    this.pinned = false,
    this.audioMs = 0,
    this.wave = '',
  });

  bool get isNew => status == 'new';
  bool get failed => status == 'parsed_failed';

  Map<String, Object?> toMap() => {
        'id': id,
        'created_at': createdAt.toUtc().toIso8601String(),
        'source': source,
        'raw_text': rawText,
        'status': status,
        'error': error,
        'file_path': filePath,
        'files_json': extraFiles.isEmpty ? '' : jsonEncode(extraFiles),
        'kind': kind,
        'space': space,
        'transcript': transcript,
        'pinned': pinned ? 1 : 0,
        'audio_ms': audioMs,
        'wave': wave,
      };

  static InboxNote fromMap(Map<String, Object?> m) => InboxNote(
        id: '${m['id']}',
        createdAt: DateTime.tryParse('${m['created_at']}')?.toLocal() ??
            DateTime.now(),
        source: '${m['source'] ?? 'text'}',
        rawText: '${m['raw_text'] ?? ''}',
        status: '${m['status'] ?? 'new'}',
        error: '${m['error'] ?? ''}',
        filePath: '${m['file_path'] ?? ''}',
        extraFiles: _parseExtraFiles(m['files_json']),
        kind: '${m['kind'] ?? 'note'}',
        space: '${m['space'] ?? ''}',
        transcript: '${m['transcript'] ?? ''}',
        pinned: (m['pinned'] as num?)?.toInt() == 1,
        audioMs: (m['audio_ms'] as num?)?.toInt() ?? 0,
        wave: '${m['wave'] ?? ''}',
      );

  static List<String> _parseExtraFiles(Object? raw) {
    final s = '${raw ?? ''}'.trim();
    if (s.isEmpty) return const [];
    try {
      final decoded = jsonDecode(s);
      if (decoded is List) {
        return [for (final e in decoded) if ('$e'.isNotEmpty) '$e'];
      }
    } catch (_) {}
    return const [];
  }

  /// Все вложения записи: первый файл + остальные (отзыв 26 №14).
  List<String> get allFiles => [
        if (filePath.isNotEmpty) filePath,
        ...extraFiles,
      ];
}

/// Предложение разбора: что ИИ нашёл в заметке и куда это положить.
/// По умолчанию ничего не создаётся — пользователь принимает или отклоняет.
class InboxSuggestion {
  final String id;
  final String inboxId;
  final String targetType; // fitness_workout | nutrition_meal | self_report | nothing
  final Map<String, Object?> payload;
  final double confidence;
  final String decision; // pending | accepted | rejected

  const InboxSuggestion({
    required this.id,
    required this.inboxId,
    required this.targetType,
    required this.payload,
    this.confidence = 0.5,
    this.decision = 'pending',
  });

  static const targetTitles = <String, String>{
    'fitness_workout': 'Тренировка',
    'nutrition_meal': 'Приём пищи',
    'self_report': 'Самочувствие',
    'nothing': 'Не относится к здоровью',
  };

  String get title => targetTitles[targetType] ?? targetType;

  /// Короткое описание для карточки подтверждения.
  String get summary {
    switch (targetType) {
      case 'fitness_workout':
        return [
          '${payload['title'] ?? ''}',
          if ((payload['sets'] as num?) != null)
            '${payload['sets']}×${payload['reps'] ?? 1}',
          if ((payload['weight_kg'] as num?) != null)
            '${payload['weight_kg']} кг',
        ].where((e) => '$e'.isNotEmpty).join(' · ');
      case 'nutrition_meal':
        return [
          '${payload['description'] ?? ''}',
          if ((payload['kcal'] as num?) != null) '${payload['kcal']} ккал',
        ].where((e) => '$e'.isNotEmpty).join(' · ');
      case 'self_report':
        return 'Оценки 1–5 по шкалам из заметки';
      default:
        return 'Заметка останется в инбоксе';
    }
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'inbox_id': inboxId,
        'target_type': targetType,
        'payload_json': jsonEncode(payload),
        'confidence': confidence,
        'decision': decision,
      };

  static InboxSuggestion fromMap(Map<String, Object?> m) {
    Map<String, Object?> payload;
    try {
      final raw = jsonDecode('${m['payload_json'] ?? '{}'}');
      payload = raw is Map ? Map<String, Object?>.from(raw) : {};
    } catch (_) {
      payload = {};
    }
    return InboxSuggestion(
      id: '${m['id']}',
      inboxId: '${m['inbox_id']}',
      targetType: '${m['target_type'] ?? 'nothing'}',
      payload: payload,
      confidence: (m['confidence'] as num?)?.toDouble() ?? 0.5,
      decision: '${m['decision'] ?? 'pending'}',
    );
  }
}

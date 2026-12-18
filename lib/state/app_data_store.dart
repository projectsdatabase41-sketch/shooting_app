import '../logic/friendly_error.dart';
import '../i18n/i18n.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../models/exercise.dart';
import '../models/series_spec.dart';
import '../models/share_grant.dart';
import '../models/target_face.dart';
import '../models/training_session.dart';
import '../models/shot.dart';
import '../services/local_db_service.dart';
import '../services/supabase_auth_service.dart';
import '../services/supabase_service.dart';

enum WorkMode { athlete, coach }

/// Общее хранилище упражнений и тренировок на устройстве. Приложение
/// стартует полностью пустым — ни демо-тренировок, ни готовых
/// упражнений (раздел 10 ТЗ).
class AppDataStore extends ChangeNotifier {
  final LocalDbService db;
  static const _uuid = Uuid();

  AppDataStore(this.db);

  bool isAthlete = true;
  bool isCoach = true;
  WorkMode _workMode = WorkMode.athlete;

  /// Контекст работы: «мои тренировки» или «данные подключённых
  /// спортсменов». Режима, который выбирает пользователь, больше нет —
  /// это просто модули «Тренировки» и «Спортсмены» ([isAthlete]/[isCoach]);
  /// когда включены оба, контекст определяется вкладкой, в которой человек
  /// находится (см. [setContextSilently]).
  WorkMode get workMode {
    if (!(isAthlete && isCoach)) {
      return isCoach ? WorkMode.coach : WorkMode.athlete;
    }
    return _workMode;
  }

  /// Выставляет контекст без перерисовки — вызывается при сборке экрана и
  /// выборе вкладки.
  void setContextSilently(WorkMode mode) => _workMode = mode;

  set workMode(WorkMode mode) {
    if (!(isAthlete && isCoach))
      return; // переключатель не рендерится/не действует
    _workMode = mode;
    notifyListeners();
  }

  List<Exercise> exercises = [];
  List<TrainingSession> sessions = [];
  List<ShareGrant> shareGrants = [];

  /// Сколько тренировок держать на устройстве.
  ///
  /// 0 — не держать вовсе (только облако), [keepAll] — держать всё.
  /// Промежуточные значения вводит пользователь сам.
  int storageKeepCount = 200;

  /// Значение «хранить всё». Не `null` и не −1, чтобы поле в базе
  /// оставалось обычным целым и не требовало отдельной проверки при
  /// каждом чтении.
  static const int keepAll = 1000000;

  void loadAll() {
    _loadSettings();
    _loadExercises();
    _loadSessions();
    _loadShareGrants();
    notifyListeners();
  }

  void _loadSettings() {
    final rows = db.db.select('SELECT * FROM project_settings WHERE id = 1');
    if (rows.isNotEmpty) {
      final row = rows.first;
      // Отзыв 18.12.2026 (п.10/4): режим «Я тренер» убран — по умолчанию
      // пользователь одновременно спортсмен и тренер (подключение спортсменов —
      // это доступ, а не отдельный режим). Старые флаги из базы игнорируем.
      isAthlete = true;
      isCoach = true;
      _workMode = (row['work_mode'] as String) == 'coach'
          ? WorkMode.coach
          : WorkMode.athlete;
      storageKeepCount = row['storage_keep_count'] as int;
    } else {
      db.db.execute(
        'INSERT INTO project_settings (id, is_athlete, is_coach, work_mode, storage_keep_count) '
        'VALUES (1, 1, 1, ?, 200)',
        ['athlete'],
      );
    }
  }

  void saveSettings() {
    db.db.execute(
      'UPDATE project_settings SET is_athlete = ?, is_coach = ?, work_mode = ?, storage_keep_count = ? WHERE id = 1',
      // workMode (геттер), не _workMode: при одной активной роли геттер
      // выводит режим из isAthlete/isCoach и игнорирует _workMode
      // (сеттер тоже это учитывает и молча не трогает поле) — сохраняя
      // _workMode напрямую, здесь можно было записать в колонку
      // устаревшее значение, оставшееся от прошлой роли.
      // Оба режима всегда включены (режим «Я тренер» убран).
      [1, 1, workMode.name, storageKeepCount],
    );
  }

  void _loadExercises() {
    final rows =
        db.db.select('SELECT * FROM exercises ORDER BY created_at DESC');
    exercises = rows
        .map((r) => Exercise(
              id: r['id'] as String,
              name: r['name'] as String,
              targetFaceCode: r['target_face_code'] as String,
              totalShots: r['total_shots'] as int,
              seriesSize: r['series_size'] as int,
              gender: ExerciseGender.values.firstWhere(
                (g) => g.name == r['gender'],
                orElse: () => ExerciseGender.mixed,
              ),
              deletedAt: r['deleted_at'] == null
                  ? null
                  : DateTime.tryParse('${r['deleted_at']}'),
              series: seriesFromJson(r['series']),
              calcForBots: r['calc_for_bots'] == 1,
            ))
        .toList();
  }

  /// Упражнения для выбора при создании тренировки — без удалённых.
  ///
  /// Сам список `exercises` остаётся полным: истории и ассистенту нужны
  /// названия удалённых упражнений, иначе прошлые тренировки станут
  /// безымянными — а пользователь просил их сохранить.
  List<Exercise> get activeExercises =>
      exercises.where((e) => !e.isDeleted).toList();

  /// Мягко удаляет упражнение. Тренировки не трогаются.
  /// Переименовывает упражнение (тренировки остаются привязанными к нему); уходит в облако как обычная правка.
  void renameExercise(String id, String name) {
    final n = name.trim();
    if (n.isEmpty) return;
    final now = DateTime.now().toIso8601String();
    db.db.execute('UPDATE exercises SET name = ?, code = ?, updated_at = ? WHERE id = ?', [n, n, now, id]);
    exercises = [for (final e in exercises) e.id == id ? e.copyWith(name: n) : e];
    notifyListeners();
  }

  /// Объединяет упражнения: тренировки [fromId] переходят в [toId], само [fromId] скрывается (как при обычном
  /// удалении, его можно вернуть). Возвращает, сколько тренировок перенесено.
  int mergeExercises(String fromId, String toId) {
    if (fromId == toId) return 0;
    final moved = sessions.where((s) => s.exerciseId == fromId).length;
    moveSessionsToExercise(fromId, toId);
    deleteExercise(fromId);
    return moved;
  }

  void deleteExercise(String id) {
    final now = DateTime.now();
    db.db.execute('UPDATE exercises SET deleted_at = ? WHERE id = ?',
        [now.toIso8601String(), id]);
    exercises = [
      for (final e in exercises) e.id == id ? e.copyWith(deletedAt: now) : e,
    ];
    notifyListeners();
  }

  /// Возвращает удалённое упражнение обратно в список.
  ///
  /// Нужна для «Отменить» в снекбаре: подтверждение подтверждением, а
  /// промахнуться по кнопке всё равно можно, и восстановление здесь —
  /// одна строка, в отличие от восстановления тренировки.
  void restoreExercise(String id) {
    db.db.execute('UPDATE exercises SET deleted_at = NULL WHERE id = ?', [id]);
    exercises = [
      for (final e in exercises)
        e.id == id
            ? Exercise(
                id: e.id,
                name: e.name,
                targetFaceCode: e.targetFaceCode,
                totalShots: e.totalShots,
                seriesSize: e.seriesSize,
                gender: e.gender,
                series: e.series,
              )
            : e,
    ];
    notifyListeners();
  }

  /// Удаляет тренировку — вместе с выстрелами и заметками.
  ///
  /// Пропадает из приложения СРАЗУ в обоих случаях, но физически стирается
  /// по-разному (пункт 6 списка правок):
  /// - никогда не синхронизированная — как и раньше, стирается на месте:
  ///   в облаке её всё равно никогда не было, чистить нечего;
  /// - уже уехавшая в облако — помечается `pending_delete`, а не
  ///   стирается: если стереть строку сразу, ближайший `pull()` увидит
  ///   в облаке "чужую" (для себя ещё не удалённую) тренировку и
  ///   привезёт её обратно. Настоящее стирание — `confirmSessionDeleted`,
  ///   вызывается синхронизацией после того, как облачная копия
  ///   подтверждённо удалена.
  void deleteSession(String id) {
    final session = sessions.where((s) => s.id == id).firstOrNull;
    if (session != null && session.syncedToCloud) {
      db.db.execute(
          'UPDATE training_sessions SET pending_delete = 1 WHERE id = ?', [id]);
    } else {
      confirmSessionDeleted(id);
    }
    sessions = [
      for (final s in sessions)
        if (s.id != id) s
    ];
    notifyListeners();
  }

  /// Отметить тренировку как расчётную для сложности ботов (или снять
  /// отметку). Считается только то, что спортсмен сам признал стрельбой по
  /// правилам: самодельные режимы не должны занижать ботов в финале.
  /// Отметить **упражнение** как учитываемое в расчёте сложности ботов (или
  /// снять отметку). Решение владельца 10.12: боты считаются по результатам
  /// упражнения целиком, а не по отдельным тренировкам — спортсмен помечает
  /// упражнение, которое стреляет по правилам, и самодельные режимы
  /// (отдельные упражнения) в расчёт не попадают.
  void setExerciseCalcForBots(String exerciseId, bool value) {
    db.db.execute(
        'UPDATE exercises SET calc_for_bots = ? WHERE id = ?',
        [value ? 1 : 0, exerciseId]);
    exercises = [
      for (final e in exercises)
        if (e.id == exerciseId) e.copyWith(calcForBots: value) else e
    ];
    notifyListeners();
  }

  /// Удаляет ТОЛЬКО с этого телефона — облачная копия остаётся
  /// нетронутой (пункт списка правок: "удаление двойное"). Если
  /// тренировка никогда не синхронизировалась, разницы с
  /// `deleteSession` нет — стирать в облаке всё равно нечего.
  void deleteSessionLocalOnly(String id) {
    final session = sessions.where((s) => s.id == id).firstOrNull;
    if (session != null && session.syncedToCloud) {
      db.db.execute(
          'UPDATE training_sessions SET local_hidden = 1 WHERE id = ?', [id]);
    } else {
      confirmSessionDeleted(id);
    }
    sessions = [
      for (final s in sessions)
        if (s.id != id) s
    ];
    notifyListeners();
  }

  /// Стирает тромбстоун тренировки физически — вызывается сразу из
  /// `deleteSession` (никогда не синхронизированная тренировка) или из
  /// `SupabaseSyncService` после подтверждённого удаления облачной копии.
  ///
  /// Выстрелы и комментарии уезжают по внешнему ключу с `ON DELETE
  /// CASCADE`, но полагаться на это нельзя: в sqlite контроль внешних
  /// ключей по умолчанию ВЫКЛЮЧЕН, и без явного удаления в базе остались
  /// бы висячие строки.
  /// Снимает ВСЕ локальные тромбстоуны (мягко удалённые упражнения,
  /// скрытые/ожидающие удаления тренировки) и перечитывает списки из базы.
  ///
  /// Восстановление после ситуации, когда `pull()` молчит "ничего нового"
  /// (дедуп видит тромбстоун как "уже есть"), а экраны при этом пустые —
  /// пользователь попросил принудительный режим синхронизации вместо
  /// повторного разбора, как тромбстоуны вообще все проставились.
  void clearLocalTombstones() {
    db.db.execute(
        'UPDATE exercises SET deleted_at = NULL WHERE deleted_at IS NOT NULL');
    db.db.execute(
      'UPDATE training_sessions SET local_hidden = 0, pending_delete = 0 WHERE local_hidden = 1 OR pending_delete = 1',
    );
    _loadExercises();
    _loadSessions();
    notifyListeners();
  }

  /// Стирает упражнение физически — в отличие от [deleteExercise] (мягкое
  /// удаление, `deleted_at`), строку уже нечему вернуть: ни отмене в
  /// снекбаре, ни «Восстановить всё из облака» (та снимает только
  /// `deleted_at`/`local_hidden`/`pending_delete`, а здесь строки не
  /// станет вовсе). Жалоба пользователя: упражнение «невозможно удалить
  /// совсем» — мягкое удаление он путал с окончательным.
  ///
  /// Тренировки по нему НЕ трогаются (внешний ключ на exercises у
  /// training_sessions есть только в схеме — контроль внешних ключей в
  /// sqlite выключен), просто перестанут находить имя упражнения.
  /// Переносит все тренировки упражнения [fromId] на упражнение [toId] (upsertSession связь не меняет:
  /// при конфликте обновляются не все колонки) и помечает их к повторной отправке в облако.
  void moveSessionsToExercise(String fromId, String toId) {
    db.db.execute('UPDATE training_sessions SET exercise_id = ?, synced_to_cloud = 0 WHERE exercise_id = ?', [toId, fromId]);
    sessions = [
      for (final s in sessions)
        if (s.exerciseId == fromId) s.copyWith(exerciseId: toId, syncedToCloud: false) else s
    ];
    notifyListeners();
  }

  int _quality(TrainingSession s) {
    var q = 0;
    if (s.extra?['импорт_ключ'] != null) q += 10; // занесена из отчёта прибора: точные координаты и время
    if (s.shots.any((x) => x.extra?['scatt'] != null)) q += 5;
    if (exerciseForId(s.exerciseId) != null) q += 1;
    return q;
  }

  /// Та же тренировка: та же мишень, число выстрелов и сумма, начало в пределах 14 часов (занесённые раньше
  /// другим способом записи могли сместиться на часовой пояс).
  static bool sameTraining(TrainingSession a, TrainingSession b) {
    if (a.targetFaceCode != b.targetFaceCode || a.shots.length != b.shots.length || a.shots.isEmpty) return false;
    if ((a.totalScore - b.totalScore).abs() >= 0.05) return false;
    final x = a.startedAt, y = b.startedAt;
    return x != null && y != null && x.difference(y).abs().inHours <= 14;
  }

  /// Убирает пустые тренировки и дубли: из группы одинаковых остаётся лучшая (занесённая из отчёта
  /// прибора, затем с существующим упражнением), остальные удаляются — синхронно с облаком (при отправке).
  /// Возвращает число удалённых.
  int tidySessions() {
    var removed = 0;
    for (final s in [...sessions]) {
      if (s.shots.isEmpty) {
        deleteSession(s.id);
        removed++;
      }
    }
    final ordered = [...sessions]..sort((a, b) {
        final d = _quality(b) - _quality(a);
        return d != 0 ? d : a.id.compareTo(b.id);
      });
    final kept = <TrainingSession>[];
    for (final s in ordered) {
      if (kept.any((k) => sameTraining(k, s))) {
        deleteSession(s.id);
        removed++;
      } else {
        kept.add(s);
      }
    }
    return removed;
  }

  Exercise? exerciseForId(String id) => exercises.where((e) => e.id == id).firstOrNull;

  void deleteExerciseForever(String id) {
    db.db.execute('DELETE FROM exercises WHERE id = ?', [id]);
    // Без метки следующий pull() снова принёс бы этот шаблон из облака
    // (жалоба пользователя: удалённые шаблоны «постоянно импортируются»).
    final ids = foreverDeletedExerciseIds..add(id);
    db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [_foreverKey, ids.join(',')],
    );
    exercises = [
      for (final e in exercises)
        if (e.id != id) e
    ];
    notifyListeners();
  }

  static const _foreverKey = 'exercise_forever_deleted';

  /// Id упражнений, стёртых «насовсем» — pull их не возвращает.
  Set<String> get foreverDeletedExerciseIds {
    final rows = db.db
        .select('SELECT hex FROM color_prefs WHERE key = ?', [_foreverKey]);
    if (rows.isEmpty) return <String>{};
    return '${rows.first['hex']}'.split(',').where((e) => e.isNotEmpty).toSet();
  }

  void confirmSessionDeleted(String id) {
    db.db.execute('BEGIN');
    try {
      db.db.execute('DELETE FROM comments WHERE session_id = ?', [id]);
      db.db.execute('DELETE FROM shots WHERE session_id = ?', [id]);
      db.db.execute('DELETE FROM training_sessions WHERE id = ?', [id]);
      db.db.execute('COMMIT');
    } catch (_) {
      db.db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Id тренировок, помеченных на удаление, но ещё не удалённых
  /// физически — список для push: их нужно удалить в облаке, а после
  /// подтверждения — стереть локально через `confirmSessionDeleted`.
  List<String> pendingDeletionIds() {
    final rows = db.db
        .select('SELECT id FROM training_sessions WHERE pending_delete = 1');
    return [for (final r in rows) r['id'] as String];
  }

  /// Добавляет пристрелочную серию упражнению, у которого серии не описаны.
  ///
  /// Упражнения, созданные до 16.11, и упражнения из импорта начинали
  /// тренировку сразу с зачётной мишени — отзыв 17.11 12:16: «где
  /// пристрелочная мишень, почему сразу зачётные выстрелы?». Правим один раз
  /// при старте тренировки: серии записываются в упражнение, поэтому и в
  /// статистике, и в истории первая серия называется «Пристрелка».
  Exercise ensureSighting(Exercise ex) {
    if (ex.series.isNotEmpty) return ex;
    final specs = <SeriesSpec>[
      SeriesSpec(
          name: tr('Пристрелка'),
          timeLimit: const Duration(minutes: 15),
          counts: false),
      for (var i = 0;
          i < (ex.seriesSize <= 0 ? 1 : (ex.totalShots / ex.seriesSize).ceil());
          i++)
        SeriesSpec(name: tr('Серия {n}', {'n': i + 1}), shotCount: ex.seriesSize),
    ];
    final updated = ex.copyWith(series: specs);
    db.db.execute('UPDATE exercises SET series = ?, updated_at = ? WHERE id = ?',
        [seriesToJson(specs), DateTime.now().toIso8601String(), ex.id]);
    exercises = [for (final e in exercises) e.id == ex.id ? updated : e];
    notifyListeners();
    return updated;
  }

  Exercise createExercise({
    required String name,
    required String targetFaceCode,
    required int totalShots,
    required int seriesSize,
    ExerciseGender gender = ExerciseGender.mixed,
    List<SeriesSpec> series = const [],
  }) {
    // Простое упражнение без расписанных серий: первой ставим пристрелку
    // (15 минут, без зачёта), как на бланке и по правилам ISSF. Иначе
    // тренировка начиналась сразу с зачётной мишени — самая частая жалоба
    // 16.11 («создал упражнение, а мишень сразу зачётная»).
    final specs = series.isNotEmpty
        ? series
        : <SeriesSpec>[
            SeriesSpec(
                name: tr('Пристрелка'),
                timeLimit: const Duration(minutes: 15),
                counts: false),
            for (var i = 0;
                i < (seriesSize <= 0 ? 1 : (totalShots / seriesSize).ceil());
                i++)
              SeriesSpec(
                  name: tr('Серия {n}', {'n': i + 1}), shotCount: seriesSize),
          ];
    final ex = Exercise(
      id: _uuid.v4(),
      name: name,
      targetFaceCode: targetFaceCode,
      totalShots: totalShots,
      seriesSize: seriesSize,
      gender: gender,
      series: specs,
    );
    db.db.execute(
      'INSERT INTO exercises (id, code, name, target_face_code, total_shots, series_size, gender, series) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [
        ex.id,
        // Колонка code осталась в таблице и объявлена NOT NULL: убрать
        // её из sqlite можно только пересозданием таблицы, а ради
        // неиспользуемого поля это лишний риск для чужих баз. Пишем в
        // неё название — модель код больше не читает.
        ex.name,
        ex.name,
        ex.targetFaceCode,
        ex.totalShots,
        ex.seriesSize,
        ex.gender.name,
        ex.series.isEmpty ? null : seriesToJson(ex.series),
      ],
    );
    exercises = [ex, ...exercises];
    notifyListeners();
    return ex;
  }

  void _loadSessions() {
    // pending_delete = 0 — тренировки, помеченные на удаление, не
    // должны быть видны нигде в приложении, даже до того, как
    // синхронизация успеет подтвердить их удаление в облаке (пункт 6
    // списка правок). Сама строка при этом остаётся в базе — её видит
    // только sync через pendingDeletionIds().
    final sessionRows = db.db.select(
        'SELECT * FROM training_sessions WHERE pending_delete = 0 AND local_hidden = 0 ORDER BY started_at DESC');
    sessions = sessionRows.map((r) {
      final id = r['id'] as String;
      final shotRows = db.db.select(
        'SELECT * FROM shots WHERE session_id = ? AND is_trashed = 0 ORDER BY shot_number',
        [id],
      );
      final trashRows = db.db.select(
        'SELECT * FROM shots WHERE session_id = ? AND is_trashed = 1 ORDER BY shot_number',
        [id],
      );
      return TrainingSession(
        id: id,
        exerciseId: r['exercise_id'] as String,
        targetFaceCode: r['target_face_code'] as String,
        status: SessionStatus.values.firstWhere((s) => s.name == r['status']),
        startedAt: r['started_at'] == null
            ? null
            : DateTime.parse(r['started_at'] as String),
        finishedAt: r['finished_at'] == null
            ? null
            : DateTime.parse(r['finished_at'] as String),
        shots: shotRows.map(_shotFromRow).toList(),
        trash: trashRows.map(_shotFromRow).toList(),
        pauseIntervals: _pauseFromJson(r['pause_intervals']),
        syncedToCloud: r['synced_to_cloud'] == 1,
        extra: extraFromJson(r['extra']),
      );
    }).toList();
  }

  List<PauseInterval> _pauseFromJson(dynamic raw) {
    try {
      final list = raw == null ? const [] : jsonDecode('$raw') as List;
      return [
        for (final p in list)
          PauseInterval.fromJson((p as Map).cast<String, dynamic>()),
      ];
    } catch (_) {
      return const [];
    }
  }

  Shot _shotFromRow(Map<String, dynamic> r) => Shot(
        id: r['id'] as String,
        shotNumber: r['shot_number'] as int,
        seriesNo: r['series_no'] as int,
        xMm: (r['x_mm'] as num).toDouble(),
        yMm: (r['y_mm'] as num).toDouble(),
        score: (r['score'] as num).toDouble(),
        time: DateTime.parse(r['time'] as String),
        isFavorite: r['is_favorite'] == 1,
        isManuallyEdited: r['is_manually_edited'] == 1,
        counts: r['counts'] == null || r['counts'] == 1,
        extra: extraFromJson(r['extra']),
      );

  /// Полностью заменяет локальное зеркало токенов данными с сервера —
  /// сервер здесь источник истины (токен можно отозвать и с другого
  /// устройства), а не локальная база.
  void replaceShareGrants(List<ShareGrant> grants) {
    db.db.execute('DELETE FROM share_grants');
    for (final g in grants) {
      db.db.execute(
        'INSERT INTO share_grants (id, token_hash, athlete_label, created_at, revoked_at, policy, shared_tables) VALUES (?, ?, ?, ?, ?, ?, ?)',
        [
          g.id,
          g.tokenHash,
          g.athleteLabel,
          g.createdAt.toIso8601String(),
          g.revokedAt?.toIso8601String(),
          g.policy,
          g.tables.join(',')
        ],
      );
    }
    _loadShareGrants();
    notifyListeners();
  }

  void _loadShareGrants() {
    // UI спортсмена показывает только активные — не запрашиваем
    // отозванные вовсе (C.5), проще SQL без клиентской фильтрации.
    final rows =
        db.db.select('SELECT * FROM share_grants WHERE revoked_at IS NULL');
    shareGrants = rows
        .map((r) => ShareGrant(
              id: r['id'] as String,
              tokenHash: r['token_hash'] as String,
              athleteLabel: r['athlete_label'] as String? ?? '',
              createdAt: DateTime.parse(r['created_at'] as String),
              revokedAt: null,
              policy: r['policy'] as String? ?? 'basic',
              tables: [
                for (final t in '${r['shared_tables'] ?? ''}'.split(','))
                  if (t.isNotEmpty) t
              ],
            ))
        .toList();
  }

  /// Сохраняет тренировку целиком (используется TargetViewModel при
  /// завершении/уходе с экрана, а также restore из корзины и т.д.).
  /// "Тренировка-призрак" (B.6) — пустая сессия не сохраняется вовсе.
  void upsertSession(TrainingSession session) {
    if (session.shots.isEmpty && session.trash.isEmpty) {
      // "Тренировка-призрак" (B.6) — активных выстрелов нет, сессия не
      // сохраняется вовсе, даже если в корзине что-то есть.
      return;
    }
    db.db.execute('BEGIN');
    try {
      db.db.execute(
        'INSERT INTO training_sessions (id, exercise_id, target_face_code, status, started_at, finished_at, pause_intervals, synced_to_cloud, extra) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(id) DO UPDATE SET exercise_id=excluded.exercise_id, '
        'target_face_code=excluded.target_face_code, status=excluded.status, '
        'started_at=excluded.started_at, finished_at=excluded.finished_at, '
        'pause_intervals=excluded.pause_intervals, '
        'synced_to_cloud=excluded.synced_to_cloud, extra=excluded.extra',
        [
          session.id,
          session.exerciseId,
          session.targetFaceCode,
          session.status.name,
          session.startedAt?.toIso8601String(),
          session.finishedAt?.toIso8601String(),
          jsonEncode([for (final p in session.pauseIntervals) p.toJson()]),
          session.syncedToCloud ? 1 : 0,
          session.extra == null ? null : jsonEncode(session.extra),
        ],
      );
      // Точечная запись вместо DELETE + вставки всех выстрелов (аудит
      // DeepSeek): меньше окно транзакции и нет O(N) на каждый выстрел.
      final before = {
        for (final r in db.db.select(
            'SELECT id FROM shots WHERE session_id = ?', [session.id]))
          '${r['id']}'
      };
      for (final shot in session.shots) {
        _insertShot(session.id, shot, trashed: false);
      }
      for (final shot in session.trash) {
        _insertShot(session.id, shot, trashed: true);
      }
      final keep = {
        for (final s in session.shots) s.id,
        for (final s in session.trash) s.id,
      };
      for (final id in before.difference(keep)) {
        db.db.execute('DELETE FROM shots WHERE id = ?', [id]);
      }
      db.db.execute('COMMIT');
    } catch (_) {
      db.db.execute('ROLLBACK');
      rethrow;
    }
    final idx = sessions.indexWhere((s) => s.id == session.id);
    if (idx == -1) {
      sessions = [session, ...sessions];
    } else {
      sessions = [...sessions]..[idx] = session;
    }
    notifyListeners();
  }

  void _insertShot(String sessionId, Shot shot, {required bool trashed}) {
    db.db.execute(
      'INSERT OR REPLACE INTO shots (id, session_id, shot_number, series_no, x_mm, y_mm, score, time, is_favorite, is_manually_edited, is_trashed, extra, counts) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        shot.id,
        sessionId,
        shot.shotNumber,
        shot.seriesNo,
        shot.xMm,
        shot.yMm,
        shot.score,
        shot.time.toIso8601String(),
        shot.isFavorite ? 1 : 0,
        shot.isManuallyEdited ? 1 : 0,
        trashed ? 1 : 0,
        shot.extra == null ? null : jsonEncode(shot.extra),
        shot.counts ? 1 : 0,
      ],
    );
  }

  /// Лимит хранения (аудит DeepSeek): старые синхронизированные тренировки
  /// сверх [storageKeepCount] удаляются с устройства. Несинхронизированные и
  /// активные не трогаем — их потеря недопустима. Возвращает число удалённых.
  int enforceStorageLimit() {
    if (storageKeepCount >= keepAll) return 0;
    final sorted = [...sessions]
      ..sort((a, b) => (b.startedAt ?? DateTime(0))
          .compareTo(a.startedAt ?? DateTime(0)));
    var kept = 0;
    var removed = 0;
    for (final session in sorted) {
      final active = session.status == SessionStatus.running ||
          session.status == SessionStatus.paused;
      if (active || !session.syncedToCloud) {
        kept++;
        continue;
      }
      if (kept < storageKeepCount) {
        kept++;
        continue;
      }
      db.db.execute('DELETE FROM shots WHERE session_id = ?', [session.id]);
      db.db.execute(
          'DELETE FROM training_sessions WHERE id = ?', [session.id]);
      removed++;
    }
    if (removed > 0) _loadSessions();
    notifyListeners();
    return removed;
  }

  void setStorageKeepCount(int value) {
    storageKeepCount = value;
    saveSettings();
    notifyListeners();
  }

  /// Тренировка-призрак: если она уже была где-то персистентно
  /// зафиксирована (не должна была быть, но на всякий случай) — удаляет.
  void discardGhost(String sessionId) {
    db.db.execute('DELETE FROM training_sessions WHERE id = ?', [sessionId]);
    sessions.removeWhere((s) => s.id == sessionId);
  }

  TargetFace targetFaceFor(TrainingSession session) =>
      TargetFace.byCode(session.targetFaceCode);

  Exercise? exerciseFor(TrainingSession session) =>
      exercises.where((e) => e.id == session.exerciseId).firstOrNull;

  /// Просит перерисоваться без изменения данных — например, после того
  /// как `SupabaseSyncService` добавил комментарии в обход этого
  /// класса (он читает их напрямую из БД, не через кеш в памяти).
  void refreshView() => notifyListeners();

  List<TrainingSession> get unsyncedSessions => sessions
      .where((s) => !s.syncedToCloud && s.status == SessionStatus.finished)
      .toList();

  /// Помечает тренировку отправленной — после успешного push, чтобы
  /// `unsyncedSessions` не пыталась отправить её ещё раз.
  void markSessionSynced(String id) {
    db.db.execute(
        'UPDATE training_sessions SET synced_to_cloud = 1 WHERE id = ?', [id]);
    final idx = sessions.indexWhere((s) => s.id == id);
    if (idx != -1) {
      sessions = [...sessions]..[idx] =
          sessions[idx].copyWith(syncedToCloud: true);
      notifyListeners();
    }
  }

  /// Заводит упражнение, пришедшее с сервера при pull — ТОЛЬКО если его
  /// ещё нет локально по id.
  ///
  /// Принимает уже готовый `Exercise` — разбор строки конкретной
  /// облачной таблицы (её колонки чужие локальной схеме, см.
  /// `SupabaseSyncService`) остаётся целиком в мосте синхронизации;
  /// здесь только персистентность в уже существующем локальном формате.
  ///
  /// Не трогаем уже существующее: упражнение могли переименовать на
  /// этом же устройстве уже ПОСЛЕ последней отправки, и слепая
  /// перезапись стёрла бы правку, которую сервер ещё не видел.
  void upsertExerciseFromRemote(Exercise ex) {
    if (exercises.any((e) => e.id == ex.id)) return;
    db.db.execute(
      'INSERT INTO exercises (id, code, name, target_face_code, total_shots, series_size, gender, series, deleted_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(id) DO NOTHING',
      [
        ex.id,
        ex.name,
        ex.name,
        ex.targetFaceCode,
        ex.totalShots,
        ex.seriesSize,
        ex.gender.name,
        ex.series.isEmpty ? null : seriesToJson(ex.series),
        ex.deletedAt?.toIso8601String(),
      ],
    );
    if (db.db.updatedRows == 0) return; // уже есть в базе (например, удалено)
    exercises = [ex, ...exercises];
    notifyListeners();
  }

  /// Заводит тренировку и её выстрелы, пришедшие с сервера при pull —
  /// ТОЛЬКО если такой тренировки ещё нет локально.
  ///
  /// Принимает уже готовую `TrainingSession` (с выстрелами внутри) —
  /// разбор облачных строк остаётся в `SupabaseSyncService`, см.
  /// комментарий `upsertExerciseFromRemote`. Корзина (`trash`) с сервера
  /// не приходит вовсе — синхронизируются только завершённые
  /// тренировки, где корзину уже нечем пополнить, а сам список корзины
  /// на сервер не отправляется (см. `SupabaseSyncService.push`).
  ///
  /// Существующую тренировку не перезаписываем: раз локальная копия уже
  /// есть, она главнее любой строки, которая могла прийти с сервера —
  /// включая случай, когда её потом разблокировали и поправили задним
  /// числом (`TargetViewModel.unlockForEditingFinished`).
  void upsertSessionFromRemote(TrainingSession session) {
    if (sessions.any((s) => s.id == session.id)) return;
    db.db.execute('BEGIN');
    try {
      db.db.execute(
        // DO NOTHING: тренировка может уже лежать в базе, но не в списке
        // [sessions] (например, удалена в корзину) — не падаем на дубле и не
        // «воскрешаем» её из облака.
        'INSERT INTO training_sessions (id, exercise_id, target_face_code, status, started_at, finished_at, pause_intervals, synced_to_cloud, extra) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?) ON CONFLICT(id) DO NOTHING',
        [
          session.id,
          session.exerciseId,
          session.targetFaceCode,
          session.status.name,
          session.startedAt?.toIso8601String(),
          session.finishedAt?.toIso8601String(),
          jsonEncode([for (final p in session.pauseIntervals) p.toJson()]),
          session.extra == null ? null : jsonEncode(session.extra),
        ],
      );
      if (db.db.updatedRows == 0) {
        db.db.execute('COMMIT');
        return; // уже была в базе
      }
      for (final shot in session.shots) {
        _insertShot(session.id, shot, trashed: false);
      }
      db.db.execute('COMMIT');
    } catch (_) {
      db.db.execute('ROLLBACK');
      rethrow;
    }
    sessions = [session.copyWith(syncedToCloud: true), ...sessions];
    notifyListeners();
  }

  // ---- Автосинхронизация по завершении тренировки ----

  /// Идёт ли сейчас фоновая синхронизация — экраны показывают по этому
  /// флагу индикатор, чтобы пользователь не выключил телефон посреди
  /// записи (решение пользователя, пункт 7 списка правок).
  bool isBackgroundSyncing = false;
  String? backgroundSyncError;

  /// Запускается сама, как только тренировка завершена
  /// (`TargetViewModel.finish`) — вдобавок к ручной кнопке
  /// "Синхронизировать сейчас" на экране настроек, а не взамен неё.
  /// Молча ничего не делает, если облако не подключено или уже идёт
  /// другая синхронизация.
  /// Отправляет одно созданное упражнение в облачный каталог сразу же —
  /// молча ничего не делает, если облако не подключено или нет сети:
  /// упражнение и так уже создано локально, попадёт в каталог как обычно
  /// при следующей синхронизации (`push`/`syncInBackground`).
  Future<void> syncNewExercise(Exercise exercise) async {
    final auth = SupabaseAuthService(db);
    if (!auth.isSignedIn) return;
    try {
      await SupabaseSyncService(auth).pushExerciseTemplate(exercise);
    } catch (_) {
      // тихо: не блокировать создание упражнения из-за сети/облака.
    }
  }

  Future<void> syncInBackground() async {
    if (isBackgroundSyncing) return;
    final auth = SupabaseAuthService(db);
    if (!auth.isSignedIn) return;
    isBackgroundSyncing = true;
    backgroundSyncError = null;
    notifyListeners();
    try {
      final sync = SupabaseSyncService(auth);
      await sync.pushDeletions(this);
      await sync.push(this);
      await sync.pull(this);
    } catch (e) {
      backgroundSyncError = friendlyError(e);
    } finally {
      isBackgroundSyncing = false;
      notifyListeners();
    }
  }

  // ---- Незавершённая правка завершённой тренировки (пункт 13 списка правок) ----
  //
  // `TargetScreen`'s `PopScope` спрашивает "применить/откатить" на
  // системное "назад", но переключение НИЖНЕЙ ВКЛАДКИ в `HomeShell`
  // (например, на "История") — это не Navigator.pop, а замена всего
  // виджета `TargetScreen` на другой, и PopScope этот путь не видит
  // вовсе (баг, на который пожаловался пользователь: "при всех жестах,
  // при которых я выхожу из тренировки"). `HomeShell` не видит сам
  // `TargetViewModel` (он создаётся глубоко внутри `TargetScreen`), но
  // может проверить этот флаг перед тем, как переключить вкладку.
  bool hasUnsavedFinishedEdit = false;
  void Function({required bool keep})? resolvePendingFinishedEdit;

  /// Вызывается `TargetViewModel` при каждом изменении, пока
  /// разблокирована завершённая тренировка — держит этот флаг и
  /// колбэк-резолвер синхронными с `TargetViewModel.hasUnsavedFinishedEdits`.
  void setUnsavedFinishedEdit(bool value,
      {void Function({required bool keep})? resolver}) {
    if (hasUnsavedFinishedEdit == value) return;
    hasUnsavedFinishedEdit = value;
    resolvePendingFinishedEdit = value ? resolver : null;
    notifyListeners();
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

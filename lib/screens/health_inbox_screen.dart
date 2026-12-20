import 'dart:async';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'in_app_file_picker_screen.dart';
import 'audio_player_screen.dart';
import 'photo_gallery_screen.dart';
import '../widgets/voice_bubble.dart';
import '../widgets/voice_recording_indicator.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:provider/provider.dart';

import '../features/ai/voice/voice_control.dart';
import '../services/voice_recorder.dart';
import '../i18n/i18n.dart';
import '../models/fitness_workout.dart';
import '../models/health_inbox.dart';
import '../models/nutrition_meal.dart';
import '../models/self_report.dart';
import '../services/fitness_repository.dart';
import '../services/health_inbox_repository.dart';
import '../services/inbox_parser.dart';
import '../services/nutrition_service.dart';
import '../services/self_report_repository.dart';
import '../services/supabase_auth_service.dart';
import '../services/personal_health_sync.dart';
import '../services/inbox_service.dart';
import '../logic/friendly_error.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';
import 'dart:io' show File, Platform;

/// «Бардак заметок»: сюда кидают текст как есть, разбор запускается вручную,
/// и любое предложение ИИ применяется только после подтверждения.
class HealthInboxScreen extends StatefulWidget {
  const HealthInboxScreen({super.key});

  @override
  State<HealthInboxScreen> createState() => _HealthInboxScreenState();
}

class _HealthInboxScreenState extends State<HealthInboxScreen>
    with WidgetsBindingObserver {
  late HealthInboxRepository _repo;
  late InboxParser _parser;
  late FitnessRepository _fitness;
  late NutritionService _nutrition;
  late SelfReportRepository _self;
  List<InboxNote> _notes = const [];
  final Set<String> _busy = {};
  Timer? _pollTimer;
  bool _polling = false;
  String _lastPollState = '';

  @override
  void initState() {
    super.initState();
    final db = context.read<AppDataStore>().db;
    _repo = HealthInboxRepository(db);
    _parser = InboxParser(db);
    _fitness = FitnessRepository(db);
    _nutrition = NutritionService(db);
    _self = SelfReportRepository(db);
    _reload();
    // Частичный «реалтайм» без WebSocket: пока экран открыт, раз в 20 с
    // спрашиваем у личной базы только статусы строк inbox_items для наших
    // заметок. Изменилось на applied/needs_review — запускаем полную
    // синхронизацию. В фоне (свёрнутое приложение) опрос не идёт — экономия
    // батареи; при возврате в приложение проверяем сразу.
    WidgetsBinding.instance.addObserver(this);
    // В widget-тестах таймер оставлял бы !timersPending — там не запускаем.
    if (kIsWeb || !Platform.environment.containsKey('FLUTTER_TEST')) {
      _pollTimer = Timer.periodic(
          const Duration(seconds: 20), (_) => _pollInbox());
    }
    // Отзыв 21: догружаем в личную базу старые/неотправленные заметки —
    // иначе внешний ИИ видит только то, что успело уйти при добавлении.
    unawaited(_pushAllInboxToSupabase());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_pollInbox());
  }

  /// Лёгкий автоопрос статусов inbox_items (без Realtime/WebSocket).
  Future<void> _pollInbox() async {
    if (!mounted || _polling) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return; // приложение свёрнуто — не опрашиваем
    }
    final db = context.read<AppDataStore>().db;
    final auth = SupabaseAuthService(db);
    if (!auth.hasBase || !auth.isSignedIn) return;
    final ids = <String>[];
    for (final n in _repo.notes(limit: 500)) {
      final id = InboxLocalMap.inboxIdFor(db, n.id);
      if (id != null) ids.add(id);
    }
    if (ids.isEmpty) return;
    _polling = true;
    try {
      final filter = ids
          .take(60)
          .map(Uri.encodeComponent)
          .join(',');
      final rows = await auth.rest('GET',
              'inbox_items?id=in.($filter)&select=id,status,applied_table')
          as List;
      final maps = rows.whereType<Map>().toList();
      final snap = maps
          .map((r) => '${r['id']}:${r['status']}:${r['applied_table']}')
          .join('|');
      if (snap != _lastPollState) {
        _lastPollState = snap;
        final anyApplied =
            maps.any((r) => '${r['status']}' == 'applied');
        if (anyApplied) {
          await _refresh();
        } else if (mounted) {
          _reload();
        }
      }
    } catch (_) {
      // Нет сети — молча ждём следующего опроса/свайпа.
    } finally {
      _polling = false;
    }
  }

  void _reload() => setState(() => _notes = _repo.notes());

  /// Отзывы 24 (запись 12): дата записи не должна становиться «сегодняшней».
  /// Берём её из ответа ИИ (occurred_at / date / day), иначе — из времени
  /// создания самой заметки; только если ничего нет — «сейчас».
  DateTime _entryDate(InboxNote note, Map p) {
    final raw = (p['occurred_at'] ?? p['date'] ?? p['day'] ?? '')
        .toString()
        .trim();
    if (raw.isNotEmpty) {
      final parsed = DateTime.tryParse(raw);
      if (parsed != null) return parsed.toLocal();
    }
    return note.createdAt;
  }

  static String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';


  /// Решения 18.12.2026: новая архитектура распределения. Сырьё уходит в
  /// единый `inbox_items` личной базы; файл/фото — в Supabase Storage
  /// (bucket `inbox-files`, строка `inbox_files`), чтобы его увидел и мог
  /// скачать ИИ (внешний ChatGPT/Kimi или встроенный ассистент). Дальше ИИ
  /// заполняет ai-поля, SQL-триггер переносит строку в целевую таблицу, а
  /// файл детерминированно перемещает воркер `drive_archive_queue`:
  /// на Google Диск (если подключён) или обратно на устройство (если нет).
  /// Голосовые записи (source='voice') в архив не отдаём — их текст уже в
  /// transcript.
  Future<String?> _pushToInboxItems(InboxNote note) async {
    try {
      final db = context.read<AppDataStore>().db;
      final auth = SupabaseAuthService(db);
      if (!auth.hasBase || !auth.isSignedIn) return null;
      final svc = InboxService(db);
      String? fileId;
      if (note.source != 'voice' && note.filePath.isNotEmpty) {
        try {
          fileId = await svc.uploadFileToStorage(note.filePath);
        } catch (_) {
          // Не удалось положить файл в Storage — текст всё равно уйдёт в inbox.
        }
      }
      final itemId = await svc.addItem(
        rawText: note.rawText.trim(),
        transcript: note.transcript,
        source: note.source,
        fileId: fileId,
      );
      // Отзыв 22 (п.13): помним, что эта локальная запись уже ушла в inbox_items
      // (больше не отправляем её повторно; по этой же связи приходят статусы).
      InboxLocalMap.put(db, note.id, itemId);
      return null;
    } catch (e) {
      return friendlyError(e);
    }
  }

  /// Отзыв 19: отправка неразобранной записи в Supabase (таблица health_inbox).
  /// Отзыв 21: ошибка больше не глотается молча — возвращаем текст ошибки,
  /// чтобы показать «заметка сохранена на устройстве, но в базу не ушла».
  /// [update] — PATCH уже существующей строки (смена статуса после разбора).
  Future<String?> _pushInboxToSupabase(InboxNote note,
      {bool update = false, AppDataStore? store}) async {
    try {
      // Отзывы 24 (записи 1–8): раньше здесь был context.read<AppDataStore>(),
      // а _pushAllInboxToSupabase вызывал этот метод в цикле после await —
      // если экран успевали закрыть, provider бросал _TypeError (null check).
      // Теперь store передаётся снаружи (захвачен до цикла), а без входа
      // запрос не отправляется вовсе.
      final auth = SupabaseAuthService((store ?? context.read<AppDataStore>()).db);
      if (!auth.hasBase || !auth.isSignedIn) return null;
      final body = <String, dynamic>{
        'id': note.id,
        'owner_id': auth.userId,
        'created_at': note.createdAt.toUtc().toIso8601String(),
        'source': note.source,
        'raw_text': note.rawText,
        'status': note.status,
        'error': note.error,
        'file_path': note.filePath,
        'kind': note.kind,
        'space': note.space,
        'transcript': note.transcript,
        'pinned': note.pinned ? 1 : 0,
        'audio_ms': note.audioMs,
        'wave': note.wave,
      };
      // Upsert по id: и новая запись, и смена статуса после разбора, и
      // повторная догрузка старых локальных заметок — одним запросом. Без
      // этого повторная отправка уже существующей строки давала 409.
      await auth.rest('POST', 'health_inbox?on_conflict=id',
          body: body,
          prefer: 'resolution=merge-duplicates,return=minimal');
      return null;
    } catch (e) {
      return friendlyError(e);
    }
  }

  /// Отзыв 21: заметки, созданные до появления health_inbox в базе (или когда
  /// не было связи), сами в облако не попадали. При открытии экрана тихо
  /// догружаем их в личную базу — внешний ИИ (Kimi и т. п.) их увидит.
  Future<void> _pushAllInboxToSupabase() async {
    try {
      final store = context.read<AppDataStore>();
      final auth = SupabaseAuthService(store.db);
      if (!auth.hasBase || !auth.isSignedIn) return;
      for (final n in _notes) {
        if (!mounted) break; // экран закрыли во время отправки
        final err = await _pushInboxToSupabase(n, store: store);
        // Нет таблицы / сети / доступа — дальше долбить бессмысленно.
        if (err != null) break;
      }
    } catch (_) {}
  }
  Future<void> _add() async {
    final picked = await showDialog<
        ({String text, String filePath, List<String> files, bool voice, String audioPath, int audioMs, String wave})>(
      context: context,
      builder: (_) => const _NoteDialog(),
    );
    if (picked == null) return;
    if (picked.text.trim().isEmpty &&
        picked.filePath.isEmpty &&
        picked.files.isEmpty) {
      return;
    }
    // Отзыв 26 №14: первый файл — в filePath, остальные — в extraFiles
    // (files_json). Если есть аудио-клип, он занимает filePath, а все
    // прикреплённые фото идут в extraFiles.
    final extra = picked.audioPath.isNotEmpty
        ? picked.files
        : picked.files.skip(1).toList();
    final savedNote = InboxNote(
      id: 'in_${DateTime.now().millisecondsSinceEpoch}',
      createdAt: DateTime.now(),
      // Отзыв 13: у записи есть тип источника и расшифровка голоса — по ней
      // в списке видно, о чём запись.
      source: picked.voice
          ? 'voice'
          : (picked.filePath.isEmpty && picked.files.isEmpty ? 'text' : 'file'),
      rawText: picked.text.trim(),
      filePath: picked.filePath,
      extraFiles: extra,
      transcript: picked.voice ? picked.text.trim() : '',
      audioMs: picked.audioMs,
      wave: picked.wave,
    );
    _repo.saveNote(savedNote);
    // Отзыв 19: запись уходит и в личную базу Supabase — потом её можно
    // сортировать с другого устройства.
    final pushError = await _pushToInboxItems(savedNote);
    if (pushError != null && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(tr(
                'Заметка сохранена на устройстве, но не отправлена в базу: {e}',
                {'e': pushError}))));
    }
    _reload();
    // Запись остаётся в бардаке (health_inbox) неструктурированной. ИИ её
    // не разбирает сама: структурирование запускается позже — с телефона,
    // с ПК или из любого чата ИИ, подключённого к базе.
  }

  /// Читаемый текст записи для базы: заметка уже текст, у файла — имя файла
  /// рядом с расширением (чтобы понять, о чём запись), у голоса — расшифровка.
  String _readableText(InboxNote n) {
    final base = n.rawText.trim();
    if (base.isNotEmpty && !base.contains(RegExp(r'[\\/]'))) {
      return n.transcript.isNotEmpty ? n.transcript : base;
    }
    if (n.transcript.isNotEmpty) return n.transcript;
    if (n.filePath.isNotEmpty) {
      final name = n.filePath.split(RegExp(r'[\\/]')).last;
      return name;
    }
    return base;
  }
  Future<void> _parse(InboxNote note) async {
    setState(() => _busy.add(note.id));
    try {
      final suggestions = await _parser.parse(note);
      _repo.replaceSuggestions(note.id, suggestions);
      // Отзыв 17/18: в базе запись должна быть читаемой, а не путём к файлу —
      // файл остаётся в filePath. Ничего не удаляем: текст и имя файла вместе.
      final readable = _readableText(note);

    final parsedNote = InboxNote(
      id: note.id,
      createdAt: note.createdAt,
      source: note.source,
      rawText: readable,
      filePath: note.filePath,
      extraFiles: note.extraFiles,
      kind: note.kind,
      space: note.space,
      transcript: note.transcript,
      pinned: note.pinned,
      audioMs: note.audioMs,
      wave: note.wave,
      status: 'parsed',
    );
    _repo.saveNote(parsedNote);
    // Отзыв 21: статус в базе тоже обновляем — внешний ИИ видит, что запись
    // уже разобрана.
    unawaited(_pushInboxToSupabase(parsedNote, update: true));
    } catch (e) {

    _repo.saveNote(InboxNote(
        id: note.id,
        createdAt: note.createdAt,
        source: note.source,
        rawText: note.rawText,
        filePath: note.filePath,
        extraFiles: note.extraFiles,
        status: 'parsed_failed',
        error: '$e',
      ));
    } finally {
      if (mounted) setState(() => _busy.remove(note.id));
      _reload();
    }
  }

  Future<void> _apply(InboxNote note, InboxSuggestion s) async {
    // Защита от дублей (ревью Синего, parse_jobs): повторное применение той же
    // записи не должно создавать вторую тренировку или приём пищи.
    if (note.status == 'applied' || s.decision != 'pending') {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('Эта запись уже применена — второй раз не создаём'))));
      return;
    }
    if (s.targetType == 'nothing') {
      _repo.decide(s.id, 'rejected');
      _reload();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Применить «{t}»?', {'t': s.title})),
        content: Text([
          s.summary,
          tr('Запись появится в модуле после подтверждения. Проверьте данные.'),
        ].join('\n\n')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Отклонить'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Применить'))),
        ],
      ),
    );
    if (ok != true) return;

    // Решения 18.12.2026: встроенный ИИ размечает так же, как внешний, — пишет
    // ai-поля строки inbox_items в Supabase; строку в целевую таблицу переносит
    // SQL-триггер inbox_apply(), приложение забирает её через pull(). Без
    // подключённой базы/строки inbox — старый локальный путь ниже.
    final viaInbox = await _classifyViaInbox(note, s);
    if (!viaInbox) {
    switch (s.targetType) {
      case 'fitness_workout':
        _fitness.save(FitnessWorkout(
          id: FitnessRepository.newId(),
          occurredAt: _entryDate(note, s.payload),
          title: '${s.payload['title'] ?? 'Тренировка'}',
          sets: (s.payload['sets'] as num?)?.toInt() ?? 1,
          reps: (s.payload['reps'] as num?)?.toInt() ?? 1,
          weightKg: (s.payload['weight_kg'] as num?)?.toDouble() ?? 0,
        ));
      case 'nutrition_meal':
        _nutrition.save(NutritionMeal(
          id: NutritionService.newId(),
          occurredAt: _entryDate(note, s.payload),
          description: '${s.payload['description'] ?? 'Приём пищи'}',
          grams: (s.payload['grams'] as num?)?.toDouble() ?? 0,
          kcal: (s.payload['kcal'] as num?)?.toDouble() ?? 0,
          proteinG: (s.payload['protein_g'] as num?)?.toDouble() ?? 0,
          fatG: (s.payload['fat_g'] as num?)?.toDouble() ?? 0,
          carbsG: (s.payload['carbs_g'] as num?)?.toDouble() ?? 0,
          confidence: s.confidence,
          source: 'inbox',
        ));
      case 'self_report':
        int scale(String k) =>
            ((s.payload[k] as num?)?.toInt() ?? 3).clamp(1, 5);
        _self.save(SelfReport(
          id: 'sr_${DateTime.now().millisecondsSinceEpoch}',
          date: _entryDate(note, s.payload),
          mood: scale('mood'),
          energy: scale('energy'),
          sleep: scale('sleep'),
          stress: scale('stress'),
          pain: scale('pain'),
          appetite: scale('appetite'),
          focus: scale('focus'),
          note: note.rawText,
          updatedAt: DateTime.now(),
        ));
    }
    }
    _repo.decide(s.id, 'accepted');
    final appliedNote = InboxNote(
      id: note.id,
      createdAt: note.createdAt,
      source: note.source,
      rawText: note.rawText,
      status: 'applied',
    );
    _repo.saveNote(appliedNote);
    unawaited(_pushInboxToSupabase(appliedNote, update: true));
    if (!viaInbox) unawaited(_pushHealthAfterAiSort());
    _reload();
  }

  /// Разметка встроенного ИИ в общий inbox (Supabase): target_table +
  /// ai_payload → статус classified → SQL-триггер переносит строку в целевую
  /// таблицу; затем pull() забирает результат в локальные таблицы.
  /// Возвращает false, если пути нет/ошибка — тогда работает локальный путь.
  Future<bool> _classifyViaInbox(InboxNote note, InboxSuggestion s) async {
    try {
      final db = context.read<AppDataStore>().db;
      final auth = SupabaseAuthService(db);
      if (!auth.hasBase || !auth.isSignedIn) return false;
      final inboxId = InboxLocalMap.inboxIdFor(db, note.id);
      if (inboxId == null) return false;
      final p = s.payload;
      final when = _entryDate(note, p);
      final whenIso = when.toUtc().toIso8601String();
      String target;
      final Map<String, dynamic> payload;
      switch (s.targetType) {
        case 'fitness_workout':
          target = 'fitness_workouts';
          payload = {
            'occurred_at': whenIso,
            'title': '${p['title'] ?? 'Тренировка'}',
            'sets': (p['sets'] as num?)?.toInt() ?? 1,
            'reps': (p['reps'] as num?)?.toInt() ?? 1,
            'weight_kg': (p['weight_kg'] as num?)?.toDouble() ?? 0,
          };
        case 'nutrition_meal':
          target = 'nutrition_meals';
          payload = {
            'occurred_at': whenIso,
            'description': '${p['description'] ?? 'Приём пищи'}',
            'grams': (p['grams'] as num?)?.toDouble() ?? 0,
            'kcal': (p['kcal'] as num?)?.toDouble() ?? 0,
            'protein_g': (p['protein_g'] as num?)?.toDouble() ?? 0,
            'fat_g': (p['fat_g'] as num?)?.toDouble() ?? 0,
            'carbs_g': (p['carbs_g'] as num?)?.toDouble() ?? 0,
            'confidence': s.confidence,
            'source': 'inbox',
          };
        case 'self_report':
          int scale(String k) =>
              ((p[k] as num?)?.toInt() ?? 3).clamp(1, 5);
          target = 'self_reports';
          payload = {
            'day': _ymd(when),
            'mood': scale('mood'),
            'energy': scale('energy'),
            'sleep': scale('sleep'),
            'stress': scale('stress'),
            'pain': scale('pain'),
            'appetite': scale('appetite'),
            'focus': scale('focus'),
            'note': note.rawText,
          };
        default:
          return false;
      }
      await InboxService(db).classify(
        inboxId,
        targetTable: target,
        payload: payload,
        confidence: s.confidence,
        note: 'разметка встроенным ИИ',
        model: 'app-ai',
      );
      // Триггер мог не принять строку (например, NOT NULL в целевой таблице
      // или ошибка прав) — тогда status будет needs_review. В этом случае
      // возвращаемся к локальному пути, чтобы запись не потерялась.
      final rows = await auth.rest(
          'GET', 'inbox_items?id=eq.$inboxId&select=status');
      final state = rows is List && rows.isNotEmpty && rows.first is Map
          ? '${(rows.first as Map)['status']}'
          : '';
      if (state != 'applied') return false;
      await PersonalHealthSync(db).pull();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Отзыв 21: после сортировки ИИ (применения предложения) созданная запись
  /// сразу уходит в личную базу. Нет сети / не вошли — таблицы остаются в
  /// очереди и отправятся при следующем запуске, возврате в приложение или
  /// ручной синхронизации.
  Future<void> _pushHealthAfterAiSort() async {
    try {
      final sync = PersonalHealthSync(context.read<AppDataStore>().db);
      if (!sync.auth.hasBase || !sync.auth.isSignedIn) return;
      final err = await sync.pushNowOrQueue();
      if (err != null && mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(
              content: Text(tr(
                  'Запись применена. Отправка в базу отложена до появления связи'))));
      }
    } catch (_) {}
  }

  String _df(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')} '
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  /// Отзыв 22 (п.13): свайп вниз — синхронизация инбокса с личной базой.
  /// 1) локальные неотправленные записи → inbox_items (файл → Storage);
  /// 2) отложенные удаления («пометка на удаление») → удалить строки inbox_items;
  /// 3) распределённые в базе (status=applied) → пометить применёнными локально;
  /// 4) забрать структурированные записи (ИИ разметил → триггер применил в
  ///    целевые таблицы) в локальные таблицы через PersonalHealthSync.pull;
  /// 5) уже распределённые записи и записи с известным inbox-id не гнать снова.
  Future<void> _refresh() async {
    final db = context.read<AppDataStore>().db;
    final auth = SupabaseAuthService(db);
    String? error;
    try {
      if (auth.hasBase && auth.isSignedIn) {
        for (final n in _repo.notes(limit: 500)) {
          if (n.status == 'applied' || n.status == 'discarded') continue;
          if (InboxLocalMap.inboxIdFor(db, n.id) != null) continue;
          await _pushToInboxItems(n);
        }
        await InboxLocalMap.flushDeletes(db, auth);
        // Статусы разметки из inbox_items: что уже распределено — локально
        // считаем применённым (и больше не отправляем).
        final rows = await auth.rest(
            'GET',
            'inbox_items?owner_id=eq.${auth.userId}&select=id,status,applied_table,error&limit=1000') as List;
        for (final r in rows) {
          if (r is! Map) continue;
          if ('${r['status'] ?? ''}' != 'applied') continue;
          final localId = InboxLocalMap.localIdFor(db, '${r['id']}');
          if (localId == null) continue;
          _repo.setStatus(localId, 'applied');
        }
        // Записи, которые ИИ разметил и SQL перенёс в целевые таблицы,
        // забираем в локальные таблицы приложения.
        await PersonalHealthSync(db).pull();
      }
    } catch (e) {
      error = friendlyError(e);
    }
    if (!mounted) return;
    _reload();
    if (error != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(tr('Не удалось синхронизировать инбокс: {e}',
                {'e': error}))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    // Отзыв 17 (8): здесь только неразобранное. Разобранное и применённое
    // живёт в своих пространствах — иначе список превращается в свалку.
    final pending = _notes.where((n) => n.isNew || n.failed).toList();
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(title: Text(tr('Неразобранные записи'))),
      body: AppBackdrop(
        kind: 'settings',
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
              16,
              MediaQuery.paddingOf(context).top + GlassHeader.height + 12,
              16,
              32),
          children: [
            Text(
              tr('Кидайте сюда всё как есть: текст без разбора. ИИ предложит, '
                  'куда это положить, но запишет только после вашего '
                  'подтверждения.'),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 4),
            Text(
              tr('Пока экран открыт, статусы разметки обновляются сами (опрос раз в 20 с); свайп вниз — полная синхронизация.'),
              style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                  fontStyle: FontStyle.italic),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _add,
              icon: const Icon(Icons.note_add_outlined),
              label: Text(tr('Добавить заметку')),
            ),
            const SizedBox(height: 12),
            if (pending.isEmpty)
              Text(tr('Разобрали всё — новых записей нет.'),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: cs.onSurfaceVariant)),
            for (final n in pending) _noteCard(theme, cs, n),
          ],
        ),
        ),
      ),
    );
  }

  Widget _noteCard(ThemeData theme, ColorScheme cs, InboxNote n) {
    final suggestions = _repo.suggestions(n.id);
    final pending = suggestions.where((s) => s.decision == 'pending').toList();
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(n.transcript.isNotEmpty ? n.transcript : n.rawText,
                      style: theme.textTheme.bodyMedium),
                ),
                // Закрепление (отзыв 13): закреплённая запись держится сверху.
                IconButton(
                  tooltip: n.pinned ? tr('Открепить') : tr('Закрепить'),
                  icon: Icon(n.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                      size: 20),
                  onPressed: () {
                    _repo.setPinned(n.id, !n.pinned);
                    _reload();
                  },
                ),
                IconButton(
                  tooltip: tr('Удалить'),
                  icon: const Icon(Icons.delete_outline, size: 20),
                  onPressed: () {
                    // Отзыв 22 (п.13): запись получает пометку на удаление —
                    // строка inbox_items удалится в Supabase при следующем
                    // свайп-обновлении (вместе с записью в базе).
                    InboxLocalMap.markDeleted(
                        context.read<AppDataStore>().db, n.id);
                    _repo.deleteNote(n.id);
                    _reload();
                  },
                ),
              ],
            ),
            // Тип записи и, если была расшифровка, исходный текст под ней.
            Row(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(n.kindTitle, style: theme.textTheme.labelSmall),
              ),
              if (n.space.isNotEmpty) ...[
                const SizedBox(width: 6),
                Text(n.space, style: theme.textTheme.labelSmall),
              ],
            ]),
            // Аудиозапись: длительность и кнопка прослушивания (отзыв 20).
            if (n.audioMs > 0 && n.filePath.isNotEmpty)
              Row(children: [
                Icon(Icons.graphic_eq, size: 16, color: cs.primary),
                const SizedBox(width: 6),
                Text('${(n.audioMs / 1000).toStringAsFixed(1)} с',
                    style: theme.textTheme.labelSmall),
                const SizedBox(width: 8),
                TextButton(
                  style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      visualDensity: VisualDensity.compact),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => AudioPlayerScreen(
                      name: n.id,
                      size: null,
                      load: () async => MediaSource(path: n.filePath, mime: 'audio/mp4'),
                    ),
                  )),
                  child: Text(tr('Слушать')),
                ),
              ]),            if (n.transcript.isNotEmpty && n.rawText.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(n.rawText,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: cs.onSurfaceVariant)),
              ),
            // Отзыв 26 №14: вложений может быть несколько (фото + файлы);
            // для нескольких фото — кнопка открыть галерею записи.
            if (n.allFiles.isNotEmpty)
              Row(children: [
                Expanded(
                  child: Text(
                    n.allFiles.length == 1
                        ? n.allFiles.first.split(RegExp(r'[\\/]')).last
                        : tr('Вложений: {n}', {'n': n.allFiles.length}),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall,
                  ),
                ),
                if (n.allFiles
                        .where((f) => RegExp(
                                r'\.(jpe?g|png|webp|gif|bmp|heic)$',
                                caseSensitive: false)
                            .hasMatch(f))
                        .length >
                    1)
                  TextButton(
                    style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8)),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => PhotoGalleryScreen(images: [
                          for (final f in n.allFiles)
                            if (RegExp(
                                    r'\.(jpe?g|png|webp|gif|bmp|heic)$',
                                    caseSensitive: false)
                                .hasMatch(f))
                              FileImage(File(f)),
                        ]),
                      ),
                    ),
                    child: Text(tr('Фото ({n})', {'n': n.allFiles.length})),
                  ),
              ]),
            Text(_df(n.createdAt),
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 6),
            if (_busy.contains(n.id))
              const LinearProgressIndicator(minHeight: 2)
            else if (n.isNew || n.failed)
              OutlinedButton.icon(
                onPressed: () => _parse(n),
                icon: const Icon(Icons.auto_awesome, size: 18),
                label: Text(n.failed ? tr('Повторить разбор') : tr('Разобрать')),
              ),
            if (n.failed && n.error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(n.error,
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: cs.error)),
              ),
            for (final s in pending) ...[
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Icon(Icons.lightbulb_outline, color: cs.primary),
                title: Text('${s.title} · ${(s.confidence * 100).round()}%'),
                subtitle: Text(s.summary),
                trailing: Wrap(spacing: 2, children: [
                  IconButton(
                    tooltip: tr('Отклонить'),
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      _repo.decide(s.id, 'rejected');
                      _reload();
                    },
                  ),
                  IconButton(
                    tooltip: tr('Применить'),
                    icon: const Icon(Icons.check),
                    onPressed: () => _apply(n, s),
                  ),
                ]),
              ),
            ],
            if (n.status == 'applied')
              Text(tr('Разложено по записям'),
                  style: theme.textTheme.labelSmall?.copyWith(color: cs.primary)),
          ],
        ),
      ),
    );
  }
}

class _NoteDialog extends StatefulWidget {
  const _NoteDialog();

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  final _text = TextEditingController();

  /// Вложения записи (отзыв 26 №14: «не могу добавить несколько фото к одной
  /// записи»): можно выбрать/прикрепить несколько фото и файлов; первый
  /// файл записывается в file_path, остальные — в files_json.
  final List<String> _files = <String>[];
  bool _listening = false;

  /// Надиктовано голосом — в записи сохраним расшифровку (отзыв 13).
  bool _voiceUsed = false;

  /// Аудиозапись как в мессенджере (отзыв 20): файл, секунды, волна.
  VoiceClip? _clip;
  bool _recording = false;

  /// Тикающая длительность записи и её старт — для анимации как в чате.
  Duration _elapsed = Duration.zero;
  Timer? _tick;
  final VoiceRecorder _recorder = VoiceRecorder();

  @override
  void dispose() {
    _tick?.cancel();
    _text.dispose();
    super.dispose();
  }

  Future<void> _voice() async {
    if (_listening) return;
    setState(() => _listening = true);
    final heard = await VoiceControl.instance.listenOnce(
        listenFor: const Duration(seconds: 10));
    if (!mounted) return;
    setState(() => _listening = false);
    if (heard == null || heard.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('Не удалось распознать речь — впишите текстом.')),
      ));
      return;
    }
    final cur = _text.text.trim();
    _text.text = cur.isEmpty ? heard.trim() : '$cur ${heard.trim()}';
    setState(() => _voiceUsed = true);
  }

  /// Запись голоса: первое нажатие — начать, второе — остановить. Готовый
  /// клип показывается дорожкой, его можно удалить (отзыв 20).
  Future<void> _toggleRecord() async {
    if (!_recording) {
      final ok = await _recorder.start();
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(tr('Микрофон недоступен — проверьте разрешение'))));
        return;
      }
      // Тикаем раз в секунду для таймера, как в чате.
      _elapsed = Duration.zero;
      _tick?.cancel();
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _elapsed += const Duration(seconds: 1));
      });
      setState(() => _recording = true);
      return;
    }
    _tick?.cancel();
    final clip = await _recorder.stop();
    if (!mounted) return;
    setState(() {
      _recording = false;
      _clip = clip;
      if (clip != null) _voiceUsed = true;
    });
  }
  Future<void> _attach() async {
    // Отзыв 17 (4): сначала предлагаем выбрать способ — системный проводник
    // для файлов, галерея для фото или витрина приложения (поиск по имени).
    final mode = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.folder_open_outlined),
            title: Text(tr('Файл с устройства')),
            subtitle: Text(tr('Системный проводник')),
            onTap: () => Navigator.pop(ctx, 'file'),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: Text(tr('Фото из галереи')),
            onTap: () => Navigator.pop(ctx, 'gallery'),
          ),
          ListTile(
            leading: const Icon(Icons.search),
            title: Text(tr('В приложении')),
            subtitle: Text(tr('Поиск по названию и расширению')),
            onTap: () => Navigator.pop(ctx, 'app'),
          ),
        ]),
      ),
    );
    if (mode == null || !mounted) return;
    final picked = <String>[];
    if (mode == 'file') {
      // Несколько файлов за раз (отзыв 26 №14).
      final res = await FilePicker.platform.pickFiles(allowMultiple: true);
      for (final f in res?.files ?? const <PlatformFile>[]) {
        final p = f.path;
        if (p != null && p.isNotEmpty) picked.add(p);
      }
    } else if (mode == 'gallery') {
      // Несколько фото за раз из галереи.
      final imgs = await ImagePicker().pickMultiImage();
      for (final img in imgs) {
        if (img.path.isNotEmpty) picked.add(img.path);
      }
      // pickMultiImage может вернуть пусто после отмены — тогда пробуем
      // одиночный выбор (старое поведение на всякий случай).
      if (imgs.isEmpty && !mounted) return;
    } else {
      final path = await Navigator.of(context).push<String>(MaterialPageRoute(
          builder: (_) => const InAppFilePickerScreen()));
      if (path != null && path.isNotEmpty) picked.add(path);
    }
    if (!mounted) return;
    setState(() {
      for (final p in picked) {
        if (!_files.contains(p)) _files.add(p);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final names = [for (final f in _files) f.split(RegExp(r'[\\/]')).last];
    return AlertDialog(
      title: Text(tr('Новая заметка')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _text,
            autofocus: true,
            maxLines: 5,
            decoration: InputDecoration(
                hintText: tr('Бегал 20 минут, потом омлет и кофе…')),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (_recording)
                // Пока пишем — та же анимация, что в чате: квадрат, дорожка
                // по громкости и таймер; тап останавливает запись.
                VoiceRecordingIndicator(
                  recording: true,
                  elapsed: _elapsed,
                  color: Theme.of(context).colorScheme.primary,
                  level: _recorder.level,
                  onTap: _toggleRecord,
                )
              else
                IconButton(
                  tooltip: tr('Записать голос'),
                  onPressed: _toggleRecord,
                  icon: const Icon(Icons.mic),
                ),
              IconButton(
                tooltip: tr('Надиктовать в текст'),
                onPressed: _listening ? null : _voice,
                icon: Icon(_listening ? Icons.mic : Icons.text_fields),
              ),
              IconButton(
                tooltip: tr('Прикрепить файл'),
                onPressed: _attach,
                icon: const Icon(Icons.attach_file),
              ),
              if (_clip != null)
                Expanded(
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.graphic_eq,
                        size: 18, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 6),
                    Text('${_clip!.seconds.toStringAsFixed(1)} с',
                        style: Theme.of(context).textTheme.labelSmall),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: tr('Удалить запись'),
                      icon: const Icon(Icons.close, size: 16),
                      onPressed: () => setState(() => _clip = null),
                    ),
                  ]),
                ),
              if (_files.isNotEmpty)
                Expanded(
                  child: Text(
                    _files.length == 1
                        ? names.first
                        : tr('Вложений: {n}', {'n': _files.length}),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
            ],
          ),
          // Отзыв 26 №14: несколько фото/файлов к одной записи — лента превью
          // с крестиком у каждого. Раньше был один слот _filePath.
          if (_files.isNotEmpty) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 92,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _files.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (_, i) {
                  final f = _files[i];
                  final isImg = RegExp(r'\.(jpe?g|png|webp|gif|bmp|heic)$',
                          caseSensitive: false)
                      .hasMatch(f);
                  final cs = Theme.of(context).colorScheme;
                  return Stack(clipBehavior: Clip.none, children: [
                    Container(
                      width: 84,
                      height: 84,
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: isImg
                          ? Image.file(File(f),
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Center(
                                  child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Text(names[i],
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis),
                              )))
                          : Center(
                              child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Text(names[i],
                                  style:
                                      Theme.of(context).textTheme.labelSmall,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis),
                            )),
                    ),
                    Positioned(
                      right: -10,
                      top: -10,
                      child: IconButton(
                        tooltip: tr('Убрать вложение'),
                        visualDensity: VisualDensity.compact,
                        iconSize: 16,
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() => _files.removeAt(i)),
                      ),
                    ),
                  ]);
                },
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(tr('Отмена'))),
        FilledButton(
            onPressed: () => Navigator.pop(
                context,
                (
                  text: _text.text,
                  filePath: _clip?.path ?? (_files.isEmpty ? '' : _files.first),
                  files: List<String>.of(_files),
                  voice: _voiceUsed || _clip != null,
                  audioPath: _clip?.path ?? '',
                  audioMs: ((_clip?.seconds ?? 0) * 1000).round(),
                  wave: _clip?.wave ?? '',
                )),
            child: Text(tr('Сохранить'))),
      ],
    );
  }
}

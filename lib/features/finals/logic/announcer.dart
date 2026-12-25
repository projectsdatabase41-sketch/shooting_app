import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../../../i18n/i18n.dart';
import '../../../services/local_db_service.dart';
import '../../../services/voice_pack_store.dart';
import 'voice_packs.dart';
import 'voice_texts.dart';

/// Строка рейтинга для озвучки.
class AnnounceRow {
  final String name;
  final double total;
  final bool active;
  final bool isMe;
  const AnnounceRow(this.name, this.total, this.active, {this.isMe = false});
}

const _ordinals = ['Первый', 'Второй', 'Третий', 'Четвёртый', 'Пятый', 'Шестой', 'Седьмой', 'Восьмой'];

String _num(double v) => v.toStringAsFixed(1).replaceAll('.', ',');

/// Текст комментария диктора после «Стоп»: лидеры, выбывшие, место спортсмена.
/// [rows] — по убыванию места; [eliminated] — выбывшие после этого раунда.
String standingsSpeech(List<AnnounceRow> rows, {List<String> eliminated = const [], String? lead}) {
  final active = [for (final r in rows) if (r.active) r];
  final parts = <String>[];
  if (lead != null && lead.isNotEmpty) parts.add(lead);
  for (final n in eliminated) {
    parts.add('Выбывает ${VoiceTexts.spokenName(n)}.');
  }
  if (active.isNotEmpty) {
    parts.add('Лидирует ${VoiceTexts.spokenName(active.first.name)}, ${_num(active.first.total)}.');
    for (var i = 1; i < active.length && i < 3; i++) {
      parts.add('${_ordinals[i]} ${VoiceTexts.spokenName(active[i].name)}, ${_num(active[i].total)}.');
    }
    final me = active.indexWhere((r) => r.isMe);
    if (me >= 3) parts.add('${VoiceTexts.spokenName(active[me].name)}, ${me + 1}-е место, ${_num(active[me].total)}.');
  }
  return parts.join(' ');
}

/// Те же фразы, но как список записей для склейки: именная запись («Лидирует Иванов») + числа счёта.
/// `null` — фраза с произвольным вступлением ([lead]) собирается только голосом телефона.
List<String>? standingsRefs(List<AnnounceRow> rows, {List<String> eliminated = const [], String? lead}) {
  if (lead != null && lead.isNotEmpty) return null;
  final active = [for (final r in rows) if (r.active) r];
  final out = <String>[];
  for (final n in eliminated) {
    out.add(VoiceTexts.namedRef('out', VoiceTexts.spokenName(n)));
  }
  if (active.isNotEmpty) {
    out
      ..add(VoiceTexts.namedRef('leads', VoiceTexts.spokenName(active.first.name)))
      ..addAll(VoiceTexts.numberRefs(active.first.total));
    for (var i = 1; i < active.length && i < 3; i++) {
      out
        ..add(VoiceTexts.namedRef('p${i + 1}', VoiceTexts.spokenName(active[i].name)))
        ..addAll(VoiceTexts.numberRefs(active[i].total));
    }
    final me = active.indexWhere((r) => r.isMe);
    if (me >= 3 && me < 8) {
      out
        ..add(VoiceTexts.namedRef('pl${me + 1}', VoiceTexts.spokenName(active[me].name)))
        ..addAll(VoiceTexts.numberRefs(active[me].total));
    }
  }
  return out.isEmpty ? null : out;
}

/// Представление участников финала перед первой зачётной серией (отзыв 26:
/// «после пристрелки не надо объявлять места — там идёт объявление всех
/// участников финала; результат не объявляется, так как он 0 будет у всех»).
String lineupSpeech(List<AnnounceRow> rows) {
  final names = [for (final r in rows) VoiceTexts.spokenName(r.name)];
  if (names.isEmpty) return '';
  return 'Участники финала: ${names.join(', ')}.';
}

/// Следит за состоянием и выдаёт текст диктора по фронту «началась пауза
/// диктора» (после «Стоп»): учитывает, кто выбыл с прошлого раза.
class AnnounceTracker {
  bool _was = false;
  Set<String>? _prevActive;

  /// Записи для склейки к последнему возвращённому тексту (см. [standingsRefs]).
  List<String>? lastRefs;

  /// [rows] — таблица по местам; [announcing] — идёт комментарий диктора.
  /// [lineup] — это первая пауза после пристрелки, зачётных выстрелов ещё
  /// нет: вместо мест объявляются все участники финала.
  /// Возвращает текст или `null`, если говорить нечего.
  String? update(List<AnnounceRow> rows, {required bool announcing, bool lineup = false}) {
    final active = {for (final r in rows) if (r.active) r.name};
    String? text;
    if (announcing && !_was) {
      if (lineup) {
        text = lineupSpeech(rows);
        lastRefs = null;
        _prevActive = active;
      } else {
        final prev = _prevActive;
        final out = prev == null ? <String>[] : [for (final n in prev) if (!active.contains(n)) n];
        text = standingsSpeech(rows, eliminated: out);
        lastRefs = standingsRefs(rows, eliminated: out);
        _prevActive = active;
      }
    }
    _prevActive ??= active;
    _was = announcing;
    return text?.isEmpty == true ? null : text;
  }
}

/// Команды диктора по смене этапа: «Заряжай», «Старт», «Стоп», «Финал окончен».
/// [phase] — имя этапа (sighting/loading/shooting/grace/finished).
class PhaseAnnouncer {
  /// Свои фразы этапов из настроек финала (ключ — sighting/loading/...).
  static Map<String, String> custom = const {};
  String? _last;
  bool _loadingCalled = false;

  /// Запись команды к последнему возвращённому тексту (`cmd_load`, `cmd_start`…).
  String? lastRef;

  String? update(String phase, {required int secondsLeft, required bool announcing}) {
    String? say;
    lastRef = null;
    final own = custom[phase]?.trim() ?? '';
    if (phase != _last && own.isNotEmpty) {
      _last = phase;
      return own;
    }
    // Сброс при входе в этап — до проверки «Заряжай», иначе флаг сбрасывался сразу после
    // команды и она звучала второй раз на следующем тике.
    if (phase != _last && phase == 'loading') _loadingCalled = false;
    if (phase == 'loading' && !announcing && !_loadingCalled && _last != null) {
      _loadingCalled = true;
      say = 'Заряжай.';
      lastRef = 'cmd_load';
    }
    if (phase != _last) {
      if (phase == 'shooting') {
        say = 'Старт.';
        lastRef = 'cmd_start';
      }
      if (phase == 'grace' || (phase == 'loading' && _last == 'shooting')) {
        say = 'Стоп.';
        lastRef = 'cmd_stop';
      }
      if (phase == 'finished') {
        say = 'Финал окончен.';
        lastRef = 'cmd_finished';
      }
      if (phase == 'sighting' && _last == null) {
        say = 'Пристрелка.';
        lastRef = 'cmd_sighting';
      }
      _last = phase;
    }
    return say;
  }
}

/// Озвучка средствами телефона (без ИИ и сети). Любая ошибка — молча без звука.
class FinalsAnnouncer {
  FinalsAnnouncer._();
  static final FlutterTts _tts = FlutterTts();
  static bool _ready = false;

  /// Произнести фразу по выбранному в модуле «Озвучка» движку (владелец 24.11):
  /// - «Пакет» ([VoicePackStore.enginePackage]): сначала готовые записи
  ///   скачанного пакета языка интерфейса (команды, счёт, фразы про ботов по
  ///   умолчанию), чего нет — ИИ своим ключом (существующий кэш), затем голос
  ///   телефона;
  /// - «ИИ» ([VoicePackStore.engineAi]): готовые записи ИИ-озвучки, нет записи —
  ///   голос телефона (прежнее поведение, ничего не сломано);
  /// - «Машинная» ([VoicePackStore.engineTts]): сразу голос телефона.
  ///
  /// Отзыв 35: «текст на экране» — подпись того, что произносит диктор.
  /// Показывается всегда, когда есть текст; особенно важна, когда записей нет
  /// и машинный голос (ИИ своим ключом / TTS телефона) недоступен.
  static final ValueNotifier<String?> caption = ValueNotifier<String?>(null);
  static Timer? _captionTimer;

  static void _showCaption(String text) {
    final t = text.trim();
    if (t.isEmpty) return;
    caption.value = t;
    _captionTimer?.cancel();
    _captionTimer = Timer(Duration(milliseconds: 2200 + t.length * 55), () {
      if (caption.value == t) caption.value = null;
    });
  }

  /// Приоритет (отзыв 35): записи пакета → ИИ в реальном времени → голос
  /// телефона + текст на экране → только текст на экране.
  ///
  /// [refs] — список записей для склейки; [queue] — не обрывать уже звучащее.
  static Future<void> say(LocalDbService db, String text, {List<String>? refs, bool queue = true}) async {
    _showCaption(text);
    final engine = VoicePackStore.engineOf(db);
    if (engine == VoicePackStore.engineTts) {
      await speak(text, queue: queue);
      return;
    }
    if (engine == VoicePackStore.enginePackage && refs != null && refs.isNotEmpty) {
      try {
        final keys = await VoicePackStore.packKeysFor(I18n.code, refs);
        if (keys != null && await VoicePackStore.play(I18n.code, keys, queue: queue)) return;
      } catch (_) {
        // Пакет не читается/не играет — дальше по цепочке, финал не ждёт.
      }
    }
    if (refs != null && refs.isNotEmpty) {
      try {
        if (await VoicePacks.play(db, refs, queue: queue)) return;
      } catch (_) {}
    }
    await speak(text, queue: queue);
  }

  /// [queue] — не обрывать то, что уже звучит (команда и следом рейтинг).
  static Future<void> speak(String text, {String language = 'ru-RU', bool queue = false}) async {
    if (text.trim().isEmpty) return;
    _showCaption(text);
    try {
      if (!_ready) {
        await _tts.setLanguage(language);
        // В браузере шкала другая (1.0 — обычная скорость), 0.5 там звучало медленно: на вебе 1.25.
        await _tts.setSpeechRate(kIsWeb ? 1.25 : 0.5);
        try {
          await _tts.setQueueMode(1); // новая фраза встаёт в очередь
        } catch (_) {}
        _ready = true;
      }
      if (!queue) await _tts.stop();
      await _tts.speak(text);
    } catch (e) {
      debugPrint('TTS недоступен: $e');
    }
  }

  static Future<void> stop() async {
    await VoicePackStore.stop();
    await VoicePacks.stop();
    try {
      await _tts.stop();
    } catch (_) {}
  }
}

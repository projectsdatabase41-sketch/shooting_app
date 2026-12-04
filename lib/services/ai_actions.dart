import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'local_db_service.dart';

/// Действия, которые ИИ может предложить выполнить. Пока инструменты
/// возвращают только предложения, но правила прав должны быть в одном месте,
/// а не расползаться по экранам (аудит Синего).
enum AiAction {
  chart,
  exercise,
  note,
  feedback,
  appearance,
  moduleToggle,
  miniAppEdit,
}

class AiActionGate {
  AiActionGate._();

  /// Всё, кроме показа графика, требует явного подтверждения пользователем.
  static bool requiresConfirm(AiAction a) => a != AiAction.chart;

  /// Опасные изменения (модули/мини-приложения) дополнительно требуют PIN,
  /// если он включён в приложении.
  static bool requiresPin(AiAction a) =>
      a == AiAction.moduleToggle || a == AiAction.miniAppEdit;

  /// Гостю без входа запрещены побочные действия над пространствами и
  /// мини-приложениями; чат/заметки/отзывы/оформление — можно.
  static bool guestAllowed(AiAction a) => switch (a) {
        AiAction.moduleToggle || AiAction.miniAppEdit => false,
        _ => true,
      };
}

/// Журнал подтверждённых действий ИИ. Хранится локально, последние 100
/// записей; секретов и текстов чата там нет.
class AiAuditLog {
  AiAuditLog._();
  static const _key = 'ai_audit_log';

  static List<Map<String, dynamic>> read(LocalDbService db) {
    final rows = db.db.select(
        'SELECT hex FROM color_prefs WHERE key = ?', [_key]);
    if (rows.isEmpty) return const [];
    try {
      final list = jsonDecode('${rows.first['hex']}') as List;
      return [for (final e in list) (e as Map).cast<String, dynamic>()];
    } catch (_) {
      return const [];
    }
  }

  static void record(
    LocalDbService db,
    AiAction action, {
    Map<String, dynamic>? payload,
    bool confirmed = true,
  }) {
    final list = [...read(db)]
      ..add({
        'at': DateTime.now().toUtc().toIso8601String(),
        'action': action.name,
        'confirmed': confirmed,
        'payload': payload ?? const {},
      });
    final tail = list.length > 100 ? list.sublist(list.length - 100) : list;
    db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [_key, jsonEncode(tail)],
    );
  }

  @visibleForTesting
  static void clear(LocalDbService db) {
    db.db.execute('DELETE FROM color_prefs WHERE key = ?', [_key]);
  }
}

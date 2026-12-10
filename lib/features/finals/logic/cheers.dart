import 'dart:async';

import 'package:flutter/foundation.dart';

/// Кричалки зрителей: короткие реакции, которые видят все в финале.
class CheerFeed extends ChangeNotifier {
  /// Вид → (значок, что произносит диктор у ведущего).
  static const kinds = <String, (String, String)>{
    'clap': ('👏', 'Браво!'),
    'fire': ('🔥', 'Жми!'),
    'power': ('💪', 'Давай!'),
    'aim': ('🎯', 'В десятку!'),
    'cup': ('🏆', 'Чемпион!'),
  };

  /// Как долго реакция висит на экране.
  static const lifetime = Duration(seconds: 4);

  /// Сколько реакций держим одновременно (оверлей, а не история).
  static const maxItems = 12;

  final List<({String name, String kind, DateTime at})> items = [];
  bool _disposed = false;

  /// Номер последней добавленной реакции — оверлей по нему отличает новое
  /// событие от перерисовки.
  int revision = 0;

  void add(String name, String kind) {
    if (!kinds.containsKey(kind) || _disposed) return;
    items.add((name: name, kind: kind, at: DateTime.now()));
    if (items.length > maxItems) items.removeAt(0);
    revision++;
    notifyListeners();
    Timer(lifetime + const Duration(milliseconds: 50), () {
      if (_disposed) return;
      items.removeWhere((i) => DateTime.now().difference(i.at) >= lifetime);
      notifyListeners();
    });
  }

  /// Убрать то, что уже не показывается (оверлей зовёт, когда анимация
  /// закончилась).
  void prune() {
    if (_disposed) return;
    items.removeWhere((i) => DateTime.now().difference(i.at) >= lifetime);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Общий чат зрителей финала — лента последних сообщений.
///
/// Это эфир, а не переписка: сообщения живут в памяти, после финала их нет, и
/// всё, что нужно от истории, — «кто что сказал только что». Длина и частота
/// ограничены здесь, чтобы сеть не получала простыни и флуд.
class AudienceFeed extends ChangeNotifier {
  AudienceFeed({this.lifetime = const Duration(minutes: 2), this.maxItems = 50});

  /// Сколько сообщение живёт в ленте.
  final Duration lifetime;

  /// Сколько последних сообщений храним.
  final int maxItems;

  /// Длиннее — не отправляем вовсе: обрезать чужой текст молча некрасиво,
  /// поэтому предел проверяется и на вводе, и на приёме.
  static const int maxText = 200;

  /// Не чаще одного сообщения в этот интервал (на автора, проверяется сетью).
  static const minGap = Duration(milliseconds: 1500);

  /// Сколько сообщений показывать лентой на экране.
  static const visible = 3;

  final List<({String name, String text, DateTime at})> items = [];
  bool _disposed = false;

  /// Отбрасывает пустое и слишком длинное; возвращает очищенный текст или
  /// `null`, если отправлять нечего.
  static String? clean(String raw) {
    final t = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isEmpty) return null;
    return t.length > maxText ? t.substring(0, maxText) : t;
  }

  void add(String name, String text) {
    final t = clean(text);
    if (t == null || _disposed) return;
    final shown = name.length > 24 ? name.substring(0, 24) : name;
    items.add((name: shown, text: t, at: DateTime.now()));
    if (items.length > maxItems) items.removeAt(0);
    notifyListeners();
  }

  /// Убрать просроченное (зовётся таймером экрана).
  void prune() {
    if (_disposed) return;
    final now = DateTime.now();
    items.removeWhere((i) => now.difference(i.at) >= lifetime);
    notifyListeners();
  }

  /// Последние [visible] сообщений — то, что видно лентой.
  List<({String name, String text, DateTime at})> get last =>
      items.length <= visible ? List.of(items) : items.sublist(items.length - visible);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

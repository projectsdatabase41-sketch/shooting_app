import 'dart:convert';

/// Ссылка на 3D-модель в сообщении мессенджера.
///
/// Решение владельца 12.12: модель не отправляем файлом (тяжело и неудобно), а
/// делимся **ссылкой на зеркало модуля** — получатель открывает модель в том же
/// вьюере приложения, без скачивания. В сообщении это выглядит блоком, а не
/// голой ссылкой.
///
/// Формат: `nexus3d:<base64url(адрес)>` — коротко, не ломается переводами и не
/// превращается в ссылку, по которой можно случайно уйти в браузер.
class ViewerShare {
  ViewerShare._();

  static const prefix = 'nexus3d:';

  static String encode(String url) =>
      '$prefix${base64Url.encode(utf8.encode(url.trim()))}';

  /// Адрес модели из текста сообщения; `null` — это не ссылка на модель.
  static String? decode(String? text) {
    final t = text?.trim() ?? '';
    if (!t.startsWith(prefix)) return null;
    final raw = t.substring(prefix.length).trim();
    if (raw.isEmpty) return null;
    try {
      final url = utf8.decode(base64Url.decode(base64Url.normalize(raw)));
      if (!url.startsWith('http://') && !url.startsWith('https://')) return null;
      return url;
    } catch (_) {
      return null;
    }
  }

  static bool isShare(String? text) => decode(text) != null;
}

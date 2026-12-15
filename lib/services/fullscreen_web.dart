/// Веб: полноэкранный режим средствами браузера (Fullscreen API).
import 'dart:js_interop';

@JS('document.documentElement.requestFullscreen')
external JSPromise<JSAny?> _requestFullscreen();

@JS('document.exitFullscreen')
external JSPromise<JSAny?> _exitFullscreen();

Future<void> applyWebFullscreen(bool on) async {
  try {
    if (on) {
      await _requestFullscreen().toDart;
    } else {
      await _exitFullscreen().toDart;
    }
  } catch (_) {
    // Браузер отклонил (нет жеста пользователя или запрещено политикой) —
    // приложение продолжает работать в обычном режиме.
  }
}

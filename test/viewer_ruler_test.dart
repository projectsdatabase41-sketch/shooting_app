import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Отзыв 12: в 3D-модуле нужна линейка для масштаба 1:1 и габаритные размеры
/// деталей вместо числа треугольников. Вьюер — страница `assets/webview`, её
/// код на JS, поэтому проверяем содержимое файлов (поведение в браузере
/// проверяется вручную).
void main() {
  test('вьюер: линейка на месте — кнопка, разметка, расчёт масштаба', () {
    final html = File('assets/webview/index.html').readAsStringSync();
    final js = File('assets/webview/app.js').readAsStringSync();
    final css = File('assets/webview/styles.css').readAsStringSync();
    expect(html.contains('id="ruler-btn"'), isTrue);
    expect(html.contains('id="ruler"'), isTrue);
    expect(js.contains('function updateRuler'), isTrue);
    expect(js.contains('setRuler('), isTrue);
    expect(css.contains('.ruler-track'), isTrue);
  });

  test('вьюер: в подписи модели нет числа треугольников, есть габарит', () {
    final js = File('assets/webview/app.js').readAsStringSync();
    // Точная строка подписи, а не слово в комментарии.
    expect(js.contains(r'${tris} треугольников'), isFalse);
    // Отзыв 34: подпись локализуется через t('деталей').
    expect(js.contains(r"${parts} ${t('деталей')}${dims}"), isTrue);
  });

  test('вьюер: у детали показываются габариты', () {
    final js = File('assets/webview/app.js').readAsStringSync();
    final css = File('assets/webview/styles.css').readAsStringSync();
    expect(js.contains('computeBoundingBox'), isTrue);
    expect(js.contains('part-size'), isTrue);
    expect(css.contains('.part-size'), isTrue);
  });
}

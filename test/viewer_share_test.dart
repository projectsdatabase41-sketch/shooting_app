import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/features/content/viewer/viewer_share.dart';

void main() {
  // Решение владельца 12.12: модель делимся ссылкой на зеркало модуля, а не
  // файлом; в чате ссылка выглядит блоком «3D-модель».
  test('ссылка кодируется и читается обратно', () {
    const url = 'https://drive.example/model.step?sig=abc';
    final text = ViewerShare.encode(url);
    expect(text, startsWith(ViewerShare.prefix));
    expect(text.contains('http'), isFalse, reason: 'внутри текст закодирован');
    expect(ViewerShare.decode(text), url);
    expect(ViewerShare.isShare(text), isTrue);
  });

  test('обычный текст ссылкой не считается', () {
    expect(ViewerShare.isShare('привет'), isFalse);
    expect(ViewerShare.isShare(null), isFalse);
    expect(ViewerShare.isShare(''), isFalse);
    expect(ViewerShare.isShare('nexus3d:'), isFalse);
    expect(ViewerShare.decode('https://example.com') , isNull);
  });

  test('мусор в ссылке и не-http адрес отбрасываются', () {
    expect(ViewerShare.decode('nexus3d:%%)'), isNull);
    final file = ViewerShare.encode('file:///tmp/model.glb');
    expect(ViewerShare.decode(file), isNull, reason: 'только http(s)');
  });

  test('пробелы по краям не ломают ссылку', () {
    const url = 'https://example.com/a.glb';
    final text = '  ${ViewerShare.encode(url)}  ';
    expect(ViewerShare.decode(text), url);
  });
}

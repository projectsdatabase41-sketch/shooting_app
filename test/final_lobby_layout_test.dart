import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/features/finals/logic/final_lobby_layout.dart';

void main() {
  // Решение владельца 11.12: всё на одной странице, лишнее скрыто по флагам,
  // но функционал не теряется.
  test('обычный финал: спортсмены приглашаются, жюри доступно', () {
    const s = FinalLobbySections(
        hostShoots: false, solo: false, isPublic: false, bluetooth: false);
    expect(s.athletes, true);
    expect(s.jury, true);
    expect(s.spectators, false);
    expect(s.bleHint, false);
  });

  test('соло: соперников нет, судья и жюри остаются', () {
    const s = FinalLobbySections(
        hostShoots: true, solo: true, isPublic: false, bluetooth: false);
    expect(s.athletes, false, reason: 'список соперников и приглашение скрыты');
    expect(s.jury, true, reason: 'команды и ввод выстрелов — без судьи никак');
    expect(s.participantsBlock, true);
  });

  test('публичный соло-финал: зрители и поля табло показаны', () {
    const s = FinalLobbySections(
        hostShoots: true, solo: true, isPublic: true, bluetooth: false);
    expect(s.athletes, false);
    expect(s.spectators, true);
  });

  test('Bluetooth выключен — подсказка о нём скрыта', () {
    const off = FinalLobbySections(
        hostShoots: false, solo: false, isPublic: false, bluetooth: false);
    const on = FinalLobbySections(
        hostShoots: false, solo: false, isPublic: false, bluetooth: true);
    expect(off.bleHint, false);
    expect(on.bleHint, true);
  });
}

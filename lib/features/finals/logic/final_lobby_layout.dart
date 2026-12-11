/// Что показывать в лобби финала: всё на одной странице, лишнее скрыто по
/// флагам (решение владельца 11.12).
///
/// Правило одно: скрываем только лишнюю информацию, ничего не удаляя.
/// Выключил флаг — секция исчезла; включил — вернулась с прежними значениями.
class FinalLobbySections {
  const FinalLobbySections({
    required this.hostShoots,
    required this.solo,
    required this.isPublic,
    required this.bluetooth,
  });

  /// Ведущий тоже стреляет.
  final bool hostShoots;

  /// Соло: соперников не приглашаем. Судья/жюри остаются — они подают команды
  /// и вносят выстрелы.
  final bool solo;

  /// Публичный финал (табло, зрители, изготовка и калибр).
  final bool isPublic;

  /// Раздача по Bluetooth в своём тире.
  final bool bluetooth;

  /// Список спортсменов и кнопка «Пригласить» для них.
  bool get athletes => !solo;

  /// Приглашение судьи/жюри доступно всегда: без него соло-финал некому вести.
  bool get jury => true;

  /// Лимит зрителей и поля табло (изготовка, калибр) — только у публичного.
  bool get spectators => isPublic;

  /// Пояснение «Bluetooth или общий Wi-Fi» — только когда Bluetooth включён.
  bool get bleHint => bluetooth;

  /// Секция «участники» вообще нужна: соло без жюри её не показывает.
  bool get participantsBlock => athletes || jury;
}

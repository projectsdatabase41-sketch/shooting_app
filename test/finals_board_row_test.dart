import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/features/finals/logic/finals_board.dart';

Map<String, dynamic> _row(Map<String, dynamic> extra) => {
      'id': 'b1',
      'host_name': 'Тир №3',
      'region': 'Екатеринбург',
      'format_id': 'air_rifle_10m',
      'max_spectators': 50,
      'status': 'live',
      'people': {
        'jury': ['Судья'],
        'athletes': ['Аня', 'Борис'],
        'pct': 42,
      },
      'top': [
        {'name': 'Аня', 'total': 120.5}
      ],
      'updated_at': '2026-12-10T06:00:00Z',
      ...extra,
    };

void main() {
  test('изготовка и калибр доходят с табло до строки, а не теряются', () {
    final r = FinalsBoardRow.fromJson(_row({'stance': 'стоя', 'caliber': '4,5 мм'}));
    expect(r.stance, 'стоя');
    expect(r.caliber, '4,5 мм');
  });

  test('старые строки без новых колонок читаются: поля пустые, не падаем', () {
    final r = FinalsBoardRow.fromJson(_row(const {}));
    expect(r.stance, '');
    expect(r.caliber, '');
    expect(r.pct, 42);
    expect(r.athletes, ['Аня', 'Борис']);
  });
}

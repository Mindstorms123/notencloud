import 'package:flutter_test/flutter_test.dart';
import 'package:notencloud/ui/widgets/pdf_fast_scroll.dart';

void main() {
  const ms = Duration(milliseconds: 1);

  test('aufeinander folgende Wischer in dieselbe Richtung werden schneller', () {
    final streak = FlingStreak();
    expect(streak.register(-3000, ms * 0), 1);
    expect(streak.register(-3000, ms * 500), closeTo(1.8, 1e-9));
    expect(streak.register(-3000, ms * 1000), closeTo(2.6, 1e-9));
    for (var i = 3; i < 12; i++) {
      streak.register(-3000, ms * 500 * i);
    }
    expect(streak.register(-3000, ms * 6000), FlingStreak.maxBoost);
  });

  test('Pause oder Richtungswechsel beginnt wieder normal', () {
    final streak = FlingStreak();
    streak.register(-3000, ms * 0);
    streak.register(-3000, ms * 500);
    expect(streak.register(3000, ms * 900), 1, reason: 'Richtungswechsel');
    expect(streak.register(3000, ms * 1300), closeTo(1.8, 1e-9));
    expect(streak.register(3000, ms * 4000), 1, reason: 'Pause');
  });

  test('ein Wischer läuft etwa so weit wie in einer Liste', () {
    // Der Betrachter selbst käme bei 3000 Bildpunkten/s nur rund 270 weit.
    expect(PdfFastScroll.flingDistance(3000), inInclusiveRange(700, 850));
  });
}

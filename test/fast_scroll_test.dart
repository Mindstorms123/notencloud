import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notencloud/ui/widgets/fast_scroll_behavior.dart';

Widget app(ScrollController controller, {required bool fast}) => MaterialApp(
      scrollBehavior: fast ? const FastScrollBehavior() : const MaterialScrollBehavior(),
      home: Scaffold(
        body: ListView.builder(
          controller: controller,
          itemCount: 5000,
          itemExtent: 60,
          itemBuilder: (context, i) => Text('Stück $i'),
        ),
      ),
    );

Future<double> wheel(WidgetTester tester, {required bool fast, required int steps}) async {
  final controller = ScrollController();
  await tester.pumpWidget(app(controller, fast: fast));
  final pointer = TestPointer(1, PointerDeviceKind.mouse);
  pointer.hover(tester.getCenter(find.byType(ListView)));
  var time = Duration.zero;
  for (var i = 0; i < steps; i++) {
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 100), timeStamp: time));
    await tester.pump(const Duration(milliseconds: 100));
    time += const Duration(milliseconds: 100);
  }
  final offset = controller.offset;
  await tester.pumpWidget(const SizedBox());
  return offset;
}

Future<double> flings(WidgetTester tester, {required bool fast}) async {
  final controller = ScrollController();
  await tester.pumpWidget(app(controller, fast: fast));
  for (var i = 0; i < 3; i++) {
    // Neuer Wischer, während die Liste noch rollt.
    await tester.fling(find.byType(ListView), const Offset(0, -300), 3000);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
  final offset = controller.offset;
  await tester.pumpWidget(const SizedBox());
  return offset;
}

void main() {
  testWidgets('Mausrad: kurzes Drehen bleibt unverändert', (tester) async {
    expect(await wheel(tester, fast: true, steps: 4), await wheel(tester, fast: false, steps: 4));
  });

  testWidgets('Mausrad: längeres Drehen kommt deutlich weiter', (tester) async {
    final normal = await wheel(tester, fast: false, steps: 30);
    final accelerated = await wheel(tester, fast: true, steps: 30);
    expect(normal, 3000);
    expect(accelerated, greaterThan(normal * 2.5));
  });

  testWidgets('Mausrad: Touchpad-Schritte werden nicht beschleunigt', (tester) async {
    final controller = ScrollController();
    await tester.pumpWidget(app(controller, fast: true));
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    pointer.hover(tester.getCenter(find.byType(ListView)));
    for (var i = 0; i < 40; i++) {
      await tester.sendEventToBinding(
          pointer.scroll(const Offset(0, 10), timeStamp: Duration(milliseconds: 50 * i)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(controller.offset, 400);
  });

  testWidgets('Wischen: aufeinander folgende Wischer nehmen den Schwung mit', (tester) async {
    final normal = await flings(tester, fast: false);
    final accelerated = await flings(tester, fast: true);
    expect(accelerated, greaterThan(normal * 1.5));
  });

  test('Beschleunigung steigt mit der Dauer und ist begrenzt', () {
    expect(WheelAccelerator.extraFactor(const Duration(milliseconds: 400)), 0);
    expect(WheelAccelerator.extraFactor(const Duration(milliseconds: 1500)), 2);
    expect(WheelAccelerator.extraFactor(const Duration(seconds: 20)), 4);
  });
}

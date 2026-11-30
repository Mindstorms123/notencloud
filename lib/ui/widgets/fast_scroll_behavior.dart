import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Scroll-Verhalten der ganzen App: Wer länger in eine Richtung scrollt, kommt
/// immer schneller voran – beim Wischen addiert sich der Schwung aufeinander
/// folgender Wischer, am Mausrad wächst die Schrittweite nach kurzer Zeit.
class FastScrollBehavior extends MaterialScrollBehavior {
  const FastScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return MomentumScrollPhysics(parent: super.getScrollPhysics(context));
  }

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) {
    final wrapped = super.buildScrollbar(context, child, details);
    if (axisDirectionToAxis(details.direction) != Axis.vertical) return wrapped;
    return WheelAccelerator(controller: details.controller, child: wrapped);
  }
}

/// Nimmt beim erneuten Wischen den Schwung der noch laufenden Bewegung mit.
class MomentumScrollPhysics extends ScrollPhysics {
  const MomentumScrollPhysics({super.parent});

  /// Anteil der Restgeschwindigkeit, der in den nächsten Wischer übergeht.
  static const double carriedShare = 0.9;
  static const double maxCarriedVelocity = 40000;

  @override
  MomentumScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return MomentumScrollPhysics(parent: buildParent(ancestor));
  }

  @override
  double carriedMomentum(double existingVelocity) {
    final fromParent = super.carriedMomentum(existingVelocity);
    final own = existingVelocity.sign * math.min(existingVelocity.abs() * carriedShare, maxCarriedVelocity);
    return own.abs() > fromParent.abs() ? own : fromParent;
  }
}

/// Mausrad: Nach kurzer Zeit ununterbrochenen Drehens in eine Richtung wächst
/// die Schrittweite (bis zum Fünffachen). Kleine Schritte eines Touchpads
/// bleiben unverändert, weil das System dort schon selbst beschleunigt.
class WheelAccelerator extends StatefulWidget {
  final ScrollController? controller;
  final Widget child;

  const WheelAccelerator({super.key, required this.controller, required this.child});

  /// Zusätzliche Schrittweite als Vielfaches des Schritts, abhängig davon,
  /// wie lange schon ununterbrochen gedreht wird.
  static double extraFactor(Duration streak) {
    final ms = streak.inMilliseconds;
    if (ms <= 500) return 0;
    return math.min((ms - 500) / 500, 4);
  }

  @override
  State<WheelAccelerator> createState() => _WheelAcceleratorState();
}

class _WheelAcceleratorState extends State<WheelAccelerator> {
  static const _minWheelStep = 40.0;
  static const _maxGap = Duration(milliseconds: 300);

  Duration? _streakStart;
  Duration? _lastEvent;
  double _direction = 0;

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final dy = event.scrollDelta.dy;
    if (dy.abs() < _minWheelStep) {
      _streakStart = null;
      return;
    }
    final now = event.timeStamp;
    final continues = _streakStart != null &&
        _lastEvent != null &&
        now - _lastEvent! <= _maxGap &&
        dy.sign == _direction;
    if (!continues) _streakStart = now;
    _lastEvent = now;
    _direction = dy.sign;

    final factor = WheelAccelerator.extraFactor(now - _streakStart!);
    if (factor <= 0) return;
    final controller = widget.controller;
    if (controller == null || controller.positions.length != 1) return;
    final position = controller.position;
    if (!position.physics.shouldAcceptUserOffset(position)) return;
    final reversed = axisDirectionIsReversed(position.axisDirection);
    final extra = dy * factor * (reversed ? -1 : 1);
    final target = (position.pixels + extra).clamp(position.minScrollExtent, position.maxScrollExtent);
    if (target != position.pixels) position.pointerScroll(target - position.pixels);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(onPointerSignal: _onSignal, child: widget.child);
  }
}

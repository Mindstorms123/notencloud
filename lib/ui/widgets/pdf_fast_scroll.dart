import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart';

import 'fast_scroll_behavior.dart';

/// Zählt aufeinander folgende Wischer in dieselbe Richtung: Je länger man
/// durchwischt, desto mehr Schwung bekommt jeder weitere Wischer.
class FlingStreak {
  /// Höchstabstand zwischen zwei Wischern, damit sie als zusammenhängend gelten.
  static const Duration continueWithin = Duration(milliseconds: 1200);
  static const double boostPerFling = 0.8;
  static const double maxBoost = 5;

  int _count = 0;
  double _direction = 0;
  Duration? _lastEnd;

  /// Meldet einen Wischer mit senkrechter Geschwindigkeit [velocity], der zum
  /// Zeitpunkt [now] endet. Liefert den Faktor für seinen Schwung (1 = normal).
  double register(double velocity, Duration now) {
    final continues =
        _lastEnd != null && now - _lastEnd! <= continueWithin && velocity.sign == _direction;
    _count = continues ? _count + 1 : 1;
    _direction = velocity.sign;
    _lastEnd = now;
    return math.min(1 + boostPerFling * (_count - 1), maxBoost);
  }

  void reset() {
    _count = 0;
    _lastEnd = null;
  }
}

/// Schnelleres Scrollen im PDF-Betrachter.
///
/// Der Betrachter bremst Wischer sehr früh ab (rund 270 Bildpunkte bei einem
/// kräftigen Wischer). Hier läuft die Seite nach dem Loslassen so weit wie in
/// den Listen der App, und aufeinander folgende Wischer werden schneller.
/// Am Mausrad wächst die Schrittweite bei längerem Drehen.
class PdfFastScroll {
  PdfFastScroll({required this.controller, required TickerProvider vsync})
      : _ticker = _FlingTicker(vsync);

  final PdfViewerController controller;
  final _FlingTicker _ticker;
  final FlingStreak _streak = FlingStreak();
  final Stopwatch _clock = Stopwatch()..start();

  /// Reibung des Auslaufens (kleiner Wert = bremst früher). 0.02 entspricht
  /// etwa dem Auslaufen einer normalen Liste.
  static const double drag = 0.02;
  static const double minFlingVelocity = 300;
  static const double maxVelocity = 40000;

  /// So weit läuft ein Wischer mit [velocity] (Bildpunkte je Sekunde) aus.
  static double flingDistance(double velocity) => velocity / -math.log(drag);

  bool _scaled = false;
  Duration? _wheelStreakStart;
  Duration? _wheelLast;
  double _wheelDirection = 0;

  void onInteractionStart(ScaleStartDetails details) {
    _ticker.stop();
    _scaled = details.pointerCount > 1;
  }

  void onInteractionUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount > 1) _scaled = true;
  }

  /// [enabled] ist falsch, solange gezeichnet wird.
  void onInteractionEnd(ScaleEndDetails details, {required bool enabled}) {
    if (!enabled || _scaled || details.pointerCount > 0) {
      _streak.reset();
      return;
    }
    final v = details.velocity.pixelsPerSecond;
    // Nur deutliche, überwiegend senkrechte Wischer.
    if (v.dy.abs() < minFlingVelocity || v.dy.abs() < v.dx.abs() * 1.5) {
      _streak.reset();
      return;
    }
    final boost = _streak.register(v.dy, _clock.elapsed);
    final velocity = (v.dy * boost).clamp(-maxVelocity, maxVelocity);
    // Erst nach diesem Bild: Der Betrachter startet sein eigenes kurzes
    // Auslaufen beim Loslassen, das hier ersetzt wird.
    SchedulerBinding.instance.addPostFrameCallback((_) => _startFling(velocity));
    SchedulerBinding.instance.scheduleFrame();
  }

  void _startFling(double velocity) {
    if (!controller.isReady) return;
    controller.stopInteractiveViewerAnimation();
    final start = controller.value.clone();
    final startY = start.entry(1, 3);
    final simulation = FrictionSimulation(drag, 0, velocity);
    var lastY = double.nan;
    _ticker.start((elapsed) {
      if (!controller.isReady) return false;
      final t = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
      final target = start.clone()..setEntry(1, 3, startY + simulation.x(t));
      controller.value = target;
      final y = controller.value.entry(1, 3);
      // Am Anfang oder Ende des Dokuments angekommen: nicht weiterlaufen.
      final stuck = t > 0.05 && y == lastY;
      lastY = y;
      return !simulation.isDone(t) && !stuck;
    });
  }

  /// Mausrad: zusätzliche Schritte bei längerem Drehen in eine Richtung.
  void onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !controller.isReady) return;
    if (HardwareKeyboard.instance.isControlPressed) return; // Zoom
    final dy = event.scrollDelta.dy;
    if (dy.abs() < 40) {
      _wheelStreakStart = null;
      return;
    }
    final now = event.timeStamp;
    final continues = _wheelStreakStart != null &&
        _wheelLast != null &&
        now - _wheelLast! <= const Duration(milliseconds: 300) &&
        dy.sign == _wheelDirection;
    if (!continues) _wheelStreakStart = now;
    _wheelLast = now;
    _wheelDirection = dy.sign;
    final factor = WheelAccelerator.extraFactor(now - _wheelStreakStart!);
    if (factor <= 0) return;
    controller.handlePointerSignalEvent(PointerScrollEvent(
      timeStamp: event.timeStamp,
      kind: event.kind,
      device: event.device,
      position: event.position,
      scrollDelta: Offset(0, dy * factor),
    ));
  }

  void stop() {
    _ticker.stop();
    _streak.reset();
  }

  void dispose() => _ticker.dispose();
}

class _FlingTicker {
  _FlingTicker(this._vsync);

  final TickerProvider _vsync;
  Ticker? _ticker;

  /// [onTick] liefert falsch, sobald die Bewegung beendet ist.
  void start(bool Function(Duration elapsed) onTick) {
    stop();
    late final Ticker ticker;
    ticker = _vsync.createTicker((elapsed) {
      if (!onTick(elapsed) && identical(_ticker, ticker)) stop();
    });
    _ticker = ticker;
    ticker.start();
  }

  void stop() {
    _ticker?.dispose();
    _ticker = null;
  }

  void dispose() => stop();
}

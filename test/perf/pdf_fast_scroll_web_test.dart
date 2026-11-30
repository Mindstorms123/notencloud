// ignore_for_file: avoid_print
// Prüft schnelles Scrollen und die Textsuche mit der echten PDF-Engine im
// Browser. Aufruf wie booklet_web_perf_test.dart (lokaler CORS-Server mit
// build/web auf Port 8794).
@TestOn('browser')
library;

import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notencloud/ui/widgets/pdf_fast_scroll.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

Future<Uint8List> songbook() async {
  final doc = sf.PdfDocument();
  doc.pageSettings.size = sf.PdfPageSize.a4;
  const titles = ['Alle Jahre wieder', 'O du fröhliche', 'Stille Nacht', 'Tochter Zion'];
  for (var i = 0; i < 12; i++) {
    doc.pages.add().graphics.drawString(
        '${i + 1}. ${titles[i % titles.length]}', sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 30));
  }
  final bytes = Uint8List.fromList(await doc.save());
  doc.dispose();
  return bytes;
}

class Harness extends StatefulWidget {
  final Uint8List bytes;
  final PdfViewerController controller;
  final bool fast;
  final PdfTextSearcher? Function() searcher;

  const Harness({
    super.key,
    required this.bytes,
    required this.controller,
    required this.fast,
    required this.searcher,
  });

  @override
  State<Harness> createState() => _HarnessState();
}

class _HarnessState extends State<Harness> with TickerProviderStateMixin {
  late final PdfFastScroll fastScroll = PdfFastScroll(controller: widget.controller, vsync: this);

  @override
  void dispose() {
    fastScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerSignal: widget.fast ? fastScroll.onPointerSignal : null,
      child: PdfViewer.data(
        widget.bytes,
        sourceName: 'heft-${widget.fast}',
        controller: widget.controller,
        params: PdfViewerParams(
          onInteractionStart: widget.fast ? fastScroll.onInteractionStart : null,
          onInteractionUpdate: widget.fast ? fastScroll.onInteractionUpdate : null,
          onInteractionEnd:
              widget.fast ? (d) => fastScroll.onInteractionEnd(d, enabled: true) : null,
          pagePaintCallbacks: [
            if (widget.searcher() != null) widget.searcher()!.pageTextMatchPaintCallback,
          ],
        ),
      ),
    );
  }
}

void main() {
  Future<void> settle(WidgetTester tester, [int steps = 30]) => tester.runAsync(() async {
        for (var i = 0; i < steps; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.pump(const Duration(milliseconds: 50));
        }
      });

  Future<PdfViewerController> open(WidgetTester tester, {required bool fast, PdfTextSearcher? Function()? searcher}) async {
    Pdfrx.pdfiumWasmModulesUrl = 'http://127.0.0.1:8794/assets/packages/pdfrx/assets/';
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    late Uint8List bytes;
    await tester.runAsync(() async => bytes = await songbook());
    final controller = PdfViewerController();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Harness(bytes: bytes, controller: controller, fast: fast, searcher: searcher ?? () => null),
      ),
    ));
    await settle(tester, 60);
    expect(controller.isReady, isTrue, reason: 'Betrachter wurde nicht bereit');
    return controller;
  }

  Future<double> flings(WidgetTester tester, {required bool fast, required int count}) async {
    final controller = await open(tester, fast: fast);
    final start = controller.visibleRect.top;
    for (var i = 0; i < count; i++) {
      await tester.flingFrom(const Offset(450, 800), const Offset(0, -300), 3000);
      await settle(tester, 6);
    }
    await settle(tester, 80);
    final moved = (controller.visibleRect.top - start) * controller.currentZoom;
    await tester.pumpWidget(const SizedBox());
    return moved;
  }

  testWidgets('Wischen im PDF läuft weiter aus und wird bei mehreren Wischern schneller', (tester) async {
    final plainOne = await flings(tester, fast: false, count: 1);
    final fastOne = await flings(tester, fast: true, count: 1);
    final plainThree = await flings(tester, fast: false, count: 3);
    final fastThree = await flings(tester, fast: true, count: 3);
    print('ein Wischer: bisher $plainOne, neu $fastOne; drei Wischer: bisher $plainThree, neu $fastThree');
    expect(fastOne, greaterThan(plainOne * 1.5));
    expect(fastThree, greaterThan(plainThree * 2));
    expect(fastThree, greaterThan(fastOne * 3.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Mausrad im PDF: längeres Drehen kommt weiter', (tester) async {
    Future<double> wheel({required bool fast}) async {
      final controller = await open(tester, fast: fast);
      final start = controller.visibleRect.top;
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      pointer.hover(const Offset(450, 600));
      for (var i = 0; i < 25; i++) {
        await tester.sendEventToBinding(
            pointer.scroll(const Offset(0, 100), timeStamp: Duration(milliseconds: 100 * i)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await settle(tester, 10);
      final moved = (controller.visibleRect.top - start) * controller.currentZoom;
      await tester.pumpWidget(const SizedBox());
      return moved;
    }

    final plain = await wheel(fast: false);
    final fast = await wheel(fast: true);
    print('Mausrad 2,5 s: bisher $plain, neu $fast');
    expect(fast, greaterThan(plain * 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Textsuche findet Liedtitel und springt zur Seite', (tester) async {
    PdfTextSearcher? holder;
    final controller = await open(tester, fast: true, searcher: () => holder);
    final searcher = PdfTextSearcher(controller);
    holder = searcher;
    expect(controller.pageNumber, 1);

    searcher.startTextSearch('tochter zion', caseInsensitive: true, searchImmediately: true);
    await settle(tester, 60);
    print('Treffer: ${searcher.matches.map((m) => m.pageNumber).toList()}, Seite ${controller.pageNumber}');
    expect(searcher.matches.map((m) => m.pageNumber), [4, 8, 12]);
    bool shows(int page) => controller.visibleRect.overlaps(controller.layout.pageLayouts[page - 1]);
    expect(shows(4), isTrue, reason: 'erster Treffer (Seite 4) ist nicht zu sehen');

    // Nicht abwarten: Die Sprung-Animation läuft erst mit den folgenden Bildern.
    unawaited(searcher.goToNextMatch());
    await settle(tester, 20);
    expect(shows(8), isTrue, reason: 'zweiter Treffer (Seite 8) ist nicht zu sehen');
    expect(shows(4), isFalse);

    searcher.startTextSearch('gibt es nicht', searchImmediately: true);
    await settle(tester, 40);
    expect(searcher.matches, isEmpty);
    searcher.dispose();
    expect(tester.takeException(), isNull);
  });
}

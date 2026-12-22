import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notencloud/services/setup_qr_pdf_service.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('setup PDF contains a rendered QR code', () async {
    const setupLink =
        'https://notencloud.example.org/?server=https%3A%2F%2Fcloud.example.org&folder=%2FNoten';
    final pdf = await SetupQrPdfService.buildPdf(
      setupLink: setupLink,
      clubName: 'Musikverein Beispiel',
    );

    expect(utf8.decode(pdf.take(5).toList()), '%PDF-');
    expect(pdf.length, greaterThan(1000));

    final document = PdfDocument(inputBytes: pdf);
    final extractedText = PdfTextExtractor(document).extractText();
    expect(extractedText, contains(setupLink));
    document.dispose();
  });

  test('shared QR image has an opaque white quiet zone', () async {
    final png = await SetupQrPdfService.buildQrPng(
      'https://notencloud.example.org/?server=https%3A%2F%2Fcloud.example.org&folder=%2FNoten',
      1000,
    );
    final codec = await ui.instantiateImageCodec(png);
    final frame = await codec.getNextFrame();
    final pixels = await frame.image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );

    expect(pixels, isNotNull);
    final centerOfLeftQuietZone = (500 * frame.image.width + 32) * 4;
    expect(pixels!.getUint8(centerOfLeftQuietZone), 255);
    expect(pixels.getUint8(centerOfLeftQuietZone + 1), 255);
    expect(pixels.getUint8(centerOfLeftQuietZone + 2), 255);
    expect(pixels.getUint8(centerOfLeftQuietZone + 3), 255);
    frame.image.dispose();
    codec.dispose();
  });

  test(
    'setup PDF tolerates club names outside the standard font encoding',
    () async {
      final pdf = await SetupQrPdfService.buildPdf(
        setupLink: 'https://notencloud.example.org/?server=https%3A%2F%2Fcloud.example.org',
        clubName: 'Kapela Łódź 🎺',
      );

      expect(utf8.decode(pdf.take(5).toList()), '%PDF-');
      expect(pdf.length, greaterThan(1000));
    },
  );
}

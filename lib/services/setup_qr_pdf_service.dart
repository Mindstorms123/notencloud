import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

class SetupQrPdfService {
  static const _winAnsiExtraCodePoints = {
    0x20AC,
    0x201A,
    0x0192,
    0x201E,
    0x2026,
    0x2020,
    0x2021,
    0x02C6,
    0x2030,
    0x0160,
    0x2039,
    0x0152,
    0x017D,
    0x2018,
    0x2019,
    0x201C,
    0x201D,
    0x2022,
    0x2013,
    0x2014,
    0x02DC,
    0x2122,
    0x0161,
    0x203A,
    0x0153,
    0x017E,
    0x0178,
  };

  static Future<Uint8List> buildQrPng(String setupLink, int size) async {
    final painter = QrPainter(
      data: setupLink,
      version: QrVersions.auto,
      gapless: true,
    );
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawColor(const Color(0xFFFFFFFF), BlendMode.src);
    final quietZone = size * 0.04;
    final qrSize = size - quietZone * 2;
    canvas
      ..save()
      ..translate(quietZone, quietZone);
    painter.paint(canvas, Size(qrSize, qrSize));
    canvas.restore();

    final picture = recorder.endRecording();
    final image = await picture.toImage(size, size);
    picture.dispose();
    final imageData = await image.toByteData(format: ImageByteFormat.png);
    image.dispose();
    if (imageData == null) {
      throw StateError(
        'Der Einrichtungs-QR-Code konnte nicht erstellt werden.',
      );
    }
    return imageData.buffer.asUint8List();
  }

  static String _safeStandardPdfText(String value) => String.fromCharCodes(
    value.runes.map(
      (codePoint) => _isWinAnsiSupported(codePoint) ? codePoint : 0x3F,
    ),
  );

  static bool _isWinAnsiSupported(int codePoint) =>
      (codePoint >= 0x20 && codePoint <= 0x7E) ||
      (codePoint >= 0xA0 && codePoint <= 0xFF) ||
      _winAnsiExtraCodePoints.contains(codePoint);

  static Future<Uint8List> buildPdf({
    required String setupLink,
    required String clubName,
  }) async {
    final qrData = await buildQrPng(setupLink, 1200);

    final document = PdfDocument();
    document.pageSettings.size = PdfPageSize.a4;
    document.pageSettings.margins.all = 36;

    final page = document.pages.add();
    final pageSize = page.getClientSize();
    final navy = PdfColor(15, 23, 42);
    final indigo = PdfColor(67, 56, 202);
    final slate = PdfColor(71, 85, 105);
    final light = PdfColor(241, 245, 249);
    final titleFont = PdfStandardFont(
      PdfFontFamily.helvetica,
      23,
      style: PdfFontStyle.bold,
    );
    final subtitleFont = PdfStandardFont(PdfFontFamily.helvetica, 12);
    final labelFont = PdfStandardFont(
      PdfFontFamily.helvetica,
      9,
      style: PdfFontStyle.bold,
    );
    final textFont = PdfStandardFont(PdfFontFamily.helvetica, 10);
    final urlFont = PdfStandardFont(PdfFontFamily.helvetica, 8);
    final qrSize = 310.0;
    final qrX = (pageSize.width - qrSize) / 2;

    page.graphics.drawRectangle(
      brush: PdfSolidBrush(navy),
      bounds: Rect.fromLTWH(0, 0, pageSize.width, 128),
    );
    page.graphics.drawRectangle(
      brush: PdfSolidBrush(indigo),
      bounds: Rect.fromLTWH(0, 0, 6, 128),
    );
    page.graphics.drawString(
      'VEREINSZUGANG  /  NOTENCLOUD',
      PdfStandardFont(PdfFontFamily.helvetica, 9, style: PdfFontStyle.bold),
      brush: PdfSolidBrush(PdfColor(165, 180, 252)),
      bounds: Rect.fromLTWH(24, 20, pageSize.width - 48, 16),
    );
    page.graphics.drawString(
      _safeStandardPdfText(clubName),
      titleFont,
      brush: PdfBrushes.white,
      bounds: Rect.fromLTWH(24, 42, pageSize.width - 48, 34),
    );
    page.graphics.drawString(
      'Einmal scannen, Server eintragen lassen und anmelden.',
      subtitleFont,
      brush: PdfSolidBrush(PdfColor(203, 213, 225)),
      bounds: Rect.fromLTWH(24, 83, pageSize.width - 48, 22),
    );

    page.graphics.drawRectangle(
      brush: PdfSolidBrush(light),
      bounds: Rect.fromLTWH(44, 148, pageSize.width - 88, 385),
    );
    page.graphics.drawImage(
      PdfBitmap(qrData),
      Rect.fromLTWH(qrX, 164, qrSize, qrSize),
    );
    page.graphics.drawString(
      'Mit der Kamera des Tablets scannen',
      PdfStandardFont(PdfFontFamily.helvetica, 12, style: PdfFontStyle.bold),
      brush: PdfSolidBrush(navy),
      bounds: Rect.fromLTWH(0, 486, pageSize.width, 22),
      format: PdfStringFormat(alignment: PdfTextAlignment.center),
    );
    page.graphics.drawString(
      'Server und Notenordner werden automatisch eingetragen.',
      textFont,
      brush: PdfSolidBrush(slate),
      bounds: Rect.fromLTWH(0, 510, pageSize.width, 18),
      format: PdfStringFormat(alignment: PdfTextAlignment.center),
    );
    page.graphics.drawString(
      'EINRICHTUNGSLINK',
      labelFont,
      brush: PdfSolidBrush(indigo),
      bounds: Rect.fromLTWH(0, 556, pageSize.width, 16),
    );
    PdfTextElement(
      text: setupLink,
      font: urlFont,
      brush: PdfSolidBrush(slate),
    ).draw(page: page, bounds: Rect.fromLTWH(0, 576, pageSize.width, 54));
    page.graphics.drawLine(
      PdfPen(PdfColor(226, 232, 240)),
      Offset(0, 644),
      Offset(pageSize.width, 644),
    );
    page.graphics.drawString(
      'Der QR-Code enthält keine Zugangsdaten. Jedes Mitglied meldet sich mit dem eigenen Konto an.',
      PdfStandardFont(PdfFontFamily.helvetica, 8),
      brush: PdfSolidBrush(slate),
      bounds: Rect.fromLTWH(0, 658, pageSize.width, 30),
    );

    final bytes = Uint8List.fromList(await document.save());
    document.dispose();
    return bytes;
  }

  static Future<XFile> createImageShareFile(String setupLink) async {
    final bytes = await buildQrPng(setupLink, 1000);
    if (kIsWeb) {
      return XFile.fromData(
        bytes,
        name: 'notencloud-einrichtung.png',
        mimeType: 'image/png',
      );
    }
    final directory = await getTemporaryDirectory();
    final file = File('${directory.path}/notencloud-einrichtung.png');
    await file.writeAsBytes(bytes, flush: true);
    return XFile(file.path, mimeType: 'image/png');
  }

  static Future<XFile> createShareFile({
    required String setupLink,
    required String clubName,
  }) async {
    final bytes = await buildPdf(setupLink: setupLink, clubName: clubName);
    if (kIsWeb) {
      return XFile.fromData(
        bytes,
        name: 'notencloud-einrichtung.pdf',
        mimeType: 'application/pdf',
      );
    }
    final directory = await getTemporaryDirectory();
    final file = File('${directory.path}/notencloud-einrichtung.pdf');
    await file.writeAsBytes(bytes, flush: true);
    return XFile(file.path, mimeType: 'application/pdf');
  }
}

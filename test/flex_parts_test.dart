import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notencloud/models/musician_profile.dart';
import 'package:notencloud/models/song.dart';
import 'package:notencloud/services/digitization_service.dart';
import 'package:notencloud/services/flex_parts.dart';
import 'package:notencloud/services/nextcloud_service.dart';
import 'package:notencloud/services/voice_matcher.dart';
import 'package:notencloud/ui/widgets/voice_selector_sheet.dart';

/// Dateinamen aus dem Ordner "35 Weihnachtslieder" (variable Besetzung, 5 Stimmen).
const weihnachtslieder = [
  '00 - Partitur.pdf',
  '01 - Stimme 1 in C - Flöte.pdf',
  '02 - Stimme 1 in Es - Es-Klarinette, Es-Kornett.pdf',
  '03 - Stimme 1 in C - Oboe, C-Trompete 1, Mallets, Violine 1.pdf',
  '04 - Stimme 1 in B - B-Klarinette 1, Sopransaxophon, B-Trompete 1.pdf',
  '05 - Stimme 2 in B - B-Klarinette 2, B-Trompete 2.pdf',
  '06 - Stimme 2 in Es - Altsaxophon 1.pdf',
  '07 - Stimme 2 in C - C-Trompete 2, Violine 2.pdf',
  '08 - Stimme 3 in B - B-Klarinette 3, B-Trompete 3.pdf',
  '09 - Stimme 3 in C - Viola.pdf',
  '10 - Stimme 3 in F - F-Horn 1.pdf',
  '11 - Stimme 3 in Es - Altsaxophon 2, Es-Horn 1.pdf',
  '12 - Stimme 3 in C - Posaune 1, Bariton 1 (C).pdf',
  '13 - Stimme 3 in B - Tenorsaxophon 1, B-Posaune 1, B-Bariton 1.pdf',
  '14 - Stimme 4 in F - F-Horn 2.pdf',
  '15 - Stimme 4 in Es - Es-Horn 2.pdf',
  '16 - Stimme 4 in C - Fagott 1, Posaune 2, Bariton 2 (C), Cello 1.pdf',
  '17 - Stimme 4 in B - Tenorsaxophon 2, B-Posaune 2, B-Bariton 2.pdf',
  '18 - Stimme 5 in C - Fagott 2, Posaune 3, Bariton 3, Tuba, Bassgitarre, Kontrabass, Cello 2.pdf',
  '19 - Stimme 5 in B - Bassklarinette, B-Posaune 3, B-Bariton 3, B-Bass.pdf',
  '20 - Stimme 5 in Es - Baritonsaxophon, Es-Bass.pdf',
  '21 - Klavier, Orgel (optional).pdf',
  '22 - 5-Saiter-Bassgitarre (optional).pdf',
  '23 - Schlagzeug (optional).pdf',
  '24 - Tamburin, Schellen, Triangel (optional).pdf',
];

Song songOf(String title, List<String> files) => Song(
      id: title,
      title: title,
      folderName: title,
      remoteFolderPath: '/$title',
      parts: files.map((f) => VoiceMatcher.parsePartFileName(f, title, '/$title/$f')).toList(),
    );

String? bestFor(Song song, String instrument, int voice, [String? key]) {
  final profile = MusicianProfile(
    instrument: instrument,
    voiceNumber: voice,
    keyOrClef: key ?? MusicianProfile.getDefaultKey(instrument),
  );
  final match = VoiceMatcher.findDetailedMatchForSong(song, profile);
  return match == null || !match.isExact ? null : match.part.fileName.substring(0, 2);
}

void main() {
  group('Variable Besetzung: 35 Weihnachtslieder', () {
    final song = songOf('35 Weihnachtslieder', weihnachtslieder);

    test('jedes Instrument bekommt die Datei, in der es genannt ist', () {
      expect(bestFor(song, 'Flöte', 1), '01');
      expect(bestFor(song, 'Klarinette', 1), '04');
      expect(bestFor(song, 'Klarinette', 3), '08');
      expect(bestFor(song, 'Trompete', 1), '04');
      expect(bestFor(song, 'Trompete', 2), '05');
      expect(bestFor(song, 'Trompete', 3), '08');
      expect(bestFor(song, 'Trompete', 1, 'C'), '03');
      expect(bestFor(song, 'Altsaxophon', 1), '06');
      expect(bestFor(song, 'Altsaxophon', 2), '11');
      expect(bestFor(song, 'Tenorsaxophon', 2), '17');
      expect(bestFor(song, 'Baritonsaxophon', 1), '20');
      expect(bestFor(song, 'Waldhorn', 1), '10');
      expect(bestFor(song, 'Waldhorn', 2), '14');
      expect(bestFor(song, 'Posaune', 1), '12');
      expect(bestFor(song, 'Posaune', 3), '18');
      expect(bestFor(song, 'Posaune', 1, 'Bb'), '13');
      expect(bestFor(song, 'Bariton', 1, 'Bb'), '13');
      expect(bestFor(song, 'Tuba', 1), '18');
    });

    test('Tenorhorn und Flügelhorn weichen auf die passende B-Stimme aus', () {
      expect(bestFor(song, 'Tenorhorn', 1), '13');
      expect(bestFor(song, 'Tenorhorn', 2), '17');
      expect(bestFor(song, 'Flügelhorn', 1), '04');
    });

    test('Schlagzeug und Partitur laufen weiter über die bisherige Erkennung', () {
      expect(bestFor(song, 'Percussion', 1, ''), '23');
      expect(bestFor(song, 'Partitur', 0, ''), '00');
    });

    test('gilt im Digitalisierungs-Check als vollständig', () {
      expect(FlexParts.isFlexSong(song), isTrue);
      expect(DigitizationService.analyzeSong(song).missingParts, isEmpty);
    });
  });

  group('Variable Besetzung: andere Schreibweisen', () {
    test('Part-Nummer ohne Nummer am Instrument: Reihenfolge ergibt die Stimme', () {
      final song = songOf('The Christmas Song', [
        'The Christmas Song - Part 1 Bb Klarinette_Trompete.pdf',
        'The Christmas Song - Part 2 Bb Klarinette_Trompete.pdf',
        'The Christmas Song - Part 3 Bb Klarinette.pdf',
        'The Christmas Song - Part 3 F Horn.pdf',
        'The Christmas Song - Part 4 F Horn.pdf',
        'The Christmas Song - Part 4 Bb Tenorsaxophon_Bariton T.C..pdf',
        'The Christmas Song - Part 4 C Posaune_Bariton B.C..pdf',
        'The Christmas Song - Part 5 C Posaune_Bariton B.C..pdf',
        'The Christmas Song - Part 5 C Tuba.pdf',
      ]);
      String? file(String instrument, int voice, [String? key]) {
        final profile = MusicianProfile(
          instrument: instrument,
          voiceNumber: voice,
          keyOrClef: key ?? MusicianProfile.getDefaultKey(instrument),
        );
        return VoiceMatcher.findBestMatchForSong(song, profile)?.fileName.split(' - ').last;
      }

      expect(file('Trompete', 2), 'Part 2 Bb Klarinette_Trompete.pdf');
      expect(file('Klarinette', 3), 'Part 3 Bb Klarinette.pdf');
      expect(file('Waldhorn', 2), 'Part 4 F Horn.pdf');
      expect(file('Posaune', 2), 'Part 5 C Posaune_Bariton B.C..pdf');
      expect(file('Bariton', 1, 'Bb'), 'Part 4 Bb Tenorsaxophon_Bariton T.C..pdf');
      expect(file('Tuba', 1), 'Part 5 C Tuba.pdf');
    });

    test('Stimmen ohne Instrumentenangabe: Vorschlag nach Stimmung und Nummer', () {
      final song = songOf('Lieder zu Weihnachten', [
        'Lieder zu Weihnachten 1. Stimme in Bb hoch.pdf',
        'Lieder zu Weihnachten 1. Stimme in C hoch.pdf',
        'Lieder zu Weihnachten 2. Stimme in Bb hoch.pdf',
        'Lieder zu Weihnachten 2. Stimme in Es.pdf',
        'Lieder zu Weihnachten 3. Stimme in F.pdf',
        'Lieder zu Weihnachten 4. Stimme in C BC.pdf',
        'Lieder zu Weihnachten 4. Stimme in Es.pdf',
      ]);
      String? file(String instrument, int voice) => VoiceMatcher.findBestMatchForSong(
            song,
            MusicianProfile(
              instrument: instrument,
              voiceNumber: voice,
              keyOrClef: MusicianProfile.getDefaultKey(instrument),
            ),
          )?.fileName;

      expect(file('Trompete', 2), 'Lieder zu Weihnachten 2. Stimme in Bb hoch.pdf');
      expect(file('Flöte', 1), 'Lieder zu Weihnachten 1. Stimme in C hoch.pdf');
      expect(file('Altsaxophon', 1), 'Lieder zu Weihnachten 2. Stimme in Es.pdf');
      expect(file('Waldhorn', 1), 'Lieder zu Weihnachten 3. Stimme in F.pdf');
      expect(file('Tuba', 1), 'Lieder zu Weihnachten 4. Stimme in C BC.pdf');
    });

    test('gewöhnliche Einzelstimmen bleiben unberührt', () {
      expect(FlexParts.parse('Mentis - Bb Trompete 1.pdf'), isNull);
      expect(FlexParts.parse('Under Pressure - Percussion 4.pdf'), isNull);
      expect(FlexParts.parse('Alte Kameraden - Posaune 2 in C.pdf'), isNull);
    });
  });

  test('Upload-Ordner erscheinen nicht im Repertoire', () {
    expect(NextcloudService.isUploadFolder('00_Noten Upload'), isTrue);
    expect(NextcloudService.isUploadFolder('00_Upload'), isTrue);
    expect(NextcloudService.isUploadFolder('01_Aktuelle Noten'), isFalse);
    expect(NextcloudService.isUploadFolder('Uploader Medley'), isFalse);
  });

  testWidgets('Stimmenauswahl: Antippen öffnet die gewählte Stimme und sie bleibt offen', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final song = songOf('35 Weihnachtslieder', weihnachtslieder.take(6).toList());
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            child: const Text('öffnen'),
            onPressed: () => showModalBottomSheet(
              context: context,
              builder: (ctx) => VoiceSelectorSheet(
                song: song,
                currentPart: song.parts.first,
                profile: const MusicianProfile(instrument: 'Tuba', voiceNumber: 1),
                onSelectPart: (part) => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => Scaffold(body: Text('Noten: ${part.fileName}'))),
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('öffnen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('01 - Stimme 1 in C - Flöte.pdf'));
    await tester.pumpAndSettle();

    expect(find.text('Noten: 01 - Stimme 1 in C - Flöte.pdf'), findsOneWidget);
    expect(find.byType(VoiceSelectorSheet), findsNothing);
  });
}

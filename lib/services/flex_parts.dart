import '../models/musician_profile.dart';
import '../models/song.dart';

/// Ein Instrument, das in einer Sammelstimme genannt ist
/// (z. B. "B-Trompete 1" in "Stimme 1 in B - B-Klarinette 1, B-Trompete 1").
class FlexRole {
  final String instrument; // Anzeigename wie in VoiceMatcher.knownRealInstruments
  final int voice; // 0 = keine Nummer am Instrument
  final String key; // 'Bb', 'Eb', 'C', 'F' oder ''

  const FlexRole(this.instrument, this.voice, this.key);
}

/// Angaben aus dem Dateinamen einer Stimme in variabler Besetzung
/// ("Part 1 Bb …", "Stimme 3 in C - …", "2. Stimme in Es").
class FlexInfo {
  final int partNumber;
  final String key;
  final String clef; // 'TC', 'BC' oder ''
  final String range; // 'hoch', 'tief' oder ''
  final List<FlexRole> roles;
  final String label;

  const FlexInfo({
    required this.partNumber,
    required this.key,
    required this.clef,
    required this.range,
    required this.roles,
    required this.label,
  });
}

class FlexScore {
  final int score;
  final String reason;
  final int voice;

  const FlexScore(this.score, this.reason, this.voice);
}

/// Erkennung und Zuordnung von Noten in variabler Besetzung: Eine Datei gilt
/// für mehrere Instrumente, die Stimme ist als "Part/Stimme 1–5" nummeriert.
class FlexParts {
  static final Map<String, FlexInfo?> _cache = {};

  static const Map<String, String> _ordinalWords = {
    'erste': '1',
    'zweite': '2',
    'dritte': '3',
    'vierte': '4',
    'fünfte': '5',
    'fuenfte': '5',
  };

  /// Instrumentennamen als ganze Wörter (ohne Stimmungs-Vorsatz).
  /// Leerer Wert: Wort wird erkannt, aber keinem Instrument zugeordnet.
  static const Map<String, String> _roleAliases = {
    'floete': 'Flöte',
    'querfloete': 'Flöte',
    'flute': 'Flöte',
    'piccolo': 'Piccoloflöte',
    'oboe': 'Oboe',
    'fagott': 'Fagott',
    'bassoon': 'Fagott',
    'altklarinette': '',
    'alto clarinet': '',
    'bassklarinette': 'Bassklarinette',
    'bass clarinet': 'Bassklarinette',
    'klarinette': 'Klarinette',
    'clarinet': 'Klarinette',
    'sopransaxophon': 'Sopransaxophon',
    'sopransax': 'Sopransaxophon',
    'soprano saxophone': 'Sopransaxophon',
    'soprano sax': 'Sopransaxophon',
    'altsaxophon': 'Altsaxophon',
    'altsax': 'Altsaxophon',
    'alt sax': 'Altsaxophon',
    'alto saxophone': 'Altsaxophon',
    'alto sax': 'Altsaxophon',
    'tenorsaxophon': 'Tenorsaxophon',
    'tenorsax': 'Tenorsaxophon',
    'tenor saxophone': 'Tenorsaxophon',
    'tenor sax': 'Tenorsaxophon',
    'baritonsaxophon': 'Baritonsaxophon',
    'baritonsax': 'Baritonsaxophon',
    'baritone saxophone': 'Baritonsaxophon',
    'baritone sax': 'Baritonsaxophon',
    'bariton sax': 'Baritonsaxophon',
    'trompete': 'Trompete',
    'trumpet': 'Trompete',
    'kornett': 'Kornett',
    'cornet': 'Kornett',
    'fluegelhorn': 'Flügelhorn',
    'flugelhorn': 'Flügelhorn',
    'tenorhorn': 'Tenorhorn',
    'tenor horn': 'Tenorhorn',
    'waldhorn': 'Waldhorn',
    'horn': 'Waldhorn',
    'bariton': 'Bariton',
    'baritone': 'Bariton',
    'euphonium': 'Euphonium',
    'posaune': 'Posaune',
    'trombone': 'Posaune',
    'tuba': 'Tuba',
    'bassgitarre': 'E-Bass',
    'bass guitar': 'E-Bass',
    'e bass': 'E-Bass',
    'kontrabass': 'Kontrabass',
    'string bass': 'Kontrabass',
    'double bass': 'Kontrabass',
    'violine': 'Violine',
    'viola': 'Viola',
    'cello': 'Violoncello',
    'violoncello': 'Violoncello',
  };

  static String _keyOf(String token) {
    switch (token) {
      case 'b':
      case 'bb':
        return 'Bb';
      case 'es':
      case 'eb':
        return 'Eb';
      case 'c':
        return 'C';
      case 'f':
        return 'F';
    }
    return '';
  }

  static String _fold(String input) {
    var s = input.toLowerCase();
    s = s.replaceAll('ä', 'ae').replaceAll('ö', 'oe').replaceAll('ü', 'ue').replaceAll('ß', 'ss');
    s = s.replaceAll(RegExp(r'[\._\-\+,;/()&!]'), ' ');
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Liest die Angaben einer Sammelstimme aus dem Dateinamen.
  /// Liefert null, wenn die Datei keine nummerierte "Part/Stimme"-Angabe trägt.
  static FlexInfo? parse(String fileName) {
    if (_cache.containsKey(fileName)) return _cache[fileName];
    final info = _parse(fileName);
    if (_cache.length > 5000) _cache.clear();
    _cache[fileName] = info;
    return info;
  }

  static FlexInfo? _parse(String fileName) {
    final name = fileName.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');
    final lower = name.toLowerCase();

    int markerStart = -1;
    int markerEnd = -1;
    int partNumber = 0;

    final word = RegExp(r'(?:^|[^a-zäöüß])((?:part|stimmen?)\s*([1-9]))(?![0-9])').firstMatch(lower);
    final dotted = RegExp(r'(?:^|[^0-9])(([1-9])\.\s*stimmen?)(?![a-zäöüß])').firstMatch(lower);
    final ordinal =
        RegExp(r'(?:^|[^a-zäöüß])((erste|zweite|dritte|vierte|fünfte|fuenfte)\s+stimmen?)(?![a-zäöüß])')
            .firstMatch(lower);
    final m = word ?? dotted ?? ordinal;
    if (m == null) return null;
    final markerText = m.group(1)!;
    markerStart = m.end - markerText.length;
    markerEnd = m.end;
    final numberText = m.group(2)!;
    partNumber = int.parse(_ordinalWords[numberText] ?? numberText);

    // Bereich der Stimmenangabe: ab dem letzten " - " vor der Nummer (davor steht der Titel).
    final separator = name.lastIndexOf(' - ', markerStart);
    final regionStart = separator >= 0 ? separator + 3 : 0;
    final label = name.substring(regionStart).trim();

    var rest = name.substring(markerEnd);
    String key = '';
    final keyMatch =
        RegExp(r'^\s*(?:in\s*)?(bb|eb|es|b|c|f)(?![a-zäöüß0-9])', caseSensitive: false).firstMatch(rest);
    if (keyMatch != null) {
      key = _keyOf(keyMatch.group(1)!.toLowerCase());
      rest = rest.substring(keyMatch.end);
    }
    rest = '${name.substring(regionStart, markerStart)} $rest';

    String clef = '';
    final clefPattern = RegExp(r'(?<![A-Za-zÄÖÜäöüß])([TB])\.?C\.?(?![A-Za-zÄÖÜäöüß])');
    final clefMatch = clefPattern.firstMatch(rest);
    if (clefMatch != null) {
      clef = clefMatch.group(1) == 'T' ? 'TC' : 'BC';
      rest = rest.replaceAll(clefPattern, ' ');
    }

    rest = rest.replaceAllMapped(
      RegExp(r'\((bb|eb|es|b|c|f)\)', caseSensitive: false),
      (k) => ' keyx${k.group(1)!.toLowerCase()} ',
    );
    final folded = _fold(rest);
    final range = RegExp(r'\bhoch\b').hasMatch(folded)
        ? 'hoch'
        : (RegExp(r'\btief\b').hasMatch(folded) ? 'tief' : '');

    final tokens = folded.isEmpty ? <String>[] : folded.split(' ');
    final roles = <FlexRole>[];
    var i = 0;
    while (i < tokens.length) {
      String? instrument;
      var length = 0;
      if (i + 1 < tokens.length && _roleAliases.containsKey('${tokens[i]} ${tokens[i + 1]}')) {
        instrument = _roleAliases['${tokens[i]} ${tokens[i + 1]}'];
        length = 2;
      } else if (_roleAliases.containsKey(tokens[i])) {
        instrument = _roleAliases[tokens[i]];
        length = 1;
      }

      final previous = i > 0 ? tokens[i - 1] : '';
      var roleKey = _keyOf(previous);
      // "B-Bass" / "Es-Bass" meint die Tuba.
      if (instrument == null && tokens[i] == 'bass' && roleKey.isNotEmpty) {
        instrument = 'Tuba';
        length = 1;
      }
      if (instrument == null) {
        i++;
        continue;
      }

      var voice = 0;
      final before = RegExp(r'^([1-9])(?:st|nd|rd|th)$').firstMatch(previous);
      if (before != null) voice = int.parse(before.group(1)!);
      var next = i + length;
      if (next < tokens.length && RegExp(r'^[1-9]$').hasMatch(tokens[next])) {
        voice = int.parse(tokens[next]);
        next++;
      }
      if (next < tokens.length && tokens[next].startsWith('keyx')) {
        roleKey = _keyOf(tokens[next].substring(4));
        next++;
      }
      if (roleKey.isEmpty) roleKey = key;
      if (instrument == 'Klarinette' && roleKey == 'Eb') instrument = 'Es-Klarinette';
      if (instrument.isNotEmpty) roles.add(FlexRole(instrument, voice, roleKey));
      i = next;
    }

    return FlexInfo(
      partNumber: partNumber,
      key: key,
      clef: clef,
      range: range,
      roles: roles,
      label: label,
    );
  }

  /// Ein Stück gilt als variable Besetzung, wenn mindestens drei Stimmen so benannt sind.
  static bool isFlexSong(Song song) {
    var count = 0;
    for (final p in song.parts) {
      if (parse(p.fileName) != null && ++count >= 3) return true;
    }
    return false;
  }

  /// Abzug, wenn ein genanntes Instrument nur ersatzweise passt; null = passt nicht.
  static int? _compatibility(String role, String profile, String roleKey) {
    if (role == profile) return 0;
    bool pair(String a, String b) => (role == a && profile == b) || (role == b && profile == a);
    if (pair('Trompete', 'Kornett') || pair('Bariton', 'Euphonium')) return 0;
    if (pair('Trompete', 'Flügelhorn') || pair('Kornett', 'Flügelhorn')) return 5;
    if (profile == 'Tenorhorn' && (role == 'Bariton' || role == 'Euphonium') && roleKey != 'C') return 5;
    return null;
  }

  static String _wantedKey(MusicianProfile profile) {
    var key = profile.keyOrClef;
    if (key.isEmpty) key = MusicianProfile.getDefaultKey(profile.instrument);
    if (key.isEmpty || key.toLowerCase() == 'bass' || key.toLowerCase() == 'treble') return '';
    return key;
  }

  /// Übliche Verteilung der Instrumente auf die Stimmen 1–5 einer variablen Besetzung.
  static int _usualPart(String instrument, int voice, int maxPart) {
    final v = voice <= 0 ? 1 : voice;
    int target;
    switch (instrument) {
      case 'Flöte':
      case 'Piccoloflöte':
      case 'Oboe':
      case 'Es-Klarinette':
      case 'Sopransaxophon':
      case 'Violine':
        target = 1;
      case 'Klarinette':
      case 'Trompete':
      case 'Flügelhorn':
      case 'Kornett':
        target = v > 3 ? 3 : v;
      case 'Altsaxophon':
        target = v + 1 > 3 ? 3 : v + 1;
      case 'Waldhorn':
      case 'Tenorsaxophon':
      case 'Tenorhorn':
      case 'Viola':
        target = v + 2 > 4 ? 4 : v + 2;
      case 'Posaune':
      case 'Bariton':
      case 'Euphonium':
        target = v + 2;
      default:
        target = maxPart;
    }
    if (target > maxPart) target = maxPart;
    return target < 1 ? 1 : target;
  }

  static const Set<String> _highInstruments = {'Flöte', 'Piccoloflöte', 'Oboe', 'Es-Klarinette', 'Violine'};
  static const Set<String> _lowInstruments = {
    'Posaune', 'Tuba', 'Fagott', 'Bariton', 'Euphonium', 'E-Bass', 'Kontrabass', 'Violoncello',
  };

  /// Bewertet eine Sammelstimme für ein Profil. [siblings] sind alle Stimmen des Stücks:
  /// Steht am Instrument keine Nummer, ergibt sie sich aus der Reihenfolge der Stimmen,
  /// in denen das Instrument genannt ist (Horn in Part 3 und 4 → Horn 1 und 2).
  static FlexScore score(PartFile part, FlexInfo info, MusicianProfile profile, List<PartFile> siblings) {
    final instrument = profile.instrument;
    if (instrument == 'Percussion') return const FlexScore(0, 'Anderes Instrument', 0);

    final infos = <PartFile, FlexInfo>{};
    for (final s in siblings) {
      final parsed = parse(s.fileName);
      if (parsed != null) infos[s] = parsed;
    }
    infos[part] = info;
    final wantedKey = _wantedKey(profile);
    final explicitKey = profile.keyOrClef.isNotEmpty;

    FlexScore? best;
    for (final role in info.roles) {
      final penalty = _compatibility(role.instrument, instrument, role.key);
      if (penalty == null) continue;

      var voice = role.voice;
      if (voice == 0) {
        final sharing = infos.entries
            .where((e) => e.value.roles.any((r) =>
                r.voice == 0 &&
                r.key == role.key &&
                _compatibility(r.instrument, instrument, r.key) != null))
            .toList()
          ..sort((a, b) {
            final byPart = a.value.partNumber.compareTo(b.value.partNumber);
            return byPart != 0 ? byPart : a.key.fileName.compareTo(b.key.fileName);
          });
        if (sharing.length > 1) voice = sharing.indexWhere((e) => identical(e.key, part)) + 1;
      }

      var score = 60 - penalty;
      final label = StringBuffer(role.instrument);
      if (voice > 0) label.write(' $voice');
      if (role.key.isNotEmpty) label.write(' in ${role.key == 'Bb' ? 'B' : (role.key == 'Eb' ? 'Es' : role.key)}');
      String reason;
      if (profile.voiceNumber <= 0 || voice == 0 || voice == profile.voiceNumber) {
        score += 25;
        reason = 'Variable Besetzung: $label';
      } else {
        score -= 20;
        reason = 'Andere Stimme ($label)';
      }
      if (wantedKey.isNotEmpty && role.key.isNotEmpty) {
        if (role.key == wantedKey) {
          score += explicitKey ? 15 : 5;
        } else if (explicitKey) {
          score -= 10;
        }
      }
      score = score.clamp(0, 100);
      if (best == null || score > best.score) best = FlexScore(score, reason, voice);
    }
    if (best != null) return best;
    if (info.roles.isNotEmpty) return const FlexScore(0, 'Anderes Instrument', 0);

    // Stimme ohne Instrumentenangabe ("2. Stimme in Bb"): Vorschlag nach Stimmung
    // und üblicher Verteilung.
    if (wantedKey.isEmpty || info.key.isEmpty || info.key != wantedKey) {
      return const FlexScore(0, 'Andere Stimmung', 0);
    }
    var maxPart = 1;
    for (final other in infos.values) {
      if (other.partNumber > maxPart) maxPart = other.partNumber;
    }
    final target = _usualPart(instrument, profile.voiceNumber, maxPart);
    final keyLabel = info.key == 'Bb' ? 'B' : (info.key == 'Eb' ? 'Es' : info.key);
    if (info.partNumber != target) {
      final distance = (info.partNumber - target).abs();
      return FlexScore(46 - distance, 'Andere Stimme (${info.partNumber}. Stimme in $keyLabel)', 0);
    }
    var score = 86;
    final wantsHigh = _highInstruments.contains(instrument);
    final wantsLow = _lowInstruments.contains(instrument);
    if (info.range == 'hoch') score += wantsHigh ? 4 : (wantsLow ? -4 : -1);
    if (info.range == 'tief') score += wantsLow ? 4 : (wantsHigh ? -4 : -1);
    if (info.clef == 'BC') score += wantsLow && wantedKey == 'C' ? 4 : -4;
    if (info.clef == 'TC') score += wantedKey == 'Bb' && wantsLow ? 4 : -2;
    return FlexScore(score.clamp(0, 100), 'Variable Besetzung: ${info.partNumber}. Stimme in $keyLabel', 0);
  }
}

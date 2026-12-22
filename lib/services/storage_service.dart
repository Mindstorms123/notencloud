import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/musician_profile.dart';
import '../models/nextcloud_account.dart';
import '../models/pedal_settings.dart';
import '../models/song.dart';
import '../models/setlist.dart';
import '../models/konzertmeister_appointment.dart';
import 'konzertmeister_service.dart';
import 'voice_matcher.dart';
import 'web_score_store_stub.dart'
    if (dart.library.js_interop) 'web_score_store_web.dart';

class StorageService {
  static const _prefProfileKey = 'musician_profile';
  static const _prefAccountKey = 'nextcloud_account';
  static const _prefSongsCacheKey = 'cached_songs_index';
  static const _prefLocalSetlistsKey = 'local_setlists';
  static const _prefDefaultCategoryKey = 'default_repertoire_category';
  static const _prefLastActiveCategoryKey = 'last_active_repertoire_category';
  static const _prefPedalSettingsKey = 'pedal_settings';
  static const _prefIgnoredPartsKey = 'ignored_missing_parts';
  static const _prefAuditStatusFilterKey = 'audit_filter_status';
  static const _prefAuditCategoryKey = 'audit_filter_category';
  static const _prefAuditInstrumentKey = 'audit_filter_instrument';
  static const _prefAuditSortOptionKey = 'audit_filter_sort_option';
  static const _prefAuditModeKey = 'audit_filter_mode';
  static const _prefKonzertmeisterAppointmentsKey =
      'konzertmeister_appointments';
  static const _prefKonzertmeisterAssignmentsKey =
      'konzertmeister_setlist_assignments';
  static const _prefKonzertmeisterEnabledKey = 'konzertmeister_enabled';
  static const _prefKonzertmeisterUrlKey = 'konzertmeister_widget_url';
  static const _prefKonzertmeisterLastSyncKey = 'konzertmeister_last_sync';
  static const _prefSetupWebAppUrlKey = 'setup_web_app_url';
  static const _prefSetupClubNameKey = 'setup_club_name';

  final SharedPreferences _prefs;

  StorageService(this._prefs);

  static Future<StorageService> init() async {
    final prefs = await SharedPreferences.getInstance();
    final service = StorageService(prefs);
    await service._loadWebScoreIndex();
    return service;
  }

  // --- Digitization Audit Filter Preferences ---

  String? getAuditStatusFilter() => _prefs.getString(_prefAuditStatusFilterKey);
  Future<void> setAuditStatusFilter(String value) =>
      _prefs.setString(_prefAuditStatusFilterKey, value);

  String? getAuditCategory() => _prefs.getString(_prefAuditCategoryKey);
  Future<void> setAuditCategory(String value) =>
      _prefs.setString(_prefAuditCategoryKey, value);

  String? getAuditInstrument() => _prefs.getString(_prefAuditInstrumentKey);
  Future<void> setAuditInstrument(String value) =>
      _prefs.setString(_prefAuditInstrumentKey, value);

  String? getAuditSortOption() => _prefs.getString(_prefAuditSortOptionKey);
  Future<void> setAuditSortOption(String value) =>
      _prefs.setString(_prefAuditSortOptionKey, value);

  String? getAuditMode() => _prefs.getString(_prefAuditModeKey);
  Future<void> setAuditMode(String value) =>
      _prefs.setString(_prefAuditModeKey, value);

  // --- Category Preferences ---

  String getDefaultCategory() {
    return _prefs.getString(_prefDefaultCategoryKey) ?? 'Aktuelle Noten';
  }

  Future<void> setDefaultCategory(String category) async {
    await _prefs.setString(_prefDefaultCategoryKey, category);
  }

  String getLastActiveCategory() {
    return _prefs.getString(_prefLastActiveCategoryKey) ?? getDefaultCategory();
  }

  Future<void> setLastActiveCategory(String category) async {
    await _prefs.setString(_prefLastActiveCategoryKey, category);
  }

  // --- Profile ---

  MusicianProfile getProfile() {
    final jsonStr = _prefs.getString(_prefProfileKey);
    if (jsonStr == null) return MusicianProfile.defaultProfile();
    try {
      final profile = MusicianProfile.fromJson(
        jsonDecode(jsonStr) as Map<String, dynamic>,
      );
      if (profile.instrument == 'Schlagzeug' ||
          profile.instrument == 'Pauken' ||
          profile.instrument == 'Glockenspiel') {
        final migrated = profile.copyWith(instrument: 'Percussion');
        saveProfile(migrated);
        return migrated;
      }
      return profile;
    } catch (_) {
      return MusicianProfile.defaultProfile();
    }
  }

  /// Ob die Person ihr Instrument schon einmal gewählt hat (sonst gilt das Standardprofil).
  bool hasSavedProfile() => _prefs.containsKey(_prefProfileKey);

  Future<void> saveProfile(MusicianProfile profile) async {
    await _prefs.setString(_prefProfileKey, jsonEncode(profile.toJson()));
  }

  // --- Nextcloud Account ---

  NextcloudAccount getAccount() {
    final jsonStr = _prefs.getString(_prefAccountKey);
    if (jsonStr == null) {
      return const NextcloudAccount(serverUrl: '', username: '', password: '');
    }
    try {
      return NextcloudAccount.fromJson(
        jsonDecode(jsonStr) as Map<String, dynamic>,
      );
    } catch (_) {
      return const NextcloudAccount(serverUrl: '', username: '', password: '');
    }
  }

  Future<void> saveAccount(NextcloudAccount account) async {
    await _prefs.setString(_prefAccountKey, jsonEncode(account.toJson()));
  }

  String getSetupWebAppUrl() => _prefs.getString(_prefSetupWebAppUrlKey) ?? '';

  Future<void> setSetupWebAppUrl(String url) =>
      _prefs.setString(_prefSetupWebAppUrlKey, url);

  String getSetupClubName() => _prefs.getString(_prefSetupClubNameKey) ?? '';

  Future<void> setSetupClubName(String name) =>
      _prefs.setString(_prefSetupClubNameKey, name);

  bool hasDismissedInitialClubSetup(NextcloudAccount account) =>
      _prefs.getBool(_initialClubSetupDismissedKey(account)) ?? false;

  Future<void> dismissInitialClubSetup(NextcloudAccount account) =>
      _prefs.setBool(_initialClubSetupDismissedKey(account), true);

  String _initialClubSetupDismissedKey(NextcloudAccount account) =>
      'initial_club_setup_dismissed_${Uri.encodeComponent(account.serverUrl)}_${Uri.encodeComponent(account.username)}';

  void addMissingSetupConfigFields(
    Map<String, dynamic> config, {
    String? fallbackClubName,
  }) {
    if (!config.containsKey('webAppUrl')) {
      final webAppUrl = getSetupWebAppUrl().trim();
      if (webAppUrl.isNotEmpty) config['webAppUrl'] = webAppUrl;
    }
    if (!config.containsKey('clubName')) {
      final savedName = getSetupClubName().trim();
      final clubName = savedName.isNotEmpty
          ? savedName
          : fallbackClubName?.trim();
      if (clubName != null && clubName.isNotEmpty) {
        config['clubName'] = clubName;
      }
    }
  }

  // --- Web-safe in-memory score cache ---
  final Map<String, Uint8List> _webScoreCache = {};

  /// Web-App: dauerhafte Ablage der heruntergeladenen Noten im Browser.
  /// [_webStoredKeys] ist das beim Start geladene Verzeichnis dieser Ablage.
  final WebScoreStore _webScoreStore = WebScoreStore();
  final Set<String> _webStoredKeys = {};

  Future<void> _loadWebScoreIndex() async {
    if (!kIsWeb) return;
    try {
      _webStoredKeys.addAll(await _webScoreStore.keys());
    } catch (_) {
      // Ablage nicht verfügbar (z. B. privater Modus): Noten bleiben im Arbeitsspeicher.
    }
  }

  void cachePartBytes(String songId, String fileName, Uint8List bytes) {
    final key = '${songId}_$fileName';
    _webScoreCache[key] = bytes;
    if (kIsWeb) {
      _webScoreStore
          .write(key, bytes)
          .then((_) {
            _webStoredKeys.add(key);
          })
          .catchError((_) {});
    }
  }

  /// Nur der Arbeitsspeicher. Für Noten aus der dauerhaften Ablage [loadPartBytes] nutzen.
  Uint8List? getCachedPartBytes(String songId, String fileName) {
    return _webScoreCache['${songId}_$fileName'];
  }

  /// Web-App: Noten aus dem Arbeitsspeicher oder der dauerhaften Ablage.
  Future<Uint8List?> loadPartBytes(String songId, String fileName) async {
    final key = '${songId}_$fileName';
    final inMemory = _webScoreCache[key];
    if (inMemory != null) return inMemory;
    if (!kIsWeb || !_webStoredKeys.contains(key)) return null;
    try {
      final bytes = await _webScoreStore.read(key);
      if (bytes != null) {
        _webScoreCache[key] = bytes;
      } else {
        _webStoredKeys.remove(key);
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }

  bool hasCachedPartBytes(String songId, String fileName) {
    final key = '${songId}_$fileName';
    return _webScoreCache.containsKey(key) || _webStoredKeys.contains(key);
  }

  String? getWebAnnotation(String songId, String partId, int pageIndex) {
    return _prefs.getString('web_ann_${songId}_${partId}_$pageIndex');
  }

  Future<void> saveWebAnnotation(
    String songId,
    String partId,
    int pageIndex,
    String jsonStr,
  ) async {
    await _prefs.setString('web_ann_${songId}_${partId}_$pageIndex', jsonStr);
  }

  Future<void> deleteWebAnnotation(
    String songId,
    String partId,
    int pageIndex,
  ) async {
    await _prefs.remove('web_ann_${songId}_${partId}_$pageIndex');
  }

  // --- Offline Directory paths ---

  Future<Directory> getAppDocsDir() async {
    if (kIsWeb) {
      throw UnsupportedError(
        'Local filesystem paths not supported on web directly',
      );
    }
    return await getApplicationDocumentsDirectory();
  }

  Future<String> getLocalPdfPath(
    String songId,
    String fileName, {
    PartFile? part,
  }) async {
    if (kIsWeb) {
      return 'web://$songId/$fileName';
    }
    final docs = await getAppDocsDir();
    final safeSongId = songId.replaceAll(RegExp(r'[^\w\s-]'), '_');
    final safeFileName = fileName.replaceAll(RegExp(r'[^\w\s-\.]'), '_');
    final dir = Directory('${docs.path}/scores/$safeSongId');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final targetPath = '${dir.path}/$safeFileName';
    final targetFile = File(targetPath);
    if (await targetFile.exists()) {
      return targetPath;
    }

    // Auto-migration & legacy resolver:
    // If the exact target file doesn't exist yet, check if there's an older/alternate
    // downloaded file in this song's directory that matches this part.
    try {
      final existingFiles = dir.listSync().whereType<File>().toList();
      for (final f in existingFiles) {
        if (!f.path.toLowerCase().endsWith('.pdf')) continue;
        final base = f.path.split(Platform.pathSeparator).last;
        if (base == safeFileName) continue;

        // 1. Direct suffix match (e.g. "SongTitle - Trompete 1 in Bb.pdf" -> "Trompete 1 in Bb.pdf")
        if (base.toLowerCase().endsWith(safeFileName.toLowerCase())) {
          await f.rename(targetPath);
          return targetPath;
        }

        // 2. VoiceMatcher parsed match
        final expected =
            part ?? VoiceMatcher.parsePartFileName(fileName, songId, '');
        if (expected.detectedInstrument.isNotEmpty &&
            expected.detectedInstrument != 'Zusatzstimme') {
          final candidate = VoiceMatcher.parsePartFileName(base, songId, '');
          if (candidate.detectedInstrument == expected.detectedInstrument) {
            final voiceMatches =
                candidate.detectedVoice == expected.detectedVoice ||
                (expected.detectedVoice <= 1 && candidate.detectedVoice <= 1);
            if (voiceMatches) {
              await f.rename(targetPath);
              return targetPath;
            }
          }
        }
      }
    } catch (_) {}

    return targetPath;
  }

  /// Checks if a part is already downloaded locally, resolving legacy filenames if needed.
  Future<bool> isPartDownloaded(
    String songId,
    String fileName, {
    PartFile? part,
  }) async {
    if (kIsWeb) {
      return hasCachedPartBytes(songId, fileName);
    }
    try {
      final path = await getLocalPdfPath(songId, fileName, part: part);
      return await File(path).exists();
    } catch (_) {
      return false;
    }
  }

  /// Scans offline score directories to rename legacy files and delete redundant duplicates.
  Future<int> migrateAndDeduplicateScores(List<Song> songs) async {
    if (kIsWeb) return 0;
    int count = 0;
    try {
      final docs = await getAppDocsDir();
      final scoresDir = Directory('${docs.path}/scores');
      if (!await scoresDir.exists()) return 0;

      for (final song in songs) {
        final safeSongId = song.id.replaceAll(RegExp(r'[^\w\s-]'), '_');
        final songDir = Directory('${scoresDir.path}/$safeSongId');
        if (!await songDir.exists()) continue;

        final existingFiles = songDir.listSync().whereType<File>().toList();
        final pdfFiles = existingFiles
            .where((f) => f.path.toLowerCase().endsWith('.pdf'))
            .toList();
        if (pdfFiles.isEmpty) continue;

        for (final part in song.parts) {
          final safeFileName = part.fileName.replaceAll(
            RegExp(r'[^\w\s-\.]'),
            '_',
          );
          final targetPath = '${songDir.path}/$safeFileName';
          final targetFile = File(targetPath);
          final targetExists = await targetFile.exists();

          for (final f in List<File>.from(pdfFiles)) {
            final base = f.path.split(Platform.pathSeparator).last;
            if (base == safeFileName) continue;

            final isCandidate =
                base.toLowerCase().endsWith(safeFileName.toLowerCase()) ||
                (() {
                  final parsed = VoiceMatcher.parsePartFileName(
                    base,
                    song.id,
                    '',
                  );
                  return parsed.detectedInstrument == part.detectedInstrument &&
                      (parsed.detectedVoice == part.detectedVoice ||
                          (part.detectedVoice <= 1 &&
                              parsed.detectedVoice <= 1));
                })();

            if (isCandidate) {
              if (targetExists) {
                try {
                  await f.delete();
                  pdfFiles.remove(f);
                  count++;
                } catch (_) {}
              } else {
                try {
                  await f.rename(targetPath);
                  pdfFiles.remove(f);
                  count++;
                  break;
                } catch (_) {}
              }
            }
          }
        }
      }
    } catch (_) {}
    return count;
  }

  // --- Cached Songs Index ---

  /// Web-App: Der Browser-Speicher (localStorage) fasst nur rund 5 MB. Das
  /// Notenverzeichnis eines Vereins ist größer, deshalb liegt es dort
  /// komprimiert und zusätzlich für die laufende Sitzung im Arbeitsspeicher.
  static const _prefSongsCacheGzKey = 'cached_songs_index_gz';
  String? _songsCacheMemory;

  String? _readSongsCacheJson() {
    if (_songsCacheMemory != null) return _songsCacheMemory;
    if (kIsWeb) {
      final packed = _prefs.getString(_prefSongsCacheGzKey);
      if (packed != null) {
        try {
          return _songsCacheMemory = utf8.decode(
            GZipDecoder().decodeBytes(base64.decode(packed)),
          );
        } catch (_) {}
      }
    }
    return _prefs.getString(_prefSongsCacheKey);
  }

  List<Song> getCachedSongs() {
    final jsonStr = _readSongsCacheJson();
    if (jsonStr == null) return [];
    try {
      final list = jsonDecode(jsonStr) as List<dynamic>;
      final songs = list
          .map((e) => Song.fromJson(e as Map<String, dynamic>))
          .toList();
      return normalizeSongs(songs);
    } catch (_) {
      return [];
    }
  }

  static const _prefPendingAnnotationsKey = 'pending_annotation_uploads';
  static const _pendingSeparator = '\u0001';

  /// Notizseiten, die noch nicht in die Nextcloud übertragen werden konnten
  /// (z. B. bei der Probe ohne Internet), als (songId, partId, Seite).
  List<({String songId, String partId, int pageIndex})>
  getPendingAnnotationUploads() {
    final result = <({String songId, String partId, int pageIndex})>[];
    for (final entry
        in _prefs.getStringList(_prefPendingAnnotationsKey) ??
            const <String>[]) {
      final parts = entry.split(_pendingSeparator);
      final page = parts.length == 3 ? int.tryParse(parts[2]) : null;
      if (page != null) {
        result.add((songId: parts[0], partId: parts[1], pageIndex: page));
      }
    }
    return result;
  }

  Future<void> setAnnotationUploadPending(
    String songId,
    String partId,
    int pageIndex,
    bool pending,
  ) async {
    final key = [songId, partId, '$pageIndex'].join(_pendingSeparator);
    final list = List<String>.of(
      _prefs.getStringList(_prefPendingAnnotationsKey) ?? const <String>[],
    );
    final had = list.contains(key);
    if (pending == had) return;
    if (pending) {
      list.add(key);
    } else {
      list.remove(key);
    }
    await _prefs.setStringList(_prefPendingAnnotationsKey, list);
  }

  static const _prefPartRotationsKey = 'part_rotations';

  /// Um wie viele Vierteldrehungen (im Uhrzeigersinn) die Noten einer Stimme
  /// gedreht angezeigt werden – für Scans, die quer oder kopfüber abgelegt sind.
  int getPartRotation(String partId) {
    try {
      final raw = _prefs.getString(_prefPartRotationsKey);
      if (raw == null) return 0;
      final value = (jsonDecode(raw) as Map<String, dynamic>)[partId];
      return value is int ? value % 4 : 0;
    } catch (_) {
      return 0;
    }
  }

  Future<void> setPartRotation(String partId, int quarterTurns) async {
    Map<String, dynamic> map = {};
    try {
      final raw = _prefs.getString(_prefPartRotationsKey);
      if (raw != null) map = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {}
    final turns = quarterTurns % 4;
    if (turns == 0) {
      map.remove(partId);
    } else {
      map[partId] = turns;
    }
    await _prefs.setString(_prefPartRotationsKey, jsonEncode(map));
  }

  static const _prefLegacyPartIdsKey = 'legacy_part_ids';
  Map<String, List<String>>? _legacyPartIds;

  Map<String, List<String>> _loadLegacyPartIds() {
    if (_legacyPartIds != null) return _legacyPartIds!;
    final result = <String, List<String>>{};
    try {
      final raw = _prefs.getString(_prefLegacyPartIdsKey);
      if (raw != null) {
        (jsonDecode(raw) as Map<String, dynamic>).forEach((key, value) {
          result[key] = (value as List<dynamic>).cast<String>();
        });
      }
    } catch (_) {}
    return _legacyPartIds = result;
  }

  /// Frühere Kennung einer Stimme als (songId, partId), falls sie umbenannt
  /// wurde. Notizen, die noch unter der alten Kennung liegen, findet man so wieder.
  ({String songId, String partId})? getLegacyPartId(String partId) {
    final entry = _loadLegacyPartIds()[partId];
    if (entry == null || entry.length != 2) return null;
    return (songId: entry[0], partId: entry[1]);
  }

  /// Bringt Instrument-Erkennung und Kennungen der Stimmen auf den aktuellen
  /// Stand.
  ///
  /// Die Kennung einer Stimme muss auf jedem Gerät gleich sein: Nach ihr heißt
  /// die Notizdatei in der Nextcloud. Geräte mit einem älteren Notenverzeichnis
  /// führten Stimmen noch unter der Kennung, die beim ersten Einlesen galt, und
  /// fanden deshalb die Notizen anderer Geräte nicht.
  List<Song> normalizeSongs(List<Song> songs) {
    final legacy = _loadLegacyPartIds();
    var legacyChanged = false;
    try {
      final result = songs.map((song) {
        final sanitizedParts = song.parts.map((p) {
          final reparsed = VoiceMatcher.parsePartFileName(
            p.fileName,
            song.id,
            p.remotePath,
          );
          if (p.id != reparsed.id && !legacy.containsKey(reparsed.id)) {
            legacy[reparsed.id] = [p.songId, p.id];
            legacyChanged = true;
          }
          var inst = reparsed.detectedInstrument.trim();
          if (inst == 'Schlagzeug' ||
              inst == 'Pauken' ||
              inst == 'Glockenspiel') {
            inst = 'Percussion';
          }
          final validInst =
              (VoiceMatcher.knownRealInstruments.contains(inst) ||
                  inst == 'Partitur' ||
                  inst == 'Direktion' ||
                  inst == 'Zusatzstimme' ||
                  inst == 'Dokument')
              ? inst
              : 'Zusatzstimme';

          return p.copyWith(
            id: reparsed.id,
            songId: song.id,
            detectedInstrument: validInst,
            detectedVoice: reparsed.detectedVoice,
            detectedKey: reparsed.detectedKey,
            isCombinedVoice: reparsed.isCombinedVoice,
          );
        }).toList();
        return song.copyWith(parts: sanitizedParts);
      }).toList();
      if (legacyChanged) {
        _prefs
            .setString(_prefLegacyPartIdsKey, jsonEncode(legacy))
            .catchError((_) => false);
      }
      return result;
    } catch (_) {
      return songs;
    }
  }

  Future<void> saveCachedSongs(List<Song> songs) async {
    final list = songs.map((s) => s.toJson()).toList();
    final jsonStr = jsonEncode(list);
    if (!kIsWeb) {
      await _prefs.setString(_prefSongsCacheKey, jsonStr);
      return;
    }
    _songsCacheMemory = jsonStr;
    try {
      await _prefs.remove(_prefSongsCacheKey);
      final packed = base64.encode(
        GZipEncoder().encodeBytes(utf8.encode(jsonStr)),
      );
      await _prefs.setString(_prefSongsCacheGzKey, packed);
    } catch (_) {
      // Speicher des Browsers voll: Das Verzeichnis bleibt für diese Sitzung
      // im Arbeitsspeicher und wird beim nächsten Start neu geladen.
      try {
        await _prefs.remove(_prefSongsCacheGzKey);
      } catch (_) {}
    }
  }

  // --- Setlists Cache & Local Setlists ---

  List<Setlist> getLocalSetlists() {
    final jsonStr = _prefs.getString(_prefLocalSetlistsKey);
    if (jsonStr == null) return [];
    try {
      final list = jsonDecode(jsonStr) as List<dynamic>;
      return list
          .map((e) => Setlist.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveLocalSetlists(List<Setlist> setlists) async {
    final list = setlists.map((s) => s.toJson()).toList();
    await _prefs.setString(_prefLocalSetlistsKey, jsonEncode(list));
  }

  Future<void> upsertSetlist(Setlist setlist) async {
    final all = getLocalSetlists();
    final index = all.indexWhere((s) => s.id == setlist.id);
    if (index >= 0) {
      all[index] = setlist;
    } else {
      all.add(setlist);
    }
    await saveLocalSetlists(all);
  }

  Future<void> deleteSetlist(String id) async {
    final all = getLocalSetlists();
    all.removeWhere((s) => s.id == id);
    await saveLocalSetlists(all);
  }

  // --- Bluetooth Foot Pedal (Page Turner) ---

  PedalSettings getPedalSettings() {
    final jsonStr = _prefs.getString(_prefPedalSettingsKey);
    if (jsonStr == null) return PedalSettings.defaultSettings();
    try {
      final map = jsonDecode(jsonStr) as Map<String, dynamic>;
      return PedalSettings.fromJson(map);
    } catch (_) {
      return PedalSettings.defaultSettings();
    }
  }

  Future<void> savePedalSettings(PedalSettings settings) async {
    await _prefs.setString(
      _prefPedalSettingsKey,
      jsonEncode(settings.toJson()),
    );
  }

  // --- Ignored Missing Parts (Nicht im Original vorhanden) ---

  Map<String, List<String>> getIgnoredMissingPartsMap() {
    final jsonStr = _prefs.getString(_prefIgnoredPartsKey);
    if (jsonStr == null || jsonStr.isEmpty) return {};
    try {
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      return decoded.map((k, v) => MapEntry(k, (v as List).cast<String>()));
    } catch (_) {
      return {};
    }
  }

  List<String> getIgnoredMissingPartsForSong(String songId) {
    return getIgnoredMissingPartsMap()[songId] ?? const [];
  }

  Future<void> setPartIgnored(
    String songId,
    String partName,
    bool isIgnored,
  ) async {
    final map = getIgnoredMissingPartsMap();
    final list = map[songId] != null
        ? List<String>.from(map[songId]!)
        : <String>[];
    if (isIgnored) {
      if (!list.contains(partName)) list.add(partName);
    } else {
      list.remove(partName);
    }
    if (list.isEmpty) {
      map.remove(songId);
    } else {
      map[songId] = list;
    }
    await _prefs.setString(_prefIgnoredPartsKey, jsonEncode(map));
  }

  Future<void> setPartsIgnored(
    String songId,
    List<String> partNames,
    bool isIgnored,
  ) async {
    final map = getIgnoredMissingPartsMap();
    final list = map[songId] != null
        ? List<String>.from(map[songId]!)
        : <String>[];
    for (final p in partNames) {
      if (isIgnored) {
        if (!list.contains(p)) list.add(p);
      } else {
        list.remove(p);
      }
    }
    if (list.isEmpty) {
      map.remove(songId);
    } else {
      map[songId] = list;
    }
    await _prefs.setString(_prefIgnoredPartsKey, jsonEncode(map));
  }

  // --- Konzertmeister Kalender & Auftritte ---

  bool isKonzertmeisterEnabled() {
    // Ohne hinterlegten Kalender-Link des Vereins bleibt der Kalender zunächst aus.
    return _prefs.getBool(_prefKonzertmeisterEnabledKey) ??
        KonzertmeisterService.defaultUrl.isNotEmpty;
  }

  Future<void> setKonzertmeisterEnabled(bool enabled) async {
    await _prefs.setBool(_prefKonzertmeisterEnabledKey, enabled);
  }

  String getKonzertmeisterUrl() {
    return _prefs.getString(_prefKonzertmeisterUrlKey) ??
        KonzertmeisterService.defaultUrl;
  }

  Future<void> setKonzertmeisterUrl(String url) async {
    await _prefs.setString(_prefKonzertmeisterUrlKey, url);
  }

  DateTime? getKonzertmeisterLastSync() {
    final str = _prefs.getString(_prefKonzertmeisterLastSyncKey);
    if (str == null) return null;
    return DateTime.tryParse(str);
  }

  Future<void> setKonzertmeisterLastSync(DateTime dt) async {
    await _prefs.setString(
      _prefKonzertmeisterLastSyncKey,
      dt.toIso8601String(),
    );
  }

  List<KonzertmeisterAppointment> getCachedKonzertmeisterAppointments() {
    final jsonStr = _prefs.getString(_prefKonzertmeisterAppointmentsKey);
    if (jsonStr == null || jsonStr.isEmpty) return [];
    try {
      final list = jsonDecode(jsonStr) as List<dynamic>;
      return list
          .map(
            (e) =>
                KonzertmeisterAppointment.fromJson(e as Map<String, dynamic>),
          )
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveKonzertmeisterAppointments(
    List<KonzertmeisterAppointment> appointments,
  ) async {
    final list = appointments.map((a) => a.toJson()).toList();
    await _prefs.setString(
      _prefKonzertmeisterAppointmentsKey,
      jsonEncode(list),
    );
  }

  Map<String, String> getKonzertmeisterSetlistAssignments() {
    final jsonStr = _prefs.getString(_prefKonzertmeisterAssignmentsKey);
    if (jsonStr == null || jsonStr.isEmpty) return {};
    try {
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      return decoded.map((k, v) => MapEntry(k, v.toString()));
    } catch (_) {
      return {};
    }
  }

  String? getAssignedSetlistIdForAppointment(String appointmentId) {
    return getKonzertmeisterSetlistAssignments()[appointmentId];
  }

  String? getAssignedAppointmentIdForSetlist(String setlistId) {
    final map = getKonzertmeisterSetlistAssignments();
    for (final entry in map.entries) {
      if (entry.value == setlistId) {
        return entry.key;
      }
    }
    return null;
  }

  Future<void> setKonzertmeisterSetlistAssignment(
    String appointmentId,
    String? setlistId,
  ) async {
    final map = Map<String, String>.from(getKonzertmeisterSetlistAssignments());
    if (setlistId == null || setlistId.isEmpty) {
      map.remove(appointmentId);
    } else {
      map[appointmentId] = setlistId;
    }
    await _prefs.setString(_prefKonzertmeisterAssignmentsKey, jsonEncode(map));
  }

  /// Applies shared club configuration downloaded from Nextcloud
  Future<void> applyClubConfig(Map<String, dynamic> config) async {
    final webAppUrl = config['webAppUrl'];
    if (webAppUrl is String && webAppUrl.trim().isNotEmpty) {
      final uri = Uri.tryParse(webAppUrl.trim());
      if (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty) {
        await setSetupWebAppUrl(
          Uri.parse('${uri.scheme}://${uri.authority}${uri.path}').toString(),
        );
      }
    }
    final clubName = config['clubName'];
    if (clubName is String && clubName.trim().isNotEmpty) {
      await setSetupClubName(clubName.trim());
    } else {
      await _prefs.remove(_prefSetupClubNameKey);
    }
    if (config['konzertmeister'] is Map<String, dynamic>) {
      final km = config['konzertmeister'] as Map<String, dynamic>;
      if (km['enabled'] is bool) {
        await setKonzertmeisterEnabled(km['enabled'] as bool);
      }
      if (km['widgetUrl'] is String && (km['widgetUrl'] as String).isNotEmpty) {
        await setKonzertmeisterUrl(km['widgetUrl'] as String);
      }
    } else if (config['konzertmeisterWidgetUrl'] is String) {
      await setKonzertmeisterUrl(config['konzertmeisterWidgetUrl'] as String);
      await setKonzertmeisterEnabled(true);
    }
    if (config['defaultCategory'] is String &&
        (config['defaultCategory'] as String).isNotEmpty) {
      await setDefaultCategory(config['defaultCategory'] as String);
    }
  }
}

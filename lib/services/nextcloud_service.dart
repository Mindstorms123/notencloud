import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart' as xml;

import '../models/nextcloud_account.dart';
import '../models/song.dart';
import '../models/setlist.dart';
import '../models/annotation.dart';
import 'app_config.dart';
import 'voice_matcher.dart';

class NextcloudService {
  final NextcloudAccount account;
  final http.Client _client;

  NextcloudService(this.account, [http.Client? client])
    : _client = client ?? http.Client();

  Map<String, String> get _headers {
    final bytes = utf8.encode('${account.username}:${account.password}');
    final auth = base64.encode(bytes);
    return {
      'Authorization': 'Basic $auth',
      'OCS-APIREQUEST': 'true',
      'User-Agent': 'Notencloud/1.0',
    };
  }

  static bool forceProxyForTesting = false;

  /// Address of the CORS proxy used by the web build. Defaults to the
  /// proxy.php next to the app (shared webhosting); `config.json` or
  /// `--dart-define=NOTENCLOUD_PROXY_URL=…` can point elsewhere (see [AppConfig]).
  static String get proxyUrl => AppConfig.proxyUrl;

  /// Kennung des Web-Builds (Commit), beim Bauen gesetzt: `--dart-define=NOTENCLOUD_BUILD=…`
  static const String webBuild = String.fromEnvironment(
    'NOTENCLOUD_BUILD',
    defaultValue: 'lokal',
  );

  /// Resolves the URL for WebDAV requests.
  /// When running in browser (Web PWA), routes requests through the CORS proxy
  /// to bypass Hetzner Storage Share CORS restrictions.
  static Uri resolveUrl(Uri uri) {
    if (kIsWeb || forceProxyForTesting) {
      final target = uri.toString();
      return Uri.parse('$proxyUrl?url=${Uri.encodeComponent(target)}');
    }
    return uri;
  }

  /// Test connection to Nextcloud server and verify credentials
  Future<bool> testConnection() async {
    try {
      final statusUrl = resolveUrl(
        Uri.parse('${account.cleanServerUrl}/status.php'),
      );
      final statusRes = await _client
          .get(statusUrl)
          .timeout(const Duration(seconds: 10));

      if (statusRes.statusCode != 200) {
        return false;
      }

      // Check WebDAV credentials
      final davUrl = resolveUrl(Uri.parse(account.webDavBaseUrl));
      final davRes = await _client
          .send(
            http.Request('PROPFIND', davUrl)
              ..headers.addAll(_headers)
              ..headers['Depth'] = '0',
          )
          .timeout(const Duration(seconds: 10));

      return davRes.statusCode == 207 || davRes.statusCode == 200;
    } catch (e) {
      return false;
    }
  }

  /// Initialize Nextcloud Login Flow v2.
  /// Generates the browser login URL and poll credentials.
  static Future<({String loginUrl, String pollEndpoint, String pollToken})?>
  initLoginFlow(String serverUrl) async {
    try {
      var cleanServer = serverUrl.trim();
      if (!cleanServer.startsWith('http://') &&
          !cleanServer.startsWith('https://')) {
        cleanServer = 'https://$cleanServer';
      }
      cleanServer = cleanServer.replaceAll(RegExp(r'/+$'), '');

      final url = resolveUrl(Uri.parse('$cleanServer/index.php/login/v2'));
      final response = await http
          .post(url, headers: {'User-Agent': 'Notencloud/1.0'})
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final loginUrl = data['login'] as String?;
        final poll = data['poll'] as Map<String, dynamic>?;
        final pollEndpoint = poll?['endpoint'] as String?;
        final pollToken = poll?['token'] as String?;

        if (loginUrl != null && pollEndpoint != null && pollToken != null) {
          return (
            loginUrl: loginUrl,
            pollEndpoint: pollEndpoint,
            pollToken: pollToken,
          );
        }
      }
    } catch (_) {}
    return null;
  }

  /// Poll the login flow endpoint once.
  /// Returns credentials when approved by user in browser, or null if pending.
  static Future<({String server, String loginName, String appPassword})?>
  pollLoginFlow(String pollEndpoint, String pollToken) async {
    try {
      final url = resolveUrl(Uri.parse(pollEndpoint));
      final response = await http
          .post(
            url,
            headers: {
              'Content-Type': 'application/x-www-form-urlencoded',
              'User-Agent': 'Notencloud/1.0',
            },
            body: {'token': pollToken},
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final server = data['server'] as String? ?? '';
        final loginName = data['loginName'] as String? ?? '';
        final appPassword = data['appPassword'] as String? ?? '';
        if (loginName.isNotEmpty && appPassword.isNotEmpty) {
          return (
            server: server,
            loginName: loginName,
            appPassword: appPassword,
          );
        }
      }
    } catch (_) {}
    return null;
  }

  /// Helper to list items in a WebDAV folder
  Future<List<_DavItem>> _listFolder(String folderPath) async {
    final String fullUrl;
    if (folderPath.startsWith('http://') || folderPath.startsWith('https://')) {
      fullUrl = folderPath;
    } else if (folderPath.startsWith('/remote.php/dav/files/')) {
      fullUrl = '${account.cleanServerUrl}$folderPath';
    } else {
      final clean = folderPath.startsWith('/') ? folderPath : '/$folderPath';
      fullUrl = '${account.webDavBaseUrl}$clean';
    }
    final url = resolveUrl(Uri.parse(fullUrl));

    final request = http.Request('PROPFIND', url)
      ..headers.addAll(_headers)
      ..headers['Depth'] = '1';

    final response = await _client.send(request);
    if (response.statusCode != 207) return [];

    final body = await response.stream.bytesToString();
    final document = xml.XmlDocument.parse(body);

    final List<_DavItem> items = [];
    final responses = document.findAllElements('d:response').isNotEmpty
        ? document.findAllElements('d:response')
        : document.findAllElements('D:response');

    final requestPath = url.path.endsWith('/') ? url.path : '${url.path}/';
    final decodedRequestPath = Uri.decodeFull(requestPath);

    for (final res in responses) {
      final hrefEl = res.findElements('d:href').isNotEmpty
          ? res.findElements('d:href').first
          : res.findElements('D:href').firstOrNull;
      if (hrefEl == null) continue;

      final href = Uri.decodeFull(hrefEl.innerText);
      final normalizedHref = href.endsWith('/') ? href : '$href/';
      // Skip the folder itself (check both raw and decoded paths)
      if (normalizedHref == decodedRequestPath ||
          normalizedHref == requestPath ||
          normalizedHref.replaceAll(RegExp(r'/+$'), '') ==
              decodedRequestPath.replaceAll(RegExp(r'/+$'), '')) {
        continue;
      }

      final isCollection =
          res.findAllElements('d:collection').isNotEmpty ||
          res.findAllElements('D:collection').isNotEmpty;

      final segments = href.split('/').where((s) => s.isNotEmpty).toList();
      final name = segments.isNotEmpty ? segments.last : '';

      int size = 0;
      final lengthEl = res.findAllElements('d:getcontentlength').isNotEmpty
          ? res.findAllElements('d:getcontentlength').first
          : res.findAllElements('D:getcontentlength').firstOrNull;
      if (lengthEl != null) {
        size = int.tryParse(lengthEl.innerText) ?? 0;
      }

      String etag = '';
      final etagEl = res.findAllElements('d:getetag').isNotEmpty
          ? res.findAllElements('d:getetag').first
          : res.findAllElements('D:getetag').firstOrNull;
      if (etagEl != null) {
        etag = etagEl.innerText.replaceAll('"', '').trim();
      }

      items.add(
        _DavItem(
          href: href,
          name: name,
          isCollection: isCollection,
          size: size,
          etag: etag,
        ),
      );
    }

    return items;
  }

  /// Ordner wie "00_Noten Upload", in denen Noten vor dem Einsortieren liegen.
  static bool isUploadFolder(String folderName) => RegExp(
    r'(^|[^a-z])upload([^a-z]|$)',
    caseSensitive: false,
  ).hasMatch(folderName);

  /// Scan the root sheet music folder with fast incremental delta-sync.
  /// If [existingCachedSongs] are provided, any song whose ETag has not changed
  /// on Nextcloud will be reused instantly without triggering a WebDAV Depth: infinity scan!
  Future<List<Song>> scanLibrary({
    List<Song>? existingCachedSongs,
    Function(int current, int total)? onProgress,
  }) async {
    final rootFolder = account.cleanRootFolder;
    final rootItems = await _listFolder(rootFolder);
    final List<Song> songs = [];

    // Sanitize cached songs to eliminate any phantom category-as-song entries
    final sanitizedCached = (existingCachedSongs ?? []).where((s) {
      if (s.id == '01_Aktuelle Noten_01_Aktuelle Noten' ||
          s.id == '02_Ältere Noten_02_Ältere Noten')
        return false;
      if (s.folderName == '01_Aktuelle Noten' ||
          s.folderName == '02_Ältere Noten')
        return false;
      if ((s.title.toLowerCase() == 'aktuelle noten' ||
              s.title.toLowerCase() == 'ältere noten') &&
          s.parts.length > 50)
        return false;
      return true;
    }).toList();

    // Map existing cached songs by ID and folderName for instant lookup
    final Map<String, Song> cachedMap = {
      for (final s in sanitizedCached) s.id: s,
    };
    final Map<String, Song> cachedByFolderMap = {
      for (final s in sanitizedCached) s.folderName: s,
    };

    // Collect song folders that are either new or have changed ETags
    final List<
      ({
        String songId,
        String title,
        String folderName,
        String href,
        String category,
        String etag,
      })
    >
    songDirsToScan = [];

    for (final item in rootItems) {
      if (item.name.startsWith('.') || item.name == '_Setlisten') continue;
      // Ablage für noch nicht einsortierte Noten: erscheint nicht im Repertoire.
      if (isUploadFolder(item.name)) continue;

      if (item.isCollection) {
        final categoryName = Song.cleanTitleFromFolder(item.name);
        final subItems = await _listFolder(item.href);

        final subDirs = subItems.where((i) => i.isCollection).toList();
        final pdfs = subItems
            .where(
              (i) => !i.isCollection && i.name.toLowerCase().endsWith('.pdf'),
            )
            .toList();

        // Category folder containing songs
        for (final songDir in subDirs) {
          if (songDir.name.startsWith('.')) continue;
          // Guard: Never treat the category folder itself as a song!
          if (songDir.name == item.name || songDir.href == item.href) continue;
          if (Song.cleanTitleFromFolder(songDir.name).toLowerCase() ==
              categoryName.toLowerCase())
            continue;
          final songId = '${item.name}_${songDir.name}';
          final songTitle = Song.cleanTitleFromFolder(songDir.name);

          // Fast Delta Cache check:
          final cached = cachedMap[songId] ?? cachedByFolderMap[songDir.name];
          final isCacheValid =
              cached != null &&
              cached.parts.isNotEmpty &&
              cached.etag.isNotEmpty &&
              songDir.etag.isNotEmpty &&
              cached.etag == songDir.etag;

          if (isCacheValid) {
            // Unchanged: reuse parsed parts instantly without any network call,
            // but ensure part metadata matches latest VoiceMatcher rules.
            final refreshedParts = cached.parts.map((p) {
              final reparsed = VoiceMatcher.parsePartFileName(
                p.fileName,
                songId,
                p.remotePath,
              );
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
                detectedInstrument: validInst,
                detectedVoice: reparsed.detectedVoice,
                detectedKey: reparsed.detectedKey,
                isCombinedVoice: reparsed.isCombinedVoice,
              );
            }).toList();

            songs.add(
              cached.copyWith(
                id: songId,
                title: songTitle,
                category: categoryName,
                remoteFolderPath: songDir.href,
                etag: songDir.etag,
                lastSynced: DateTime.now(),
                parts: refreshedParts,
              ),
            );
          } else {
            // New or modified: queue for deep scan
            songDirsToScan.add((
              songId: songId,
              title: songTitle,
              folderName: songDir.name,
              href: songDir.href,
              category: categoryName,
              etag: songDir.etag,
            ));
          }
        }

        // Loose PDFs directly in folder (e.g. "03_Unsortiert")
        if (pdfs.isNotEmpty) {
          if (subDirs.isEmpty) {
            final songId = item.name;
            final songTitle = categoryName;
            final parts = pdfs
                .map(
                  (p) => VoiceMatcher.parsePartFileName(p.name, songId, p.href),
                )
                .toList();
            songs.add(
              Song(
                id: songId,
                title: songTitle,
                folderName: item.name,
                remoteFolderPath: item.href,
                category: categoryName,
                parts: parts,
                lastSynced: DateTime.now(),
                etag: item.etag,
              ),
            );
          } else {
            for (final pdf in pdfs) {
              final songId = pdf.name;
              final songTitle = Song.cleanTitleFromFolder(
                pdf.name.replaceAll(
                  RegExp(r'\.pdf$', caseSensitive: false),
                  '',
                ),
              );
              final part = VoiceMatcher.parsePartFileName(
                pdf.name,
                songId,
                pdf.href,
              );
              songs.add(
                Song(
                  id: songId,
                  title: songTitle,
                  folderName: item.name,
                  remoteFolderPath: pdf.href,
                  category: categoryName,
                  parts: [part],
                  lastSynced: DateTime.now(),
                  etag: pdf.etag,
                ),
              );
            }
          }
        }
      }
    }

    // Now scan only the new/modified song folders
    final totalToScan = songDirsToScan.length;
    if (totalToScan > 0) {
      int processed = 0;
      const batchSize = 8;

      for (int i = 0; i < songDirsToScan.length; i += batchSize) {
        final end = (i + batchSize < songDirsToScan.length)
            ? i + batchSize
            : songDirsToScan.length;
        final batch = songDirsToScan.sublist(i, end);

        final batchResults = await Future.wait(
          batch.map((s) async {
            final parts = await _scanSongFolder(s.href, s.songId);
            return Song(
              id: s.songId,
              title: s.title,
              folderName: s.folderName,
              remoteFolderPath: s.href,
              category: s.category,
              parts: parts,
              lastSynced: DateTime.now(),
              etag: s.etag,
            );
          }),
        );

        songs.addAll(batchResults.where((s) => s.parts.isNotEmpty));
        processed += batch.length;
        if (onProgress != null) {
          onProgress(processed, totalToScan);
        }
      }
    }

    songs.sort((a, b) => a.title.compareTo(b.title));
    return songs;
  }

  /// Scans all parts in a song folder using Depth: infinity for maximum speed
  Future<List<PartFile>> _scanSongFolder(
    String songFolderHref,
    String songId,
  ) async {
    final url = resolveUrl(
      Uri.parse('${account.cleanServerUrl}$songFolderHref'),
    );
    final request = http.Request('PROPFIND', url)
      ..headers.addAll(_headers)
      ..headers['Depth'] = 'infinity';

    http.StreamedResponse response;
    try {
      response = await _client.send(request);
    } catch (_) {
      return [];
    }

    if (response.statusCode != 207) {
      return [];
    }

    final body = await response.stream.bytesToString();
    final document = xml.XmlDocument.parse(body);

    final List<PartFile> parts = [];
    final responses = document.findAllElements('d:response').isNotEmpty
        ? document.findAllElements('d:response')
        : document.findAllElements('D:response');

    final cleanSongHref = songFolderHref.endsWith('/')
        ? songFolderHref
        : '$songFolderHref/';

    for (final res in responses) {
      final hrefEl = res.findElements('d:href').isNotEmpty
          ? res.findElements('d:href').first
          : res.findElements('D:href').firstOrNull;
      if (hrefEl == null) continue;

      final href = Uri.decodeFull(hrefEl.innerText);
      if (href.endsWith('/') || !href.toLowerCase().endsWith('.pdf')) continue;

      final segments = href.split('/').where((s) => s.isNotEmpty).toList();
      final fileName = segments.last;

      String instrumentHint = '';
      if (segments.length >= 2) {
        final parentSegment = segments[segments.length - 2];
        if (!cleanSongHref.contains('/$parentSegment/')) {
          instrumentHint = parentSegment;
        }
      }

      int size = 0;
      final lengthEl = res.findAllElements('d:getcontentlength').isNotEmpty
          ? res.findAllElements('d:getcontentlength').first
          : res.findAllElements('D:getcontentlength').firstOrNull;
      if (lengthEl != null) {
        size = int.tryParse(lengthEl.innerText) ?? 0;
      }

      final part = VoiceMatcher.parsePartFileName(
        fileName,
        songId,
        href,
        instrumentHint: instrumentHint,
      );

      parts.add(part.copyWith(fileSizeBytes: size));
    }

    parts.sort((a, b) => a.fileName.compareTo(b.fileName));
    return parts;
  }

  /// Download a PDF part file as raw bytes (Uint8List).
  /// Works across all platforms including Web (WASM/CanvasKit) without dart:io File dependency.
  Future<Uint8List> downloadPartBytes(
    PartFile part, {
    Function(double progress)? onProgress,
  }) async {
    final url = resolveUrl(
      Uri.parse('${account.cleanServerUrl}${part.remotePath}'),
    );
    final request = http.Request('GET', url)..headers.addAll(_headers);

    final streamedResponse = await _client.send(request);
    if (streamedResponse.statusCode != 200) {
      throw Exception('Fehler beim Download (${streamedResponse.statusCode})');
    }

    final totalBytes = streamedResponse.contentLength ?? 0;
    int receivedBytes = 0;
    final chunks = <List<int>>[];

    await for (final chunk in streamedResponse.stream) {
      chunks.add(chunk);
      receivedBytes += chunk.length;
      if (totalBytes > 0 && onProgress != null) {
        onProgress(receivedBytes / totalBytes);
      }
    }

    final bytes = Uint8List(receivedBytes);
    int offset = 0;
    for (final chunk in chunks) {
      bytes.setRange(offset, offset + chunk.length, chunk);
      offset += chunk.length;
    }
    return bytes;
  }

  /// Download a PDF part file to the local device
  Future<File> downloadPart(
    PartFile part,
    String localDestinationPath, {
    Function(double progress)? onProgress,
  }) async {
    final bytes = await downloadPartBytes(part, onProgress: onProgress);
    final file = File(localDestinationPath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// Returns the relative paths for setlists to try, in priority order:
  /// 1. `/_Setlisten` (shared across the entire orchestra / group Aktive with full read/write 31)
  /// 2. `${account.cleanRootFolder}/_Setlisten` (e.g. `/Noten/_Setlisten` if available inside Noten)
  List<String> get _candidateSetlistPaths {
    final list = <String>['/_Setlisten'];
    final rootSetlists = '${account.cleanRootFolder}/_Setlisten';
    if (!list.contains(rootSetlists)) {
      list.add(rootSetlists);
    }
    return list;
  }

  /// Ensures that a writable setlist directory exists on Nextcloud
  Future<bool> ensureSetlistFolderExists() async {
    // Try /_Setlisten first (our primary writable shared group folder)
    final rootOk = await ensureDirectoryExists('/_Setlisten');
    if (rootOk) return true;

    // Fall back to cleanRootFolder/_Setlisten
    final altPath = '${account.cleanRootFolder}/_Setlisten';
    return await ensureDirectoryExists(altPath);
  }

  /// Fetch all setlists from Nextcloud (checking both `/_Setlisten` and `${account.cleanRootFolder}/_Setlisten`)
  Future<List<Setlist>> fetchSetlists() async {
    await ensureSetlistFolderExists();

    final Map<String, Setlist> setlistsById = {};

    for (final path in _candidateSetlistPaths) {
      final url = resolveUrl(Uri.parse('${account.webDavBaseUrl}$path'));
      try {
        final request = http.Request('PROPFIND', url)
          ..headers.addAll(_headers)
          ..headers['Depth'] = '1';

        final response = await _client.send(request);
        if (response.statusCode != 207) continue;

        final body = await response.stream.bytesToString();
        final document = xml.XmlDocument.parse(body);

        final responses = document.findAllElements('d:response').isNotEmpty
            ? document.findAllElements('d:response')
            : document.findAllElements('D:response');

        for (final res in responses) {
          final hrefEl = res.findElements('d:href').isNotEmpty
              ? res.findElements('d:href').first
              : res.findElements('D:href').firstOrNull;
          if (hrefEl == null) continue;

          final href = Uri.decodeFull(hrefEl.innerText);
          if (!href.toLowerCase().endsWith('.json')) continue;

          // Download and parse setlist JSON
          try {
            final getUrl = resolveUrl(
              Uri.parse('${account.cleanServerUrl}$href'),
            );
            final getRes = await _client.get(getUrl, headers: _headers);
            if (getRes.statusCode == 200) {
              final jsonMap = jsonDecode(
                utf8.decode(getRes.bodyBytes),
              ) as Map<String, dynamic>;
              final s = Setlist.fromJson(jsonMap)
                  .copyWith(isSyncedWithCloud: true);
              setlistsById[s.id] = s;
            }
          } catch (_) {}
        }
      } catch (_) {}
    }

    return setlistsById.values.toList();
  }

  /// Check write permission for the setlists folder
  Future<bool> hasSetlistWritePermission() async {
    return await ensureSetlistFolderExists();
  }

  /// Upload a setlist JSON file to Nextcloud
  Future<bool> uploadSetlist(Setlist setlist) async {
    final content = jsonEncode(setlist.toJson());

    // Try each candidate path (/_Setlisten, then /Noten/_Setlisten)
    for (final path in _candidateSetlistPaths) {
      final ok = await ensureDirectoryExists(path);
      if (!ok) continue;

      final setlistFilePath = '$path/${setlist.id}.json';
      final url = resolveUrl(
        Uri.parse('${account.webDavBaseUrl}$setlistFilePath'),
      );

      try {
        final res = await _client.put(
          url,
          headers: {
            ..._headers,
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: utf8.encode(content),
        );

        if (res.statusCode == 201 || res.statusCode == 204) {
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  /// Delete a setlist JSON file from Nextcloud
  Future<bool> deleteSetlist(String setlistId) async {
    bool anyDeleted = false;
    for (final path in _candidateSetlistPaths) {
      final setlistFilePath = '$path/$setlistId.json';
      final url = resolveUrl(
        Uri.parse('${account.webDavBaseUrl}$setlistFilePath'),
      );

      try {
        final res = await _client.delete(url, headers: _headers);
        if (res.statusCode == 204 ||
            res.statusCode == 200 ||
            res.statusCode == 404) {
          anyDeleted = true;
        }
      } catch (_) {}
    }
    return anyDeleted;
  }

  /// Fetch shared Konzertmeister gig-to-setlist assignments from Nextcloud
  Future<Map<String, String>> fetchKonzertmeisterAssignments() async {
    for (final path in _candidateSetlistPaths) {
      final filePath = '$path/konzertmeister_assignments.json';
      final url = resolveUrl(Uri.parse('${account.webDavBaseUrl}$filePath'));
      try {
        final res = await _client.get(url, headers: _headers);
        if (res.statusCode == 200) {
          final decoded = jsonDecode(utf8.decode(res.bodyBytes));
          if (decoded is Map<String, dynamic>) {
            final rawMap = decoded['assignments'] ?? decoded;
            if (rawMap is Map<String, dynamic>) {
              return rawMap.map((k, v) => MapEntry(k.toString(), v.toString()));
            }
          }
        }
      } catch (_) {}
    }
    return {};
  }

  /// Upload shared Konzertmeister gig-to-setlist assignments to Nextcloud
  Future<bool> uploadKonzertmeisterAssignments(
    Map<String, String> assignments,
  ) async {
    final payload = {
      'version': 1,
      'updatedAt': DateTime.now().toIso8601String(),
      'updatedBy': account.username,
      'assignments': assignments,
    };
    final content = jsonEncode(payload);

    for (final path in _candidateSetlistPaths) {
      final ok = await ensureDirectoryExists(path);
      if (!ok) continue;

      final filePath = '$path/konzertmeister_assignments.json';
      final url = resolveUrl(Uri.parse('${account.webDavBaseUrl}$filePath'));

      try {
        final res = await _client.put(
          url,
          headers: {
            ..._headers,
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: utf8.encode(content),
        );
        if (res.statusCode == 201 ||
            res.statusCode == 204 ||
            res.statusCode == 200) {
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  /// Fetch shared club configuration (Konzertmeister URL, default settings) from Nextcloud
  Future<Map<String, dynamic>?> fetchClubConfig() async {
    for (final path in _candidateSetlistPaths) {
      for (final fileName in [
        'club_config.json',
        'konzertmeister_config.json',
      ]) {
        final filePath = '$path/$fileName';
        final url = resolveUrl(Uri.parse('${account.webDavBaseUrl}$filePath'));
        final res = await _client.get(url, headers: _headers);
        if (res.statusCode == 404) continue;
        if (res.statusCode != 200) {
          throw HttpException(
            'Nextcloud returned HTTP ${res.statusCode} while fetching club configuration.',
            uri: url,
          );
        }

        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException(
            'Nextcloud club configuration must be a JSON object.',
          );
        }
        return decoded;
      }
    }
    return null;
  }

  /// Upload shared club configuration to Nextcloud so all members receive it
  Future<bool> uploadClubConfig(Map<String, dynamic> config) async {
    final payload = {
      ...config,
      'updatedAt': DateTime.now().toIso8601String(),
      'updatedBy': account.username,
    };
    final content = jsonEncode(payload);

    for (final path in _candidateSetlistPaths) {
      final ok = await ensureDirectoryExists(path);
      if (!ok) continue;

      final filePath = '$path/club_config.json';
      final url = resolveUrl(Uri.parse('${account.webDavBaseUrl}$filePath'));

      try {
        final res = await _client.put(
          url,
          headers: {
            ..._headers,
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: utf8.encode(content),
        );
        if (res.statusCode == 201 ||
            res.statusCode == 204 ||
            res.statusCode == 200) {
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  /// Ensures that all directory levels exist on Nextcloud, creating missing ones via MKCOL
  Future<bool> ensureDirectoryExists(String relativePath) async {
    final clean = relativePath.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    final segments = clean.split('/');
    var currentPath = '';

    _lastDirCheckOffline = false;
    Future<int> probe(Uri url) async {
      final req = http.Request('PROPFIND', url)
        ..headers.addAll(_headers)
        ..headers['Depth'] = '0';
      return (await _client.send(req)).statusCode;
    }

    for (final seg in segments) {
      if (seg.isEmpty) continue;
      currentPath += '/$seg';
      // Schon gesehen: nicht bei jeder Notiz erneut nachfragen.
      if (_knownDirs.contains(currentPath)) continue;
      final url = resolveUrl(Uri.parse('${account.webDavBaseUrl}$currentPath'));

      try {
        final status = await probe(url);
        if (status == 404) {
          final mkcolReq = http.Request('MKCOL', url)..headers.addAll(_headers);
          final mkcolRes = await _client.send(mkcolReq);
          if (mkcolRes.statusCode != 201 && mkcolRes.statusCode != 405) {
            // Ein paralleler Vorgang kann den Ordner gerade angelegt haben
            // (Nextcloud antwortet dann z. B. mit „gesperrt“): noch einmal nachsehen.
            final again = await probe(url);
            if (again < 200 || again >= 300) return false;
          }
          _knownDirs.add(currentPath);
        } else if (status >= 200 && status < 300) {
          // Vorhanden. Andere Antworten (z. B. vorübergehende Fehler) gelten wie
          // bisher nicht als Abbruchgrund, werden aber auch nicht gemerkt.
          _knownDirs.add(currentPath);
        }
      } catch (_) {
        _lastDirCheckOffline = true;
        return false;
      }
    }
    return true;
  }

  /// Ob [ensureDirectoryExists] zuletzt an fehlender Verbindung scheiterte.
  bool _lastDirCheckOffline = false;

  /// Ordner, deren Existenz in dieser Sitzung schon bestätigt wurde.
  final Set<String> _knownDirs = {};

  /// Warum der letzte Upload einer Notiz fehlgeschlagen ist (sonst null).
  String? lastAnnotationUploadError;

  /// Ob der letzte Upload an fehlender Verbindung scheiterte (und nicht an
  /// einer Ablehnung durch die Nextcloud).
  bool lastAnnotationUploadOffline = false;

  /// Mögliche Ablageorte der Notizen eines Stücks, in dieser Reihenfolge:
  ///   1. im Notenordner des Vereins (`<Notenordner>/_Notizen/<user>/<stück>`)
  ///   2. im eigenen Bereich des Benutzers (`/_Notizen/<user>/<stück>`)
  ///
  /// Der Notenordner ist für normale Mitglieder oft nur lesbar. Dann scheiterte
  /// das Speichern früher ganz und Notizen blieben auf dem Gerät. Der eigene
  /// Bereich ist immer beschreibbar – so wie bei den Setlisten.
  List<String> _annotationDirs(String songId) {
    final safeUser = account.username.replaceAll(RegExp(r'[^\w\s-]'), '_');
    final safeSongId = songId.replaceAll(RegExp(r'[^\w\s-]'), '_');
    final suffix = '/_Notizen/$safeUser/$safeSongId';
    final root = account.cleanRootFolder == '/' ? '' : account.cleanRootFolder;
    return {'$root$suffix', suffix}.toList();
  }

  /// Ablageort, an dem das Speichern zuletzt geklappt hat (Index in
  /// [_annotationDirs]); erspart bei jeder Notiz den Fehlversuch im Notenordner.
  int? _writableAnnotationDir;

  /// Ob beim letzten Abruf ein Ablageort nicht erreichbar war. Dann heißt
  /// „nichts gefunden“ nicht, dass in der Nextcloud nichts liegt.
  bool lastAnnotationDownloadFailed = false;

  static String _annotationFileName(String partId, int pageIndex) {
    final safePartId = partId.replaceAll(RegExp(r'[^\w\s-]'), '_');
    return '${safePartId}_p$pageIndex.json';
  }

  Future<void> _annotationQueue = Future<void>.value();
  final Map<String, PageAnnotations> _pendingAnnotations = {};

  /// Upload a user's page annotations to Nextcloud `_Notizen/<user>/<songId>/<partId>_p<page>.json`
  ///
  /// Uploads laufen nacheinander, nicht gleichzeitig: Jeder Strich löst einen
  /// aus, und parallele Uploads legten dieselben Ordner mehrfach an und kamen
  /// sich in der Nextcloud in die Quere. Folgen mehrere Änderungen derselben
  /// Seite schnell aufeinander, wird nur der neueste Stand übertragen.
  Future<bool> uploadPageAnnotations(
    String songId,
    String partId,
    PageAnnotations annotations,
  ) {
    final key = '$songId/${_annotationFileName(partId, annotations.pageIndex)}';
    _pendingAnnotations[key] = annotations;

    final result = _annotationQueue.then((_) async {
      final latest = _pendingAnnotations.remove(key);
      // Ein früherer Durchlauf hat diesen Stand bereits mitgenommen.
      if (latest == null) return lastAnnotationUploadError == null;
      for (var attempt = 0; attempt < 2; attempt++) {
        if (await _uploadPageAnnotationsOnce(songId, partId, latest))
          return true;
        await Future<void>.delayed(const Duration(milliseconds: 800));
      }
      return false;
    });
    _annotationQueue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<bool> _uploadPageAnnotationsOnce(
    String songId,
    String partId,
    PageAnnotations annotations,
  ) async {
    final dirs = _annotationDirs(songId);
    final fileName = _annotationFileName(partId, annotations.pageIndex);
    final body = utf8.encode(jsonEncode(annotations.toJson()));
    lastAnnotationUploadError = null;
    lastAnnotationUploadOffline = false;

    final order = <int>[
      if (_writableAnnotationDir != null &&
          _writableAnnotationDir! < dirs.length)
        _writableAnnotationDir!,
      for (var i = 0; i < dirs.length; i++)
        if (i != _writableAnnotationDir) i,
    ];

    String? error;
    for (final index in order) {
      final dir = dirs[index];
      if (!await ensureDirectoryExists(dir)) {
        if (_lastDirCheckOffline) {
          error = 'Keine Verbindung zur Nextcloud.';
          lastAnnotationUploadOffline = true;
          break; // ohne Netz hilft auch der andere Ablageort nicht
        }
        error =
            'Der Ordner „$dir“ ließ sich in der Nextcloud nicht anlegen (fehlt das Schreibrecht?).';
        continue;
      }
      try {
        final res = await _client.put(
          resolveUrl(Uri.parse('${account.webDavBaseUrl}$dir/$fileName')),
          headers: {
            ..._headers,
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: body,
        );
        if (res.statusCode == 201 || res.statusCode == 204) {
          _writableAnnotationDir = index;
          return true;
        }
        error =
            'Die Nextcloud hat das Speichern in „$dir“ abgelehnt (Status ${res.statusCode}).';
      } catch (e) {
        error = 'Keine Verbindung zur Nextcloud ($e).';
        lastAnnotationUploadOffline = true;
      }
    }
    lastAnnotationUploadError = error;
    return false;
  }

  /// Download a user's page annotations from Nextcloud.
  ///
  /// Sieht an allen Ablageorten nach und nimmt die neueste Fassung – ein
  /// anderes Gerät kann die Notiz an einem anderen Ort abgelegt haben.
  Future<PageAnnotations?> downloadPageAnnotations(
    String songId,
    String partId,
    int pageIndex,
  ) async {
    final fileName = _annotationFileName(partId, pageIndex);
    PageAnnotations? newest;
    lastAnnotationDownloadFailed = false;
    for (final dir in _annotationDirs(songId)) {
      try {
        final res = await _client.get(
          resolveUrl(Uri.parse('${account.webDavBaseUrl}$dir/$fileName')),
          headers: _headers,
        );
        if (res.statusCode != 200) {
          if (res.statusCode != 404) lastAnnotationDownloadFailed = true;
          continue;
        }
        final found = PageAnnotations.fromJson(
          jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>,
        ).copyWith(isSyncedWithCloud: true);
        final foundTime = found.updatedAt;
        final newestTime = newest?.updatedAt;
        if (newest == null ||
            (foundTime != null &&
                (newestTime == null || foundTime.isAfter(newestTime)))) {
          newest = found;
        }
      } catch (_) {
        lastAnnotationDownloadFailed = true;
      }
    }
    return newest;
  }

  /// Delete a user's page annotations from Nextcloud (an allen Ablageorten)
  Future<bool> deletePageAnnotations(
    String songId,
    String partId,
    int pageIndex,
  ) async {
    final fileName = _annotationFileName(partId, pageIndex);
    var allOk = true;
    for (final dir in _annotationDirs(songId)) {
      try {
        final res = await _client.delete(
          resolveUrl(Uri.parse('${account.webDavBaseUrl}$dir/$fileName')),
          headers: _headers,
        );
        // 403: dort darf dieses Konto nicht schreiben, also liegt dort auch nichts von ihm.
        if (![200, 204, 403, 404].contains(res.statusCode)) allOk = false;
      } catch (_) {
        allOk = false;
      }
    }
    return allOk;
  }
}

class _DavItem {
  final String href;
  final String name;
  final bool isCollection;
  final int size;
  final String etag;

  const _DavItem({
    required this.href,
    required this.name,
    required this.isCollection,
    required this.size,
    this.etag = '',
  });
}

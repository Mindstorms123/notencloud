class SetupLinkData {
  final String? serverUrl;
  final String? rootFolder;
  final bool isSetupLink;

  const SetupLinkData({
    this.serverUrl,
    this.rootFolder,
    this.isSetupLink = false,
  });

  bool get isHandled => serverUrl != null || rootFolder != null;
}

class SetupLinkParser {
  static SetupLinkData parse(String input) {
    final trimmedInput = input.trim();
    final embeddedUrl = _embeddedUrl(trimmedInput);
    final uri = Uri.tryParse(embeddedUrl ?? trimmedInput);

    if (_isSetupUri(uri)) {
      final server = uri!.queryParameters['server']?.trim();
      final folder = uri.queryParameters['folder']?.trim();
      return SetupLinkData(
        serverUrl: server == null || server.isEmpty ? null : server,
        rootFolder: folder == null || folder.isEmpty ? null : folder,
        isSetupLink: server != null && server.isNotEmpty,
      );
    }

    final serverMatch = RegExp(
      r'(?:server(?:\-url)?|adresse):\s*(https?://[^\s\n]+)',
      caseSensitive: false,
    ).firstMatch(input);
    final folderMatch = RegExp(
      r'(?:notenordner|ordner|folder):\s*(/[^\s\n]*)',
      caseSensitive: false,
    ).firstMatch(input);

    var server = serverMatch == null
        ? null
        : _trimTrailingPunctuation(serverMatch.group(1)!.trim());
    final folder = folderMatch?.group(1)?.trim();

    if (server == null) {
      final fallbackUri = uri;
      if (fallbackUri != null &&
          (fallbackUri.scheme == 'https' || fallbackUri.scheme == 'http') &&
          _looksLikeNextcloudUrl(fallbackUri.toString())) {
        server = fallbackUri.toString();
      }
    }

    return SetupLinkData(serverUrl: server, rootFolder: folder);
  }

  static bool _isSetupUri(Uri? uri) {
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'notencloud') ||
        !uri.queryParameters.containsKey('server')) {
      return false;
    }
    return uri.queryParameters['server']?.trim().isNotEmpty ?? false;
  }

  static String? _embeddedUrl(String input) {
    final match = RegExp(
      r'(?:https?://|notencloud://)[^\s<>]+',
      caseSensitive: false,
    ).firstMatch(input);
    if (match == null) return null;
    return _trimTrailingPunctuation(match.group(0)!);
  }

  static String _trimTrailingPunctuation(String value) =>
      value.replaceFirst(RegExp(r'[.,;!?)\]]+$'), '');

  static bool _looksLikeNextcloudUrl(String value) {
    final lower = value.toLowerCase();
    return lower.contains('cloud') ||
        lower.contains('nextcloud') ||
        lower.contains('orchester') ||
        lower.contains('noten');
  }
}

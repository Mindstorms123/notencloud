import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/nextcloud_account.dart';
import '../../services/app_config.dart';
import '../../services/konzertmeister_service.dart';
import '../../services/nextcloud_service.dart';
import '../../services/setup_link_parser.dart';
import '../../services/storage_service.dart';
import '../theme/app_theme.dart';
import '../widgets/first_run_guide.dart';
import 'main_navigation_screen.dart';

class LoginScreen extends StatefulWidget {
  final StorageService storageService;

  const LoginScreen({super.key, required this.storageService});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _serverUrlController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _rootFolderController = TextEditingController(
    text: AppConfig.rootFolder,
  );

  bool _isLoading = false;
  bool _isManualTesting = false;
  bool _showManualLogin = false;
  bool _obscurePassword = true;
  bool _clipboardDetected = false;
  bool _setupLinkDetected = false;
  String? _errorMessage;

  static String get _defaultServerUrl => AppConfig.serverUrl;

  @override
  void initState() {
    super.initState();
    final savedAccount = widget.storageService.getAccount();
    if (savedAccount.serverUrl.isNotEmpty) {
      _serverUrlController.text = savedAccount.serverUrl;
    } else {
      _serverUrlController.text = _defaultServerUrl;
    }

    // Check initial deep link
    final initialRoute =
        WidgetsBinding.instance.platformDispatcher.defaultRouteName;
    if (initialRoute.contains('notencloud://') ||
        initialRoute.contains('server=')) {
      _parseAndApplyLinkOrText(initialRoute);
    }
    if (kIsWeb) {
      final uri = Uri.base;
      if (uri.queryParameters.containsKey('server') ||
          uri.queryParameters.containsKey('folder')) {
        _parseAndApplyLinkOrText(uri.toString());
      }
    }

    _checkClipboardForServerUrl();
  }

  void _parseAndApplyLinkOrText(String input, {bool fromClipboard = false}) {
    final parsed = SetupLinkParser.parse(input);
    if (parsed.serverUrl != null) {
      _serverUrlController.text = parsed.serverUrl!;
    }
    if (parsed.rootFolder != null) {
      _rootFolderController.text = parsed.rootFolder!;
    }
    if (parsed.isHandled && mounted) {
      setState(() {
        if (fromClipboard) _clipboardDetected = true;
        if (parsed.isSetupLink) _setupLinkDetected = true;
      });
    }
  }

  @override
  void dispose() {
    _serverUrlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _rootFolderController.dispose();
    super.dispose();
  }

  Future<void> _checkClipboardForServerUrl() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim();
      if (text != null && text.isNotEmpty && mounted && !_setupLinkDetected) {
        _parseAndApplyLinkOrText(text, fromClipboard: true);
      }
    } catch (_) {}
  }

  Future<void> _pasteFromClipboard() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim();
      if (text != null && text.isNotEmpty) {
        _parseAndApplyLinkOrText(text, fromClipboard: true);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              backgroundColor: AppTheme.emerald,
              content: Text('Einrichtungs-Link aus Zwischenablage übernommen!'),
              duration: Duration(seconds: 2),
            ),
          );
        }
      }
    } catch (_) {}
  }

  Future<void> _openAndroidApp() async {
    final setupLink = Uri(
      scheme: 'notencloud',
      host: 'setup',
      queryParameters: {
        'server': _serverUrlController.text.trim(),
        'folder': _rootFolderController.text.trim(),
      },
    );
    if (await launchUrl(setupLink, mode: LaunchMode.externalApplication)) {
      return;
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Falls die App nicht startet, lade sie über den Android-App-Download herunter.',
          ),
        ),
      );
    }
  }

  Future<void> _downloadAndroidApp() async {
    final downloadUri = Uri.parse(AppConfig.androidDownloadUrl);
    if (await launchUrl(downloadUri, mode: LaunchMode.externalApplication)) {
      return;
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Der App-Download konnte nicht geöffnet werden.'),
        ),
      );
    }
  }

  Future<void> _startBrowserLoginFlow() async {
    final rawUrl = _serverUrlController.text.trim();
    final serverUrl = rawUrl.isNotEmpty ? rawUrl : _defaultServerUrl;
    _serverUrlController.text = serverUrl;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final flow = await NextcloudService.initLoginFlow(serverUrl);
    if (flow == null) {
      setState(() {
        _isLoading = false;
        _errorMessage = 'Der Nextcloud-Server konnte unter dieser Adresse nicht erreicht werden. Bitte prüfe die Server-URL.';
      });
      return;
    }

    final loginUri = Uri.parse(flow.loginUrl);
    // Im Browser (Web-App) würde ein Fenster, das erst nach der Serveranfrage
    // geöffnet wird, als Pop-up blockiert. Dort öffnet die Person die
    // Anmeldeseite deshalb selbst über den Knopf im Dialog.
    if (!kIsWeb &&
        !await launchUrl(loginUri, mode: LaunchMode.externalApplication)) {
      setState(() {
        _isLoading = false;
        _errorMessage = 'Web-Browser konnte nicht automatisch geöffnet werden.';
      });
      return;
    }

    // Show waiting dialog with polling
    bool isCancelled = false;
    if (mounted) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (dialogCtx) => AlertDialog(
          backgroundColor: AppTheme.darkCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: const Row(
            children: [
              Icon(
                Icons.open_in_browser_rounded,
                color: AppTheme.primaryLight,
                size: 24,
              ),
              SizedBox(width: 12),
              Text(
                'Im Browser anmelden',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              const CircularProgressIndicator(color: AppTheme.primaryLight),
              const SizedBox(height: 20),
              const Text(
                kIsWeb
                    ? 'Öffne die Anmeldeseite deiner Nextcloud, melde dich wie gewohnt an und tippe auf "Zugriff gewähren".\n\nKomm danach hierher zurück – die App meldet sich von selbst an.'
                    : 'Dein Web-Browser wurde geöffnet.\n\nMelde dich wie gewohnt an und tippe anschließend auf "Zugriff gewähren".',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: AppTheme.darkTextSecondary,
                  height: 1.4,
                ),
              ),
              if (kIsWeb) ...[
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () =>
                      launchUrl(loginUri, webOnlyWindowName: '_blank'),
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: const Text('Anmeldeseite öffnen'),
                ),
              ],
              const SizedBox(height: 12),
              Text(
                'Server: $serverUrl',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTheme.darkTextMuted,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                isCancelled = true;
                Navigator.pop(dialogCtx);
              },
              child: const Text(
                'Abbrechen',
                style: TextStyle(color: AppTheme.darkTextMuted),
              ),
            ),
          ],
        ),
      );
    }

    // Poll Nextcloud every 1.5 seconds for up to 2.5 minutes
    final startTime = DateTime.now();
    while (!isCancelled &&
        DateTime.now().difference(startTime).inSeconds < 150) {
      await Future.delayed(const Duration(milliseconds: 1500));
      if (isCancelled || !mounted) break;

      final creds = await NextcloudService.pollLoginFlow(
        flow.pollEndpoint,
        flow.pollToken,
      );
      if (creds != null) {
        if (mounted && Navigator.canPop(context)) {
          Navigator.pop(context); // Close dialog
        }

        final folder = _rootFolderController.text.trim().isNotEmpty
            ? _rootFolderController.text.trim()
            : AppConfig.rootFolder;

        final account = NextcloudAccount(
          serverUrl: creds.server.isNotEmpty ? creds.server : serverUrl,
          username: creds.loginName,
          password: creds.appPassword,
          rootFolder: folder,
          isValidated: true,
        );

        await widget.storageService.saveAccount(account);

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.emerald,
              content: Text('Erfolgreich als "${creds.loginName}" angemeldet!'),
            ),
          );
          await _handlePostLogin(account);
        }
        return;
      }
    }

    if (mounted && Navigator.canPop(context)) {
      Navigator.pop(context);
    }

    setState(() {
      _isLoading = false;
      if (!isCancelled) {
        _errorMessage = 'Zeitfenster für Bestätigung im Browser abgelaufen. Bitte erneut versuchen.';
      }
    });
  }

  Future<void> _manualLogin() async {
    final serverUrl = _serverUrlController.text.trim().isNotEmpty
        ? _serverUrlController.text.trim()
        : _defaultServerUrl;
    final username = _usernameController.text.trim();
    final password = _passwordController.text.trim();
    final folder = _rootFolderController.text.trim().isNotEmpty
        ? _rootFolderController.text.trim()
        : AppConfig.rootFolder;

    if (username.isEmpty || password.isEmpty) {
      setState(() {
        _errorMessage = 'Bitte Benutzername und Passwort eingeben.';
      });
      return;
    }

    setState(() {
      _isManualTesting = true;
      _errorMessage = null;
    });

    final account = NextcloudAccount(
      serverUrl: serverUrl,
      username: username,
      password: password,
      rootFolder: folder,
    );

    final service = NextcloudService(account);
    final isConnected = await service.testConnection();

    if (isConnected) {
      final validatedAccount = account.copyWith(isValidated: true);
      await widget.storageService.saveAccount(validatedAccount);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.emerald,
            content: Text('Erfolgreich als "$username" angemeldet!'),
          ),
        );
        await _handlePostLogin(validatedAccount);
      }
    } else {
      setState(() {
        _isManualTesting = false;
        _errorMessage = 'Verbindung fehlgeschlagen. Bitte Zugangsdaten und Server-Adresse prüfen.';
      });
    }
  }

  Future<void> _handlePostLogin(NextcloudAccount account) async {
    final service = NextcloudService(account);
    unawaited(service.ensureSetlistFolderExists());

    Map<String, dynamic>? fetchedConfig;
    try {
      fetchedConfig = await service.fetchClubConfig();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.rose,
            content: Text(
              'Vereinskonfiguration konnte nicht gelesen werden. Es wurde nichts überschrieben. ($error)',
            ),
          ),
        );
        await _navigateToMain();
      }
      return;
    }

    final config = Map<String, dynamic>.from(fetchedConfig ?? {});
    Map<String, dynamic>? configToApply = fetchedConfig;
    var configNeedsUpload = false;
    if (kIsWeb &&
        (config['clubName'] is! String ||
            (config['clubName'] as String).trim().isEmpty) &&
        AppConfig.clubName.trim().isNotEmpty) {
      config['clubName'] = AppConfig.clubName.trim();
      configNeedsUpload = true;
    }
    final configuredWebAppUrl = config['webAppUrl'];
    var webAppUrl = configuredWebAppUrl is String
        ? _normalizeWebAppUrl(configuredWebAppUrl)
        : null;

    if (webAppUrl == null) {
      webAppUrl = _webAppUrlFromBrowser();
      webAppUrl ??= mounted ? await _askForWebAppUrl() : null;
      if (webAppUrl != null) configNeedsUpload = true;
    }

    if (webAppUrl != null) {
      config['webAppUrl'] = webAppUrl;
      if (configNeedsUpload) {
        config.putIfAbsent('version', () => 1);
        final saved = await service.uploadClubConfig(config);
        if (saved) {
          await widget.storageService.setSetupWebAppUrl(webAppUrl);
          configToApply = config;
        } else if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Die Vereinskonfiguration konnte nicht gespeichert werden. Es wurde nichts überschrieben.',
              ),
            ),
          );
        }
      }
    }

    if (configToApply != null) {
      await widget.storageService.applyClubConfig(configToApply);
      final kmService = KonzertmeisterService(
        storageService: widget.storageService,
      );
      unawaited(kmService.fetchAppointments(forceRefresh: true));
    }

    final hasKonzertmeisterConfig =
        config['konzertmeister'] is Map<String, dynamic> ||
        config['konzertmeisterWidgetUrl'] is String;
    final dismissed = widget.storageService.hasDismissedInitialClubSetup(
      account,
    );
    if (mounted && !hasKonzertmeisterConfig && !dismissed) {
      await _showInitialClubSetupModal(
        service,
        webAppUrl: webAppUrl,
        existingConfig: config,
      );
    } else if (mounted) {
      await _navigateToMain();
    }
  }

  String? _webAppUrlFromBrowser() {
    if (!kIsWeb) return null;
    return _normalizeWebAppUrl(Uri.base.toString());
  }

  String? _normalizeWebAppUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
    return Uri.parse('${uri.scheme}://${uri.authority}${uri.path}').toString();
  }

  Future<String?> _askForWebAppUrl() async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Vereins-Web-App verknüpfen'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Damit alle Mitglieder denselben Einrichtungslink nutzen können, wird die HTTPS-Adresse eurer Web-App einmal für den Verein gespeichert.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'HTTPS-Adresse der Web-App',
                hintText: 'https://noten.mein-verein.de/',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Später'),
          ),
          ElevatedButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Für den Verein speichern'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (value == null || value.isEmpty) return null;
    final normalizedUrl = _normalizeWebAppUrl(value);
    if (normalizedUrl == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Bitte eine gültige HTTPS-Adresse eingeben.'),
          ),
        );
      }
      return null;
    }
    return normalizedUrl;
  }

  Future<void> _showInitialClubSetupModal(
    NextcloudService ncService, {
    String? webAppUrl,
    required Map<String, dynamic> existingConfig,
  }) async {
    final kmUrlController = TextEditingController(
      text: widget.storageService.getKonzertmeisterUrl(),
    );
    bool isEnabled = true;
    bool isSaving = false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.darkSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            16,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF0284C7), Color(0xFF2BA9E0)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.event_available_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Vereinskalender einrichten',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 18,
                          ),
                        ),
                        Text(
                          'Konzertmeister Auftritte & Setlisten',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.darkTextMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTheme.darkCard,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.darkBorder),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      color: Color(0xFF2BA9E0),
                      size: 20,
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'In eurer Nextcloud wurde noch keine Konzertmeister-Verbindung gefunden.\n\n'
                        'Möchtest du Konzertmeister für das gesamte Orchester aktivieren? '
                        'Wenn du es hier speicherst, haben alle anderen Mitglieder die Auftritte und Setlisten automatisch verfügbar!',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.darkTextSecondary,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Konzertmeister für den Verein aktivieren',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
                subtitle: const Text(
                  'Auftritte automatisch laden und Setlisten zuweisen',
                  style: TextStyle(fontSize: 12, color: AppTheme.darkTextMuted),
                ),
                value: isEnabled,
                activeThumbColor: const Color(0xFF0284C7),
                onChanged: (val) {
                  setSheetState(() => isEnabled = val);
                },
              ),
              if (isEnabled) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: kmUrlController,
                  style: const TextStyle(fontSize: 12),
                  decoration: InputDecoration(
                    labelText: 'Konzertmeister Widget URL',
                    hintText: 'https://rest.konzertmeister.app/...',
                    helperText:
                        'Link aus Konzertmeister › Webseiten-Einbindung',
                    helperStyle: const TextStyle(
                      fontSize: 11,
                      color: AppTheme.darkTextMuted,
                    ),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      tooltip: 'Standard-URL wiederherstellen',
                      onPressed: () {
                        kmUrlController.text = KonzertmeisterService.defaultUrl;
                      },
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.darkTextMuted,
                        side: const BorderSide(color: AppTheme.darkBorder),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: isSaving
                          ? null
                          : () async {
                              await widget.storageService
                                  .dismissInitialClubSetup(
                                    widget.storageService.getAccount(),
                                  );
                              if (!ctx.mounted) return;
                              Navigator.pop(ctx);
                              if (mounted) await _navigateToMain();
                            },
                      child: const Text('Überspringen'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0284C7),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: isSaving
                          ? null
                          : () async {
                              setSheetState(() => isSaving = true);
                              final url = kmUrlController.text.trim().isNotEmpty
                                  ? kmUrlController.text.trim()
                                  : KonzertmeisterService.defaultUrl;

                              final config =
                                  Map<String, dynamic>.from(existingConfig)
                                    ..putIfAbsent('version', () => 1)
                                    ..addAll({
                                      if (webAppUrl != null &&
                                          webAppUrl.isNotEmpty)
                                        'webAppUrl': webAppUrl,
                                      'konzertmeister': {
                                        'enabled': isEnabled,
                                        'widgetUrl': url,
                                      },
                                      'defaultCategory': 'Aktuelle Noten',
                                    });

                              final saved = await ncService.uploadClubConfig(
                                config,
                              );
                              await widget.storageService.applyClubConfig(
                                config,
                              );

                              if (isEnabled) {
                                final kmService = KonzertmeisterService(
                                  storageService: widget.storageService,
                                );
                                unawaited(
                                  kmService.fetchAppointments(
                                    forceRefresh: true,
                                  ),
                                );
                              }

                              if (ctx.mounted) {
                                Navigator.pop(ctx);
                              }
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    backgroundColor: saved
                                        ? const Color(0xFF0284C7)
                                        : AppTheme.rose,
                                    content: Text(
                                      saved
                                          ? 'Vereinskonfiguration erfolgreich in Nextcloud gespeichert!'
                                          : 'Vereinskonfiguration konnte nicht in Nextcloud gespeichert werden.',
                                    ),
                                  ),
                                );
                                _navigateToMain();
                              }
                            },
                      icon: isSaving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.cloud_upload_rounded, size: 18),
                      label: const Text(
                        'In Nextcloud speichern',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _navigateToMain() async {
    // Erste Anmeldung: durch Notenarchiv, Instrument und Startordner führen.
    final account = widget.storageService.getAccount();
    await FirstRunGuide.showIfNeeded(
      context,
      widget.storageService,
      loadLibrary: account.isValidated
          ? (onProgress) => NextcloudService(account).scanLibrary(
              existingCachedSongs: widget.storageService.getCachedSongs(),
              onProgress: onProgress,
            )
          : null,
    );
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) =>
            MainNavigationScreen(storageService: widget.storageService),
      ),
    );
  }

  void _skipToOfflineMode() {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) =>
            MainNavigationScreen(storageService: widget.storageService),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.darkBg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // App Branding Icon & Glow
                Container(
                  width: 86,
                  height: 86,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [AppTheme.primary, AppTheme.emerald],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: AppTheme.primary.withValues(alpha: 0.35),
                        blurRadius: 28,
                        spreadRadius: 4,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: const Center(
                    child: Icon(
                      Icons.library_music_rounded,
                      color: Colors.white,
                      size: 44,
                    ),
                  ),
                ),
                const SizedBox(height: 20),

                const Text(
                  'Notencloud',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    letterSpacing: -0.5,
                    color: AppTheme.darkTextPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Deine digitale Notenmappe fürs Blasorchester',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    color: AppTheme.darkTextSecondary,
                  ),
                ),
                const SizedBox(height: 28),

                // Main Login Card
                Container(
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    color: AppTheme.darkCard,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: AppTheme.darkBorder),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.4),
                        blurRadius: 20,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Server URL input header
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'ORCHESTER NEXTCLOUD',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 0.8,
                              color: AppTheme.primaryLight,
                            ),
                          ),
                          if (_clipboardDetected)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.emerald.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.check_rounded,
                                    color: AppTheme.emerald,
                                    size: 12,
                                  ),
                                  SizedBox(width: 4),
                                  Text(
                                    'Aus Zwischenablage',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: AppTheme.emerald,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // Server URL Field
                      TextField(
                        controller: _serverUrlController,
                        keyboardType: TextInputType.url,
                        style: const TextStyle(fontSize: 14),
                        decoration: InputDecoration(
                          hintText: 'https://cloud.mein-orchester.de',
                          prefixIcon: const Icon(Icons.dns_rounded, size: 20),
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(
                                  Icons.content_paste_rounded,
                                  size: 18,
                                ),
                                tooltip: 'Aus Zwischenablage einfügen',
                                onPressed: _pasteFromClipboard,
                              ),
                            ],
                          ),
                          helperText: 'Server-Adresse deiner Vereins-Nextcloud',
                          helperStyle: const TextStyle(
                            fontSize: 11,
                            color: AppTheme.darkTextMuted,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),

                      // Primary Button: Im Browser anmelden
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          gradient: const LinearGradient(
                            colors: [AppTheme.primary, Color(0xFF0EA5E9)],
                            begin: Alignment.centerLeft,
                            end: Alignment.centerRight,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: AppTheme.primary.withValues(alpha: 0.35),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size.fromHeight(54),
                            backgroundColor: Colors.transparent,
                            shadowColor: Colors.transparent,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          onPressed: _isLoading ? null : _startBrowserLoginFlow,
                          icon: _isLoading
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(
                                  Icons.open_in_browser_rounded,
                                  size: 22,
                                ),
                          label: Text(
                            _isLoading
                                ? 'Warte auf Bestätigung...'
                                : 'Im Browser anmelden',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),

                      const Text(
                        'Öffnet deine Nextcloud im Web-Browser. Einfach anmelden und auf "Zugriff gewähren" tippen.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.darkTextMuted,
                          height: 1.3,
                        ),
                      ),

                      if (_errorMessage != null) ...[
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppTheme.rose.withValues(alpha: 0.12),
                            border: Border.all(
                              color: AppTheme.rose.withValues(alpha: 0.3),
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.error_outline_rounded,
                                color: AppTheme.rose,
                                size: 20,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
                                  style: const TextStyle(
                                    color: AppTheme.rose,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                if (kIsWeb &&
                    defaultTargetPlatform == TargetPlatform.android) ...[
                  if (_setupLinkDetected) ...[
                    OutlinedButton.icon(
                      onPressed: _openAndroidApp,
                      icon: const Icon(Icons.open_in_new_rounded),
                      label: const Text('In der Android-App öffnen'),
                    ),
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text(
                        'Falls sich die App nicht öffnet, kannst du sie mit dem Download-Button installieren.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.darkTextMuted,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  OutlinedButton.icon(
                    onPressed: _downloadAndroidApp,
                    icon: const Icon(Icons.download_rounded),
                    label: const Text('Android-App herunterladen'),
                  ),
                  const SizedBox(height: 16),
                ],

                // Manual Login (Dezent / Ausklappbar)
                Material(
                  color: AppTheme.darkCard.withValues(alpha: 0.5),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: BorderSide(
                      color: AppTheme.darkBorder.withValues(alpha: 0.6),
                    ),
                  ),
                  child: Theme(
                    data: Theme.of(context)
                        .copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      initiallyExpanded: _showManualLogin,
                      onExpansionChanged: (exp) =>
                          setState(() => _showManualLogin = exp),
                      tilePadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 2,
                      ),
                      leading: const Icon(
                        Icons.tune_rounded,
                        size: 18,
                        color: AppTheme.darkTextMuted,
                      ),
                      title: const Text(
                        'Manuelle Anmeldung (Passwort / Token)',
                        style: TextStyle(
                          fontSize: 13,
                          color: AppTheme.darkTextSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      children: [
                        const Divider(color: AppTheme.darkBorder, height: 1),
                        const SizedBox(height: 14),
                        TextField(
                          controller: _usernameController,
                          decoration: const InputDecoration(
                            labelText: 'Benutzername / E-Mail',
                            prefixIcon: Icon(
                              Icons.account_circle_rounded,
                              size: 20,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _passwordController,
                          obscureText: _obscurePassword,
                          decoration: InputDecoration(
                            labelText: 'Passwort oder App-Token',
                            prefixIcon: const Icon(
                              Icons.lock_rounded,
                              size: 20,
                            ),
                            suffixIcon: IconButton(
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_off_rounded
                                    : Icons.visibility_rounded,
                                size: 18,
                              ),
                              onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _rootFolderController,
                          decoration: const InputDecoration(
                            labelText: 'Notenordner',
                            hintText: '/Noten',
                            prefixIcon: Icon(Icons.folder_rounded, size: 20),
                          ),
                        ),
                        const SizedBox(height: 14),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(46),
                            foregroundColor: AppTheme.primaryLight,
                            side: const BorderSide(
                              color: AppTheme.primaryLight,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: _isManualTesting ? null : _manualLogin,
                          icon: _isManualTesting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppTheme.primaryLight,
                                  ),
                                )
                              : const Icon(Icons.login_rounded, size: 18),
                          label: Text(
                            _isManualTesting
                                ? 'Verbinde...'
                                : 'Mit Passwort verbinden',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Offline-Skip Button
                TextButton(
                  onPressed: _skipToOfflineMode,
                  child: const Text(
                    'Ohne Cloud fortfahren (Offline-Modus)',
                    style: TextStyle(
                      color: AppTheme.darkTextMuted,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

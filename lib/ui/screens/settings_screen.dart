import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/musician_profile.dart';
import '../../models/nextcloud_account.dart';
import '../../services/app_config.dart';
import '../../models/pedal_settings.dart';
import '../../services/konzertmeister_service.dart';
import '../../services/nextcloud_service.dart';
import '../../services/pedal_service.dart';
import '../../services/storage_service.dart';
import '../../services/setup_qr_pdf_service.dart';
import '../../services/update_service.dart';
import '../../services/voice_matcher.dart';
import '../theme/app_theme.dart';
import 'digitization_audit_screen.dart';
import 'login_screen.dart';

class SettingsScreen extends StatefulWidget {
  final StorageService storageService;
  final MusicianProfile profile;
  final Function(MusicianProfile) onProfileUpdated;
  final Function(NextcloudAccount) onAccountUpdated;

  const SettingsScreen({
    super.key,
    required this.storageService,
    required this.profile,
    required this.onProfileUpdated,
    required this.onAccountUpdated,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late MusicianProfile _profile;
  late NextcloudAccount _account;

  final _serverUrlController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _rootFolderController = TextEditingController();

  bool _isTestingConnection = false;
  String? _connectionTestResult;
  bool _isConnectionSuccess = false;
  late String _defaultCategory;

  bool _isCheckingUpdate = false;
  bool _isDownloadingUpdate = false;
  AppUpdateInfo? _updateInfo;
  String? _updateError;
  String _installedVersion = '1.0.0';

  // Bluetooth Foot Pedal State
  late PedalSettings _pedalSettings;
  List<ConnectedDevice> _connectedPedals = [];
  bool _isLoadingPedals = false;
  String? _pedalTesterFeedback;
  Color? _pedalTesterColor;
  bool _isLearningCustomNext = false;
  bool _isLearningCustomPrev = false;
  Timer? _pedalTesterTimer;

  // Konzertmeister Integration State
  bool _isKmEnabled = true;
  bool _isKmSyncing = false;
  DateTime? _kmLastSync;
  final _kmUrlController = TextEditingController();

  String get _setupClubName {
    final savedName = widget.storageService.getSetupClubName().trim();
    if (savedName.isNotEmpty) return savedName;
    return kIsWeb ? AppConfig.clubName : 'Euer Verein';
  }

  @override
  void initState() {
    super.initState();
    _profile = widget.profile;
    _account = widget.storageService.getAccount();
    _defaultCategory = widget.storageService.getDefaultCategory();
    _pedalSettings = widget.storageService.getPedalSettings();
    _isKmEnabled = widget.storageService.isKonzertmeisterEnabled();
    _kmLastSync = widget.storageService.getKonzertmeisterLastSync();
    _kmUrlController.text = widget.storageService.getKonzertmeisterUrl();
    _loadConnectedPedals();
    HardwareKeyboard.instance.addHandler(_handlePedalTesterKeyEvent);

    _serverUrlController.text = _account.serverUrl;
    _usernameController.text = _account.username;
    _passwordController.text = _account.password;
    _rootFolderController.text = _account.rootFolder;

    // Läuft bereits ein Update-Download (Seite war zwischendurch weg), wieder anzeigen.
    UpdateService.downloadProgress.addListener(_onUpdateDownloadProgress);
    _onUpdateDownloadProgress();

    PackageInfo.fromPlatform()
        .then((info) {
          if (mounted) {
            setState(() {
              _installedVersion = info.version;
            });
          }
        })
        .catchError((_) {});
  }

  @override
  void didUpdateWidget(covariant SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.profile != oldWidget.profile) {
      setState(() {
        _profile = widget.profile;
      });
    }
  }

  @override
  void dispose() {
    UpdateService.downloadProgress.removeListener(_onUpdateDownloadProgress);
    HardwareKeyboard.instance.removeHandler(_handlePedalTesterKeyEvent);
    _pedalTesterTimer?.cancel();
    _serverUrlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _rootFolderController.dispose();
    _kmUrlController.dispose();
    super.dispose();
  }

  Future<void> _syncKonzertmeister() async {
    setState(() => _isKmSyncing = true);
    try {
      final service = KonzertmeisterService(
        storageService: widget.storageService,
      );
      final list = await service.fetchAppointments(forceRefresh: true);
      if (mounted) {
        setState(() {
          _isKmSyncing = false;
          _kmLastSync = widget.storageService.getKonzertmeisterLastSync();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF0284C7),
            content: Text(
              '${list.length} Konzertmeister Auftritte erfolgreich synchronisiert!',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isKmSyncing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.rose,
            content: Text('Fehler bei der Synchronisation: $e'),
          ),
        );
      }
    }
  }

  Future<void> _loadConnectedPedals({bool showLoading = false}) async {
    if (showLoading && mounted) {
      setState(() => _isLoadingPedals = true);
    }
    try {
      final list = await PedalService.getConnectedDevices();
      if (mounted) {
        setState(() {
          _connectedPedals = list;
          _isLoadingPedals = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isLoadingPedals = false);
      }
    }
  }

  bool _handlePedalTesterKeyEvent(KeyEvent event) {
    if (!_pedalSettings.enabled) return false;
    if (event is! KeyDownEvent) return false;

    if (_isLearningCustomNext) {
      final updated = _pedalSettings.copyWith(
        customNextKeyId: event.logicalKey.keyId,
        customNextKeyLabel: event.logicalKey.keyLabel,
      );
      setState(() {
        _isLearningCustomNext = false;
        _pedalSettings = updated;
        _setTesterFeedback(
          'Nächste Seite belegt mit: ${event.logicalKey.keyLabel}',
          AppTheme.emerald,
        );
      });
      widget.storageService.savePedalSettings(updated);
      return true;
    }

    if (_isLearningCustomPrev) {
      final updated = _pedalSettings.copyWith(
        customPrevKeyId: event.logicalKey.keyId,
        customPrevKeyLabel: event.logicalKey.keyLabel,
      );
      setState(() {
        _isLearningCustomPrev = false;
        _pedalSettings = updated;
        _setTesterFeedback(
          'Vorherige Seite belegt mit: ${event.logicalKey.keyLabel}',
          AppTheme.primaryLight,
        );
      });
      widget.storageService.savePedalSettings(updated);
      return true;
    }

    if (_pedalSettings.isNextKey(event.logicalKey)) {
      _setTesterFeedback(
        'NÄCHSTE SEITE (${event.logicalKey.keyLabel})',
        AppTheme.emerald,
      );
    } else if (_pedalSettings.isPrevKey(event.logicalKey)) {
      _setTesterFeedback(
        'VORHERIGE SEITE (${event.logicalKey.keyLabel})',
        AppTheme.primaryLight,
      );
    } else {
      _setTesterFeedback(
        'Taste empfangen: ${event.logicalKey.keyLabel} (nicht belegt)',
        AppTheme.amber,
      );
    }
    return false;
  }

  void _setTesterFeedback(String text, Color color) {
    _pedalTesterTimer?.cancel();
    setState(() {
      _pedalTesterFeedback = text;
      _pedalTesterColor = color;
    });
    _pedalTesterTimer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted) {
        setState(() {
          _pedalTesterFeedback = null;
        });
      }
    });
  }

  void _updatePedalSettings(PedalSettings updated) {
    setState(() {
      _pedalSettings = updated;
    });
    widget.storageService.savePedalSettings(updated);
  }

  Future<void> _saveProfile() async {
    await widget.storageService.saveProfile(_profile);
    widget.onProfileUpdated(_profile);
  }

  Future<void> _saveAccount() async {
    final updated = _account.copyWith(
      serverUrl: _serverUrlController.text.trim(),
      username: _usernameController.text.trim(),
      password: _passwordController.text.trim(),
      rootFolder: _rootFolderController.text.trim(),
    );
    await widget.storageService.saveAccount(updated);
    _account = updated;
    widget.onAccountUpdated(updated);
  }

  Future<void> _testConnection() async {
    await _saveAccount();
    if (!_account.isConfigured) {
      setState(() {
        _connectionTestResult =
            'Bitte Server-URL, Benutzername und Passwort ausfüllen.';
        _isConnectionSuccess = false;
      });
      return;
    }

    setState(() {
      _isTestingConnection = true;
      _connectionTestResult = null;
    });

    final service = NextcloudService(_account);
    final success = await service.testConnection();

    if (success) {
      unawaited(service.ensureSetlistFolderExists());
    }

    setState(() {
      _isTestingConnection = false;
      _isConnectionSuccess = success;
      _connectionTestResult = success
          ? 'Verbindung zu Nextcloud erfolgreich hergestellt!'
          : 'Verbindungsfehler: Bitte URL und Zugangsdaten prüfen.';
    });
  }

  Future<void> _startBrowserLoginFlow() async {
    final serverUrl = _serverUrlController.text.trim().isNotEmpty
        ? _serverUrlController.text.trim()
        : AppConfig.serverUrl;
    _serverUrlController.text = serverUrl;

    setState(() {
      _isTestingConnection = true;
      _connectionTestResult = 'Starte Nextcloud Browser-Login...';
    });

    final flow = await NextcloudService.initLoginFlow(serverUrl);
    if (flow == null) {
      setState(() {
        _isTestingConnection = false;
        _isConnectionSuccess = false;
        _connectionTestResult = 'Login-Flow konnte nicht initialisiert werden. Bitte Server-URL prüfen.';
      });
      return;
    }

    final loginUri = Uri.parse(flow.loginUrl);
    // Web-App: Ein Fenster, das erst nach der Serveranfrage aufgeht, würde als
    // Pop-up blockiert. Dort öffnet die Person die Anmeldeseite per Knopf im Dialog.
    if (!kIsWeb &&
        !await launchUrl(loginUri, mode: LaunchMode.externalApplication)) {
      setState(() {
        _isTestingConnection = false;
        _isConnectionSuccess = false;
        _connectionTestResult =
            'Web-Browser konnte nicht automatisch geöffnet werden.';
      });
      return;
    }

    // Show waiting dialog while polling Nextcloud
    bool isCancelled = false;
    if (mounted) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (dialogCtx) => AlertDialog(
          backgroundColor: AppTheme.darkCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Row(
            children: [
              Icon(Icons.open_in_browser_rounded, color: AppTheme.primaryLight),
              SizedBox(width: 10),
              Text(
                'Im Browser anmelden',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(color: AppTheme.primaryLight),
              const SizedBox(height: 18),
              const Text(
                kIsWeb
                    ? 'Öffne die Anmeldeseite deiner Nextcloud, melde dich wie gewohnt an und tippe auf "Zugriff gewähren".\n\nKomm danach hierher zurück – die App meldet sich von selbst an.'
                    : 'Dein Web-Browser wurde geöffnet.\n\nBitte melde dich wie gewohnt an und tippe auf "Zugriff gewähren".',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: AppTheme.darkTextSecondary,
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
          Navigator.pop(context); // Close waiting dialog
        }
        setState(() {
          _usernameController.text = creds.loginName;
          _passwordController.text = creds.appPassword;
          if (_rootFolderController.text.trim().isEmpty) {
            _rootFolderController.text = AppConfig.rootFolder;
          }
        });
        await _saveAccount();
        await _testConnection();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.emerald,
              content: Text('Erfolgreich als "${creds.loginName}" verbunden!'),
            ),
          );
        }
        return;
      }
    }

    if (mounted && Navigator.canPop(context)) {
      Navigator.pop(context);
    }
    setState(() {
      _isTestingConnection = false;
      _isConnectionSuccess = false;
      _connectionTestResult = isCancelled
          ? 'Anmeldung abgebrochen.'
          : 'Zeitfenster für Bestätigung im Browser abgelaufen.';
    });
  }

  Future<void> _logout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.darkCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Nextcloud trennen?',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        content: const Text(
          'Möchtest du das aktuelle Nextcloud-Konto abmelden? Bereits heruntergeladene Noten bleiben auf dem Gerät erhalten.',
          style: TextStyle(color: AppTheme.darkTextSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'Abbrechen',
              style: TextStyle(color: AppTheme.darkTextMuted),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.rose,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Abmelden'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      const emptyAccount = NextcloudAccount(
        serverUrl: '',
        username: '',
        password: '',
      );
      await widget.storageService.saveAccount(emptyAccount);
      setState(() {
        _account = emptyAccount;
        _usernameController.clear();
        _passwordController.clear();
        _connectionTestResult = null;
      });
      widget.onAccountUpdated(emptyAccount);
      if (mounted) {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(
            builder: (_) => LoginScreen(storageService: widget.storageService),
          ),
          (route) => false,
        );
      }
    }
  }

  Uri? _parseWebAppBaseUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
    return Uri.parse('${uri.scheme}://${uri.authority}${uri.path}');
  }

  Future<Uri?> _askForWebAppBaseUrl(String initialValue) async {
    final controller = TextEditingController(text: initialValue);
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Vereins-Web-App verknüpfen'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Der universelle Einrichtungslink öffnet diese selbst gehostete Web-App auf Android und iPad.',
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
            child: const Text('Abbrechen'),
          ),
          ElevatedButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Speichern'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (value == null || value.isEmpty) return null;
    final baseUri = _parseWebAppBaseUrl(value);
    if (baseUri == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Bitte eine gültige HTTPS-Adresse eingeben.'),
          ),
        );
      }
      return null;
    }
    try {
      final service = NextcloudService(_account);
      final config = await service.fetchClubConfig() ?? <String, dynamic>{};
      config['webAppUrl'] = baseUri.toString();
      widget.storageService.addMissingSetupConfigFields(
        config,
        fallbackClubName: kIsWeb ? AppConfig.clubName : null,
      );
      config.putIfAbsent('version', () => 1);
      if (!await service.uploadClubConfig(config)) {
        throw StateError(
          'Nextcloud hat die Vereinskonfiguration nicht gespeichert.',
        );
      }
      await widget.storageService.setSetupWebAppUrl(baseUri.toString());
      await widget.storageService.applyClubConfig(config);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.rose,
            content: Text(
              'Web-App-Adresse konnte nicht vereinsweit gespeichert werden: $error',
            ),
          ),
        );
      }
      return null;
    }
    return baseUri;
  }

  Future<String?> _askForSetupClubName(String initialValue) async {
    final controller = TextEditingController(text: initialValue);
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Vereinsnamen festlegen'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Der Name wird in der Vereinskonfiguration gespeichert und erscheint auf dem Einrichtungs-PDF.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              decoration: const InputDecoration(labelText: 'Vereinsname'),
              textCapitalization: TextCapitalization.words,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Abbrechen'),
          ),
          ElevatedButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Speichern'),
          ),
        ],
      ),
    );
    controller.dispose();

    final clubName = value?.trim();
    if (clubName == null) return null;
    if (clubName.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bitte einen Vereinsnamen eingeben.')),
        );
      }
      return null;
    }
    return clubName;
  }

  Future<String?> _resolveSetupClubName() async {
    final service = NextcloudService(_account);
    try {
      var config = await service.fetchClubConfig() ?? <String, dynamic>{};
      final configuredName = config['clubName'];
      if (configuredName is String && configuredName.trim().isNotEmpty) {
        await widget.storageService.applyClubConfig(config);
        return configuredName.trim();
      }

      var clubName = kIsWeb
          ? AppConfig.clubName.trim()
          : widget.storageService.getSetupClubName().trim();
      if (clubName.isEmpty) {
        final enteredName = await _askForSetupClubName(clubName);
        if (enteredName == null) return null;
        clubName = enteredName;

        config = await service.fetchClubConfig() ?? <String, dynamic>{};
        final latestName = config['clubName'];
        if (latestName is String && latestName.trim().isNotEmpty) {
          await widget.storageService.applyClubConfig(config);
          return latestName.trim();
        }
      }

      config['clubName'] = clubName;
      config.putIfAbsent('version', () => 1);
      if (!await service.uploadClubConfig(config)) {
        throw StateError('Nextcloud hat den Vereinsnamen nicht gespeichert.');
      }
      await widget.storageService.applyClubConfig(config);
      return clubName;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.rose,
            content: Text(
              'Vereinsname konnte nicht gespeichert werden: $error',
            ),
          ),
        );
      }
      return null;
    }
  }

  Future<Uri?> _resolveWebAppBaseUrl() async {
    if (kIsWeb) {
      final uri = Uri.base;
      return Uri.parse('${uri.scheme}://${uri.authority}${uri.path}');
    }
    final config = await NextcloudService(_account).fetchClubConfig();
    if (config != null) {
      await widget.storageService.applyClubConfig(config);
      final configuredUrl = config['webAppUrl'];
      if (configuredUrl is String) {
        final parsed = _parseWebAppBaseUrl(configuredUrl);
        if (parsed != null) return parsed;
      }
    }
    final savedUrl = widget.storageService.getSetupWebAppUrl();
    return _parseWebAppBaseUrl(savedUrl) ?? _askForWebAppBaseUrl(savedUrl);
  }

  String _buildClubSetupLink(Uri webAppBaseUrl) {
    final server = _serverUrlController.text.trim().isNotEmpty
        ? _serverUrlController.text.trim()
        : AppConfig.serverUrl;
    final folder = _rootFolderController.text.trim().isNotEmpty
        ? _rootFolderController.text.trim()
        : AppConfig.rootFolder;

    return webAppBaseUrl
        .replace(queryParameters: {'server': server, 'folder': folder})
        .toString();
  }

  Rect? _shareOrigin(BuildContext actionContext) {
    final renderObject = actionContext.findRenderObject();
    if (renderObject is! RenderBox) return null;
    return renderObject.localToGlobal(Offset.zero) & renderObject.size;
  }

  String _setupShareText(String setupLink) =>
      'Notencloud-Einrichtung für $_setupClubName:\n$setupLink\n\n'
      'Der Link trägt Server und Notenordner ein. Danach meldet sich jedes Mitglied mit dem eigenen Konto an.';

  Future<void> _shareSetupLink(String setupLink, Rect? shareOrigin) async {
    try {
      await SharePlus.instance.share(
        ShareParams(
          text: _setupShareText(setupLink),
          subject: 'Notencloud-Einrichtung - $_setupClubName',
          sharePositionOrigin: shareOrigin,
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.rose,
            content: Text(
              'Einrichtungs-Link konnte nicht geteilt werden: $error',
            ),
          ),
        );
      }
    }
  }

  Future<void> _shareSetupImage(String setupLink, Rect? shareOrigin) async {
    try {
      final image = await SetupQrPdfService.createImageShareFile(setupLink);
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [image],
          text: _setupShareText(setupLink),
          subject: 'Notencloud-QR-Code - $_setupClubName',
          sharePositionOrigin: shareOrigin,
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.rose,
            content: Text('QR-Code konnte nicht geteilt werden: $error'),
          ),
        );
      }
    }
  }

  Future<void> _shareSetupPdf(String setupLink, Rect? shareOrigin) async {
    try {
      final file = await SetupQrPdfService.createShareFile(
        setupLink: setupLink,
        clubName: _setupClubName,
      );
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [file],
          subject: 'Notencloud Einrichtung - $_setupClubName',
          sharePositionOrigin: shareOrigin,
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.rose,
            content: Text(
              'Einrichtungs-PDF konnte nicht erstellt werden: $error',
            ),
          ),
        );
      }
    }
  }

  Future<void> _showConnectionQr() async {
    Uri? webAppBaseUrl;
    try {
      webAppBaseUrl = await _resolveWebAppBaseUrl();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.rose,
            content: Text(
              'Vereinskonfiguration konnte nicht gelesen werden: $error',
            ),
          ),
        );
      }
      return;
    }
    if (webAppBaseUrl == null || !mounted) return;
    final setupLink = _buildClubSetupLink(webAppBaseUrl);
    final clubName = await _resolveSetupClubName();
    if (clubName == null || !mounted) return;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final qrSize = (screenWidth * 0.68).clamp(220.0, 380.0);

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: AppTheme.darkCard,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 760),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$clubName einrichten',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Mit der Tablet-Kamera scannen. Server und Notenordner werden automatisch eingetragen.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppTheme.darkTextSecondary),
                ),
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: QrImageView(
                    data: setupLink,
                    version: QrVersions.auto,
                    size: qrSize,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Der Code enthält keine Zugangsdaten. Jedes Mitglied meldet sich mit dem eigenen Nextcloud-Konto an.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: AppTheme.darkTextMuted),
                ),
                if (!kIsWeb)
                  TextButton(
                    onPressed: () async {
                      Navigator.pop(dialogContext);
                      final updated = await _askForWebAppBaseUrl(
                        webAppBaseUrl.toString(),
                      );
                      if (updated != null && mounted) {
                        await _showConnectionQr();
                      }
                    },
                    child: const Text('Web-App-Adresse ändern'),
                  ),
                const SizedBox(height: 20),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: setupLink));
                        if (!mounted || !dialogContext.mounted) return;
                        Navigator.pop(dialogContext);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Einrichtungs-Link kopiert'),
                          ),
                        );
                      },
                      icon: const Icon(Icons.copy_rounded),
                      label: const Text('Link kopieren'),
                    ),
                    Builder(
                      builder: (actionContext) => OutlinedButton.icon(
                        onPressed: () {
                          final origin = _shareOrigin(actionContext);
                          Navigator.pop(dialogContext);
                          _shareSetupLink(setupLink, origin);
                        },
                        icon: const Icon(Icons.link_rounded),
                        label: const Text('Link teilen'),
                      ),
                    ),
                    Builder(
                      builder: (actionContext) => OutlinedButton.icon(
                        onPressed: () {
                          final origin = _shareOrigin(actionContext);
                          Navigator.pop(dialogContext);
                          _shareSetupImage(setupLink, origin);
                        },
                        icon: const Icon(Icons.qr_code_2_rounded),
                        label: const Text('QR-Bild + Link teilen'),
                      ),
                    ),
                    Builder(
                      builder: (actionContext) => ElevatedButton.icon(
                        onPressed: () {
                          final origin = _shareOrigin(actionContext);
                          Navigator.pop(dialogContext);
                          _shareSetupPdf(setupLink, origin);
                        },
                        icon: const Icon(Icons.picture_as_pdf_rounded),
                        label: const Text('PDF teilen / drucken'),
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('Schließen'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showGuidelineDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.darkCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.lightbulb_rounded, color: AppTheme.amber),
            SizedBox(width: 10),
            Text(
              'Noten-Ordner Guideline',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
        content: const SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Damit die App deine Stimme automatisch findet, empfehlen wir folgende Struktur auf der Nextcloud:',
                style: TextStyle(
                  fontSize: 13,
                  color: AppTheme.darkTextSecondary,
                ),
              ),
              SizedBox(height: 14),
              Text(
                '1. Kategorie- und Lieder-Ordner:',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              SizedBox(height: 6),
              Text(
                'Nextcloud/Noten/\n'
                '├── 01_Aktuelle Noten/\n'
                '│   └── Under Pressure/\n'
                '│       ├── Partitur.pdf\n'
                '│       ├── Trumpet/ (Stimmordner)\n'
                '│       │   ├── 1. Trumpet.pdf\n'
                '│       │   └── 2. Trumpet.pdf\n'
                '│       └── Trombone/ ...\n'
                '└── 02_Ältere Noten/...',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11,
                  color: AppTheme.primaryLight,
                ),
              ),
              SizedBox(height: 14),
              Text(
                '2. Benennung der Stimmen:',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              SizedBox(height: 6),
              Text(
                '• Trompete_1_Bb.pdf\n'
                '• 1. Trumpet.pdf (im Ordner Trumpet)\n'
                '• Klarinette_2_Bb.pdf\n'
                '• Altsaxophon_1_Eb.pdf\n'
                '• Posaune_1_C.pdf\n'
                '• Horn_1-2_in_F.pdf (Kombistimme)',
                style: TextStyle(
                  fontSize: 12,
                  color: AppTheme.darkTextSecondary,
                ),
              ),
            ],
          ),
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Verstanden'),
          ),
        ],
      ),
    );
  }

  Future<void> _checkForUpdate() async {
    setState(() {
      _isCheckingUpdate = true;
      _updateError = null;
    });

    try {
      final info = await UpdateService().checkForUpdate();
      if (mounted) {
        setState(() {
          _isCheckingUpdate = false;
          _updateInfo = info;
        });
        if (!info.hasUpdate) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.emerald,
              content: Text(
                'Notencloud ist mit Version v$_installedVersion auf dem neuesten Stand!',
              ),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isCheckingUpdate = false;
          _updateError = 'Update-Prüfung fehlgeschlagen: $e';
        });
      }
    }
  }

  void _onUpdateDownloadProgress() {
    final progress = UpdateService.downloadProgress.value;
    if (!mounted) return;
    final downloading = progress != null;
    // Die ganze Seite nur neu aufbauen, wenn der Download beginnt oder endet.
    // Den laufenden Fortschritt zeichnet die Anzeige selbst (siehe unten) –
    // sonst ruckelt das Scrollen während des Downloads.
    if (downloading == _isDownloadingUpdate) return;
    // Nicht mitten im Bildaufbau: Der Listener kann aus initState heraus laufen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _isDownloadingUpdate = downloading);
    });
  }

  Future<void> _downloadAndInstall(String apkUrl) async {
    setState(() {
      _isDownloadingUpdate = true;
    });

    try {
      final result = await UpdateService().downloadAndInstallApk(apkUrl);

      if (mounted) {
        setState(() {
          _isDownloadingUpdate = false;
        });
        if (result.type != ResultType.done) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.amber,
              content: Text(
                'APK heruntergeladen (${result.message}). Bitte Installation bestätigen.',
              ),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isDownloadingUpdate = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.rose,
            content: Text('Fehler beim Herunterladen: $e'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cachedSongs = widget.storageService.getCachedSongs();
    final dynamicInstruments = VoiceMatcher.getAvailableInstruments(
      cachedSongs,
    );
    final instrumentsList = [
      ...dynamicInstruments,
      if (!dynamicInstruments.contains(_profile.instrument))
        _profile.instrument,
    ];
    final cachedCats = cachedSongs
        .map((s) => s.category)
        .where((c) => c.isNotEmpty)
        .toSet()
        .toList();
    cachedCats.sort();
    final categoriesList = [
      'Aktuelle Noten',
      ...cachedCats.where((c) => c != 'Aktuelle Noten'),
      'Alle',
    ];

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF8B5CF6), AppTheme.primary],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.tune_rounded,
                color: Colors.white,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            const Text(
              'Profil & Einstellungen',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                letterSpacing: -0.5,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.help_outline_rounded),
            tooltip: 'Noten-Guideline ansehen',
            onPressed: _showGuidelineDialog,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Section 1: Musician Profile
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: isDark ? AppTheme.darkCard : AppTheme.lightCard,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isDark ? AppTheme.darkBorder : AppTheme.lightBorder,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppTheme.emerald.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.person_rounded,
                        color: AppTheme.emerald,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Dein Musiker-Profil',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          dynamicInstruments.isNotEmpty
                              ? '${dynamicInstruments.length} Register aus Cloud erkannt'
                              : 'Automatische Stimmen-Zuweisung',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.darkTextMuted,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 18),

                // Dynamic Instrument selector
                DropdownButtonFormField<String>(
                  key: ValueKey('inst_${_profile.instrument}'),
                  initialValue: instrumentsList.contains(_profile.instrument)
                      ? _profile.instrument
                      : instrumentsList.firstOrNull ?? 'Trompete',
                  decoration: InputDecoration(
                    labelText:
                        'Instrument (${instrumentsList.length} in Cloud)',
                    prefixIcon: const Icon(Icons.music_note_rounded),
                  ),
                  items: instrumentsList.map((inst) {
                    return DropdownMenuItem(value: inst, child: Text(inst));
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) {
                      final def = MusicianProfile.getDefinition(val);
                      var newKey = _profile.keyOrClef;
                      if (def.validKeys.isEmpty) {
                        newKey = '';
                      } else if (!def.validKeys.any((k) => k.key == newKey)) {
                        newKey = def.defaultKey;
                      }

                      var newVoice = _profile.voiceNumber;
                      if (!def.validVoices.contains(newVoice)) {
                        newVoice = def.defaultVoice;
                      }

                      setState(() {
                        _profile = _profile.copyWith(
                          instrument: val,
                          keyOrClef: newKey,
                          voiceNumber: newVoice,
                        );
                      });
                      _saveProfile();
                    }
                  },
                ),
                const SizedBox(height: 14),

                Builder(
                  builder: (context) {
                    final validVoices = MusicianProfile.getValidVoices(
                      _profile.instrument,
                    );
                    final effectiveVoice =
                        validVoices.contains(_profile.voiceNumber)
                        ? _profile.voiceNumber
                        : validVoices.first;
                    final validKeys = MusicianProfile.getValidKeys(
                      _profile.instrument,
                    );

                    return Row(
                      children: [
                        // Voice number
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            key: ValueKey(
                              'voice_${_profile.instrument}_$effectiveVoice',
                            ),
                            initialValue: effectiveVoice,
                            decoration: const InputDecoration(
                              labelText: 'Stimme',
                            ),
                            items: validVoices.map((v) {
                              return DropdownMenuItem(
                                value: v,
                                child: Text(
                                  v == 0 ? 'Keine / Alle' : '$v. Stimme',
                                ),
                              );
                            }).toList(),
                            onChanged: (val) {
                              if (val != null) {
                                setState(() {
                                  _profile = _profile.copyWith(
                                    voiceNumber: val,
                                  );
                                });
                                _saveProfile();
                              }
                            },
                          ),
                        ),

                        // Key / Transposition (only shown if instrument has valid keys)
                        if (validKeys.isNotEmpty) ...[
                          const SizedBox(width: 12),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              key: ValueKey(
                                'key_${_profile.instrument}_${_profile.keyOrClef}',
                              ),
                              initialValue:
                                  validKeys.any(
                                    (k) => k.key == _profile.keyOrClef,
                                  )
                                  ? _profile.keyOrClef
                                  : validKeys.first.key,
                              decoration: const InputDecoration(
                                labelText: 'Stimmung',
                              ),
                              items: validKeys.map((k) {
                                return DropdownMenuItem(
                                  value: k.key,
                                  child: Text(k.label),
                                );
                              }).toList(),
                              onChanged: (val) {
                                if (val != null) {
                                  setState(() {
                                    _profile = _profile.copyWith(
                                      keyOrClef: val,
                                    );
                                  });
                                  _saveProfile();
                                }
                              },
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
                if (_profile.instrument == 'Percussion') ...[
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    key: ValueKey('perc_sub_${_profile.percussionInstrument}'),
                    initialValue: _profile.percussionInstrument.isEmpty
                        ? 'Alle'
                        : (_profile.percussionInstrument == 'Percussion'
                              ? 'Schlagzeug'
                              : _profile.percussionInstrument),
                    decoration: const InputDecoration(
                      labelText: 'Schlagwerk-Instrument',
                      prefixIcon: Icon(Icons.album_rounded),
                      helperText: 'Standard-Instrument für Percussion (z.B. Schlagzeug, Pauken, Mallets)',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'Alle',
                        child: Text('Alle / Flexibel'),
                      ),
                      DropdownMenuItem(
                        value: 'Schlagzeug',
                        child: Text('Schlagzeug (inkl. Drums & Percussion)'),
                      ),
                      DropdownMenuItem(
                        value: 'Pauken',
                        child: Text('Pauken (Timpani)'),
                      ),
                      DropdownMenuItem(
                        value: 'Mallets',
                        child: Text('Mallets (Glockenspiel, Xylo etc.)'),
                      ),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _profile = _profile.copyWith(
                            percussionInstrument: val,
                          );
                        });
                        _saveProfile();
                      }
                    },
                  ),
                ],
                const SizedBox(height: 14),

                // Default Start Category / Folder
                DropdownButtonFormField<String>(
                  key: ValueKey('cat_$_defaultCategory'),
                  initialValue: categoriesList.contains(_defaultCategory)
                      ? _defaultCategory
                      : 'Aktuelle Noten',
                  decoration: const InputDecoration(
                    labelText: 'Standard-Ordner beim Start',
                    prefixIcon: Icon(Icons.folder_special_rounded),
                    helperText: 'Standard: Aktuelle Noten (öffnet immer den zuletzt aktiven Ordner)',
                  ),
                  items: categoriesList.map((cat) {
                    return DropdownMenuItem(value: cat, child: Text(cat));
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() {
                        _defaultCategory = val;
                      });
                      widget.storageService.setDefaultCategory(val);
                      widget.storageService.setLastActiveCategory(val);
                    }
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Section 2: Bluetooth Foot Pedal (Page Turner)
          _buildPedalSettingsCard(isDark),
          const SizedBox(height: 16),

          // Section 3: Nextcloud Account
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: isDark ? AppTheme.darkCard : AppTheme.lightCard,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isDark ? AppTheme.darkBorder : AppTheme.lightBorder,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppTheme.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.cloud_rounded,
                        color: AppTheme.primaryLight,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Nextcloud-Verbindung',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          'Synchronisation & Setlisten',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.darkTextMuted,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 18),

                // 1-Click Browser Login Card
                if (_account.isConfigured)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.emerald.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: AppTheme.emerald.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.check_circle_rounded,
                              color: AppTheme.emerald,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Verbunden als: ${_account.username}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: AppTheme.emerald,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Server: ${_account.cleanServerUrl}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.darkTextSecondary,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.primary,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 10,
                                  ),
                                ),
                                onPressed: _isTestingConnection
                                    ? null
                                    : _startBrowserLoginFlow,
                                icon: const Icon(
                                  Icons.open_in_browser_rounded,
                                  size: 18,
                                ),
                                label: const Text(
                                  'Im Browser neu anmelden',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              style: IconButton.styleFrom(
                                backgroundColor: AppTheme.darkSurface,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  side: const BorderSide(
                                    color: AppTheme.darkBorder,
                                  ),
                                ),
                              ),
                              icon: const Icon(
                                Icons.qr_code_2_rounded,
                                size: 18,
                                color: AppTheme.primaryLight,
                              ),
                              tooltip: 'Vereins-QR-Code anzeigen oder als PDF teilen',
                              onPressed: _showConnectionQr,
                            ),
                            const SizedBox(width: 4),
                            IconButton(
                              style: IconButton.styleFrom(
                                backgroundColor: AppTheme.darkSurface,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  side: const BorderSide(color: AppTheme.rose),
                                ),
                              ),
                              icon: const Icon(
                                Icons.logout_rounded,
                                size: 18,
                                color: AppTheme.rose,
                              ),
                              tooltip: 'Nextcloud trennen / Abmelden',
                              onPressed: _logout,
                            ),
                          ],
                        ),
                      ],
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          AppTheme.primary.withValues(alpha: 0.2),
                          AppTheme.primaryLight.withValues(alpha: 0.08),
                        ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: AppTheme.primaryLight.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(
                              Icons.auto_awesome_rounded,
                              color: AppTheme.primaryLight,
                              size: 18,
                            ),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Nextcloud Browser-Login',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: AppTheme.primaryLight,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Öffnet deinen Browser für die Anmeldung. Einfach auf "Zugriff gewähren" tippen – kein Passwort-Abtippen nötig!',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.darkTextSecondary,
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _serverUrlController,
                          decoration: const InputDecoration(
                            labelText: 'Server-URL',
                            hintText: 'https://cloud.mein-orchester.de',
                            prefixIcon: Icon(Icons.link_rounded),
                          ),
                          onChanged: (_) => _saveAccount(),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.primary,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 11,
                                  ),
                                ),
                                onPressed: _isTestingConnection
                                    ? null
                                    : _startBrowserLoginFlow,
                                icon: const Icon(
                                  Icons.open_in_browser_rounded,
                                  size: 18,
                                ),
                                label: const Text(
                                  'Im Browser anmelden',
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                        ),
                      ],
                    ),
                  ),

                if (_connectionTestResult != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _isConnectionSuccess
                          ? AppTheme.emerald.withValues(alpha: 0.12)
                          : AppTheme.rose.withValues(alpha: 0.12),
                      border: Border.all(
                        color: _isConnectionSuccess
                            ? AppTheme.emerald.withValues(alpha: 0.3)
                            : AppTheme.rose.withValues(alpha: 0.3),
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _isConnectionSuccess
                              ? Icons.check_circle_rounded
                              : Icons.error_rounded,
                          color: _isConnectionSuccess
                              ? AppTheme.emerald
                              : AppTheme.rose,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _connectionTestResult!,
                            style: TextStyle(
                              color: _isConnectionSuccess
                                  ? AppTheme.emerald
                                  : AppTheme.rose,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 14),

                // Manual Login (Dezent in ExpansionTile)
                Material(
                  color: AppTheme.darkSurface.withValues(alpha: 0.5),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      color: AppTheme.darkBorder.withValues(alpha: 0.7),
                    ),
                  ),
                  child: Theme(
                    data: Theme.of(context)
                        .copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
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
                        'Manuelle Zugangsdaten & WebDAV (Erweitert)',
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
                          controller: _serverUrlController,
                          decoration: const InputDecoration(
                            labelText: 'Server-URL',
                            hintText: 'https://cloud.mein-orchester.de',
                            prefixIcon: Icon(Icons.link_rounded),
                          ),
                          onChanged: (_) => _saveAccount(),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _usernameController,
                          decoration: const InputDecoration(
                            labelText: 'Benutzername / E-Mail',
                            prefixIcon: Icon(Icons.account_circle_rounded),
                          ),
                          onChanged: (_) => _saveAccount(),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _passwordController,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'Passwort / App-Token',
                            prefixIcon: Icon(Icons.lock_rounded),
                          ),
                          onChanged: (_) => _saveAccount(),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _rootFolderController,
                          decoration: const InputDecoration(
                            labelText: 'Notenordner',
                            hintText: '/Noten',
                            prefixIcon: Icon(Icons.folder_rounded),
                          ),
                          onChanged: (_) => _saveAccount(),
                        ),
                        const SizedBox(height: 14),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size.fromHeight(46),
                            backgroundColor: AppTheme.primary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: _isTestingConnection
                              ? null
                              : _testConnection,
                          icon: _isTestingConnection
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(
                                  Icons.wifi_tethering_rounded,
                                  size: 18,
                                ),
                          label: const Text(
                            'Verbindung testen & speichern',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Guideline Info Card
          Material(
            color: isDark ? AppTheme.darkCard : AppTheme.lightCard,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _showGuidelineDialog,
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isDark ? AppTheme.darkBorder : AppTheme.lightBorder,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppTheme.amber.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.lightbulb_rounded,
                        color: AppTheme.amber,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Noten-Ordner Guideline',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          Text(
                            'Empfohlene Benennung für Lieder & Stimmen',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.darkTextMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.arrow_forward_ios_rounded,
                      size: 14,
                      color: isDark
                          ? AppTheme.darkTextMuted
                          : Colors.grey.shade400,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Digitalisierungs-Check Info Card
          Material(
            color: isDark ? AppTheme.darkCard : AppTheme.lightCard,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () {
                final songs = widget.storageService.getCachedSongs();
                final ncService = _account.isValidated
                    ? NextcloudService(_account)
                    : null;
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (ctx) => DigitizationAuditScreen(
                      allSongs: songs,
                      storageService: widget.storageService,
                      nextcloudService: ncService,
                    ),
                  ),
                );
              },
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isDark ? AppTheme.darkBorder : AppTheme.lightBorder,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppTheme.rose.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.rule_folder_rounded,
                        color: AppTheme.rose,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Digitalisierungs-Check (Fehlende Noten)',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          Text(
                            'Erkennt fehlende Stimmen & Lücken • PDF-Export für Notenwart',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.darkTextMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.arrow_forward_ios_rounded,
                      size: 14,
                      color: isDark
                          ? AppTheme.darkTextMuted
                          : Colors.grey.shade400,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Section: Konzertmeister Auftritte & Kalender
          Material(
            color: isDark ? AppTheme.darkCard : AppTheme.lightCard,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: isDark ? AppTheme.darkBorder : AppTheme.lightBorder,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0284C7)
                              .withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.event_available_rounded,
                          color: Color(0xFF0284C7),
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Konzertmeister Vereinskalender',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                            Text(
                              'Automatische Auftritts-Synchronisation für Setlisten',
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
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Auftritte in Setlisten anzeigen',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    subtitle: const Text(
                      'Zeigt anstehende Auftritte oben in der Setlisten-Übersicht an, um direkt Setlisten zuzuweisen',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.darkTextMuted,
                      ),
                    ),
                    value: _isKmEnabled,
                    activeThumbColor: const Color(0xFF0284C7),
                    onChanged: (val) async {
                      setState(() => _isKmEnabled = val);
                      await widget.storageService.setKonzertmeisterEnabled(val);
                    },
                  ),
                  if (_isKmEnabled) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _kmLastSync != null
                                    ? 'Zuletzt synchronisiert: ${DateFormat('dd.MM.yyyy HH:mm').format(_kmLastSync!)}'
                                    : 'Noch nicht synchronisiert',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: isDark
                                      ? AppTheme.darkTextSecondary
                                      : AppTheme.lightTextSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0284C7),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                          ),
                          onPressed: _isKmSyncing ? null : _syncKonzertmeister,
                          icon: _isKmSyncing
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.sync_rounded, size: 16),
                          label: const Text(
                            'Jetzt aktualisieren',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Material(
                      color: AppTheme.darkSurface.withValues(alpha: 0.5),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(
                          color: AppTheme.darkBorder.withValues(alpha: 0.7),
                        ),
                      ),
                      child: Theme(
                        data: Theme.of(context)
                            .copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          tilePadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 0,
                          ),
                          leading: const Icon(
                            Icons.link_rounded,
                            size: 18,
                            color: AppTheme.darkTextMuted,
                          ),
                          title: const Text(
                            'Konzertmeister-URL (Erweitert)',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  TextField(
                                    controller: _kmUrlController,
                                    style: const TextStyle(fontSize: 12),
                                    decoration: const InputDecoration(
                                      labelText: 'Konzertmeister Widget URL',
                                      hintText:
                                          'https://rest.konzertmeister.app/...',
                                    ),
                                    onChanged: (val) {
                                      widget.storageService
                                          .setKonzertmeisterUrl(val.trim());
                                    },
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      TextButton(
                                        style: TextButton.styleFrom(
                                          padding: EdgeInsets.zero,
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        onPressed: () {
                                          _kmUrlController.text =
                                              KonzertmeisterService.defaultUrl;
                                          widget.storageService
                                              .setKonzertmeisterUrl(
                                                KonzertmeisterService
                                                    .defaultUrl,
                                              );
                                        },
                                        child: const Text(
                                          'Auf Standard zurücksetzen',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: Color(0xFF0284C7),
                                          ),
                                        ),
                                      ),
                                      ElevatedButton.icon(
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: const Color(
                                            0xFF0284C7,
                                          ),
                                          foregroundColor: Colors.white,
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 6,
                                          ),
                                        ),
                                        onPressed: () async {
                                          final messenger =
                                              ScaffoldMessenger.of(context);
                                          final url =
                                              _kmUrlController.text
                                                  .trim()
                                                  .isNotEmpty
                                              ? _kmUrlController.text.trim()
                                              : KonzertmeisterService
                                                    .defaultUrl;
                                          final ncService = NextcloudService(
                                            _account,
                                          );
                                          try {
                                            final config =
                                                Map<String, dynamic>.from(
                                                  await ncService
                                                          .fetchClubConfig() ??
                                                      {},
                                                );
                                            config.putIfAbsent(
                                              'version',
                                              () => 1,
                                            );
                                            config.addAll({
                                              'konzertmeister': {
                                                'enabled': _isKmEnabled,
                                                'widgetUrl': url,
                                              },
                                              'defaultCategory':
                                                  _defaultCategory,
                                            });
                                            widget.storageService
                                                .addMissingSetupConfigFields(
                                                  config,
                                                  fallbackClubName: kIsWeb
                                                      ? AppConfig.clubName
                                                      : null,
                                                );
                                            if (!await ncService
                                                .uploadClubConfig(config)) {
                                              throw StateError(
                                                'Nextcloud hat die Vereinskonfiguration nicht gespeichert.',
                                              );
                                            }
                                            messenger.showSnackBar(
                                              const SnackBar(
                                                backgroundColor: Color(
                                                  0xFF0284C7,
                                                ),
                                                content: Text(
                                                  'Konzertmeister-Einstellung in Nextcloud für alle Mitglieder gespeichert!',
                                                ),
                                              ),
                                            );
                                          } catch (error) {
                                            messenger.showSnackBar(
                                              SnackBar(
                                                backgroundColor: AppTheme.rose,
                                                content: Text(
                                                  'Vereinskonfiguration konnte nicht gespeichert werden: $error',
                                                ),
                                              ),
                                            );
                                          }
                                        },
                                        icon: const Icon(
                                          Icons.cloud_upload_rounded,
                                          size: 14,
                                        ),
                                        label: const Text(
                                          'Für Verein speichern',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // App-Updates (nicht in der Web-App:
          // dort gibt es keine APK, die Seite aktualisiert sich selbst)
          if (!kIsWeb)
            Material(
              color: isDark ? AppTheme.darkCard : AppTheme.lightCard,
              borderRadius: BorderRadius.circular(20),
              clipBehavior: Clip.antiAlias,
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isDark ? AppTheme.darkBorder : AppTheme.lightBorder,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: AppTheme.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.system_update_rounded,
                            color: AppTheme.primaryLight,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'App-Updates & APK',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                ),
                              ),
                              Text(
                                'Installierte Version: v$_installedVersion',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.darkTextMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primary,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: _isCheckingUpdate || _isDownloadingUpdate
                              ? null
                              : _checkForUpdate,
                          icon: _isCheckingUpdate
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.refresh_rounded, size: 16),
                          label: const Text(
                            'Prüfen',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),

                    // If update is available or checked
                    if (_updateInfo != null && _updateInfo!.hasUpdate) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppTheme.emerald.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppTheme.emerald.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.new_releases_rounded,
                                  color: AppTheme.emerald,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  'Neue Version verfügbar: v${_updateInfo!.latestVersion}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.emerald,
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                            if (_updateInfo!.releaseNotes.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text(
                                _updateInfo!.releaseNotes,
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.darkTextSecondary,
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            if (_isDownloadingUpdate) ...[
                              ValueListenableBuilder<double?>(
                                valueListenable: UpdateService.downloadProgress,
                                builder: (context, value, _) {
                                  final progress = value ?? 0;
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      LinearProgressIndicator(
                                        value: progress > 0 ? progress : null,
                                        backgroundColor: Colors.white10,
                                        valueColor:
                                            const AlwaysStoppedAnimation<Color>(
                                              AppTheme.emerald,
                                            ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        progress > 0
                                            ? 'Herunterladen: ${(progress * 100).round()}%'
                                            : 'Starte Download...',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: AppTheme.emerald,
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                              const SizedBox(height: 4),
                              const Text(
                                'Der Bildschirm bleibt an. Wird die App unterbrochen, geht der Download danach an derselben Stelle weiter.',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: AppTheme.darkTextMuted,
                                ),
                              ),
                            ] else ...[
                              Row(
                                children: [
                                  Expanded(
                                    child: ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppTheme.emerald,
                                        foregroundColor: Colors.white,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                      ),
                                      onPressed: () => _downloadAndInstall(
                                        _updateInfo!.apkDownloadUrl,
                                      ),
                                      icon: const Icon(
                                        Icons.download_rounded,
                                        size: 16,
                                      ),
                                      label: const Text(
                                        'APK direkt aktualisieren',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: AppTheme.primaryLight,
                                      side: const BorderSide(
                                        color: AppTheme.primaryLight,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                    onPressed: () {
                                      launchUrl(
                                        Uri.parse(
                                          'https://github.com/Mindstorms123/notencloud/releases/latest',
                                        ),
                                        mode: LaunchMode.externalApplication,
                                      );
                                    },
                                    child: const Text(
                                      'GitHub',
                                      style: TextStyle(fontSize: 12),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],

                    if (_updateError != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _updateError!,
                        style: const TextStyle(
                          color: AppTheme.rose,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          if (kIsWeb) ...[
            // Web-App: zeigt, welche Fassung läuft, und lädt die neueste nach.
            // In der installierten Web-App gibt es sonst keinen Neuladen-Knopf.
            Center(
              child: Column(
                children: [
                  const Text(
                    'Web-Fassung ${NextcloudService.webBuild}',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.darkTextMuted,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () =>
                        launchUrl(Uri.base, webOnlyWindowName: '_self'),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Neueste Fassung laden'),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _buildPedalSettingsCard(bool isDark) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkCard : AppTheme.lightCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? AppTheme.darkBorder : AppTheme.lightBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.emerald.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.settings_remote_rounded,
                  color: AppTheme.emerald,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Bluetooth Fußpedal (Page Turner)',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      'Kabelloses Umblättern für PageFlip, AirTurn, Donner u.v.m.',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.darkTextMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _pedalSettings.enabled,
                activeThumbColor: AppTheme.emerald,
                onChanged: (val) {
                  _updatePedalSettings(_pedalSettings.copyWith(enabled: val));
                },
              ),
            ],
          ),

          if (_pedalSettings.enabled) ...[
            const SizedBox(height: 16),
            const Divider(color: AppTheme.darkBorder, height: 1),
            const SizedBox(height: 16),

            // 1. Geräteauswahl & Status
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'ERKANNTES GERÄT',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.darkTextMuted,
                    letterSpacing: 0.5,
                  ),
                ),
                if (_isLoadingPedals)
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppTheme.primaryLight,
                    ),
                  )
                else
                  InkWell(
                    onTap: () => _loadConnectedPedals(showLoading: true),
                    borderRadius: BorderRadius.circular(6),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      child: Row(
                        children: [
                          Icon(
                            Icons.refresh_rounded,
                            size: 14,
                            color: AppTheme.primaryLight,
                          ),
                          SizedBox(width: 4),
                          Text(
                            'Aktualisieren',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.primaryLight,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),

            if (_connectedPedals.isNotEmpty) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    selected: _pedalSettings.selectedDeviceName == null,
                    label: const Text('Alle Pedale (Standard)'),
                    onSelected: (sel) {
                      if (sel) {
                        _updatePedalSettings(
                          _pedalSettings.copyWith(clearSelectedDevice: true),
                        );
                      }
                    },
                  ),
                  ..._connectedPedals.map((dev) {
                    final isSel = _pedalSettings.selectedDeviceName == dev.name;
                    return ChoiceChip(
                      selected: isSel,
                      avatar: const Icon(
                        Icons.bluetooth_connected_rounded,
                        size: 16,
                      ),
                      label: Text(dev.name),
                      selectedColor: AppTheme.emerald.withValues(alpha: 0.25),
                      onSelected: (sel) {
                        _updatePedalSettings(
                          sel
                              ? _pedalSettings.copyWith(
                                  selectedDeviceName: dev.name,
                                )
                              : _pedalSettings.copyWith(
                                  clearSelectedDevice: true,
                                ),
                        );
                      },
                    );
                  }),
                ],
              ),
              const SizedBox(height: 12),
            ] else ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.darkBorder),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.bluetooth_searching_rounded,
                      color: AppTheme.darkTextMuted,
                      size: 20,
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        kIsWeb
                            ? 'Kopple dein Fußpedal in den Bluetooth-Einstellungen deines Geräts (iPad: Einstellungen › Bluetooth). Die Web-App kann gekoppelte Geräte nicht anzeigen, reagiert aber auf die Tasten des Pedals.'
                            : 'Kein externes Pedal erkannt. Kopple dein Fußpedal über die Bluetooth-Einstellungen deines Geräts.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.darkTextSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],

            // Button to open system Bluetooth settings (nicht in der Web-App:
            // Ein Browser kann die Systemeinstellungen nicht öffnen)
            if (!kIsWeb)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.primaryLight,
                  side: BorderSide(
                    color: AppTheme.primaryLight.withValues(alpha: 0.4),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.bluetooth_rounded, size: 18),
                label: const Text('Bluetooth-Einstellungen des Geräts öffnen'),
                onPressed: () => PedalService.openBluetoothSettings(),
              ),

            const SizedBox(height: 20),

            // 2. Pedal-Modus (Tastenbelegung)
            const Text(
              'PEDAL-MODUS (TASTENBELEGUNG)',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: AppTheme.darkTextMuted,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: AppTheme.darkBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.darkBorder),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<PedalMode>(
                  value: _pedalSettings.mode,
                  isExpanded: true,
                  dropdownColor: AppTheme.darkCard,
                  items: const [
                    DropdownMenuItem(
                      value: PedalMode.universal,
                      child: Text(
                        'Universal (Empfohlen: PageDown/Up, Pfeile, Leertaste)',
                      ),
                    ),
                    DropdownMenuItem(
                      value: PedalMode.pageUpDown,
                      child: Text(
                        'Bild ab / auf (PageDown / PageUp) - z.B. PageFlip Mode 1',
                      ),
                    ),
                    DropdownMenuItem(
                      value: PedalMode.arrowKeys,
                      child: Text(
                        'Pfeiltasten (Pfeil runter/hoch, rechts/links)',
                      ),
                    ),
                    DropdownMenuItem(
                      value: PedalMode.spaceEnter,
                      child: Text('Leertaste / Enter'),
                    ),
                    DropdownMenuItem(
                      value: PedalMode.custom,
                      child: Text(
                        'Benutzerdefiniert (Taste individuell anlernen)',
                      ),
                    ),
                  ],
                  onChanged: (mode) {
                    if (mode != null) {
                      _updatePedalSettings(_pedalSettings.copyWith(mode: mode));
                    }
                  },
                ),
              ),
            ),

            // Custom Learning controls if custom mode
            if (_pedalSettings.mode == PedalMode.custom) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: _isLearningCustomNext
                            ? AppTheme.emerald.withValues(alpha: 0.2)
                            : null,
                        side: BorderSide(
                          color: _isLearningCustomNext
                              ? AppTheme.emerald
                              : AppTheme.darkBorder,
                        ),
                      ),
                      onPressed: () {
                        setState(() {
                          _isLearningCustomNext = true;
                          _isLearningCustomPrev = false;
                        });
                      },
                      child: Text(
                        _isLearningCustomNext
                            ? 'Trete jetzt...'
                            : 'Weiter: ${_pedalSettings.customNextKeyLabel ?? 'Anlernen'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: _isLearningCustomPrev
                            ? AppTheme.primary.withValues(alpha: 0.2)
                            : null,
                        side: BorderSide(
                          color: _isLearningCustomPrev
                              ? AppTheme.primary
                              : AppTheme.darkBorder,
                        ),
                      ),
                      onPressed: () {
                        setState(() {
                          _isLearningCustomPrev = true;
                          _isLearningCustomNext = false;
                        });
                      },
                      child: Text(
                        _isLearningCustomPrev
                            ? 'Trete jetzt...'
                            : 'Zurück: ${_pedalSettings.customPrevKeyLabel ?? 'Anlernen'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                ],
              ),
            ],

            const SizedBox(height: 20),

            // 3. Setlisten-Optionen
            const Text(
              'BÜHNEN-VERHALTEN IN SETLISTEN',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: AppTheme.darkTextMuted,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Am Ende des Stücks zum nächsten Stück weiterblättern',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Bei der letzten Seite eines Lieds öffnet der nächste Tritt sofort das nächste Stück der Setliste',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.darkTextMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _pedalSettings.setlistAutoAdvance,
                  activeThumbColor: AppTheme.emerald,
                  onChanged: (val) {
                    _updatePedalSettings(
                      _pedalSettings.copyWith(setlistAutoAdvance: val),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Am Anfang des Stücks zum vorherigen Stück zurückblättern',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Auf Seite 1 springt ein Rückwärts-Tritt zum vorherigen Stück der Setliste',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.darkTextMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _pedalSettings.setlistAutoRewind,
                  activeThumbColor: AppTheme.emerald,
                  onChanged: (val) {
                    _updatePedalSettings(
                      _pedalSettings.copyWith(setlistAutoRewind: val),
                    );
                  },
                ),
              ],
            ),

            const SizedBox(height: 16),

            // 4. Interaktiver Live-Tester
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: _pedalTesterFeedback != null
                    ? (_pedalTesterColor ?? AppTheme.emerald).withValues(
                        alpha: 0.15,
                      )
                    : Colors.white.withValues(alpha: 0.03),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: _pedalTesterFeedback != null
                      ? (_pedalTesterColor ?? AppTheme.emerald).withValues(
                          alpha: 0.6,
                        )
                      : AppTheme.darkBorder,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    _pedalTesterFeedback != null
                        ? Icons.check_circle_rounded
                        : Icons.touch_app_rounded,
                    color: _pedalTesterFeedback != null
                        ? _pedalTesterColor
                        : AppTheme.darkTextMuted,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _pedalTesterFeedback ?? 'Live-Test: Trete jetzt auf dein Pedal, um die Reaktion zu prüfen...',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: _pedalTesterFeedback != null
                            ? FontWeight.bold
                            : FontWeight.normal,
                        color: _pedalTesterFeedback != null
                            ? Colors.white
                            : AppTheme.darkTextMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

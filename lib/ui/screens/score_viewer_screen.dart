import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:share_plus/share_plus.dart';
import '../../models/annotation.dart';
import '../../models/musician_profile.dart';
import '../../models/pedal_settings.dart';
import '../../models/song.dart';
import '../../models/setlist.dart';
import '../../services/annotation_service.dart';
import '../../services/nextcloud_service.dart';
import '../../services/storage_service.dart';
import '../../services/voice_matcher.dart';
import '../theme/app_theme.dart';
import '../widgets/annotation_canvas.dart';
import '../widgets/annotation_toolbar.dart';
import '../widgets/pdf_fast_scroll.dart';
import '../widgets/voice_selector_sheet.dart';

class ScoreViewerScreen extends StatefulWidget {
  final Song song;
  final PartFile initialPart;
  final MusicianProfile profile;
  final StorageService storageService;
  final AnnotationService annotationService;
  final NextcloudService? nextcloudService;
  final Setlist? currentSetlist;
  final int setlistIndex;

  const ScoreViewerScreen({
    super.key,
    required this.song,
    required this.initialPart,
    required this.profile,
    required this.storageService,
    required this.annotationService,
    this.nextcloudService,
    this.currentSetlist,
    this.setlistIndex = 0,
  });

  @override
  State<ScoreViewerScreen> createState() => _ScoreViewerScreenState();
}

class _ScoreViewerScreenState extends State<ScoreViewerScreen> with TickerProviderStateMixin {
  late Song _currentSong;
  late PartFile _currentPart;
  late int _currentSetlistIndex;

  PdfViewerController? _pdfController;
  late final PdfFastScroll _fastScroll;

  /// Textsuche: nur für längere PDFs (Sammlungen, Partituren) angeboten.
  static const int searchMinPages = 6;
  PdfTextSearcher? _textSearcher;
  bool _isSearchOpen = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  int _currentPage = 1;
  int _pageCount = 1;

  // Annotation states
  bool _isDrawingActive = false;
  StrokeType _activeTool = StrokeType.pen;
  Color _activeColor = Colors.black87;
  double _activeStrokeWidth = 2.0;
  final Map<int, PageAnnotations> _pageAnnotations = {};
  final Map<int, List<PageAnnotations>> _undoHistory = {};
  bool _isLoadingPdf = true;
  bool _isViewerReady = false;
  String? _localPdfPath;
  Uint8List? _pdfBytes;

  /// Name, unter dem der Betrachter [_pdfBytes] führt. Wird nur zusammen mit
  /// den Bytes gesetzt: Der Betrachter erkennt ein Dokument am Namen, und mit
  /// dem Namen des neuen Stücks zu den Bytes des alten zeigte er nach dem
  /// Weiterblättern weiter das alte Stück. Der Betrachter bleibt beim Wechsel
  /// bewusst eingehängt (kein Key, kein Leeren der Bytes) – neu aufgebaut
  /// meldete er sich im Bühnenmodus nicht mehr als bereit.
  String? _pdfSourceName;
  String? _errorMessage;
  bool _isFullscreen = false;
  double? _baseFitZoom;
  bool _isFitWidth = true;
  bool _isCloudSyncing = false;
  bool _isCloudSynced = false;

  /// Anzeige-Drehung der aktuellen Stimme in Vierteldrehungen im Uhrzeigersinn.
  int _rotationTurns = 0;
  PdfDocument? _viewerDocument;
  final Expando<bool> _rotationApplied = Expando<bool>();
  bool _uploadErrorShown = false;
  bool _isSharing = false;

  // Bluetooth Foot Pedal (Page Turner) state
  late PedalSettings _pedalSettings;
  String? _hudMessage;
  Timer? _hudTimer;

  @override
  void initState() {
    super.initState();
    _currentSong = widget.song;
    _currentPart = widget.initialPart;
    _currentSetlistIndex = widget.setlistIndex;
    _pdfController = PdfViewerController();
    _fastScroll = PdfFastScroll(controller: _pdfController!, vsync: this);
    _pedalSettings = widget.storageService.getPedalSettings();
    HardwareKeyboard.instance.addHandler(_handlePedalKeyEvent);
    _preparePdf();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handlePedalKeyEvent);
    _hudTimer?.cancel();
    _fastScroll.dispose();
    _textSearcher?.removeListener(_onSearchChanged);
    _textSearcher?.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  bool _handlePedalKeyEvent(KeyEvent event) {
    if (!_pedalSettings.enabled) return false;
    // Im Suchfeld wird getippt: Tasten nicht als Pedal deuten.
    if (_isSearchOpen && _searchFocus.hasFocus) return false;
    // Don't intercept typing when text annotation input is active
    if (_isDrawingActive && _activeTool == StrokeType.text) return false;
    if (event is! KeyDownEvent) return false;

    if (_pedalSettings.isNextKey(event.logicalKey)) {
      _pedalTurnPage(isNext: true);
      return true;
    } else if (_pedalSettings.isPrevKey(event.logicalKey)) {
      _pedalTurnPage(isNext: false);
      return true;
    }
    return false;
  }

  void _pedalTurnPage({required bool isNext}) {
    if (isNext) {
      if (_currentPage < _pageCount) {
        final target = _currentPage + 1;
        _goToPage(target);
        _triggerHudFeedback('Seite $target / $_pageCount');
      } else if (_currentPage >= _pageCount && _pedalSettings.setlistAutoAdvance && _hasNextInSetlist) {
        _navigateToSetlistItem(_currentSetlistIndex + 1);
        _triggerHudFeedback('Nächstes Stück');
      } else {
        _triggerHudFeedback('Ende des Stücks');
      }
    } else {
      if (_currentPage > 1) {
        final target = _currentPage - 1;
        _goToPage(target);
        _triggerHudFeedback('Seite $target / $_pageCount');
      } else if (_currentPage <= 1 && _pedalSettings.setlistAutoRewind && _hasPrevInSetlist) {
        _navigateToSetlistItem(_currentSetlistIndex - 1);
        _triggerHudFeedback('Vorheriges Stück');
      } else {
        _triggerHudFeedback('Anfang des Stücks');
      }
    }
  }

  void _goToPage(int targetPage) {
    if (_pdfController?.isReady == true && targetPage >= 1 && targetPage <= _pageCount) {
      try {
        _pdfController!.goToPage(pageNumber: targetPage);
      } catch (_) {}
      setState(() {
        _currentPage = targetPage;
      });
      _loadPageAnnotations(targetPage);
    }
  }

  void _triggerHudFeedback(String message) {
    _hudTimer?.cancel();
    setState(() {
      _hudMessage = message;
    });
    _hudTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) {
        setState(() {
          _hudMessage = null;
        });
      }
    });
  }

  void _showPedalQuickSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.darkSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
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
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppTheme.emerald.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.settings_remote_rounded, color: AppTheme.emerald, size: 22),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Bluetooth Fußpedal',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                            ),
                            Text(
                              'Kabelloses Umblättern für PageFlip, AirTurn uvm.',
                              style: TextStyle(fontSize: 12, color: AppTheme.darkTextMuted),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: _pedalSettings.enabled,
                        activeThumbColor: AppTheme.emerald,
                        onChanged: (val) {
                          final updated = _pedalSettings.copyWith(enabled: val);
                          setState(() => _pedalSettings = updated);
                          setSheetState(() {});
                          widget.storageService.savePedalSettings(updated);
                        },
                      ),
                    ],
                  ),
                  const Divider(color: AppTheme.darkBorder, height: 28),
                  if (_pedalSettings.enabled) ...[
                    // Modus-Auswahl
                    const Text('PEDAL-MODUS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.darkTextMuted, letterSpacing: 0.5)),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: AppTheme.darkCard,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.darkBorder),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<PedalMode>(
                          value: _pedalSettings.mode,
                          isExpanded: true,
                          dropdownColor: AppTheme.darkCard,
                          items: const [
                            DropdownMenuItem(value: PedalMode.universal, child: Text('Universal (PageDown/Up, Pfeile, Space)')),
                            DropdownMenuItem(value: PedalMode.pageUpDown, child: Text('Bild ab / auf (PageDown / PageUp)')),
                            DropdownMenuItem(value: PedalMode.arrowKeys, child: Text('Pfeiltasten (Runter/Hoch, Rechts/Links)')),
                            DropdownMenuItem(value: PedalMode.spaceEnter, child: Text('Leertaste / Enter')),
                            DropdownMenuItem(value: PedalMode.custom, child: Text('Benutzerdefiniert')),
                          ],
                          onChanged: (mode) {
                            if (mode != null) {
                              final updated = _pedalSettings.copyWith(mode: mode);
                              setState(() => _pedalSettings = updated);
                              setSheetState(() {});
                              widget.storageService.savePedalSettings(updated);
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    // Setlist Auto-Advance
                    Row(
                      children: [
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'In Setlisten zum nächsten Stück weiterblättern',
                                style: TextStyle(fontSize: 13, color: Colors.white, fontWeight: FontWeight.w600),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Bei der letzten Seite öffnet der nächste Tritt das nächste Stück',
                                style: TextStyle(fontSize: 11, color: AppTheme.darkTextMuted),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: _pedalSettings.setlistAutoAdvance,
                          activeThumbColor: AppTheme.emerald,
                          onChanged: (val) {
                            final updated = _pedalSettings.copyWith(setlistAutoAdvance: val);
                            setState(() => _pedalSettings = updated);
                            setSheetState(() {});
                            widget.storageService.savePedalSettings(updated);
                          },
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _zoomIn() {
    if (_pdfController?.isReady == true) {
      try {
        final current = _pdfController!.currentZoom;
        final newZoom = (current * 1.25).clamp(_pdfController!.minScale, _pdfController!.maxScale);
        _pdfController!.setZoom(_pdfController!.centerPosition, newZoom);
      } catch (_) {}
    }
  }

  void _zoomOut() {
    if (_pdfController?.isReady == true) {
      try {
        final current = _pdfController!.currentZoom;
        final newZoom = (current / 1.25).clamp(_pdfController!.minScale, _pdfController!.maxScale);
        _pdfController!.setZoom(_pdfController!.centerPosition, newZoom);
      } catch (_) {}
    }
  }

  void _toggleZoomFit() {
    if (_pdfController?.isReady == true) {
      try {
        if (_isFitWidth) {
          // Toggle to Fit Page (show entire page height)
          final matrix = _pdfController!.calcMatrixForFit(pageNumber: _currentPage);
          if (matrix != null) {
            _pdfController!.goTo(matrix);
            setState(() {
              _isFitWidth = false;
            });
          }
        } else {
          // Toggle to Fit Width (fill readable page width)
          final matrix = _pdfController!.calcMatrixFitWidthForPage(pageNumber: _currentPage) ??
              _pdfController!.calcMatrixForFit(pageNumber: _currentPage);
          if (matrix != null) {
            _pdfController!.goTo(matrix);
            setState(() {
              _isFitWidth = true;
            });
          }
        }
      } catch (_) {}
    }
  }

  /// Wendet die gespeicherte Drehung einmal je geladenem Dokument an.
  void _applyStoredRotation(PdfDocument document) {
    _viewerDocument = document;
    if (_rotationApplied[document] == true) return;
    _rotationApplied[document] = true;
    final turns = widget.storageService.getPartRotation(_currentPart.id);
    if (turns != 0) {
      document.pages =
          document.pages.map((p) => p.rotatedBy(PdfPageRotation.values[turns])).toList();
    }
    if (turns != _rotationTurns) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _rotationTurns = turns);
      });
    }
  }

  /// Dreht die Noten dieser Stimme um 90° im Uhrzeigersinn und merkt sich das.
  void _rotatePages() {
    final document = _viewerDocument;
    if (document == null) return;
    document.pages = document.pages.map((p) => p.rotatedCW90()).toList();
    final turns = (_rotationTurns + 1) % 4;
    widget.storageService.setPartRotation(_currentPart.id, turns);
    setState(() {
      _rotationTurns = turns;
      _baseFitZoom = null;
    });
    // Nach dem neuen Seitenlayout wieder einpassen.
    Future<void>.delayed(const Duration(milliseconds: 200), () {
      if (!mounted) return;
      try {
        final matrix = _pdfController!.calcMatrixFitWidthForPage(pageNumber: _currentPage) ??
            _pdfController!.calcMatrixForFit(pageNumber: _currentPage);
        if (matrix != null) _pdfController!.goTo(matrix);
      } catch (_) {}
    });
  }

  Future<void> _preparePdf() async {
    setState(() {
      _isLoadingPdf = true;
      _isViewerReady = false;
      _errorMessage = null;
      _baseFitZoom = null;
    });

    try {
      if (kIsWeb) {
        // Web PWA: Check in-memory/session score cache first
        final song = _currentSong;
        final part = _currentPart;
        final cached = await widget.storageService.loadPartBytes(song.id, part.fileName);
        // Inzwischen weitergeblättert: Dieses Ergebnis gehört zu einem anderen Stück.
        if (!identical(part, _currentPart)) return;
        if (cached != null) {
          if (mounted) {
            final sourceName = '${song.id}_${part.fileName}';
            setState(() {
              // Dasselbe Dokument wie bisher: Der Betrachter lädt nicht neu und
              // meldet sich deshalb auch nicht erneut als bereit.
              if (_pdfSourceName == sourceName) _isViewerReady = true;
              _pdfBytes = cached;
              _pdfSourceName = sourceName;
              _isLoadingPdf = false;
            });
            _loadPageAnnotations(1);
          }
          return;
        }

        if (widget.nextcloudService != null) {
          final bytes = await widget.nextcloudService!.downloadPartBytes(part);
          widget.storageService.cachePartBytes(song.id, part.fileName, bytes);
          // Inzwischen weitergeblättert: Dieses Ergebnis gehört zu einem anderen Stück.
          if (!identical(part, _currentPart)) return;
          if (mounted) {
            final sourceName = '${song.id}_${part.fileName}';
            setState(() {
              // Dasselbe Dokument wie bisher: Der Betrachter lädt nicht neu und
              // meldet sich deshalb auch nicht erneut als bereit.
              if (_pdfSourceName == sourceName) _isViewerReady = true;
              _pdfBytes = bytes;
              _pdfSourceName = sourceName;
              _isLoadingPdf = false;
            });
            _loadPageAnnotations(1);
          }
        } else {
          if (mounted) {
            setState(() {
              _errorMessage = 'Notendatei nicht im Web-Cache und keine Cloud-Verbindung aktiv.';
              _isLoadingPdf = false;
            });
          }
        }
        return;
      }

      final localPath = await widget.storageService.getLocalPdfPath(
        _currentSong.id,
        _currentPart.fileName,
        part: _currentPart,
      );

      final file = File(localPath);
      if (await file.exists()) {
        if (mounted) {
          setState(() {
            _localPdfPath = localPath;
            _isLoadingPdf = false;
          });
          _loadPageAnnotations(1);
        }
        return;
      }

      if (widget.nextcloudService != null) {
        await widget.nextcloudService!.downloadPart(_currentPart, localPath);
        if (mounted) {
          setState(() {
            _localPdfPath = localPath;
            _isLoadingPdf = false;
          });
          _loadPageAnnotations(1);
        }
      } else {
        if (mounted) {
          setState(() {
            _errorMessage = 'Notendatei nicht im lokalen Speicher und keine Cloud-Verbindung aktiv.';
            _isLoadingPdf = false;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = 'Fehler beim Laden der Noten: $e';
          _isLoadingPdf = false;
        });
      }
    }
  }

  Future<void> _loadPageAnnotations(int page) async {
    if (_pageAnnotations.containsKey(page)) return;
    final ann = await widget.annotationService.loadAnnotations(
      _currentSong.id,
      _currentPart.id,
      page,
      nextcloudService: widget.nextcloudService,
    );
    if (mounted) {
      setState(() {
        _pageAnnotations[page] = ann;
        if (ann.isSyncedWithCloud) _isCloudSynced = true;
      });
    }

    // Background check for newer cloud version
    if (widget.nextcloudService != null && widget.nextcloudService!.account.isConfigured) {
      widget.nextcloudService!.downloadPageAnnotations(
        _currentSong.id,
        _currentPart.id,
        page,
      ).then((cloudAnn) {
        // Notiz liegt nur auf diesem Gerät (früher schlug das Hochladen
        // stillschweigend fehl): jetzt nachreichen, damit andere Geräte sie sehen.
        // Nur wenn sicher nichts in der Nextcloud liegt, nicht bei Abruffehlern.
        if (cloudAnn == null &&
            mounted &&
            !widget.nextcloudService!.lastAnnotationDownloadFailed &&
            (ann.strokes.isNotEmpty || ann.textNotes.isNotEmpty)) {
          widget.annotationService
              .saveAnnotations(_currentSong.id, _currentPart.id, ann, nextcloudService: widget.nextcloudService)
              .then((ok) {
            if (ok && mounted) setState(() => _isCloudSynced = true);
          });
          return;
        }
        // Die Fassung auf diesem Gerät ist neuer (z. B. offline bei der Probe
        // geändert): in die Nextcloud nachreichen.
        if (cloudAnn != null &&
            mounted &&
            ann.updatedAt != null &&
            (cloudAnn.updatedAt == null || ann.updatedAt!.isAfter(cloudAnn.updatedAt!))) {
          widget.annotationService
              .saveAnnotations(_currentSong.id, _currentPart.id, ann, nextcloudService: widget.nextcloudService)
              .then((ok) {
            if (ok && mounted) setState(() => _isCloudSynced = true);
          });
          return;
        }
        if (cloudAnn != null && mounted) {
          final localTime = ann.updatedAt;
          final cloudTime = cloudAnn.updatedAt;
          if (localTime == null || (cloudTime != null && cloudTime.isAfter(localTime))) {
            widget.annotationService.saveAnnotations(
              _currentSong.id,
              _currentPart.id,
              cloudAnn,
            );
            setState(() {
              _pageAnnotations[page] = cloudAnn;
              _isCloudSynced = true;
            });
          }
        }
      }).catchError((_) {});
    }
  }

  Future<void> _saveCurrentAnnotations(int page, PageAnnotations ann) async {
    final withTime = ann.copyWith(updatedAt: DateTime.now());
    _pageAnnotations[page] = withTime;
    if (widget.nextcloudService != null && widget.nextcloudService!.account.isConfigured) {
      setState(() => _isCloudSyncing = true);
    }
    final ok = await widget.annotationService.saveAnnotations(
      _currentSong.id,
      _currentPart.id,
      withTime,
      nextcloudService: widget.nextcloudService,
    );
    if (mounted) {
      setState(() {
        _isCloudSyncing = false;
        if (ok) _isCloudSynced = true;
      });
      // Fehlgeschlagener Upload: einmal je geöffnetem Stück sagen, statt
      // stillschweigend nur auf diesem Gerät zu speichern.
      final reason = widget.nextcloudService?.lastAnnotationUploadError;
      if (!ok && reason != null && !_uploadErrorShown) {
        _uploadErrorShown = true;
        final offline = widget.nextcloudService?.lastAnnotationUploadOffline ?? false;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: offline ? AppTheme.primary : AppTheme.amber,
            duration: Duration(seconds: offline ? 4 : 6),
            content: Text(
              offline
                  ? 'Kein Internet: Notizen bleiben auf diesem Gerät und werden übertragen, sobald wieder eine Verbindung besteht.'
                  : 'Notiz ist nur auf diesem Gerät gespeichert. $reason',
            ),
          ),
        );
      }
    }
  }

  void _onAnnotationsChanged(PageAnnotations updated) {
    final current = _pageAnnotations[_currentPage] ?? PageAnnotations(pageIndex: _currentPage);
    _undoHistory.putIfAbsent(_currentPage, () => []).add(current);
    if (_undoHistory[_currentPage]!.length > 30) {
      _undoHistory[_currentPage]!.removeAt(0);
    }
    setState(() {
      _pageAnnotations[_currentPage] = updated;
    });
    _saveCurrentAnnotations(_currentPage, updated);
  }

  void _onSearchChanged() {
    if (mounted) setState(() {});
  }

  void _openSearch() {
    final controller = _pdfController;
    if (controller == null || !controller.isReady) return;
    if (_textSearcher == null) {
      _textSearcher = PdfTextSearcher(controller);
      _textSearcher!.addListener(_onSearchChanged);
    }
    setState(() {
      _isSearchOpen = true;
      _isFullscreen = false;
    });
    _searchFocus.requestFocus();
  }

  void _closeSearch() {
    _textSearcher?.resetTextSearch();
    _searchController.clear();
    _searchFocus.unfocus();
    if (_isSearchOpen && mounted) setState(() => _isSearchOpen = false);
  }

  void _runSearch(String text) {
    final query = text.trim();
    if (query.length < 2) {
      _textSearcher?.resetTextSearch();
      return;
    }
    _textSearcher?.startTextSearch(query, caseInsensitive: true, startPageNumber: _currentPage);
  }

  Widget _buildSearchBar() {
    final searcher = _textSearcher;
    final matches = searcher?.matches.length ?? 0;
    final index = searcher?.currentIndex;
    final hasQuery = _searchController.text.trim().length >= 2;
    final String status;
    if (!hasQuery) {
      status = '';
    } else if (matches > 0) {
      status = '${(index ?? 0) + 1} / $matches';
    } else if (searcher?.isSearching ?? false) {
      status = 'Suche …';
    } else {
      status = 'Kein Treffer';
    }
    return Positioned(
      top: 8,
      left: 12,
      right: 12,
      child: Material(
        color: const Color(0xFF13151D).withValues(alpha: 0.96),
        elevation: 6,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Icon(Icons.search_rounded, color: AppTheme.darkTextMuted, size: 20),
              ),
              Expanded(
                child: TextField(
                  key: const ValueKey('pdf_search_field'),
                  controller: _searchController,
                  focusNode: _searchFocus,
                  textInputAction: TextInputAction.search,
                  style: const TextStyle(color: AppTheme.darkTextPrimary),
                  decoration: const InputDecoration(
                    hintText: 'Im Notenheft suchen (z. B. Liedtitel)',
                    hintStyle: TextStyle(color: AppTheme.darkTextMuted),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    isDense: true,
                  ),
                  onChanged: _runSearch,
                  onSubmitted: (_) {
                    if (matches > 0) searcher?.goToNextMatch();
                    _searchFocus.requestFocus();
                  },
                ),
              ),
              if (status.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    status,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: matches > 0 || (searcher?.isSearching ?? false)
                          ? AppTheme.darkTextSecondary
                          : AppTheme.amber,
                    ),
                  ),
                ),
              IconButton(
                icon: const Icon(Icons.keyboard_arrow_up_rounded),
                color: Colors.white,
                tooltip: 'Vorheriger Treffer',
                onPressed: matches > 0 ? () => searcher?.goToPrevMatch() : null,
              ),
              IconButton(
                icon: const Icon(Icons.keyboard_arrow_down_rounded),
                color: Colors.white,
                tooltip: 'Nächster Treffer',
                onPressed: matches > 0 ? () => searcher?.goToNextMatch() : null,
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded),
                color: AppTheme.darkTextMuted,
                tooltip: 'Suche schließen',
                onPressed: _closeSearch,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Dateiname zum Teilen: „Titel - Stimme.pdf“, ohne Zeichen, die in
  /// Dateinamen Ärger machen.
  String _shareFileName() {
    final voice = _currentPart.fileName.replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), '');
    final title = _currentSong.title.trim();
    final base = voice.toLowerCase().contains(title.toLowerCase()) || title.isEmpty
        ? voice
        : '$title - $voice';
    final safe = base.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
    return '${safe.isEmpty ? 'Noten' : safe}.pdf';
  }

  /// Teilt genau die gerade angezeigte Stimme als PDF (die Originaldatei,
  /// ohne eigene Eintragungen).
  Future<void> _shareCurrentPart(BuildContext buttonContext) async {
    if (_isSharing) return;
    // Auf dem iPad braucht das Teilen-Fenster die Stelle des Knopfes.
    final box = buttonContext.findRenderObject() as RenderBox?;
    final origin = box != null && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null;
    final name = _shareFileName();
    setState(() => _isSharing = true);
    try {
      final XFile shareFile;
      if (kIsWeb) {
        final bytes = _pdfBytes;
        if (bytes == null) return;
        shareFile = XFile.fromData(bytes, name: name, mimeType: 'application/pdf');
      } else {
        final path = _localPdfPath;
        if (path == null) return;
        // Kopie mit lesbarem Namen: Die abgelegte Datei heißt technisch.
        final tempDir = await getTemporaryDirectory();
        final shareDir = Directory('${tempDir.path}/teilen');
        if (!await shareDir.exists()) await shareDir.create(recursive: true);
        final copy = await File(path).copy('${shareDir.path}/$name');
        shareFile = XFile(copy.path, name: name, mimeType: 'application/pdf');
      }
      await SharePlus.instance.share(
        ShareParams(
          files: [shareFile],
          fileNameOverrides: [name],
          sharePositionOrigin: origin,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: AppTheme.rose, content: Text('Teilen nicht möglich: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSharing = false);
    }
  }

  void _switchPart(PartFile newPart) {
    _fastScroll.stop();
    _closeSearch();
    setState(() {
      _currentPart = newPart;
      _pageAnnotations.clear();
      _undoHistory.clear();
      _currentPage = 1;
      _baseFitZoom = null;
      _isFitWidth = true;
      _isViewerReady = false;
    });
    _preparePdf();
  }

  void _navigateToSetlistItem(int targetIndex) {
    if (widget.currentSetlist == null) return;
    final items = widget.currentSetlist!.items;
    if (targetIndex < 0 || targetIndex >= items.length) return;

    final targetItem = items[targetIndex];
    _fastScroll.stop();
    _closeSearch();
    if (targetItem.isIntermission) {
      // Skip intermission in the direction
      final step = targetIndex > _currentSetlistIndex ? 1 : -1;
      _navigateToSetlistItem(targetIndex + step);
      return;
    }

    final allSongs = widget.storageService.getCachedSongs();
    final nextSong = allSongs.firstWhere(
      (s) => s.id == targetItem.songId || s.folderName == targetItem.songFolderName,
      orElse: () => Song(
        id: targetItem.songId,
        title: targetItem.songTitle,
        folderName: targetItem.songFolderName,
        remoteFolderPath: '',
      ),
    );

    final bestMatch = VoiceMatcher.findBestMatchForSong(nextSong, widget.profile);
    if (bestMatch == null) {
      if (nextSong.parts.isNotEmpty) {
        final fallbackPart = nextSong.parts.firstWhere(
          (p) => p.isScoreOrConductor,
          orElse: () => nextSong.parts.first,
        );
        setState(() {
          _currentSetlistIndex = targetIndex;
          _currentSong = nextSong;
          _currentPart = fallbackPart;
          _pageAnnotations.clear();
          _currentPage = 1;
          _baseFitZoom = null;
          _isFitWidth = true;
          _isViewerReady = false;
        });
        _preparePdf();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.amber,
            duration: const Duration(seconds: 2),
            content: Text('Keine ${widget.profile.displayName} gefunden – zeige ${fallbackPart.fileName}'),
          ),
        );
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.amber,
          content: Text('Keine Stimme für "${nextSong.title}" gefunden.'),
        ),
      );
      return;
    }

    setState(() {
      _currentSetlistIndex = targetIndex;
      _currentSong = nextSong;
      _currentPart = bestMatch;
      _pageAnnotations.clear();
      _currentPage = 1;
      _baseFitZoom = null;
      _isFitWidth = true;
      _isViewerReady = false;
    });
    _preparePdf();
  }

  bool get _hasPrevInSetlist {
    if (widget.currentSetlist == null) return false;
    for (int i = _currentSetlistIndex - 1; i >= 0; i--) {
      if (!widget.currentSetlist!.items[i].isIntermission) return true;
    }
    return false;
  }

  bool get _hasNextInSetlist {
    if (widget.currentSetlist == null) return false;
    final items = widget.currentSetlist!.items;
    for (int i = _currentSetlistIndex + 1; i < items.length; i++) {
      if (!items[i].isIntermission) return true;
    }
    return false;
  }

  PdfViewerParams _buildViewerParams(PageAnnotations currentAnn) {
    return PdfViewerParams(
      backgroundColor: Colors.black,
      loadingBannerBuilder: (context, bytesDownloaded, totalBytes) => Container(color: Colors.black),
      errorBannerBuilder: (context, error, stackTrace, documentRef) {
        return Container(
          color: Colors.black,
          padding: const EdgeInsets.all(24),
          child: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.error_outline_rounded, color: AppTheme.rose, size: 48),
                const SizedBox(height: 12),
                Text(
                  'Fehler beim Öffnen der Noten-PDF: $error',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppTheme.darkTextSecondary),
                ),
              ],
            ),
          ),
        );
      },
      // Schnelleres Auslaufen und Beschleunigen bei aufeinander folgenden Wischern.
      onInteractionStart: _fastScroll.onInteractionStart,
      onInteractionUpdate: _fastScroll.onInteractionUpdate,
      onInteractionEnd: (details) => _fastScroll.onInteractionEnd(details, enabled: !_isDrawingActive),
      pagePaintCallbacks: [
        if (_textSearcher != null) _textSearcher!.pageTextMatchPaintCallback,
      ],
      onGeneralTap: (context, controller, details) {
        if (_isDrawingActive) return false;
        if (details.type == PdfViewerGeneralTapType.doubleTap) {
          setState(() {
            _isFullscreen = !_isFullscreen;
          });
          return true;
        }
        return false;
      },
      onViewerReady: (document, controller) {
        if (mounted) {
          _applyStoredRotation(document);
          setState(() {
            _isViewerReady = true;
            try {
              _baseFitZoom = controller.currentZoom;
            } catch (_) {}
            _pageCount = document.pages.length;
          });
        }
      },
      onPageChanged: (page) {
        if (page != null) {
          setState(() {
            _currentPage = page;
          });
          _loadPageAnnotations(page);
        }
      },
      onDocumentChanged: (document) {
        if (document != null && mounted) {
          _applyStoredRotation(document);
          setState(() {
            _pageCount = document.pages.length;
          });
        }
      },
      pageOverlaysBuilder: (context, pageRect, page) {
        if (!_isViewerReady || page.pageNumber != _currentPage || pageRect.width <= 0 || pageRect.height <= 0) {
          return [];
        }
        return [
          Positioned(
            left: 0,
            top: 0,
            width: pageRect.width,
            height: pageRect.height,
            // Notizen sind in den Koordinaten der ungedrehten Seite gespeichert
            // (auf jedem Gerät gleich). Bei gedrehter Anzeige die Zeichenfläche
            // mitdrehen, damit Striche auf den Noten bleiben.
            child: RotatedBox(
              quarterTurns: _rotationTurns,
              child: AnnotationCanvas(
              annotations: currentAnn,
              isDrawingActive: _isDrawingActive,
              activeTool: _activeTool,
              activeColor: _activeColor,
              activeStrokeWidth: _activeStrokeWidth,
              pageSize: _rotationTurns.isOdd
                  ? Size(pageRect.height, pageRect.width)
                  : Size(pageRect.width, pageRect.height),
              onAnnotationsChanged: _onAnnotationsChanged,
            ),
            ),
          ),
        ];
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentAnn = _pageAnnotations[_currentPage] ?? PageAnnotations(pageIndex: _currentPage);
    final inSetlistMode = widget.currentSetlist != null;
    bool isExactVoice = widget.profile.voiceNumber == 0 ||
        _currentPart.detectedVoice == widget.profile.voiceNumber ||
        _currentPart.isCombinedVoice ||
        _currentPart.detectedVoice == 0;
    if (widget.profile.instrument == 'Percussion' &&
        widget.profile.percussionInstrument.isNotEmpty &&
        widget.profile.percussionInstrument != 'Alle') {
      final partSub = VoiceMatcher.detectPercussionSubInstrument(_currentPart.fileName);
      if (partSub.toLowerCase() != widget.profile.percussionInstrument.toLowerCase()) {
        isExactVoice = false;
      }
    }
    // Sammelstimmen (variable Besetzung) tragen die Nummer nicht am Instrument.
    final flexMatch = VoiceMatcher.scorePart(_currentPart, widget.profile, siblings: _currentSong.parts);
    if (flexMatch.isExact != null) isExactVoice = flexMatch.isExact!;
    final isDoc = _currentSong.isDocumentOrList;
    final voiceColor = isDoc
        ? AppTheme.primaryLight
        : (isExactVoice ? AppTheme.emerald : AppTheme.amber);

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: PreferredSize(
        preferredSize: Size.fromHeight(_isFullscreen ? 0.0 : kToolbarHeight),
        child: AnimatedSlide(
          offset: _isFullscreen ? const Offset(0, -1) : Offset.zero,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeInOutCubic,
          child: AnimatedOpacity(
            opacity: _isFullscreen ? 0.0 : 1.0,
            duration: const Duration(milliseconds: 200),
            child: AppBar(
              backgroundColor: AppTheme.darkSurface,
              foregroundColor: AppTheme.darkTextPrimary,
              elevation: 0,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _currentSong.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, letterSpacing: -0.2),
                  ),
                  InkWell(
                    onTap: () {
                      showModalBottomSheet(
                        context: context,
                        backgroundColor: AppTheme.darkSurface,
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                        ),
                        builder: (ctx) => VoiceSelectorSheet(
                          song: _currentSong,
                          currentPart: _currentPart,
                          profile: widget.profile,
                          onSelectPart: _switchPart,
                        ),
                      );
                    },
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: voiceColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            isDoc
                                ? _currentPart.fileName
                                : (isExactVoice
                                    ? _currentPart.fileName
                                    : (widget.profile.instrument == 'Percussion' &&
                                            widget.profile.percussionInstrument.isNotEmpty &&
                                            widget.profile.percussionInstrument != 'Alle'
                                        ? 'Keine ${widget.profile.percussionInstrument} • Ausweichstimme: ${_currentPart.fileName}'
                                        : 'Keine ${widget.profile.voiceNumber}. Stimme • Ausweichstimme: ${_currentPart.fileName}')),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: voiceColor,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Icon(Icons.arrow_drop_down, color: voiceColor, size: 16),
                      ],
                    ),
                  ),
                ],
              ),
              actions: [
                // Bluetooth foot pedal quick settings button
                if (_pedalSettings.enabled)
                  IconButton(
                    icon: const Icon(Icons.settings_remote_rounded, color: AppTheme.emerald, size: 20),
                    tooltip: 'Bluetooth-Fußpedal aktiv (${_pedalSettings.mode == PedalMode.universal ? "Universal" : _pedalSettings.mode.name})',
                    onPressed: _showPedalQuickSheet,
                  ),
                // Textsuche in längeren PDFs (Sammlungen, Partituren)
                if (_pageCount >= searchMinPages)
                  IconButton(
                    icon: const Icon(Icons.search_rounded),
                    tooltip: 'Im Notenheft suchen',
                    onPressed: _isViewerReady ? (_isSearchOpen ? _closeSearch : _openSearch) : null,
                  ),
                // Angezeigte Stimme als PDF teilen
                Builder(
                  builder: (buttonContext) => IconButton(
                    icon: const Icon(Icons.ios_share_rounded),
                    tooltip: 'Diese Stimme als PDF teilen',
                    onPressed: _isViewerReady && !_isSharing ? () => _shareCurrentPart(buttonContext) : null,
                  ),
                ),
                // Noten drehen (falsch herum oder quer eingescannt)
                IconButton(
                  icon: const Icon(Icons.rotate_90_degrees_cw_rounded),
                  tooltip: 'Noten drehen',
                  onPressed: _isViewerReady ? _rotatePages : null,
                ),
                // Voice selector button
                IconButton(
                  icon: const Icon(Icons.queue_music_rounded, color: AppTheme.primaryLight),
                  tooltip: 'Stimme wechseln',
                  onPressed: () {
                    showModalBottomSheet(
                      context: context,
                      backgroundColor: AppTheme.darkSurface,
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                      ),
                      builder: (ctx) => VoiceSelectorSheet(
                        song: _currentSong,
                        currentPart: _currentPart,
                        profile: widget.profile,
                        onSelectPart: _switchPart,
                      ),
                    );
                  },
                ),
                // Fullscreen Stage Mode Toggle
                IconButton(
                  icon: Icon(
                    _isFullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                    color: Colors.white,
                  ),
                  tooltip: 'Vollbildmodus',
                  onPressed: () {
                    setState(() {
                      _isFullscreen = !_isFullscreen;
                    });
                  },
                ),
              ],
            ),
          ),
        ),
      ),
      body: Stack(
        children: [
          // PDF Display / Error View
          if (_errorMessage != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.error_outline_rounded, color: AppTheme.rose, size: 48),
                    const SizedBox(height: 12),
                    Text(
                      _errorMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppTheme.darkTextSecondary),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _preparePdf,
                      child: const Text('Erneut versuchen'),
                    ),
                  ],
                ),
              ),
            )
          else if (kIsWeb && _pdfBytes != null)
            Listener(
              onPointerSignal: _fastScroll.onPointerSignal,
              child: PdfViewer.data(
                _pdfBytes!,
                sourceName: _pdfSourceName ?? '${_currentSong.id}_${_currentPart.fileName}',
                controller: _pdfController,
                params: _buildViewerParams(currentAnn),
              ),
            )
          else if (_localPdfPath != null)
            Listener(
              onPointerSignal: _fastScroll.onPointerSignal,
              child: PdfViewer.file(
                _localPdfPath!,
                controller: _pdfController,
                params: _buildViewerParams(currentAnn),
              ),
            ),

          // Dark Loading Overlay: smooth transition while fetching or layouting PDF
          if (_isLoadingPdf || (!_isViewerReady && _errorMessage == null))
            Positioned.fill(
              child: Container(
                color: Colors.black,
                child: const Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      CircularProgressIndicator(color: AppTheme.primaryLight),
                      SizedBox(height: 16),
                      Text('Lade Noten...', style: TextStyle(color: AppTheme.darkTextSecondary)),
                    ],
                  ),
                ),
              ),
            ),

          // Floating Setlist Stage Navigation Bar (when in Setlist mode and viewer is ready)
          if (inSetlistMode && !_isLoadingPdf && _isViewerReady && _errorMessage == null)
            Positioned(
              top: _isFullscreen ? 16 : 8,
              left: 16,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.75),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppTheme.darkBorder),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back_ios_rounded, size: 20, color: Colors.white),
                      // Volle Fingerfläche: Mit 14 px ohne Rand war der Knopf auf
                      // dem Tablet kaum zu treffen.
                      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                      onPressed: _hasPrevInSetlist
                          ? () => _navigateToSetlistItem(_currentSetlistIndex - 1)
                          : null,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${_currentSetlistIndex + 1} / ${widget.currentSetlist!.items.length}',
                      style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.arrow_forward_ios_rounded, size: 20, color: Colors.white),
                      // Volle Fingerfläche: Mit 14 px ohne Rand war der Knopf auf
                      // dem Tablet kaum zu treffen.
                      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                      onPressed: _hasNextInSetlist
                          ? () => _navigateToSetlistItem(_currentSetlistIndex + 1)
                          : null,
                    ),
                  ],
                ),
              ),
            ),

          // Floating Page indicator (top right, when viewer is ready)
          if (!_isLoadingPdf && _isViewerReady && _errorMessage == null)
            Positioned(
              top: _isFullscreen ? 16 : 8,
              right: 16,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: _isFullscreen
                      ? () {
                          setState(() {
                            _isFullscreen = false;
                          });
                        }
                      : null,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.75),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppTheme.darkBorder),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Seite $_currentPage / $_pageCount',
                          style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        if (_isFullscreen) ...[
                          const SizedBox(width: 6),
                          const Icon(Icons.fullscreen_exit_rounded, color: AppTheme.primaryLight, size: 16),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // Floating Zoom Controls (bottom left)
          _buildZoomControls(),

          if (_isSearchOpen && !_isFullscreen && _errorMessage == null) _buildSearchBar(),

          // Annotation Tools: Corner Pen Button when inactive, Full Toolbar when active, Hidden in Fullscreen
          if (!_isFullscreen && !_isLoadingPdf && _isViewerReady && _errorMessage == null)
            if (!_isDrawingActive)
              Positioned(
                bottom: 24,
                right: 20,
                child: ClipOval(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                    child: Container(
                      width: 50,
                      height: 50,
                      decoration: BoxDecoration(
                        color: const Color(0xFF13151D).withValues(alpha: 0.88),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.2),
                          width: 1,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.45),
                            blurRadius: 14,
                            spreadRadius: 1,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: IconButton(
                        icon: const Icon(Icons.edit_rounded, color: AppTheme.primaryLight, size: 22),
                        tooltip: 'Stift & Textnotizen',
                        onPressed: () {
                          setState(() {
                            _isDrawingActive = true;
                          });
                        },
                      ),
                    ),
                  ),
                ),
              )
            else
              Positioned(
                bottom: 24,
                left: 0,
                right: 0,
                child: Center(
                  child: AnnotationToolbar(
                    isDrawingActive: _isDrawingActive,
                    activeTool: _activeTool,
                    activeColor: _activeColor,
                    activeStrokeWidth: _activeStrokeWidth,
                    isCloudSyncing: _isCloudSyncing,
                    isCloudSynced: _isCloudSynced,
                    onToggleDrawing: () {
                      setState(() {
                        _isDrawingActive = !_isDrawingActive;
                      });
                    },
                    onSelectTool: (tool) {
                      setState(() {
                        _activeTool = tool;
                        if (tool == StrokeType.highlighter) {
                          _activeColor = const Color(0xFFFFEB3B);
                          _activeStrokeWidth = 8.0;
                        } else if (tool == StrokeType.pen) {
                          _activeColor = Colors.black87;
                          _activeStrokeWidth = 2.0;
                        } else if (tool == StrokeType.text) {
                          _activeColor = const Color(0xFFEF4444);
                        }
                      });
                    },
                    onSelectColor: (c) {
                      setState(() {
                        _activeColor = c;
                      });
                    },
                    onUndo: () {
                      final history = _undoHistory[_currentPage];
                      if (history != null && history.isNotEmpty) {
                        final previous = history.removeLast();
                        setState(() {
                          _pageAnnotations[_currentPage] = previous;
                        });
                        _saveCurrentAnnotations(_currentPage, previous);
                      } else {
                        if (currentAnn.textNotes.isNotEmpty) {
                          final updated = List<TextNote>.from(currentAnn.textNotes)..removeLast();
                          _onAnnotationsChanged(currentAnn.copyWith(textNotes: updated));
                        } else if (currentAnn.strokes.isNotEmpty) {
                          final updated = List<Stroke>.from(currentAnn.strokes)..removeLast();
                          _onAnnotationsChanged(currentAnn.copyWith(strokes: updated));
                        }
                      }
                    },
                    onClearPage: () async {
                      await widget.annotationService.clearPageAnnotations(
                        _currentSong.id,
                        _currentPart.id,
                        _currentPage,
                        nextcloudService: widget.nextcloudService,
                      );
                      setState(() {
                        _pageAnnotations[_currentPage] = PageAnnotations(pageIndex: _currentPage);
                        _undoHistory[_currentPage]?.clear();
                        _isCloudSynced = true;
                      });
                    },
                  ),
                ),
              ),

          // Floating HUD Feedback (e.g. for foot pedal page turn)
          if (_hudMessage != null)
            Positioned(
              bottom: 80,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF13151D).withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: AppTheme.emerald.withValues(alpha: 0.6)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.5),
                        blurRadius: 14,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.settings_remote_rounded, color: AppTheme.emerald, size: 18),
                      const SizedBox(width: 8),
                      Text(
                        _hudMessage!,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildZoomControls() {
    if (_isFullscreen || _isDrawingActive || !_isViewerReady || _isLoadingPdf || _errorMessage != null) {
      return const SizedBox.shrink();
    }

    final controller = _pdfController;
    if (controller == null || !controller.isReady) return const SizedBox.shrink();

    return Positioned(
      bottom: 24,
      left: 20,
      child: ValueListenableBuilder<Matrix4>(
        valueListenable: controller,
        builder: (context, matrix, _) {
          double currentZoom = 1.0;
          double base = 1.0;
          try {
            if (controller.isReady) {
              currentZoom = controller.currentZoom;
              base = _baseFitZoom ??
                  (controller.alternativeFitScale ?? controller.coverScale);
            }
          } catch (_) {
            currentZoom = 1.0;
            base = 1.0;
          }
          final percent = base > 0 ? ((currentZoom / base) * 100).round() : 100;

          return ClipRRect(
            borderRadius: BorderRadius.circular(25),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF13151D).withValues(alpha: 0.88),
                  borderRadius: BorderRadius.circular(25),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.2),
                    width: 1,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.45),
                      blurRadius: 14,
                      spreadRadius: 1,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.remove_rounded, color: AppTheme.primaryLight, size: 20),
                      tooltip: 'Verkleinern',
                      visualDensity: VisualDensity.compact,
                      onPressed: _zoomOut,
                    ),
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: _toggleZoomFit,
                      child: Tooltip(
                        message: _isFitWidth ? 'Auf ganze Seite einpassen' : 'Auf Seitenbreite einpassen',
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _isFitWidth ? Icons.fit_screen_rounded : Icons.aspect_ratio_rounded,
                                color: Colors.white70,
                                size: 14,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '$percent%',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.add_rounded, color: AppTheme.primaryLight, size: 20),
                      tooltip: 'Vergrößern',
                      visualDensity: VisualDensity.compact,
                      onPressed: _zoomIn,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

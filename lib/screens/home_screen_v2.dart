import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_colors.dart';
import '../core/design_tokens.dart';
import '../features/nearby_places/nearby_places.dart';
import '../features/spotify_island/spotify_island_controller.dart';
import '../features/spotify_island/ui/spotify_logo_mark.dart';
import '../features/voice_buddy/ui/buddy_floating_sheet.dart';
import '../features/voice_buddy/ui/buddy_tutorial_sheet.dart';
import '../features/voice_buddy/voice_buddy_controller.dart';
import '../models/account_config.dart';
import '../routes/app_routes.dart';
import '../services/device_control_service.dart';
import '../services/firebase_service.dart';
import '../services/language_service.dart';
import '../services/theme_service.dart';
import '../widgets/ui/db_ui.dart';
import 'home_sheets_v2.dart';

// Copy of home_screen.dart redesigned for visual-first approval before swapping.
class HomeScreenV2 extends StatefulWidget {
  final bool isActive;
  final VoidCallback? onStartMonitoring;
  final VoidCallback? onOpenHistory;
  final NearbyPlacesController? nearbyController;
  final VoiceBuddyController? voiceBuddyController;
  final bool previewMode;
  final bool? previewDarkOverride;

  const HomeScreenV2({
    super.key,
    this.isActive = true,
    this.onStartMonitoring,
    this.onOpenHistory,
    this.nearbyController,
    this.voiceBuddyController,
    this.previewMode = false,
    this.previewDarkOverride,
  });

  @override
  State<HomeScreenV2> createState() => _HomeScreenV2State();
}

class _HomeScreenV2State extends State<HomeScreenV2> {
  static const Curve _easeOut = Cubic(0.23, 1, 0.32, 1);
  static const List<String> _heroImages = [
    'assets/images/hero_1.jpg',
    'assets/images/hero_2.jpg',
    'assets/images/hero_3.jpg',
    'assets/images/hero_4.png',
  ];

  String _driverName = 'Pengemudi';
  NearbyPlacesController? _nearby;
  bool _ownsNearby = false;
  VoiceBuddyController? _voiceBuddy;
  bool _ownsVoiceBuddy = false;

  List<Map<String, dynamic>> _userSessions = [];
  bool _isLoadingSessions = true;
  StreamSubscription? _sessionsSub;

  CameraController? _previewCamera;
  bool _isCameraEnabled = false;
  bool _isPreviewReady = false;
  bool _isCameraExpanded = false;
  String _previewStatus = '';

  late final PageController _heroPageController;
  Timer? _heroTimer;
  int _heroPage = 0;
  bool _spotifyBusy = false;
  bool _hasMountedNumbers = false;
  int _summaryAnimSeed = 0;

  @override
  void initState() {
    super.initState();
    _heroPageController = PageController();

    if (widget.previewMode) {
      _driverName = 'Ronova';
      _isLoadingSessions = false;
      _hasMountedNumbers = true;
      _userSessions = [
        {
          'driving_score': 92,
          'duration_seconds': 51120,
          'distance_km': 312.0,
          'total_microsleeps': 0,
        },
      ];
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _hasMountedNumbers = true);
    });

    _ownsNearby = widget.nearbyController == null;
    _nearby = widget.nearbyController ?? NearbyPlacesController();
    if (_ownsNearby) {
      _nearby!.start(askPermission: false);
    }

    _ownsVoiceBuddy = widget.voiceBuddyController == null;
    _voiceBuddy =
        widget.voiceBuddyController ?? VoiceBuddyController(nearby: _nearby!);
    if (_ownsVoiceBuddy) {
      unawaited(_voiceBuddy!.init(insideMainApp: true));
    }

    unawaited(SpotifyIslandController.instance.init());

    _heroTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted || !_heroPageController.hasClients) return;
      final next = (_heroPage + 1) % _heroImages.length;
      _heroPageController.animateToPage(
        next,
        duration: const Duration(milliseconds: 450),
        curve: _easeOut,
      );
    });

    _loadDriverName();
    unawaited(AccountConfig.getCustomPhoto(userEmail: AuthService.currentUser?.email));
    unawaited(AccountConfig.getGooglePhoto(userEmail: AuthService.currentUser?.email));
    _listenSessions();
    AccountConfig.nameNotifier.addListener(_onProfileNameChanged);
  }

  void _onProfileNameChanged() {
    if (mounted && AccountConfig.nameNotifier.value.isNotEmpty) {
      setState(() => _driverName = AccountConfig.nameNotifier.value);
    }
  }

  @override
  void didUpdateWidget(covariant HomeScreenV2 oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.previewMode) return;
    if (widget.isActive && !oldWidget.isActive) {
      _loadDriverName();
      setState(() => _summaryAnimSeed++);
      if (_isCameraEnabled &&
          (_previewCamera == null || !_previewCamera!.value.isInitialized)) {
        _initPreviewCamera();
      }
    } else if (!widget.isActive && oldWidget.isActive) {
      _previewCamera?.dispose();
      _previewCamera = null;
      if (mounted) {
        setState(() => _isPreviewReady = false);
      }
    }
  }

  @override
  void dispose() {
    if (!widget.previewMode) {
      AccountConfig.nameNotifier.removeListener(_onProfileNameChanged);
    }
    _heroTimer?.cancel();
    _heroPageController.dispose();
    _sessionsSub?.cancel();
    _previewCamera?.dispose();
    if (_ownsVoiceBuddy) _voiceBuddy?.dispose();
    if (_ownsNearby) _nearby?.dispose();
    super.dispose();
  }

  Future<void> _togglePreviewCamera(bool enabled) async {
    if (widget.previewMode) {
      setState(() => _isCameraEnabled = enabled);
      return;
    }
    if (enabled) {
      setState(() {
        _isCameraEnabled = true;
        _previewStatus = LanguageService.instance.isEnglish
            ? 'Connecting camera...'
            : 'Menghubungkan kamera...';
      });
      await _initPreviewCamera();
    } else {
      await _previewCamera?.dispose();
      _previewCamera = null;
      if (mounted) {
        setState(() {
          _isCameraEnabled = false;
          _isPreviewReady = false;
          _isCameraExpanded = false;
          _previewStatus = '';
        });
      }
    }
  }

  Future<void> _initPreviewCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (mounted) {
          setState(() {
            _previewStatus = LanguageService.instance.isEnglish
                ? 'Camera not found'
                : 'Kamera tidak ditemukan';
          });
        }
        return;
      }
      final front = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );
      _previewCamera = CameraController(
        front,
        ResolutionPreset.low,
        enableAudio: false,
        imageFormatGroup: kIsWeb ? null : ImageFormatGroup.nv21,
      );
      await _previewCamera!.initialize();
      if (mounted) {
        setState(() {
          _isPreviewReady = true;
          _previewStatus = LanguageService.instance.isEnglish
              ? 'Camera ready for calibration'
              : 'Kamera siap untuk kalibrasi';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isPreviewReady = false;
          _previewStatus = LanguageService.instance.isEnglish
              ? 'Camera permission required'
              : 'Izin kamera diperlukan';
        });
      }
    }
  }

  void _listenSessions() {
    _sessionsSub = SessionService.getUserSessionsStream().listen(
      (sessions) {
        if (mounted) {
          setState(() {
            _userSessions = sessions;
            _isLoadingSessions = false;
          });
        }
      },
      onError: (_) {
        if (mounted) setState(() => _isLoadingSessions = false);
      },
    );
  }

  Future<void> _loadDriverName() async {
    try {
      if (AccountConfig.nameNotifier.value.isNotEmpty) {
        if (mounted) {
          setState(() => _driverName = AccountConfig.nameNotifier.value);
        }
        return;
      }
      final profile = await AccountConfig.getProfile(
        userEmail: AuthService.currentUser?.email,
      );
      final localName = profile['name'];
      if (localName != null && localName.trim().isNotEmpty) {
        if (mounted) setState(() => _driverName = localName.trim());
        return;
      }
      final name = await AuthService.getUserName();
      if (mounted && name.isNotEmpty) {
        setState(() => _driverName = name);
      }
    } catch (_) {}
  }

  int get _avgScore {
    if (_userSessions.isEmpty) return 0;
    final total = _userSessions.fold<int>(
      0,
      (sum, s) =>
          sum +
          ((s['driving_score'] ?? s['drivingScore'] ?? 100) as num).toInt(),
    );
    return (total / _userSessions.length).round();
  }

  double get _totalDurationHours {
    final totalSec = _userSessions.fold<int>(
      0,
      (sum, s) =>
          sum +
          ((s['duration_seconds'] ?? s['durationSeconds'] ?? 0) as num).toInt(),
    );
    return totalSec / 3600.0;
  }

  double get _totalDistanceKm {
    return _userSessions.fold<double>(
      0.0,
      (sum, s) =>
          sum +
          ((s['distance_km'] ?? s['distanceKm'] ?? 0.0) as num).toDouble(),
    );
  }

  String _greetingText(bool isEn) {
    final hour = widget.previewMode ? 8 : DateTime.now().hour;
    if (hour >= 4 && hour < 11) return isEn ? 'Good Morning' : 'Selamat Pagi';
    if (hour >= 11 && hour < 15) return isEn ? 'Good Afternoon' : 'Selamat Siang';
    if (hour >= 15 && hour < 18) return isEn ? 'Good Evening' : 'Selamat Sore';
    return isEn ? 'Good Evening' : 'Selamat Malam';
  }

  static IconData _pitstopIconFor(NearbyPlace? place) {
    final name = (place?.name ?? '').toLowerCase();
    final cat = (place?.categoryKey ?? '').toLowerCase();
    if (cat == 'spbu' || name.contains('spbu') || name.contains('pertamina') || name.contains('shell')) {
      return Icons.local_gas_station_rounded;
    }
    if (cat == 'lodging' || name.contains('hotel') || name.contains('motel') || name.contains('inn')) {
      return Icons.hotel_rounded;
    }
    if (cat == 'minimarket' || name.contains('indomaret') || name.contains('alfamart') || name.contains('alfamidi')) {
      return Icons.storefront_rounded;
    }
    return Icons.local_parking_rounded;
  }

  Future<void> _handleSpotifyToggle() async {
    if (widget.previewMode || _spotifyBusy) return;
    final spotify = SpotifyIslandController.instance;
    final isEn = LanguageService.instance.isEnglish;
    HapticFeedback.selectionClick();
    setState(() => _spotifyBusy = true);
    try {
      if (spotify.isConnected) {
        if (!spotify.isNotificationAccessGranted) {
          await DeviceControlService.instance.openNotificationAccessSettings();
          return;
        }
        await spotify.disconnectSpotify();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isEn ? 'Spotify disconnected.' : 'Spotify diputus.',
            ),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
        return;
      }

      final ok = await spotify.connectSpotify(openAppToAuthorize: true);
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isEn
                  ? 'Spotify app is not installed on this phone yet. Please install & log in first.'
                  : 'Aplikasi Spotify belum terpasang di HP ini. Install & login Spotify terlebih dahulu.',
            ),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 4),
          ),
        );
        return;
      }

      if (!spotify.isNotificationAccessGranted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(
              isEn ? 'Enable Spotify Live Sync' : 'Aktifkan Sinkronisasi Spotify',
            ),
            content: Text(
              isEn
                  ? 'Allow Notification Access for Driving Buddy so Dynamic Island syncs active tracks and pauses music during alerts.'
                  : 'Izinkan Akses Notifikasi untuk Driving Buddy agar lagu aktif tersinkron dan musik mengecil otomatis saat alarm.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(isEn ? 'Later' : 'Nanti'),
              ),
              FilledButton(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  DeviceControlService.instance.openNotificationAccessSettings();
                },
                child: Text(isEn ? 'Open Settings' : 'Buka Pengaturan'),
              ),
            ],
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isEn
                  ? 'Spotify connected! Ask Buddy to play any song.'
                  : 'Spotify terhubung! Minta Buddy setel lagu lewat suara.',
            ),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _spotifyBusy = false);
    }
  }

  void _showSpotifyGuideSheet(bool isDark, bool isEn) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SpotifyGuideSheetV2(isDark: isDark, isEn: isEn),
    );
  }

  @override
  Widget build(BuildContext context) {
    final listenables = <Listenable>[
      ThemeService.instance,
      LanguageService.instance,
      SpotifyIslandController.instance,
      ?_nearby,
      ?_voiceBuddy,
    ];

    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (context, _) {
        final isDark =
            widget.previewDarkOverride ?? ThemeService.instance.isDarkMode;
        final isEn = LanguageService.instance.isEnglish;

        final bg = isDark ? const Color(0xFF0B0F17) : const Color(0xFFF5F6F8);
        final surface = isDark ? const Color(0xFF131924) : Colors.white;
        final surfaceSubtle =
            isDark ? const Color(0xFF1B2433) : const Color(0xFFF1F3F6);
        final border = isDark
            ? Colors.white.withValues(alpha: 0.08)
            : const Color(0xFFE5E8EE);
        final ink = isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
        final inkMuted =
            isDark ? const Color(0xFF94A3B8) : const Color(0xFF5B6472);

        return Scaffold(
          backgroundColor: bg,
          body: SafeArea(
            bottom: false,
            child: Stack(
              children: [
                Column(
                  children: [
                    _buildTopBar(isDark, isEn, surface, surfaceSubtle, border, ink, inkMuted),
                    Expanded(
                      child: SingleChildScrollView(
                        physics: const BouncingScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildHeroCarousel(isEn),
                            const SizedBox(height: 14),
                            _buildDriveActionCard(
                              isDark: isDark,
                              isEn: isEn,
                              surface: surface,
                              surfaceSubtle: surfaceSubtle,
                              border: border,
                              ink: ink,
                              inkMuted: inkMuted,
                            ),
                            const SizedBox(height: 16),
                            _buildSummarySection(
                              isDark: isDark,
                              isEn: isEn,
                              surface: surface,
                              border: border,
                              ink: ink,
                              inkMuted: inkMuted,
                            ),
                            const SizedBox(height: 14),
                            _buildIntegrationsCard(
                              isDark: isDark,
                              isEn: isEn,
                              surface: surface,
                              surfaceSubtle: surfaceSubtle,
                              border: border,
                              ink: ink,
                              inkMuted: inkMuted,
                            ),
                            const SizedBox(height: 14),
                            _buildPitstopCard(
                              isDark: isDark,
                              isEn: isEn,
                              surface: surface,
                              ink: ink,
                              inkMuted: inkMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                if (!widget.previewMode && _ownsVoiceBuddy && _voiceBuddy != null)
                  BuddyFloatingSheet(controller: _voiceBuddy!),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildTopBar(
    bool isDark,
    bool isEn,
    Color surface,
    Color surfaceSubtle,
    Color border,
    Color ink,
    Color inkMuted,
  ) {
    final initial = _driverName.trim().isNotEmpty
        ? _driverName.trim()[0].toUpperCase()
        : 'P';

    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF111722) : surface,
        border: Border(bottom: BorderSide(color: border)),
      ),
      child: Row(
        children: [
          Image.asset(
            isDark
                ? 'assets/images/DrivingBuddyLogo_white_tight.png'
                : 'assets/images/DrivingBuddyLogo_tight.png',
            height: 30,
            fit: BoxFit.contain,
          ),
          Container(
            width: 1,
            height: 22,
            margin: const EdgeInsets.symmetric(horizontal: 12),
            color: border,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  _greetingText(isEn),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: inkMuted,
                    height: 1.15,
                  ),
                ),
                Text(
                  _driverName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: ink,
                    height: 1.25,
                  ),
                ),
              ],
            ),
          ),
          Semantics(
            button: true,
            label: isEn ? 'Account Settings' : 'Pengaturan Akun',
            child: DbPressable(
              onTap: () {
                if (widget.previewMode) return;
                Navigator.pushNamed(context, AppRoutes.settings);
              },
              child: SizedBox(
                width: 44,
                height: 44,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: _buildSingleAvatar(initial, surfaceSubtle, border, ink),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Single avatar precedence: custom app photo > Google photo > initial.
  Widget _buildSingleAvatar(
    String initial,
    Color surfaceSubtle,
    Color border,
    Color ink,
  ) {
    if (widget.previewMode) {
      return Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: surfaceSubtle,
          shape: BoxShape.circle,
          border: Border.all(color: border, width: 1.2),
        ),
        alignment: Alignment.center,
        child: Text(
          initial,
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: ink),
        ),
      );
    }

    return ListenableBuilder(
      listenable: Listenable.merge([
        AccountConfig.photoNotifier,
        AccountConfig.googlePhotoNotifier,
        AccountConfig.nameNotifier,
      ]),
      builder: (context, _) {
        final effective = widget.previewMode
            ? ''
            : (AccountConfig.resolveDisplayPhoto() ?? '');

        Widget fallback() => Center(
              child: Text(
                initial,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
            );

        Widget child = fallback();
        final dataBytes = AccountConfig.decodeDataUri(effective);
        if (dataBytes != null) {
          child = Image.memory(
            dataBytes,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => fallback(),
          );
        } else if (effective.startsWith('http')) {
          child = Image.network(
            effective,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => fallback(),
          );
        } else if (effective.isNotEmpty && !kIsWeb) {
          child = Image.file(
            File(effective),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => fallback(),
          );
        }

        return Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: surfaceSubtle,
            shape: BoxShape.circle,
          ),
          foregroundDecoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: border, width: 1.2),
          ),
          clipBehavior: Clip.antiAlias,
          child: child,
        );
      },
    );
  }

  Widget _buildHeroCarousel(bool isEn) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: SizedBox(
        height: 152,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              controller: _heroPageController,
              itemCount: _heroImages.length,
              onPageChanged: (i) => setState(() => _heroPage = i),
              itemBuilder: (_, i) => Image.asset(
                _heroImages[i],
                fit: BoxFit.cover,
                alignment: i == 3
                    ? const Alignment(0, -0.45)
                    : Alignment.center,
                width: double.infinity,
              ),
            ),
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.35, 1.0],
                    colors: [
                      Colors.black.withValues(alpha: 0.04),
                      Colors.black.withValues(alpha: 0.80),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 14,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Driving Buddy',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                            color: Colors.white,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isEn
                              ? 'Real-time drowsiness monitoring on the road'
                              : 'Deteksi kantuk real-time di jalan',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w400,
                            color: Colors.white.withValues(alpha: 0.85),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: List.generate(
                        _heroImages.length,
                        (i) => AnimatedContainer(
                          duration: DbMotion.of(context, DbMotion.fast),
                          curve: _easeOut,
                          margin: const EdgeInsets.symmetric(horizontal: 2.5),
                          width: _heroPage == i ? 16 : 5,
                          height: 5,
                          decoration: BoxDecoration(
                            color: _heroPage == i
                                ? Colors.white
                                : Colors.white.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDriveActionCard({
    required bool isDark,
    required bool isEn,
    required Color surface,
    required Color surfaceSubtle,
    required Color border,
    required Color ink,
    required Color inkMuted,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          // Signature copper top accent line marking primary drive cockpit card.
          Container(
            height: 2.5,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Colors.transparent,
                  DbColors.orange,
                  Colors.transparent,
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                Row(
                  children: [
                    AnimatedContainer(
                      duration: DbMotion.of(context, DbMotion.fast),
                      curve: _easeOut,
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: _isCameraEnabled
                            ? DbColors.orange.withValues(alpha: isDark ? 0.16 : 0.12)
                            : surfaceSubtle,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: AnimatedSwitcher(
                        duration: DbMotion.of(context, DbMotion.fast),
                        switchInCurve: _easeOut,
                        transitionBuilder: (child, anim) => FadeTransition(
                          opacity: anim,
                          child: ScaleTransition(
                            scale: Tween<double>(begin: 0.9, end: 1.0).animate(anim),
                            child: child,
                          ),
                        ),
                        child: Icon(
                          _isCameraEnabled
                              ? Icons.videocam_rounded
                              : Icons.videocam_off_rounded,
                          key: ValueKey<bool>(_isCameraEnabled),
                          size: 20,
                          color: _isCameraEnabled ? DbColors.orange : ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isEn ? 'Camera Preview' : 'Pratinjau Kamera',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.1,
                              color: ink,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            _isCameraEnabled
                                ? (_previewStatus.isNotEmpty
                                    ? _previewStatus
                                    : (isEn ? 'Active' : 'Aktif'))
                                : (isEn
                                    ? 'Turn on for face calibration'
                                    : 'Kalibrasi posisi wajah'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w400,
                              color: inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _DbToggleSwitch(
                      value: _isCameraEnabled,
                      isDark: isDark,
                      onChanged: _togglePreviewCamera,
                    ),
                  ],
                ),
                AnimatedSize(
                  duration: DbMotion.of(context, DbMotion.base),
                  curve: _easeOut,
                  alignment: Alignment.topCenter,
                  child: _isCameraEnabled
                      ? Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: GestureDetector(
                            onTap: () => setState(
                              () => _isCameraExpanded = !_isCameraExpanded,
                            ),
                            child: AnimatedContainer(
                              duration: DbMotion.of(context, DbMotion.base),
                              curve: _easeOut,
                              height: _isCameraExpanded ? 260 : 168,
                              width: double.infinity,
                              decoration: BoxDecoration(
                                color: const Color(0xFF0F172A),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              foregroundDecoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: _isCameraExpanded
                                      ? DbColors.orange
                                      : border,
                                  width: _isCameraExpanded ? 1.5 : 1.0,
                                ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(13),
                                child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (_isPreviewReady &&
                                      _previewCamera != null &&
                                      _previewCamera!.value.isInitialized)
                                    ClipRect(
                                      child: FittedBox(
                                        fit: BoxFit.cover,
                                        child: SizedBox(
                                          width: _previewCamera!
                                                  .value
                                                  .previewSize
                                                  ?.height
                                                  .toDouble() ??
                                              360,
                                          height: _previewCamera!
                                                  .value
                                                  .previewSize
                                                  ?.width
                                                  .toDouble() ??
                                              480,
                                          child: CameraPreview(_previewCamera!),
                                        ),
                                      ),
                                    )
                                  else
                                    Center(
                                      child: Text(
                                        _previewStatus.isNotEmpty
                                            ? _previewStatus
                                            : (isEn
                                                ? 'Preparing camera...'
                                                : 'Menyiapkan kamera...'),
                                        style: const TextStyle(
                                          color: Colors.white70,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  Positioned(
                                    top: 8,
                                    right: 8,
                                    child: Container(
                                      width: 34,
                                      height: 34,
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(alpha: 0.55),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Icon(
                                        _isCameraExpanded
                                            ? Icons.fullscreen_exit_rounded
                                            : Icons.fullscreen_rounded,
                                        color: Colors.white,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              ),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                const SizedBox(height: 14),
                DbPressable(
                  onTap: () {
                    if (widget.previewMode) return;
                    if (widget.onStartMonitoring != null) {
                      widget.onStartMonitoring!();
                    } else {
                      Navigator.pushNamed(context, AppRoutes.monitor);
                    }
                  },
                  child: Container(
                    width: double.infinity,
                    height: 52,
                    decoration: BoxDecoration(
                      color: DbColors.orange,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.speed_rounded,
                          size: 20,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          isEn ? 'Start Driving' : 'Mulai Perjalanan',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.1,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummarySection({
    required bool isDark,
    required bool isEn,
    required Color surface,
    required Color border,
    required Color ink,
    required Color inkMuted,
  }) {
    final hasData = _userSessions.isNotEmpty;
    final scoreColor = !hasData
        ? inkMuted
        : (_avgScore >= 80
            ? const Color(0xFF16A34A)
            : (_avgScore >= 60 ? DbColors.warning : DbColors.danger));

    final durStr = _totalDurationHours.toStringAsFixed(1).replaceAll('.', ',');
    final distStr = _totalDistanceKm.toStringAsFixed(0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                isEn ? 'Total Summary' : 'Ringkasan Total',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: inkMuted,
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (widget.previewMode) return;
                  if (widget.onOpenHistory != null) {
                    widget.onOpenHistory!();
                  } else {
                    Navigator.pushNamed(context, AppRoutes.history);
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        isEn ? 'History' : 'Riwayat',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: DbColors.orange,
                        ),
                      ),
                      const Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: DbColors.orange,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: border),
          ),
          child: _isLoadingSessions
              ? const Center(
                  child: SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: DbColors.orange,
                    ),
                  ),
                )
              : IntrinsicHeight(
                  child: Row(
                    children: [
                      Expanded(
                        child: _buildMetricCol(
                          value: hasData ? '$_avgScore%' : '--',
                          label: isEn ? 'Focus Score' : 'Skor Fokus',
                          ink: ink,
                          inkMuted: inkMuted,
                          dotColor: scoreColor,
                          progress: hasData ? (_avgScore / 100.0).clamp(0.0, 1.0) : 0.0,
                          progressTrack: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : const Color(0xFFEAEDF2),
                        ),
                      ),
                      VerticalDivider(width: 16, thickness: 1, indent: 4, endIndent: 4, color: border),
                      Expanded(
                        child: _buildMetricCol(
                          value: isEn ? '${durStr}h' : '$durStr j',
                          label: isEn ? 'Duration' : 'Durasi',
                          ink: ink,
                          inkMuted: inkMuted,
                        ),
                      ),
                      VerticalDivider(width: 16, thickness: 1, indent: 4, endIndent: 4, color: border),
                      Expanded(
                        child: _buildMetricCol(
                          value: '$distStr km',
                          label: isEn ? 'Distance' : 'Jarak',
                          ink: ink,
                          inkMuted: inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildMetricCol({
    required String value,
    required String label,
    required Color ink,
    required Color inkMuted,
    Color? dotColor,
    double? progress,
    Color? progressTrack,
  }) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: _OdometerText(
              text: _hasMountedNumbers ? value : '--',
              style: TextStyle(
                fontSize: 18.5,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
                color: ink,
                fontFeatures: const [ui.FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: inkMuted,
            ),
          ),
          if (progress != null && dotColor != null) ...[
            const SizedBox(height: 7),
            RepaintBoundary(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: Container(
                  height: 3.5,
                  width: double.infinity,
                  color: progressTrack ?? Colors.transparent,
                  alignment: Alignment.centerLeft,
                  child: TweenAnimationBuilder<double>(
                    key: ValueKey('home_score_bar_$_summaryAnimSeed'),
                    tween: Tween<double>(
                      begin: widget.previewMode ? progress : 0.0,
                      end: progress,
                    ),
                    duration: DbMotion.of(
                      context,
                      const Duration(milliseconds: 900),
                    ),
                    curve: const Cubic(0.16, 1, 0.3, 1),
                    builder: (_, val, _) => Transform.scale(
                      scaleX: val.clamp(0.0, 1.0),
                      alignment: Alignment.centerLeft,
                      child: Container(
                        height: 3.5,
                        width: double.infinity,
                        color: dotColor,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildIntegrationsCard({
    required bool isDark,
    required bool isEn,
    required Color surface,
    required Color surfaceSubtle,
    required Color border,
    required Color ink,
    required Color inkMuted,
  }) {
    final buddyEnabled = widget.previewMode
        ? true
        : (_voiceBuddy?.isEnabled ?? false);
    final nick = widget.previewMode
        ? 'Rina'
        : (_voiceBuddy?.activeNickname ?? 'Rina');
    final spotify = SpotifyIslandController.instance;
    final spotifyConnected = widget.previewMode ? false : spotify.isConnected;

    return Container(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          InkWell(
            onTap: () {
              if (widget.previewMode) return;
              showBuddyTutorialSheet(context);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () {
                      if (!widget.previewMode && buddyEnabled) {
                        _voiceBuddy?.onOrbTapped();
                      }
                    },
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: DbColors.orange.withValues(
                          alpha: isDark ? 0.16 : 0.12,
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.mic_rounded,
                        size: 20,
                        color: DbColors.orange,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Voice Buddy ($nick)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text.rich(
                          TextSpan(
                            style: TextStyle(fontSize: 12, color: inkMuted),
                            children: [
                              TextSpan(
                                text: buddyEnabled
                                    ? (isEn ? 'Standby · ' : 'Siaga · ')
                                    : (isEn ? 'Off · ' : 'Mati · '),
                              ),
                              TextSpan(
                                text: isEn ? 'Guide ›' : 'Panduan ›',
                                style: const TextStyle(
                                  color: DbColors.orange,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  _DbToggleSwitch(
                    value: buddyEnabled,
                    isDark: isDark,
                    onChanged: (val) async {
                      if (widget.previewMode || _voiceBuddy == null) return;
                      final ok = await _voiceBuddy!.setEnabled(val);
                      if (val && !ok && mounted) {
                        showDbToast(
                          context,
                          message: isEn
                              ? 'Microphone permission is needed for Voice Buddy.'
                              : 'Izin mikrofon diperlukan untuk menyalakan Asisten Suara.',
                          icon: Icons.mic_off_rounded,
                          accentColor: DbColors.warning,
                        );
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, indent: 14, endIndent: 14, color: border),
          InkWell(
            onTap: () => _showSpotifyGuideSheet(isDark, isEn),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  const SizedBox(
                    width: 40,
                    height: 40,
                    child: Center(child: SpotifyLogoMark(size: 36)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Spotify Island',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isEn ? 'Guide ›' : 'Panduan ›',
                          style: const TextStyle(
                            fontSize: 12,
                            color: DbColors.orange,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _buildSpotifyStatusButton(
                    isDark: isDark,
                    isEn: isEn,
                    isConnected: spotifyConnected,
                    needsAccess: spotifyConnected &&
                        !widget.previewMode &&
                        !spotify.isNotificationAccessGranted,
                    surfaceSubtle: surfaceSubtle,
                    border: border,
                    ink: ink,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSpotifyStatusButton({
    required bool isDark,
    required bool isEn,
    required bool isConnected,
    required bool needsAccess,
    required Color surfaceSubtle,
    required Color border,
    required Color ink,
  }) {
    const connectedGreen = Color(0xFF16A34A);
    final Color bgColor;
    final Color borderColor;
    final Color textColor;
    final IconData? icon;
    final String label;

    if (needsAccess) {
      bgColor = DbColors.warning.withValues(alpha: isDark ? 0.18 : 0.14);
      borderColor = DbColors.warning.withValues(alpha: 0.45);
      textColor = DbColors.warning;
      icon = Icons.notifications_active_outlined;
      label = isEn ? 'Allow' : 'Izinkan';
    } else if (isConnected) {
      bgColor = connectedGreen.withValues(alpha: isDark ? 0.18 : 0.12);
      borderColor = connectedGreen.withValues(alpha: 0.45);
      textColor = isDark ? const Color(0xFF4ADE80) : connectedGreen;
      icon = Icons.check_rounded;
      label = isEn ? 'Connected' : 'Terhubung';
    } else {
      bgColor = surfaceSubtle;
      borderColor = border;
      textColor = ink;
      icon = null;
      label = isEn ? 'Connect' : 'Hubungkan';
    }

    return DbPressable(
      onTap: _handleSpotifyToggle,
      child: AnimatedContainer(
        duration: DbMotion.of(context, DbMotion.fast),
        curve: _easeOut,
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: borderColor),
        ),
        alignment: Alignment.center,
        child: AnimatedSwitcher(
          duration: DbMotion.of(context, DbMotion.fast),
          switchInCurve: _easeOut,
          transitionBuilder: (child, anim) => FadeTransition(
            opacity: anim,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.94, end: 1.0).animate(anim),
              child: child,
            ),
          ),
          child: _spotifyBusy
              ? SizedBox(
                  key: const ValueKey('busy'),
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: textColor,
                  ),
                )
              : Row(
                  key: ValueKey(label),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null) ...[
                      Icon(icon, size: 15, color: textColor),
                      const SizedBox(width: 5),
                    ],
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: textColor,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildPitstopCard({
    required bool isDark,
    required bool isEn,
    required Color surface,
    required Color ink,
    required Color inkMuted,
  }) {
    final place = widget.previewMode
        ? const NearbyPlace(
            id: 'preview-hotel',
            name: 'Smart Budget Hotel',
            categoryKey: 'lodging',
            categoryLabel: 'Hotel/Motel',
            lat: -6.2,
            lng: 106.8,
            distanceM: 180,
          )
        : _nearby?.best;

    final title = place?.name ??
        (isEn ? 'Find Nearest Pitstop' : 'Cari Pitstop Terdekat');
    final subtitle = place != null
        ? '${place.distanceM < 1000 ? "${place.distanceM.round()} m" : "${(place.distanceM / 1000).toStringAsFixed(1)} km"} · ${place.categoryLabel.isNotEmpty ? place.categoryLabel : place.categoryKey}'
        : (isEn
            ? 'Rest area, gas station, hotel, minimarket'
            : 'Rest area, SPBU, hotel, minimarket');

    return DbPressable(
      onTap: () {
        if (widget.previewMode || _nearby == null) return;
        showNearbyPlacesSheet(context, controller: _nearby);
      },
      child: Container(
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: DbColors.orange.withValues(alpha: isDark ? 0.35 : 0.30),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            // Signature thin orange top line matching user's favorite card cue.
            Container(
              height: 2,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.transparent,
                    DbColors.orange,
                    Colors.transparent,
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: DbColors.orange.withValues(
                        alpha: isDark ? 0.16 : 0.11,
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      _pitstopIconFor(place),
                      size: 22,
                      color: DbColors.orange,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isEn ? 'PITSTOP RECOMMENDATION' : 'REKOMENDASI PITSTOP',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                            color: DbColors.orange,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                            color: ink,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w400,
                            color: inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  DbPressable(
                    onTap: () {
                      if (widget.previewMode || _nearby == null) return;
                      if (place != null) {
                        PlaceLauncher.navigate(place);
                      } else {
                        showNearbyPlacesSheet(context, controller: _nearby);
                      }
                    },
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: DbColors.orange.withValues(
                          alpha: isDark ? 0.16 : 0.12,
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.near_me_rounded,
                        color: DbColors.orange,
                        size: 20,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Tactile spring-feel toggle switch with instant press feedback & reduced-motion support.
class _DbToggleSwitch extends StatefulWidget {
  final bool value;
  final bool isDark;
  final ValueChanged<bool> onChanged;

  const _DbToggleSwitch({
    required this.value,
    required this.isDark,
    required this.onChanged,
  });

  @override
  State<_DbToggleSwitch> createState() => _DbToggleSwitchState();
}

class _DbToggleSwitchState extends State<_DbToggleSwitch> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final dur = DbMotion.of(context, DbMotion.fast);
    final trackOff =
        widget.isDark ? const Color(0xFF2B3548) : const Color(0xFFCBD5E1);

    return Semantics(
      toggled: widget.value,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) {
          setState(() => _pressed = false);
          HapticFeedback.selectionClick();
          widget.onChanged(!widget.value);
        },
        onTapCancel: () => setState(() => _pressed = false),
        child: SizedBox(
          width: 50,
          height: 44,
          child: Center(
            child: AnimatedScale(
              scale: _pressed ? 0.94 : 1.0,
              duration: DbMotion.of(context, DbMotion.press),
              curve: const Cubic(0.23, 1, 0.32, 1),
              child: AnimatedContainer(
                duration: dur,
                curve: const Cubic(0.23, 1, 0.32, 1),
                width: 48,
                height: 28,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: widget.value ? DbColors.orange : trackOff,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: AnimatedAlign(
                  duration: dur,
                  curve: const Cubic(0.23, 1, 0.32, 1),
                  alignment: widget.value
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.22),
                          blurRadius: 3,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Odometer / slot-machine rolling number text (GPU Transform + Opacity only, tabularFigures).
class _OdometerText extends StatelessWidget {
  final String text;
  final TextStyle style;

  const _OdometerText({required this.text, required this.style});

  @override
  Widget build(BuildContext context) {
    final dur = DbMotion.of(context, const Duration(milliseconds: 260));
    return RepaintBoundary(
      child: ClipRect(
        child: AnimatedSwitcher(
          duration: dur,
          switchInCurve: const Cubic(0.23, 1, 0.32, 1),
          switchOutCurve: const Cubic(0.23, 1, 0.32, 1),
          transitionBuilder: (child, animation) {
            final isIncoming = child.key == ValueKey<String>(text);
            final offset = Tween<Offset>(
              begin: Offset(0, isIncoming ? 0.65 : -0.65),
              end: Offset.zero,
            ).animate(animation);
            return FadeTransition(
              opacity: animation,
              child: SlideTransition(position: offset, child: child),
            );
          },
          child: Text(
            text,
            key: ValueKey<String>(text),
            style: style,
          ),
        ),
      ),
    );
  }
}

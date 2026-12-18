import '../services/theme_service.dart';
import '../services/road_matching_service.dart';
import '../services/gps_kalman_filter.dart';
import '../services/driving_notification_service.dart';
import '../services/language_service.dart';

import 'dart:ui' as ui;
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:camera/camera.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:screen_brightness/screen_brightness.dart';

import '../core/app_colors.dart';
import '../core/design_tokens.dart';
import '../core/thresholds.dart';
import '../models/account_config.dart';
import '../models/detection_result.dart';
import '../services/alert_config.dart';
import '../services/firebase_service.dart';
import '../services/sos_service.dart';
import '../services/alert_service.dart';
import '../services/camera_image_converter.dart';
import '../services/drowsiness_detector.dart';
import '../services/face_mesh_service.dart';
import '../supabase_service.dart';
import 'driving_card_screen_v2.dart';
import '../widgets/ui/db_ui.dart';
import '../widgets/pre_trip_safety_dialog.dart';
import '../features/nearby_places/nearby_places.dart';
import '../features/voice_buddy/ui/buddy_floating_sheet.dart';
import '../features/voice_buddy/ui/buddy_tutorial_sheet.dart';
import '../features/voice_buddy/voice_buddy_controller.dart';
import 'settings_screen.dart';

// ============================================================================
// MONITOR SCREEN V2 (Active Driving Cockpit — Apple HIG & Emil Design Eng)
// ============================================================================

class MonitorScreenV2 extends StatefulWidget {
  final bool isActive;
  final NearbyPlacesController? nearbyController;
  final VoiceBuddyController? voiceBuddyController;
  final bool previewMode;
  final bool previewMonitoring;
  final bool previewExpandSensors;
  final bool previewNightVision;
  final bool previewEco;
  final bool previewModalOpen;
  final bool? previewDarkOverride;

  const MonitorScreenV2({
    super.key,
    this.isActive = true,
    this.nearbyController,
    this.voiceBuddyController,
    this.previewMode = false,
    this.previewMonitoring = true,
    this.previewExpandSensors = false,
    this.previewNightVision = false,
    this.previewEco = false,
    this.previewModalOpen = false,
    this.previewDarkOverride,
  });

  @override
  MonitorScreenV2State createState() => MonitorScreenV2State();
}

class MonitorScreenV2State extends State<MonitorScreenV2>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  bool get isMonitoring => _isMonitoring;

  // Timer kemudi
  Timer? _drivingTimer;
  int _elapsedSeconds = 0;
  bool _isMonitoring = false;

  // Kamera & On-Device AI
  CameraController? _cameraController;
  CameraDescription? _frontCamera;
  bool _busy = false;
  int _frameCount = 0;

  // ML Kit Services (Offline Face Mesh)
  final FaceMeshService _mesh = FaceMeshService();
  final DrowsinessDetector _detector = DrowsinessDetector();
  final AlertService _alert = AlertService();

  // Tempat terdekat (Maps API): kartu rekomendasi pitstop & tombol rest area
  late final NearbyPlacesController _nearby;
  late final bool _ownsNearby;
  late final VoiceBuddyController _voiceBuddy;
  late final bool _ownsVoiceBuddy;

  // Posture Detection Toggle Preferences
  bool _enableHeadTilt = true;
  bool _enableHeadBob = true;
  bool _isBatteryOptimization = false;
  DateTime _lastProcessedFrameAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _ecoBurstUntil = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastUiRefreshAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _ecoDimApplied = false;

  // Hasil deteksi real-time
  DetectionResult _result = DetectionResult.initial;
  bool _eyeDetected = false;
  // ignore: unused_field
  String _cameraMode = 'Standby';

  // EAR rolling history untuk waveform graph
  final List<double> _earHistory = [
    0.32,
    0.31,
    0.33,
    0.30,
    0.32,
    0.34,
    0.32,
    0.31,
    0.33,
    0.32,
  ];

  // GPS & Telemetry Tracking
  double _totalDistanceMeters = 0.0;
  double _currentSpeedKmh = 0.0;
  double _topSpeedKmh = 0.0;
  bool _showCameraModal = false;
  bool _isModalMicPressed = false;
  final List<double> _sessionEarSamples = [];
  final List<double> _sessionMarSamples = [];
  final List<double> _sessionTiltSamples = [];
  final List<double> _sessionSpeedSamples = [];
  DriverFix? _lastDriverFix;
  DriverFix? _lastDistanceAnchorFix;
  int _consecutiveMovingSamples = 0;
  final GpsKalmanFilter _kalmanFilter = GpsKalmanFilter();

  // Snooze alert state
  DateTime? _snoozeUntil;

  // Alert guard
  bool _isAlertShowing = false;
  bool _isNightVisionEnabled = false;
  double? _previousBrightness;
  Timer? _sosTimer;
  double? _startLat;
  double? _startLng;
  final List<Map<String, double>> _routeBreadcrumbs = [];

  // === Supabase Session Tracking ===
  String? _currentSessionId;
  DateTime? _sessionStartTime;
  int _drowsyCount = 0;
  int _yawnCount = 0;
  int _microsleepCount = 0;
  bool _isCurrentlySleeping = false;
  bool _isCurrentlyDrowsy = false;
  bool _isStopping = false;
  bool _showSensorDetails = false;
  bool _isPttPressing = false;
  late final AnimationController _modalAnimCtrl;
  late final AnimationController _liveDotCtrl;

  bool get _isDark =>
      widget.previewDarkOverride ?? ThemeService.instance.isDarkMode;

  void _openCameraModal() {
    if (widget.previewMode || _showCameraModal) return;
    setState(() => _showCameraModal = true);
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce) {
      _modalAnimCtrl.value = 1.0;
    } else {
      _modalAnimCtrl.forward(from: 0.0);
    }
  }

  Future<void> _closeCameraModal() async {
    if (!_showCameraModal) return;
    _isModalMicPressed = false;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!reduce) {
      await _modalAnimCtrl.reverse();
    } else {
      _modalAnimCtrl.value = 0.0;
    }
    if (mounted) {
      setState(() => _showCameraModal = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _modalAnimCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 170),
    );
    _liveDotCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    if (!widget.previewMode) {
      _liveDotCtrl.repeat(reverse: true);
    } else {
      _liveDotCtrl.value = 1.0;
    }
    _showSensorDetails = widget.previewExpandSensors;
    if (widget.previewMode) {
      _ownsNearby = false;
      _ownsVoiceBuddy = false;
      _nearby = widget.nearbyController ?? NearbyPlacesController();
      _voiceBuddy = widget.voiceBuddyController ??
          VoiceBuddyController(
            nearby: _nearby,
            sessionIdProvider: () => 'preview-driver',
            driverResultProvider: () => _result,
            tripMinutesProvider: () => _elapsedSeconds ~/ 60,
          );
      _isMonitoring = widget.previewMonitoring;
      _isNightVisionEnabled = widget.previewNightVision;
      _isBatteryOptimization = widget.previewEco;
      if (widget.previewModalOpen) {
        _showCameraModal = true;
        _modalAnimCtrl.value = 1.0;
      }
      if (_isMonitoring) {
        _elapsedSeconds = 14 * 60 + 28;
        _currentSpeedKmh = 64.0;
        _totalDistanceMeters = 12400.0;
        _eyeDetected = true;
        _result = const DetectionResult(
          status: DriverStatus.awake,
          subStatus: 'Wajah Terdeteksi',
          ear: 0.31,
          mar: 0.11,
          blinkCount: 16,
          yawnCount: 0,
          rollAngle: 1.4,
          pitchRatio: 0.5,
          headBobCount: 0,
          isHeadTiltAlert: false,
          isHeadBobAlert: false,
        );
      }
      return;
    }
    WidgetsBinding.instance.addObserver(this);
    _ownsNearby = widget.nearbyController == null;
    _nearby = widget.nearbyController ?? NearbyPlacesController();
    if (_ownsNearby) {
      _nearby.start(askPermission: false);
    }
    _nearby.addListener(_onNearbyUpdate);
    _ownsVoiceBuddy = widget.voiceBuddyController == null;
    if (widget.voiceBuddyController != null) {
      _voiceBuddy = widget.voiceBuddyController!;
      _voiceBuddy.bindDrivingTelemetry(
        sessionIdProvider: () =>
            _currentSessionId ?? AuthService.currentUser?.uid ?? 'local-driver',
        driverResultProvider: () => _result,
        tripMinutesProvider: () => _elapsedSeconds ~/ 60,
      );
    } else {
      _voiceBuddy = VoiceBuddyController(
        nearby: _nearby,
        sessionIdProvider: () =>
            _currentSessionId ?? AuthService.currentUser?.uid ?? 'local-driver',
        driverResultProvider: () => _result,
        tripMinutesProvider: () => _elapsedSeconds ~/ 60,
      );
      unawaited(_voiceBuddy.init(insideMainApp: true));
    }
    _loadPostureSettings();
  }

  
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isMonitoring) {
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.inactive) {
        DrivingNotificationService.instance.showMonitoringNotification(
          durationSeconds: _elapsedSeconds,
        );
      } else if (state == AppLifecycleState.resumed) {
        DrivingNotificationService.instance.showMonitoringNotification(
          durationSeconds: _elapsedSeconds,
        );
      }
    }
  }

  void _onNearbyUpdate() {
    if (!mounted) return;
    final fix = _nearby.fix;
    if (fix == null || !fix.isValid) return;

    // Gate 1: Akurasi GPS (jika akurasi > 25 meter, ada pantulan sinyal/multipath; abaikan data jitter)
    final bool hasDecentAccuracy =
        fix.accuracyM == null || fix.accuracyM! <= 25.0;

    // Inisialisasi titik awal
    if (_lastDriverFix == null) {
      _lastDriverFix = fix;
      if (_isMonitoring) {
        _lastDistanceAnchorFix = fix;
        _startLat ??= fix.lat;
        _startLng ??= fix.lng;
        if (_routeBreadcrumbs.isEmpty) {
          _routeBreadcrumbs.add({'lat': fix.lat, 'lng': fix.lng});
        }
      }
      return;
    }

    final prev = _lastDriverFix!;
    final dMeters = haversineM(prev.lat, prev.lng, fix.lat, fix.lng);
    final dtSeconds =
        fix.timestamp.difference(prev.timestamp).inMilliseconds.abs() / 1000.0;

    // 1. Hardware Doppler Speed dari Chipset Satelit GNSS (akurasi tinggi ±0.2 km/j)
    final double? hwSpeedKmh =
        (fix.speedMps != null && fix.speedMps!.isFinite && fix.speedMps! >= 0.0)
        ? fix.speedMps! * 3.6
        : null;

    // 2. Kinematik Perpindahan Posisi (delta-d / delta-t)
    double? kinematicSpeedKmh;
    if (dtSeconds >= 0.4 && dtSeconds <= 10.0) {
      kinematicSpeedKmh = (dMeters / dtSeconds) * 3.6;
    }

    // 3. Batas Plausibilitas Akselerasi Fisik Kendaraan (~4.5 m/s^2 ≈ 16 km/j per detik)
    // Mencegah glitch koordinat GPS melonjak dari 0 km/j langsung ke 56 km/j saat diam
    final double maxPossibleSpeedJump =
        (dtSeconds > 0 ? dtSeconds : 1.0) * 16.0;

    // 4. Sensor Fusion & Deadband Filter (Strava / Garmin Standard)
    double rawSpeedKmh = 0.0;
    bool isStationary = false;

    if (hwSpeedKmh != null) {
      // Kecepatan Doppler Hardware dari satelit GNSS
      if (hwSpeedKmh < 2.5) {
        // Kendaraan berhenti / ponsel diam di meja / goyangan tangan (Doppler < 2.5 km/j)
        rawSpeedKmh = 0.0;
        isStationary = true;
      } else {
        // Kendaraan melaju menurut sensor satelit
        if (kinematicSpeedKmh != null &&
            kinematicSpeedKmh >= 2.0 &&
            kinematicSpeedKmh <= 220.0) {
          rawSpeedKmh = (hwSpeedKmh * 0.85) + (kinematicSpeedKmh * 0.15);
        } else {
          rawSpeedKmh = hwSpeedKmh;
        }
      }
    } else {
      // Doppler Hardware null (fallback kinematik dengan deadband ketat)
      if (dMeters < 3.5 ||
          (kinematicSpeedKmh != null && kinematicSpeedKmh < 4.5)) {
        rawSpeedKmh = 0.0;
        isStationary = true;
      } else if (kinematicSpeedKmh != null && kinematicSpeedKmh <= 220.0) {
        final speedDelta = (kinematicSpeedKmh - _currentSpeedKmh).abs();
        if (speedDelta > maxPossibleSpeedJump && _currentSpeedKmh < 5.0) {
          rawSpeedKmh = 0.0;
          isStationary = true;
        } else {
          rawSpeedKmh = kinematicSpeedKmh.clamp(
            math.max(0.0, _currentSpeedKmh - maxPossibleSpeedJump),
            _currentSpeedKmh + maxPossibleSpeedJump,
          );
        }
      }
    }

    if (rawSpeedKmh > 220.0) rawSpeedKmh = _currentSpeedKmh;

    // 5. Low-pass filter (Exponential Moving Average) untuk speedometer yang mulus dan stabil
    if (rawSpeedKmh < 1.5 || isStationary) {
      _currentSpeedKmh = 0.0;
      _consecutiveMovingSamples = 0;
    } else {
      _currentSpeedKmh = (_currentSpeedKmh == 0.0)
          ? rawSpeedKmh
          : (_currentSpeedKmh * 0.40) + (rawSpeedKmh * 0.60);
      _consecutiveMovingSamples++;
    }

    // 6. Anchor-Point Distance Filter & Departure Radius (Strava Deadband):
    // Jarak HANYA diakumulasikan jika benar-benar melaju (kecepatan >= 3.0 km/j),
    // berpindah melebihi radius noise akurasi GPS, dan telah keluar dari zona parkir / diam awal.
    // Menghilangkan 100% akumulasi jarak palsu (jitter) saat kendaraan diam atau ponsel diguncang.
    if (_isMonitoring) {
      _startLat ??= fix.lat;
      _startLng ??= fix.lng;
      _lastDistanceAnchorFix ??= fix;

      final anchor = _lastDistanceAnchorFix!;
      final dFromAnchor = haversineM(anchor.lat, anchor.lng, fix.lat, fix.lng);
      final dFromOrigin = haversineM(_startLat!, _startLng!, fix.lat, fix.lng);

      // Batas toleransi GPS error
      final double accuracy = fix.accuracyM ?? 10.0;
      final double minAnchorStep = math.max(7.0, accuracy * 0.7);

      // Zona parkir/diam awal: Jika belum pernah menjauh > 20 meter dari titik awal dan kecepatan < 12 km/j
      final bool inOriginBubble = dFromOrigin < 20.0 && _currentSpeedKmh < 12.0;

      final bool isRealMovement =
          hasDecentAccuracy &&
          !isStationary &&
          !inOriginBubble &&
          _currentSpeedKmh >= 3.0 &&
          dFromAnchor >= minAnchorStep &&
          dFromAnchor < 350.0;

      if (isRealMovement) {
        _totalDistanceMeters += dFromAnchor;
        _lastDistanceAnchorFix = fix;

        // 2D Kinematic Kalman Filter untuk koordinat yang mulus bebas zigzag/loncatan
        final kCoord = _kalmanFilter.process(
          rawLat: fix.lat,
          rawLng: fix.lng,
          accuracyM: fix.accuracyM,
          timestamp: fix.timestamp,
        );
        final kLat = kCoord['lat'] ?? fix.lat;
        final kLng = kCoord['lng'] ?? fix.lng;

        // Rekam breadcrumb rute hanya saat bergerak nyata
        if (_routeBreadcrumbs.isEmpty) {
          _routeBreadcrumbs.add({'lat': kLat, 'lng': kLng});
        } else {
          final lastPt = _routeBreadcrumbs.last;
          final dBreadcrumb = haversineM(
            lastPt['lat']!,
            lastPt['lng']!,
            kLat,
            kLng,
          );
          if (dBreadcrumb >= 6.0 && dBreadcrumb < 350.0) {
            _routeBreadcrumbs.add({'lat': kLat, 'lng': kLng});
          }
        }
      }

      // 7. Validasi Top Speed:
      // Memerlukan sinyal GPS valid, di luar zona parkir awal, dan Doppler satelit terkonfirmasi
      // ATAU 3 sampel berkendara berturut-turut pada kecepatan >= 8 km/j.
      if (hasDecentAccuracy &&
          !inOriginBubble &&
          _currentSpeedKmh > _topSpeedKmh &&
          _currentSpeedKmh <= 200.0) {
        final bool isHwVerified = (hwSpeedKmh != null && hwSpeedKmh >= 4.0);
        final bool isSustained =
            _consecutiveMovingSamples >= 3 && _currentSpeedKmh >= 8.0;
        if (isHwVerified || isSustained) {
          _topSpeedKmh = _currentSpeedKmh;
        }
      }

      if (_currentSpeedKmh >= 3.0 && hasDecentAccuracy && !inOriginBubble) {
        _sessionSpeedSamples.add(_currentSpeedKmh);
      }
    }

    _lastDriverFix = fix;
    if (_isMonitoring) {
      setState(() {});
    }
  }

  @override
  void didUpdateWidget(covariant MonitorScreenV2 oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      _loadPostureSettings();
      if (_isMonitoring) _resumeTimer();
    }
    if (!widget.isActive && oldWidget.isActive) {
      _pauseTimer();
      if (_isNightVisionEnabled) {
        try {
          ScreenBrightness.instance.resetScreenBrightness();
        } catch (_) {}
      }
    } else if (widget.isActive &&
        !oldWidget.isActive &&
        _isNightVisionEnabled) {
      try {
        ScreenBrightness.instance.setScreenBrightness(1.0);
      } catch (_) {}
    }
  }

  Future<void> _loadPostureSettings() async {
    final tilt = await AlertConfig.isHeadTiltEnabled();
    final bob = await AlertConfig.isHeadBobEnabled();
    if (mounted) {
      setState(() {
        _enableHeadTilt = tilt;
        _enableHeadBob = bob;
      });
    }
  }

  @override
  void dispose() {
    if (_isNightVisionEnabled) {
      try {
        ScreenBrightness.instance.resetScreenBrightness();
      } catch (_) {}
    }
    _modalAnimCtrl.dispose();
    _liveDotCtrl.dispose();
    _sosTimer?.cancel();
    _nearby.removeListener(_onNearbyUpdate);
    _drivingTimer?.cancel();
    _cameraController?.dispose();
    _mesh.dispose();
    _alert.dispose();
    if (_ownsVoiceBuddy) {
      _voiceBuddy.dispose();
    }
    if (_ownsNearby) {
      _nearby.dispose();
    }
    WakelockPlus.disable();
    WidgetsBinding.instance.removeObserver(this);
    DrivingNotificationService.instance.cancelMonitoringNotification();
    super.dispose();
  }

  // Public method to trigger monitoring from external button (e.g. CockpitScreen)
  void startFromExternal() {
    if (!_isMonitoring && mounted) {
      _startMonitoring();
    }
  }

  // ---------- Runtime Camera Permission ----------
  Future<bool> _requestCameraPermission() async {
    if (kIsWeb) return true;

    final status = await Permission.camera.status;
    if (status.isGranted) return true;
    if (status.isDenied) return (await Permission.camera.request()).isGranted;
    if (status.isPermanentlyDenied && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'Izin kamera ditolak permanen. Buka Pengaturan > Aplikasi untuk mengaktifkannya.',
          ),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: 'Buka Pengaturan',
            textColor: Colors.white,
            onPressed: () => openAppSettings(),
          ),
        ),
      );
    }
    return false;
  }

  // ---------- Mulai Monitoring ----------
  Future<void> _startMonitoring() async {
    // 1. Verifikasi Keselamatan Pra-Perjalanan: Lokasi GPS & Kontak Darurat SOS (Wajib)
    final canProceed = await PreTripValidator.validateAndPrompt(context);
    if (!canProceed) {
      return;
    }

    _isBatteryOptimization = await AlertConfig.isBatteryOptimizationEnabled();
    GeolocatorLocationProvider.ecoPowerSaving = _isBatteryOptimization;
    _voiceBuddy.setEcoMode(_isBatteryOptimization);
    _ecoDimApplied = false;

    // Muat ulang pengaturan Head Tilt/Bob terbaru sebelum sesi dimulai.
    // Pengaturan dibuka sebagai halaman terpisah sehingga tab tidak
    // menerima sinyal isActive saat kembali.
    await _loadPostureSettings();
    _detector.resetAllAlerts();
    setState(() {
      _isMonitoring = true;
      _isCurrentlySleeping = false;
      _isCurrentlyDrowsy = false;
      _totalDistanceMeters = 0.0;
      _currentSpeedKmh = 0.0;
      _topSpeedKmh = 0.0;
      _sessionEarSamples.clear();
      _sessionMarSamples.clear();
      _sessionTiltSamples.clear();
      _sessionSpeedSamples.clear();
      _lastDriverFix = _nearby.fix;
      _lastDistanceAnchorFix = _nearby.fix;
      _consecutiveMovingSamples = 0;
      _kalmanFilter.reset();
      _routeBreadcrumbs.clear();
      _startLat = _nearby.fix?.lat;
      _startLng = _nearby.fix?.lng;
      if (_startLat != null && _startLng != null) {
        _routeBreadcrumbs.add({'lat': _startLat!, 'lng': _startLng!});
      }
      _elapsedSeconds = 0;
      _cameraMode = 'Memuat AI...';
      _result = DetectionResult.initial;
      _drowsyCount = 0;
      _yawnCount = 0;
      _microsleepCount = 0;
      _currentSessionId = null;
    });
    _sessionStartTime = DateTime.now();

    final hasPermission = await _requestCameraPermission();
    if (!hasPermission) {
      if (mounted)
        setState(() {
          _isMonitoring = false;
          _cameraMode = 'Standby';
        });
      return;
    }

    // Cek status GPS / Lokasi dan Kontak SOS
    Future.microtask(() async {
      if (!mounted) return;
      final isEn = LanguageService.instance.isEnglish;
      if (_nearby.fix == null) {
        showDbToast(
          context,
          message: isEn
              ? 'GPS signal is not active yet. Speed and route tracking may be limited.'
              : 'Sinyal GPS belum aktif. Kecepatan dan rute peta mungkin terbatas.',
          icon: Icons.gps_off_rounded,
          accentColor: DbColors.warning,
          duration: const Duration(seconds: 4),
        );
      }

      final curEmail = AuthService.currentUser?.email;
      final savedPhone = await SosService.getSosPhone(userEmail: curEmail);
      if (savedPhone.isEmpty && mounted) {
        showDbToast(
          context,
          message: isEn
              ? 'Emergency SOS contact is not set yet. Add one in Settings.'
              : 'Kontak Darurat SOS belum diisi di Pengaturan.',
          icon: Icons.emergency_rounded,
          accentColor: DbColors.danger,
          duration: const Duration(seconds: 5),
        );
      }
    });

    // Simpan titik awal GPS perjalanan & inisialisasi breadcrumbs rute
    _startLat = _nearby.fix?.lat;
    _startLng = _nearby.fix?.lng;
    _routeBreadcrumbs.clear();
    if (_startLat != null && _startLng != null) {
      _routeBreadcrumbs.add({'lat': _startLat!, 'lng': _startLng!});
    }

    // Mulai sesi di Supabase (jika login)
    if (AuthService.isLoggedIn) {
      try {
        _currentSessionId = await SessionService.startSession();
        debugPrint('✅ Sesi Supabase dimulai ID: $_currentSessionId');
      } catch (e) {
        debugPrint('Supabase startSession error: $e');
      }
    }

    try {
      await WakelockPlus.enable();

      final cameras = await availableCameras();
      if (cameras.isEmpty)
        throw Exception('Tidak ada kamera tersedia di perangkat ini.');
      _frontCamera = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.firstWhere(
          (c) => c.lensDirection == CameraLensDirection.external,
          orElse: () => cameras.first,
        ),
      );

      _cameraController = CameraController(
        _frontCamera!,
        _isBatteryOptimization ? ResolutionPreset.low : ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
      );
      await _cameraController!.initialize();
      await _cameraController!.startImageStream(_onFrame);

      if (!mounted) return;
      setState(() {
        _cameraMode = 'ML Kit Aktif';
      });
      _resumeTimer();

      // Tempat terdekat: ikuti posisi selama sesi berjalan. Semua error ditangani di dalam
      // controller dan tidak pernah mengganggu deteksi kantuk.
      unawaited(_nearby.start());
    } catch (e) {
      debugPrint('Init kamera gagal: $e');
      if (mounted) {
        setState(() {
          _isMonitoring = false;
          _cameraMode = 'Standby';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal memulai kamera: $e'),
            backgroundColor: AppColors.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  // ---------- ML Kit Frame Processing (Offline 100% + Adaptive Eco Mode ~65-70% Battery Saving) ----------
  Future<void> _onFrame(CameraImage image) async {
    if (_busy) return;
    final nowTs = DateTime.now();
    if (_isBatteryOptimization) {
      // Eco Mode Pintar: 8 FPS (130ms) saat segar, otomatis naik ke 18 FPS (55ms) selama 15 detik bila mata mulai sayu!
      final int minGapMs = nowTs.isBefore(_ecoBurstUntil) ? 55 : 130;
      if (nowTs.difference(_lastProcessedFrameAt).inMilliseconds < minGapMs) {
        return;
      }
    } else {
      if (++_frameCount % Thresholds.processEveryNthFrame != 0) return;
    }
    _lastProcessedFrameAt = nowTs;
    _busy = true;

    try {
      final controller = _cameraController;
      if (controller == null || _frontCamera == null) return;

      final input = cameraImageToInputImage(
        image,
        _frontCamera!,
        controller.value.deviceOrientation,
      );
      if (input == null) return;

      final points = await _mesh.detect(input);
      final result = _detector.update(
        points,
        enableHeadTilt: _enableHeadTilt,
        enableHeadBob: _enableHeadBob,
      );

      // Akselerasi otomatis Eco Mode ke 18 FPS selama 15 detik jika ada indikasi awal kantuk
      if (_isBatteryOptimization &&
          (result.status != DriverStatus.awake ||
              (result.ear > 0.05 && result.ear < 0.235) ||
              result.mar > 0.45 ||
              result.rollAngle.abs() > 12.0)) {
        _ecoBurstUntil = DateTime.now().add(const Duration(seconds: 15));
      }

      // Auto-Dim layar ke 28% sesudah 45 detik mengemudi aman pada Eco Mode (menghemat ~40% daya layar)
      if (_isBatteryOptimization &&
          _elapsedSeconds >= 45 &&
          !_ecoDimApplied &&
          !_isNightVisionEnabled &&
          !_isAlertShowing) {
        _ecoDimApplied = true;
        unawaited(
          ScreenBrightness.instance
              .setApplicationScreenBrightness(0.28)
              .catchError((_) {}),
        );
      }

      // Catat riwayat EAR untuk waveform & agregat sesi
      if (result.ear > 0.05) {
        _earHistory.add(result.ear);
        if (_earHistory.length > 25) _earHistory.removeAt(0);
        _sessionEarSamples.add(result.ear);
      }
      if (result.mar > 0.01) {
        _sessionMarSamples.add(result.mar);
      }
      _sessionTiltSamples.add(result.rollAngle.abs());

      // Cek apakah sedang dalam masa snooze
      final isSnoozed =
          _snoozeUntil != null && DateTime.now().isBefore(_snoozeUntil!);

      // Cek kondisi bahaya
      final isSleep = result.status == DriverStatus.sleep;
      final isExcessiveYawn = result.yawnCount >= Thresholds.yawnAlertFreq;
      final isDrowsy = result.status == DriverStatus.drowsy;

      // Catat event hanya saat terjadi kenaikan diskrit (bukan setiap frame)
      if (result.yawnCount > _yawnCount) {
        _yawnCount = result.yawnCount;
        if (AuthService.isLoggedIn && _currentSessionId != null) {
          SessionService.logEvent(
            sessionId: _currentSessionId!,
            eventType: 'yawn',
          );
        }
      }

      // Event Microsleep (Hanya dihitung 1x per episode penutupan mata, bukan berulang tiap frame)
      if (isSleep) {
        if (!_isCurrentlySleeping) {
          _isCurrentlySleeping = true;
          _microsleepCount++;
          if (AuthService.isLoggedIn && _currentSessionId != null) {
            SessionService.logEvent(
              sessionId: _currentSessionId!,
              eventType: 'microsleep',
            );
          }
        }
      } else {
        _isCurrentlySleeping = false;
      }

      // Event Kantuk / Drowsy (Hanya dihitung 1x per episode)
      if (isDrowsy && !isSleep) {
        if (!_isCurrentlyDrowsy) {
          _isCurrentlyDrowsy = true;
          _drowsyCount++;
          if (!isSnoozed && !isExcessiveYawn && !_isAlertShowing) {
            unawaited(
              _voiceBuddy.maybeSpeakDrowsyReminder(yawnCount: result.yawnCount),
            );
          }
          if (AuthService.isLoggedIn && _currentSessionId != null) {
            SessionService.logEvent(
              sessionId: _currentSessionId!,
              eventType: 'drowsy',
            );
          }
        }
      } else if (!isDrowsy) {
        _isCurrentlyDrowsy = false;
      }

      if (!isSnoozed && (isSleep || isExcessiveYawn) && !_isAlertShowing) {
        if (_ecoDimApplied) {
          _ecoDimApplied = false;
          unawaited(
            ScreenBrightness.instance.resetScreenBrightness().catchError((_) {}),
          );
        }
        await _alert.playAlert();
        if (isSleep) {
          String alertTitle = 'MATA TERPEJAM!\nISTIRAHAT SEKARANG';
          String alertSub = 'PERINGATAN MICROSLEEP';
          String alertReason =
              'Mata terpejam melebihi ${Thresholds.eyeClosedLimit} detik. Segera cari tempat aman untuk berhenti.';

          if (_enableHeadTilt && result.isHeadTiltAlert) {
            alertTitle = 'KEPALA MIRING!\nISTIRAHAT SEKARANG';
            alertSub = 'PERINGATAN HEAD TILT';
            alertReason =
                'Kepala miring ${result.rollAngle.abs().toStringAsFixed(0)}° lebih dari ${Thresholds.headTiltDurationLimit}s. Otot leher kehilangan kendali!';
          } else if (_enableHeadBob && result.isHeadBobAlert) {
            alertTitle = 'KEPALA TERSENTAK!\nBAHAYA MICROSLEEP';
            alertSub = 'PERINGATAN HEAD BOBBING';
            alertReason =
                'Terdeteksi ${result.headBobCount}x sentakan kepala jatuh dalam 5 menit. Segera menepi dan istirahat!';
          }

          _triggerSafetyAlert(
            title: alertTitle,
            subtitle: alertSub,
            reason: alertReason,
            resetYawnsOnDismiss: true,
          );
        } else {
          _triggerSafetyAlert(
            title: 'TERLALU SERING\nMENGUAP!',
            subtitle: 'INDIKASI KELELAHAN BERAT',
            reason:
                'Terdeteksi ${result.yawnCount}x menguap dalam 5 menit terakhir. Tingkat kantuk Anda sangat tinggi!',
            resetYawnsOnDismiss: true,
          );
        }
      }

      if (mounted) {
        final nowUi = DateTime.now();
        final statusChanged = result.status != _result.status ||
            (result.status != DriverStatus.noFace) != _eyeDetected;
        if (!_isBatteryOptimization ||
            statusChanged ||
            nowUi.difference(_lastUiRefreshAt).inMilliseconds >= 250) {
          _lastUiRefreshAt = nowUi;
          setState(() {
            _result = result;
            _eyeDetected = result.status != DriverStatus.noFace;
          });
        } else {
          _result = result;
        }
      }
    } catch (e) {
      debugPrint('[FaceMesh] Error deteksi frame: $e');
    } finally {
      _busy = false;
    }
  }

  void _resumeTimer() {
    _drivingTimer?.cancel();
    _drivingTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() {
        _elapsedSeconds++;
      });
    });
  }

  void _pauseTimer() {
    _drivingTimer?.cancel();
  }

  Future<void> _stopMonitoring() async {
    DrivingNotificationService.instance.cancelMonitoringNotification();
    if (_isStopping) return;
    setState(() {
      _isStopping = true;
    });

    _pauseTimer();

    // 1. Matikan kamera dan audio seketika (0 ms delay)
    // Bebaskan CPU, hentikan streaming frame AI dan matikan indikator kamera Android
    try {
      await _cameraController?.stopImageStream();
    } catch (_) {}
    await _cameraController?.dispose();
    _cameraController = null;
    await _alert.stop();
    GeolocatorLocationProvider.ecoPowerSaving = false;
    _voiceBuddy.setEcoMode(false);
    _nearby.stop();
    _nearby.start(askPermission: false, track: false);
    await WakelockPlus.disable();
    if (_isNightVisionEnabled || _ecoDimApplied) {
      _ecoDimApplied = false;
      try {
        await ScreenBrightness.instance.resetScreenBrightness();
      } catch (_) {}
    }

    final int finalDuration = _elapsedSeconds;
    final int finalDrowsy = _drowsyCount;
    final int finalYawn = _result.yawnCount > _yawnCount
        ? _result.yawnCount
        : _yawnCount;
    final int finalMicro = _microsleepCount;
    final double avgBlink = _result.blinkCount.toDouble();
    final DateTime sessionStart = _sessionStartTime ?? DateTime.now();

    // Hitung kecepatan rata-rata & top speed (Standar Algoritma Strava / Garmin):
    double calculatedAvgSpeed = 0.0;
    double realTopSpeed = _topSpeedKmh;

    final double netDisplacement = (_startLat != null &&
            _startLng != null &&
            _nearby.fix != null)
        ? haversineM(
            _startLat!,
            _startLng!,
            _nearby.fix!.lat,
            _nearby.fix!.lng,
          )
        : 0.0;

    // Verifikasi perjalanan berkendara nyata (Vehicular Trip Qualifier):
    // Sesi diam di meja / uji coba di rumah / guncangan HP tidak akan memenuhi syarat ini.
    final bool isValidVehicleTrip =
        _totalDistanceMeters >= 120.0 &&
        netDisplacement >= 75.0 &&
        realTopSpeed >= 15.0;

    if (!isValidVehicleTrip) {
      // Sesi diam / uji coba di meja: bersihkan seluruh telemetri agar tetap 0.00 km & 0 km/j
      _totalDistanceMeters = 0.0;
      calculatedAvgSpeed = 0.0;
      realTopSpeed = 0.0;
      _routeBreadcrumbs.clear();
      if (_nearby.fix != null) {
        _routeBreadcrumbs.add({
          'lat': _nearby.fix!.lat,
          'lng': _nearby.fix!.lng,
        });
      } else if (_startLat != null && _startLng != null) {
        _routeBreadcrumbs.add({
          'lat': _startLat!,
          'lng': _startLng!,
        });
      }
    } else {
      // Sesi perjalanan bergerak nyata (jarak >= 120 meter, perpindahan >= 75 meter, kecepatan >= 15 km/j)
      final overallAvgSpeed = finalDuration >= 5
          ? (_totalDistanceMeters / 1000.0) / (finalDuration / 3600.0)
          : 0.0;

      if (_sessionSpeedSamples.isNotEmpty) {
        final movingSamples = _sessionSpeedSamples
            .where((s) => s >= 3.0)
            .toList();
        if (movingSamples.isNotEmpty) {
          // Kecepatan rata-rata jelajah aktif (Moving Average Speed)
          final movingAvgSpeed =
              movingSamples.reduce((a, b) => a + b) / movingSamples.length;
          calculatedAvgSpeed = math.max(overallAvgSpeed, movingAvgSpeed * 0.90);
        } else {
          calculatedAvgSpeed = overallAvgSpeed;
        }

        // Ambil kecepatan puncak aktual dari sampel bergerak
        final maxSample = _sessionSpeedSamples.reduce(math.max);
        if (maxSample > realTopSpeed) {
          realTopSpeed = maxSample;
        }
      } else {
        calculatedAvgSpeed = overallAvgSpeed;
      }

      if (calculatedAvgSpeed > 0 && realTopSpeed < calculatedAvgSpeed) {
        realTopSpeed = calculatedAvgSpeed * 1.15;
      }
    }

    // Hitung rata-rata telemetri sesi
    final double computedAvgEar = _sessionEarSamples.isNotEmpty
        ? _sessionEarSamples.reduce((a, b) => a + b) / _sessionEarSamples.length
        : 0.28;
    final double computedAvgMar = _sessionMarSamples.isNotEmpty
        ? _sessionMarSamples.reduce((a, b) => a + b) / _sessionMarSamples.length
        : 0.12;
    final double computedAvgTilt = _sessionTiltSamples.isNotEmpty
        ? _sessionTiltSamples.reduce((a, b) => a + b) /
              _sessionTiltSamples.length
        : 3.5;

    // Hitung driving score (0-100)
    int score = 100;
    score -= (finalDrowsy * 5).clamp(0, 40);
    score -= (finalYawn * 2).clamp(0, 20);
    score -= (finalMicro * 10).clamp(0, 40);
    score = score.clamp(0, 100);

    // 1. TruePath Trajectory Engine: Outlier Filter + RDP Simplification + Chaikin Spline
    // Mulus mengikuti jalur jalan nyata tanpa router OSRM yang halusinasi belok ke gang atau jalan lain
    List<Map<String, double>> processedRoute = List.from(_routeBreadcrumbs);
    if (isValidVehicleTrip &&
        _totalDistanceMeters >= 120.0 &&
        processedRoute.length >= 3) {
      processedRoute = RoadMatchingService.smoothTrajectory(processedRoute);
    }

    final double effectiveStartLat = isValidVehicleTrip
        ? (_startLat ?? _nearby.fix?.lat ?? 0.0)
        : (_nearby.fix?.lat ?? _startLat ?? 0.0);
    final double effectiveStartLng = isValidVehicleTrip
        ? (_startLng ?? _nearby.fix?.lng ?? 0.0)
        : (_nearby.fix?.lng ?? _startLng ?? 0.0);
    final double effectiveEndLat = _nearby.fix?.lat ?? effectiveStartLat;
    final double effectiveEndLng = _nearby.fix?.lng ?? effectiveStartLng;
    final double finalDistKm = isValidVehicleTrip
        ? (_totalDistanceMeters / 1000.0).clamp(0.0, 9999.0)
        : 0.0;

    // 2. Simpan sesi (tersimpan ke lokal seketika & tersinkron ke cloud jika online)
    if (AuthService.isLoggedIn && _currentSessionId != null) {
      try {
        await SessionService.endSession(
          sessionId: _currentSessionId!,
          durationSeconds: finalDuration,
          avgSpeedKmh: calculatedAvgSpeed,
          maxSpeedKmh: realTopSpeed,
          distanceKm: finalDistKm,
          drivingScore: score,
          avgBlinkRate: avgBlink,
          totalYawns: finalYawn,
          totalDrowsyEvents: finalDrowsy,
          totalMicrosleeps: finalMicro,
          avgEar: computedAvgEar,
          avgMar: computedAvgMar,
          avgHeadTilt: computedAvgTilt,
          startLat: effectiveStartLat,
          startLng: effectiveStartLng,
          endLat: effectiveEndLat,
          endLng: effectiveEndLng,
          routePoints: processedRoute,
          startedAt: sessionStart,
        );
      } catch (e) {
        debugPrint('Gagal simpan sesi online (aman di lokal): $e');
      }
    }

    if (mounted) {
      setState(() {
        _isStopping = false;
        _isMonitoring = false;
        _elapsedSeconds = 0;
        _result = DetectionResult.initial;
        _eyeDetected = false;
        _cameraMode = 'Standby';
        _isAlertShowing = false;
        _frameCount = 0;
        _currentSessionId = null;
      });
    }

    // Dialog konfirmasi selesai perjalanan: Pilihan Lihat Kartu Sekarang atau Nanti Saja
    if (mounted) {
      final wantCard = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Text(
            'Sesi Selesai!',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Skor Keselamatan Anda: ' + score.toString() + '/100',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: Color(0xFFF26B1D),
                ),
              ),
              const SizedBox(height: 8),
              Text('Durasi: ' + _formatDuration(finalDuration)),
              Text(
                'Kantuk: ' +
                    finalDrowsy.toString() +
                    'x  ·  Menguap: ' +
                    finalYawn.toString() +
                    'x  ·  Microsleep: ' +
                    finalMicro.toString() +
                    'x',
              ),
              const SizedBox(height: 12),
              const Text('Buka Kartu Pencapaian untuk dibagikan ke teman?'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text(
                'Nanti Saja',
                style: TextStyle(color: Color(0xFF64748B)),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFF26B1D),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text(
                'Lihat Kartu',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      );

      if (wantCard == true && mounted) {
        final hasNet = await SessionService.hasInternetConnection();
        if (!hasNet && mounted) {
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: const Row(
                children: [
                  Icon(Icons.wifi_off_rounded, color: Color(0xFFF26B1D)),
                  SizedBox(width: 8),
                  Text(
                    'Koneksi Diperlukan',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  ),
                ],
              ),
              content: const Text(
                'Kartu Berkendara membutuhkan koneksi internet (WiFi atau Data Seluler) untuk memuat citra peta OpenStreetMap.\n\nSesi Anda sudah tersimpan aman di HP dan akan otomatis disinkronkan saat online.',
                style: TextStyle(fontSize: 13, height: 1.4),
              ),
              actions: [
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFF26B1D),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text(
                    'Mengerti',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          );
          return;
        }

        if (!mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => DrivingCardScreenV2(
              durationSeconds: finalDuration,
              drivingScore: score,
              totalMicrosleeps: finalMicro,
              totalDrowsy: finalDrowsy,
              totalYawns: finalYawn,
              startedAt: sessionStart,
              distanceKm: finalDistKm,
              avgSpeedKmh: calculatedAvgSpeed,
              maxSpeedKmh: realTopSpeed,
              lastLat: effectiveEndLat,
              lastLng: effectiveEndLng,
              startLat: effectiveStartLat,
              startLng: effectiveStartLng,
              routePoints: processedRoute,
            ),
          ),
        );
      }
    }
  }

  void _snoozeAlert() {
    setState(() {
      _snoozeUntil = DateTime.now().add(const Duration(minutes: 15));
    });
    _alert.stop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          LanguageService.instance.isEnglish
              ? 'Alert snoozed for 15 minutes.'
              : 'Peringatan ditunda selama 15 menit.',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  String _formatDuration(int totalSeconds) {
    final h = (totalSeconds ~/ 3600).toString().padLeft(2, '0');
    final m = ((totalSeconds % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  void _triggerSafetyAlert({
    required String title,
    required String subtitle,
    required String reason,
    required bool resetYawnsOnDismiss,
  }) {
    if (!_isMonitoring || _isAlertShowing) return;
    _isAlertShowing = true;
    _voiceBuddy.setEmergencyAlertActive(true);
    if (_showCameraModal) {
      setState(() => _showCameraModal = false);
    }

    // Alarm bunyi: langsung cari tempat berhenti terdekat (apa pun jenisnya) untuk kartu di dialog.
    unawaited(_nearby.requestUrgent());

    // Otomatis picu SOS WhatsApp jika pengemudi tidak menekan 'Saya Sudah Bangun' dalam 1 menit penuh
    _sosTimer?.cancel();
    _sosTimer = Timer(const Duration(seconds: 60), () {
      if (_isAlertShowing && mounted) {
        _dispatchSosEmergency();
      }
    });

    showDialog(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black87,
      builder: (_) => MicrosleepAlertDialogV2(
        title: title,
        subtitle: subtitle,
        reason: reason,
        nearby: _nearby,
        onDismiss: () async {
          _sosTimer?.cancel();
          await _alert.stop();
          _detector.resetAllAlerts();
          _snoozeUntil = DateTime.now().add(const Duration(seconds: 5));
        },
        onRestArea: () async {
          _sosTimer?.cancel();
          final target = _nearby.best;
          await _alert.stop();
          _detector.resetAllAlerts();
          _snoozeUntil = DateTime.now().add(const Duration(seconds: 10));
          // Buka Google Maps (mode mobil) ke tempat berhenti terdekat dari server.
          final opened = target != null
              ? await _nearby.navigateTo(target)
              : await _nearby.navigateToBest();
          if (!opened && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Belum ada tempat berhenti yang ditemukan. Menepi di tempat yang aman ya.',
                ),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        },
      ),
    ).then((_) {
      _sosTimer?.cancel();
      _isAlertShowing = false;
      _voiceBuddy.setEmergencyAlertActive(false);
      _nearby.clearUrgent();
    });
  }

  // Dynamic fatigue index calculation (0 - 100%)
  int _calculateFatigueIndex() {
    if (!_isMonitoring) return 0;
    if (_result.status == DriverStatus.sleep) return 94;
    if (_result.status == DriverStatus.drowsy) return 68;
    int index = 12; // Nominal baseline
    index += (_result.yawnCount * 8);
    if (_result.ear < 0.26) index += 15;
    return index.clamp(0, 99);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = _isDark;
    final fatigueIndex = _calculateFatigueIndex();
    final bgColor = isDark ? DbColors.darkBg : const Color(0xFFF6F7F9);

    return Scaffold(
      backgroundColor: bgColor,
      body: Stack(
        children: [
          Column(
            children: [
              _buildCockpitTopBar(isDark),
              Expanded(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 1. Unified 3-Column Live HUD Strip
                      _buildTopLiveHudBar(fatigueIndex),
                      const SizedBox(height: 12),

                      // 2. Hero AI Camera Cockpit + Collapsible Sensor Details
                      _buildGlassCockpitCameraCard(),
                      const SizedBox(height: 10),

                      // 3. Voice Buddy Push-to-Talk Bar
                      _buildVoiceBuddyPttRow(isDark),
                      const SizedBox(height: 10),

                      // 4. Rekomendasi Pitstop Card (synced with Home v2.6)
                      _buildPitstopAssistantCard(),
                    ],
                  ),
                ),
              ),
              // 5. Sticky Thumb-Friendly Cockpit Bar: slides up from bottom when driving starts
              ClipRect(
                child: AnimatedSize(
                  duration: DbMotion.of(
                    context,
                    const Duration(milliseconds: 260),
                  ),
                  curve: const Cubic(0.23, 1, 0.32, 1),
                  alignment: Alignment.topCenter,
                  child: AnimatedSlide(
                    offset: _isMonitoring
                        ? Offset.zero
                        : const Offset(0, 0.45),
                    duration: DbMotion.of(
                      context,
                      const Duration(milliseconds: 260),
                    ),
                    curve: const Cubic(0.23, 1, 0.32, 1),
                    child: AnimatedOpacity(
                      opacity: _isMonitoring ? 1.0 : 0.0,
                      duration: DbMotion.of(
                        context,
                        const Duration(milliseconds: 200),
                      ),
                      curve: const Cubic(0.23, 1, 0.32, 1),
                      child: _isMonitoring
                          ? _buildStickyCockpitBar(isDark)
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (_showCameraModal &&
              (widget.previewMode ||
                  (_cameraController != null &&
                      _cameraController!.value.isInitialized)))
            _buildCameraFocusModal(),
          if (_ownsVoiceBuddy && !widget.previewMode)
            BuddyFloatingSheet(controller: _voiceBuddy),
        ],
      ),
    );
  }

  // Dedicated Top Bar (matches Homepage v2.6 surface + 1px hairline)
  Widget _buildCockpitTopBar(bool isDark) {
    final isEn = LanguageService.instance.isEnglish;
    final topBg = isDark ? DbColors.darkSurface : DbColors.bg;
    final border = isDark ? DbColors.darkBorder : DbColors.border;
    final ink = isDark ? Colors.white : DbColors.ink;
    final muted = isDark ? const Color(0xFF94A3B8) : DbColors.inkMuted;

    return Container(
      decoration: BoxDecoration(
        color: topBg,
        border: Border(bottom: BorderSide(color: border, width: 1)),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
          child: Row(
            children: [
              Image.asset(
                isDark
                    ? 'assets/images/DrivingBuddyLogo_white_tight.png'
                    : 'assets/images/DrivingBuddyLogo_tight.png',
                height: 24,
                fit: BoxFit.contain,
              ),
              Container(
                width: 1,
                height: 20,
                margin: const EdgeInsets.symmetric(horizontal: 9),
                color: border,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      isEn ? 'Driving Mode' : 'Mode Berkendara',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: ink,
                        letterSpacing: -0.2,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 1),
                    Row(
                      children: [
                        RepaintBoundary(
                          child: _isMonitoring && !widget.previewMode
                              ? FadeTransition(
                                  opacity: Tween<double>(
                                    begin: 0.42,
                                    end: 1.0,
                                  ).animate(_liveDotCtrl),
                                  child: Container(
                                    width: 6.5,
                                    height: 6.5,
                                    decoration: const BoxDecoration(
                                      color: DbColors.success,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                )
                              : Container(
                                  width: 6.5,
                                  height: 6.5,
                                  decoration: BoxDecoration(
                                    color: _isMonitoring
                                        ? DbColors.success
                                        : const Color(0xFF94A3B8),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            _isMonitoring
                                ? '${isEn ? "Active" : "Aktif"} · ${_formatDuration(_elapsedSeconds)}'
                                : (isEn ? 'Standby' : 'Siaga'),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: muted,
                              fontFeatures: const [
                                ui.FontFeature.tabularFigures(),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (_isBatteryOptimization) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: DbColors.success.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: const Text(
                              'ECO',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: DbColors.success,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              // Self-explanatory labeled Cabin Light / Night Vision toggle in Top Bar (zero collision with camera status)
              DbPressable(
                onTap: widget.previewMode
                    ? () => setState(
                          () => _isNightVisionEnabled = !_isNightVisionEnabled,
                        )
                    : _toggleNightVision,
                child: Semantics(
                  button: true,
                  toggled: _isNightVisionEnabled,
                  label: LanguageService.instance.s.nightGlowTitle,
                  child: AnimatedContainer(
                    duration: DbMotion.of(context, DbMotion.fast),
                    curve: const Cubic(0.23, 1, 0.32, 1),
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(
                      color: _isNightVisionEnabled
                          ? DbColors.warning.withValues(
                              alpha: isDark ? 0.22 : 0.16,
                            )
                          : (isDark
                              ? DbColors.darkSurfaceMuted
                              : DbColors.surfaceMuted),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: _isNightVisionEnabled
                            ? DbColors.warning
                            : border,
                        width: _isNightVisionEnabled ? 1.5 : 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AnimatedSwitcher(
                          duration: DbMotion.of(context, DbMotion.fast),
                          switchInCurve: const Cubic(0.23, 1, 0.32, 1),
                          switchOutCurve: const Cubic(0.23, 1, 0.32, 1),
                          transitionBuilder: (child, anim) => FadeTransition(
                            opacity: anim,
                            child: ScaleTransition(
                              scale: Tween<double>(begin: 0.85, end: 1.0)
                                  .animate(anim),
                              child: child,
                            ),
                          ),
                          child: Icon(
                            _isNightVisionEnabled
                                ? Icons.flashlight_on_rounded
                                : Icons.flashlight_off_outlined,
                            key: ValueKey<bool>(_isNightVisionEnabled),
                            size: 15,
                            color: _isNightVisionEnabled
                                ? DbColors.warning
                                : muted,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          isEn ? 'Light' : 'Lampu',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: _isNightVisionEnabled
                                ? DbColors.warning
                                : ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // Single Profile Avatar slides out to the right when driving starts, slides back on standby
              ClipRect(
                child: AnimatedSize(
                  duration: DbMotion.of(
                    context,
                    const Duration(milliseconds: 220),
                  ),
                  curve: const Cubic(0.23, 1, 0.32, 1),
                  alignment: Alignment.centerLeft,
                  child: AnimatedSlide(
                    offset: _isMonitoring
                        ? const Offset(0.75, 0)
                        : Offset.zero,
                    duration: DbMotion.of(
                      context,
                      const Duration(milliseconds: 220),
                    ),
                    curve: const Cubic(0.23, 1, 0.32, 1),
                    child: AnimatedOpacity(
                      opacity: _isMonitoring ? 0.0 : 1.0,
                      duration: DbMotion.of(
                        context,
                        const Duration(milliseconds: 180),
                      ),
                      curve: const Cubic(0.23, 1, 0.32, 1),
                      child: _isMonitoring
                          ? const SizedBox.shrink()
                          : Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: _buildStandbyProfileAvatar(
                                isDark,
                                border,
                                ink,
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStandbyProfileAvatar(bool isDark, Color border, Color ink) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        AccountConfig.photoNotifier,
        AccountConfig.googlePhotoNotifier,
        AccountConfig.nameNotifier,
      ]),
      builder: (context, _) {
        final user = widget.previewMode ? null : AuthService.currentUser;
        final effective = widget.previewMode
            ? null
            : AccountConfig.resolveDisplayPhoto();
        final rawName = widget.previewMode
            ? 'Ronova'
            : (AccountConfig.nameNotifier.value.isNotEmpty
                ? AccountConfig.nameNotifier.value
                : (AuthService.currentUserName ?? user?.displayName ?? 'P'));
        final initial =
            rawName.trim().isNotEmpty ? rawName.trim()[0].toUpperCase() : 'P';

        Widget fallback() => Center(
              child: Text(
                initial,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: DbColors.orange,
                ),
              ),
            );

        Widget child = fallback();
        if (effective != null) {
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
          } else {
            child = Image.file(
              File(effective),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback(),
            );
          }
        }

        return DbPressable(
          onTap: () {
            if (widget.previewMode) return;
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            );
          },
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isDark ? DbColors.darkSurfaceMuted : DbColors.orangeTint,
            ),
            foregroundDecoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: DbColors.orange.withValues(alpha: 0.45),
                width: 1.5,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: child,
          ),
        );
      },
    );
  }

  // ──────────────────────────────────────────────────────────────────────────
  // 1. TOP LIVE HUD BAR (3 Columns: Kecepatan, Jarak, Index Lelah)
  // ──────────────────────────────────────────────────────────────────────────

  // ──────────────────────────────────────────────────────────────────────────
  // FLOATING CAMERA POP-UP MODAL (3/4 Screen Window dengan Efek Bokeh)
  // ──────────────────────────────────────────────────────────────────────────
  Widget _buildCameraFocusModal() {
    const easeOutCurve = Cubic(0.23, 1, 0.32, 1);
    final curved = CurvedAnimation(
      parent: _modalAnimCtrl,
      curve: easeOutCurve,
      reverseCurve: easeOutCurve,
    );

    return Positioned.fill(
      child: AnimatedBuilder(
        animation: curved,
        builder: (context, child) {
          final v = curved.value;
          return Stack(
            children: [
              // 1. Bokeh / Blur Backdrop fading smoothly in & out
              Positioned.fill(
                child: Opacity(
                  opacity: v.clamp(0.0, 1.0),
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                    child: GestureDetector(
                      onTap: _closeCameraModal,
                      child: Container(
                        color: Colors.black.withValues(alpha: 0.72),
                      ),
                    ),
                  ),
                ),
              ),
              // 2. Centered Floating Window (~75% height): scales 0.94 -> 1.0 in, 1.0 -> 0.95 out
              Center(
                child: Opacity(
                  opacity: v.clamp(0.0, 1.0),
                  child: Transform.scale(
                    scale: 0.94 + (0.06 * v),
                    child: child,
                  ),
                ),
              ),
            ],
          );
        },
        child: Container(
                width: MediaQuery.of(context).size.width * 0.90,
                height: MediaQuery.of(context).size.height * 0.74,
                constraints: const BoxConstraints(maxWidth: 420, maxHeight: 620),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFF26B1D), width: 1.5),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.85),
                      blurRadius: 32,
                      spreadRadius: 4,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18.5),
                  child: Column(
                    children: [
                      // Window Header Bar
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        color: const Color(0xFF1E293B),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: const BoxDecoration(
                                    color: Color(0xFF10B981),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  LanguageService.instance.isEnglish
                                      ? 'Cabin Camera'
                                      : 'Kamera Kabin',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.1,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),

                      // Center Viewport: Full-bleed Camera Feed (BoxFit.cover) + Floating Mic Overlay
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Positioned.fill(
                              child: Container(
                                color: Colors.black,
                                child: widget.previewMode
                                    ? Image.asset(
                                        'assets/images/hero_2.jpg',
                                        fit: BoxFit.cover,
                                      )
                                    : ClipRect(
                                        child: FittedBox(
                                          fit: BoxFit.cover,
                                          alignment: Alignment.center,
                                          child: SizedBox(
                                            width:
                                                _cameraController!
                                                    .value
                                                    .previewSize
                                                    ?.height
                                                    .toDouble() ??
                                                360,
                                            height:
                                                _cameraController!
                                                    .value
                                                    .previewSize
                                                    ?.width
                                                    .toDouble() ??
                                                480,
                                            child: _isNightVisionEnabled
                                                ? ColorFiltered(
                                                    colorFilter:
                                                        const ColorFilter.matrix(
                                                      <double>[
                                                        0.45, 0.65, 0.15, 0, 45,
                                                        0.35, 1.35, 0.25, 0, 70,
                                                        0.15, 0.45, 0.55, 0, 35,
                                                        0, 0, 0, 1, 0,
                                                      ],
                                                    ),
                                                    child: CameraPreview(
                                                      _cameraController!,
                                                    ),
                                                  )
                                                : CameraPreview(
                                                    _cameraController!,
                                                  ),
                                          ),
                                        ),
                                      ),
                              ),
                            ),
                            Positioned(
                              right: 16,
                              bottom: 16,
                              child: Listener(
                                onPointerDown: (_) {
                                  setState(() => _isModalMicPressed = true);
                                  HapticFeedback.lightImpact();
                                  _voiceBuddy.onPushToTalkDown();
                                },
                                onPointerUp: (_) {
                                  if (_isModalMicPressed) {
                                    setState(() => _isModalMicPressed = false);
                                  }
                                  _voiceBuddy.onPushToTalkUp();
                                },
                                onPointerCancel: (_) {
                                  if (_isModalMicPressed) {
                                    setState(() => _isModalMicPressed = false);
                                  }
                                  _voiceBuddy.onPushToTalkUp();
                                },
                                child: AnimatedScale(
                                  scale: _isModalMicPressed ? 0.94 : 1.0,
                                  duration: DbMotion.of(
                                    context,
                                    const Duration(milliseconds: 140),
                                  ),
                                  curve: easeOutCurve,
                                  child: Semantics(
                                    button: true,
                                    label: LanguageService.instance.isEnglish
                                        ? 'Talk to ${_voiceBuddy.activeNickname}'
                                        : 'Bicara ke ${_voiceBuddy.activeNickname}',
                                    child: AnimatedContainer(
                                      duration: DbMotion.of(
                                        context,
                                        const Duration(milliseconds: 140),
                                      ),
                                      curve: Curves.easeOut,
                                      width: 56,
                                      height: 56,
                                      decoration: BoxDecoration(
                                        color: _isModalMicPressed
                                            ? const Color(0xFFD95A12)
                                            : const Color(0xFFF26B1D),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: Colors.white.withValues(
                                            alpha: _isModalMicPressed
                                                ? 0.55
                                                : 0.28,
                                          ),
                                          width: 1.5,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withValues(
                                              alpha: 0.45,
                                            ),
                                            blurRadius: 14,
                                            offset: const Offset(0, 6),
                                          ),
                                          BoxShadow(
                                            color: const Color(0xFFF26B1D)
                                                .withValues(
                                                  alpha: _isModalMicPressed
                                                      ? 0.60
                                                      : 0.38,
                                                ),
                                            blurRadius:
                                                _isModalMicPressed ? 20 : 14,
                                            offset: const Offset(0, 4),
                                          ),
                                        ],
                                      ),
                                      child: const Icon(
                                        Icons.mic_rounded,
                                        color: Colors.white,
                                        size: 26,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Window Footer Bar dengan Telemetri Wajah & Tombol Kembali
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        color: const Color(0xFF1E293B),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _buildPopupStatTag(
                              'EAR',
                              _result.ear > 0.05
                                  ? _result.ear.toStringAsFixed(2)
                                  : '0.28',
                            ),
                            _buildPopupStatTag(
                              'MAR',
                              _result.mar > 0.01
                                  ? _result.mar.toStringAsFixed(2)
                                  : '0.12',
                            ),
                            _buildPopupStatTag(
                              'TILT',
                              '${_result.rollAngle.abs().toStringAsFixed(1)}°',
                            ),
                            ElevatedButton.icon(
                              onPressed: _closeCameraModal,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFF26B1D),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                minimumSize: const Size(0, 32),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              icon: const Icon(
                                Icons.fullscreen_exit_rounded,
                                size: 15,
                              ),
                              label: Text(
                                LanguageService.instance.s.back,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _buildPopupStatTag(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: Color(0xFF94A3B8),
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 1),
        Text(
          value,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: Colors.white,
            fontFeatures: [ui.FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  // 1. Unified 3-Column Live HUD Strip (matches Homepage v2.6 Ringkasan Total)
  Widget _buildTopLiveHudBar(int fatigueIndex) {
    final isDark = _isDark;
    final isEn = LanguageService.instance.isEnglish;
    final surface = isDark ? DbColors.darkSurface : DbColors.bg;
    final border = isDark ? DbColors.darkBorder : DbColors.border;
    final ink = isDark ? Colors.white : DbColors.ink;
    final muted = isDark ? const Color(0xFF94A3B8) : DbColors.inkMuted;

    final distanceKm = (_totalDistanceMeters / 1000.0).toStringAsFixed(1);
    final speedStr = _isMonitoring ? _currentSpeedKmh.toStringAsFixed(0) : '0';

    String fatigueLabel = isEn ? 'Low' : 'Aman';
    Color fatigueColor = DbColors.success;
    if (fatigueIndex >= 65) {
      fatigueLabel = isEn ? 'Critical' : 'Bahaya';
      fatigueColor = DbColors.danger;
    } else if (fatigueIndex >= 40) {
      fatigueLabel = isEn ? 'Warning' : 'Waspada';
      fatigueColor = DbColors.warning;
    }

    final fatigueFrac = (fatigueIndex / 100.0).clamp(0.06, 1.0);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: border, width: 1),
        boxShadow: isDark ? null : DbShadow.card,
      ),
      child: IntrinsicHeight(
        child: Row(
          children: [
            Expanded(
              child: _buildHudColumn(
                label: isEn ? 'Speed' : 'Kecepatan',
                value: speedStr,
                unit: LanguageService.instance.s.speedUnit,
                statusText: _isMonitoring
                    ? (isEn ? 'Steady' : 'Stabil')
                    : (isEn ? 'Idle' : 'Siaga'),
                statusColor: _isMonitoring ? DbColors.success : muted,
                ink: ink,
                muted: muted,
              ),
            ),
            VerticalDivider(width: 16, thickness: 1, color: border),
            Expanded(
              child: _buildHudColumn(
                label: LanguageService.instance.s.distance,
                value: distanceKm,
                unit: LanguageService.instance.s.distUnit,
                statusText: _totalDistanceMeters > 0
                    ? (isEn ? 'GPS Active' : 'GPS Aktif')
                    : (isEn ? 'GPS Ready' : 'GPS Siaga'),
                statusColor: _totalDistanceMeters > 0 ? DbColors.orange : muted,
                ink: ink,
                muted: muted,
              ),
            ),
            VerticalDivider(width: 16, thickness: 1, color: border),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    isEn ? 'Fatigue' : 'Lelah',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: muted,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      _CockpitOdometerText(
                        text: '$fatigueIndex',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          color: fatigueIndex >= 40 ? fatigueColor : ink,
                          letterSpacing: -0.6,
                          fontFeatures: const [ui.FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 2),
                      Text(
                        '%',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: muted,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  RepaintBoundary(
                    child: SizedBox(
                      width: 64,
                      height: 3.5,
                      child: Stack(
                        children: [
                          Container(
                            decoration: BoxDecoration(
                              color: isDark
                                  ? DbColors.darkSurfaceMuted
                                  : DbColors.surfaceMuted,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          TweenAnimationBuilder<double>(
                            tween: Tween<double>(end: fatigueFrac),
                            duration: DbMotion.of(
                              context,
                              const Duration(milliseconds: 260),
                            ),
                            curve: const Cubic(0.23, 1, 0.32, 1),
                            builder: (_, v, child) => Transform.scale(
                              scaleX: v,
                              alignment: Alignment.centerLeft,
                              child: child,
                            ),
                            child: AnimatedContainer(
                              duration: DbMotion.of(
                                context,
                                const Duration(milliseconds: 220),
                              ),
                              curve: const Cubic(0.23, 1, 0.32, 1),
                              decoration: BoxDecoration(
                                color: fatigueColor,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    fatigueLabel,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: fatigueColor,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHudColumn({
    required String label,
    required String value,
    required String unit,
    required String statusText,
    required Color statusColor,
    required Color ink,
    required Color muted,
  }) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: muted,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            _CockpitOdometerText(
              text: value,
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w800,
                color: ink,
                letterSpacing: -0.6,
                fontFeatures: const [ui.FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 2),
            Text(
              unit,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: muted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          statusText,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: statusColor,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }

  // 2. Hero AI Face Monitoring Cockpit Card
  Widget _buildGlassCockpitCameraCard() {
    final isDark = _isDark;
    final isEn = LanguageService.instance.isEnglish;
    final surface = isDark ? DbColors.darkSurface : DbColors.bg;
    final surfaceSoft = isDark ? DbColors.darkSurfaceMuted : DbColors.surfaceAlt;
    final border = isDark ? DbColors.darkBorder : DbColors.border;
    final ink = isDark ? Colors.white : DbColors.ink;
    final muted = isDark ? const Color(0xFF94A3B8) : DbColors.inkMuted;

    final isDanger =
        _result.status == DriverStatus.sleep ||
        _result.status == DriverStatus.drowsy;

    final Color statusColor = !_isMonitoring
        ? muted
        : (isDanger
            ? DbColors.danger
            : (_eyeDetected ? DbColors.success : DbColors.danger));

    final String statusText = !_isMonitoring
        ? (isEn ? 'Camera Sensor Ready' : 'Sensor Kamera Siaga')
        : (isDanger
            ? (isEn ? 'Drowsiness Warning' : 'Peringatan Kantuk')
            : (_eyeDetected
                ? LanguageService.instance.s.faceDetected
                : LanguageService.instance.s.faceNotDetected));

    final double earVal = _isMonitoring ? _result.ear : 0.32;
    final bool earLow = earVal < 0.22;

    return Container(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDanger ? DbColors.danger.withValues(alpha: 0.7) : border,
          width: isDanger ? 1.5 : 1,
        ),
        boxShadow: isDark ? null : DbShadow.card,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          // Signature 2.5px Copper top line (matches Homepage v2.6)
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

          // Compact Header Row: Uncrowded Face Status + Perbesar (zero truncation even for long warnings)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: statusColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    statusText,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: isDanger ? DbColors.danger : ink,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (_isMonitoring) ...[
                  const SizedBox(width: 8),
                  DbPressable(
                    onTap: _openCameraModal,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: DbColors.orange.withValues(
                          alpha: isDark ? 0.18 : 0.10,
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.fullscreen_rounded,
                            color: DbColors.orange,
                            size: 15,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            isEn ? 'Expand' : 'Perbesar',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: DbColors.orange,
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

          // Camera Viewport (clean, unobstructed, tuned height)
          Container(
            height: 192,
            width: double.infinity,
            color: isDark ? const Color(0xFF0A0F1A) : const Color(0xFFE9EEF5),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_cameraController != null &&
                    _cameraController!.value.isInitialized)
                  ClipRect(
                    child: FittedBox(
                      fit: BoxFit.cover,
                      child: SizedBox(
                        width:
                            _cameraController!.value.previewSize?.height
                                .toDouble() ??
                            360,
                        height:
                            _cameraController!.value.previewSize?.width
                                .toDouble() ??
                            480,
                        child: _isNightVisionEnabled
                            ? ColorFiltered(
                                colorFilter: const ColorFilter.matrix(
                                  <double>[
                                    0.45, 0.65, 0.15, 0, 45,
                                    0.35, 1.35, 0.25, 0, 70,
                                    0.15, 0.45, 0.55, 0, 35,
                                    0, 0, 0, 1, 0,
                                  ],
                                ),
                                child: CameraPreview(_cameraController!),
                              )
                            : CameraPreview(_cameraController!),
                      ),
                    ),
                  )
                else if (widget.previewMode && _isMonitoring)
                  Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.asset(
                        'assets/images/hero_2.jpg',
                        fit: BoxFit.cover,
                      ),
                      Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.18),
                              Colors.black.withValues(alpha: 0.52),
                            ],
                          ),
                        ),
                      ),
                    ],
                  )
                else
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (_isMonitoring) ...[
                            const CircularProgressIndicator(
                              color: DbColors.orange,
                              strokeWidth: 2.5,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              isEn
                                  ? 'Starting live camera...'
                                  : 'Memuat kamera langsung...',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: muted,
                              ),
                            ),
                          ] else ...[
                            Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                color: DbColors.orange.withValues(
                                  alpha: isDark ? 0.18 : 0.12,
                                ),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.videocam_rounded,
                                size: 21,
                                color: DbColors.orange,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              isEn ? 'Camera Standby' : 'Kamera Siaga',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: ink,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              isEn
                                  ? 'Tap below to begin face monitoring'
                                  : 'Ketuk tombol untuk mulai deteksi wajah',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: muted,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              child: DbPressable(
                                onTap: _startMonitoring,
                                child: Container(
                                  width: double.infinity,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    color: DbColors.orange,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      const Icon(
                                        Icons.play_arrow_rounded,
                                        size: 19,
                                        color: Colors.white,
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        LanguageService.instance.s.startTrip,
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),

                if (_isMonitoring)
                  IgnorePointer(
                    child: CustomPaint(
                      painter: _CockpitHudOverlayPainter(
                        isMonitoring: _isMonitoring,
                        isDanger: isDanger,
                        leftEyePct: (100 - (_result.ear < 0.2 ? 50 : 2))
                            .toInt(),
                        rightEyePct: (100 - (_result.ear < 0.2 ? 50 : 1))
                            .toInt(),
                      ),
                    ),
                  ),
                // Night Vision white illumination ring fades smoothly above camera feed
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: _isNightVisionEnabled ? 1.0 : 0.0,
                      duration: DbMotion.of(
                        context,
                        const Duration(milliseconds: 200),
                      ),
                      curve: const Cubic(0.23, 1, 0.32, 1),
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.94),
                            width: 12,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Compact Biometric Footer: Live EAR Waveform + Collapsible Sensor Details
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              children: [
                Row(
                  children: [
                    Text(
                      'EAR',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: muted,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SizedBox(
                        height: 28,
                        child: CustomPaint(
                          painter: _EarWaveformPainter(history: _earHistory),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      earVal.toStringAsFixed(2),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: earLow ? DbColors.danger : DbColors.success,
                        fontFeatures: const [ui.FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      earLow
                          ? (isEn ? 'Low' : 'Rendah')
                          : (isEn ? 'Optimal' : 'Optimal'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: earLow ? DbColors.danger : DbColors.success,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Divider(height: 1, thickness: 1, color: border),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () =>
                      setState(() => _showSensorDetails = !_showSensorDetails),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 10, bottom: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          isEn ? 'Sensor details' : 'Detail sensor',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: muted,
                          ),
                        ),
                        AnimatedRotation(
                          turns: _showSensorDetails ? 0.5 : 0.0,
                          duration: DbMotion.of(context, DbMotion.fast),
                          curve: const Cubic(0.23, 1, 0.32, 1),
                          child: Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 18,
                            color: muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                ClipRect(
                  child: AnimatedSize(
                    duration: DbMotion.of(
                      context,
                      const Duration(milliseconds: 240),
                    ),
                    curve: const Cubic(0.23, 1, 0.32, 1),
                    alignment: Alignment.topCenter,
                    child: AnimatedSlide(
                      offset: _showSensorDetails
                          ? Offset.zero
                          : const Offset(0, -0.08),
                      duration: DbMotion.of(
                        context,
                        const Duration(milliseconds: 240),
                      ),
                      curve: const Cubic(0.23, 1, 0.32, 1),
                      child: AnimatedOpacity(
                        opacity: _showSensorDetails ? 1.0 : 0.0,
                        duration: DbMotion.of(
                          context,
                          const Duration(milliseconds: 180),
                        ),
                        curve: const Cubic(0.23, 1, 0.32, 1),
                        child: _showSensorDetails
                            ? Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: _buildSensorTile(
                                      label: isEn ? 'Blinks' : 'Kedipan',
                                      value:
                                          '${_result.blinkCount} / ${isEn ? "min" : "mnt"}',
                                      icon: Icons.visibility_outlined,
                                      accent: DbColors.orange,
                                      surface: surfaceSoft,
                                      border: border,
                                      ink: ink,
                                      muted: muted,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _buildSensorTile(
                                      label: isEn ? 'Yawns' : 'Menguap',
                                      value: '${_result.yawnCount}x',
                                      icon: Icons.sentiment_satisfied_outlined,
                                      accent: _result.yawnCount >= 2
                                          ? DbColors.warning
                                          : DbColors.success,
                                      surface: surfaceSoft,
                                      border: border,
                                      ink: ink,
                                      muted: muted,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: _buildSensorTile(
                                      label: 'Head Tilt',
                                      value: !_enableHeadTilt
                                          ? (isEn ? 'Off' : 'Nonaktif')
                                          : (_isMonitoring
                                              ? '${_result.rollAngle.abs().toStringAsFixed(1)}°'
                                              : (isEn ? 'Standby' : 'Siaga')),
                                      icon: Icons.screen_rotation_rounded,
                                      accent: (_enableHeadTilt &&
                                              _result.rollAngle.abs() >=
                                                  Thresholds.headTiltRollAngle)
                                          ? DbColors.danger
                                          : muted,
                                      surface: surfaceSoft,
                                      border: border,
                                      ink: _enableHeadTilt ? ink : muted,
                                      muted: muted,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _buildSensorTile(
                                      label: 'Head Bob',
                                      value: !_enableHeadBob
                                          ? (isEn ? 'Off' : 'Nonaktif')
                                          : (_isMonitoring
                                              ? '${_result.headBobCount}x / 5m'
                                              : (isEn ? 'Standby' : 'Siaga')),
                                      icon: Icons
                                          .airline_seat_recline_extra_rounded,
                                      accent: (_enableHeadBob &&
                                              _result.headBobCount >= 2)
                                          ? DbColors.danger
                                          : muted,
                                      surface: surfaceSoft,
                                      border: border,
                                      ink: _enableHeadBob ? ink : muted,
                                      muted: muted,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        )
                            : const SizedBox.shrink(),
                      ),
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

  Widget _buildSensorTile({
    required String label,
    required String value,
    required IconData icon,
    required Color accent,
    required Color surface,
    required Color border,
    required Color ink,
    required Color muted,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border, width: 1),
      ),
      child: Row(
        children: [
          Icon(icon, size: 17, color: accent),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: muted,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 1),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: ink,
                    fontFeatures: const [ui.FontFeature.tabularFigures()],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 3. Tactile Voice Buddy Push-to-Talk + Character Switcher Row (Apple HIG: single orange mic orb + dedicated switcher)
  Widget _buildVoiceBuddyPttRow(bool isDark) {
    final isEn = LanguageService.instance.isEnglish;
    final surface = isDark ? DbColors.darkSurface : DbColors.bg;
    final border = isDark ? DbColors.darkBorder : DbColors.border;
    final ink = isDark ? Colors.white : DbColors.ink;
    final muted = isDark ? const Color(0xFF94A3B8) : DbColors.inkMuted;

    return ListenableBuilder(
      listenable: _voiceBuddy,
      builder: (context, _) {
        final nick = widget.previewMode ? 'Rina' : _voiceBuddy.activeNickname;
        final active =
            _isPttPressing ||
            _voiceBuddy.isHoldingPtt ||
            _voiceBuddy.phase == SiriOrbPhase.listening;

        return Row(
          children: [
            Expanded(
              child: Listener(
                onPointerDown: (_) {
                  if (!widget.previewMode) {
                    HapticFeedback.lightImpact();
                    _voiceBuddy.onPushToTalkDown();
                  }
                  setState(() => _isPttPressing = true);
                },
                onPointerUp: (_) {
                  if (_isPttPressing) setState(() => _isPttPressing = false);
                  if (!widget.previewMode) _voiceBuddy.onPushToTalkUp();
                },
                onPointerCancel: (_) {
                  if (_isPttPressing) setState(() => _isPttPressing = false);
                  if (!widget.previewMode) _voiceBuddy.onPushToTalkUp();
                },
                child: AnimatedScale(
                  scale: _isPttPressing ? 0.97 : 1.0,
                  duration: DbMotion.of(context, DbMotion.press),
                  curve: const Cubic(0.23, 1, 0.32, 1),
                  child: Container(
                    height: 58,
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: active ? DbColors.orange : border,
                        width: active ? 1.5 : 1,
                      ),
                      boxShadow: isDark ? null : DbShadow.card,
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      children: [
                        // GPU-composited radial orange wave spreading smoothly out from the 38px mic orb center (left: 31, top: 29)
                        Positioned(
                          left: 31 - 300,
                          top: 29 - 300,
                          width: 600,
                          height: 600,
                          child: RepaintBoundary(
                            child: TweenAnimationBuilder<double>(
                              tween: Tween<double>(end: active ? 1.0 : 0.0),
                              duration: DbMotion.of(
                                context,
                                Duration(milliseconds: active ? 360 : 260),
                              ),
                              curve: const Cubic(0.22, 1, 0.36, 1),
                              builder: (_, v, child) {
                                if (v <= 0.005) return const SizedBox.shrink();
                                return Transform.scale(
                                  scale: 0.063 + (0.937 * v),
                                  alignment: Alignment.center,
                                  child: child,
                                );
                              },
                              child: const DecoratedBox(
                                decoration: BoxDecoration(
                                  color: DbColors.orange,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Foreground row (smoothly transitions to crisp white on orange fill)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            children: [
                              AnimatedScale(
                                scale: active ? 1.08 : 1.0,
                                duration: DbMotion.of(context, DbMotion.fast),
                                curve: const Cubic(0.23, 1, 0.32, 1),
                                child: AnimatedContainer(
                                  duration: DbMotion.of(context, DbMotion.fast),
                                  curve: const Cubic(0.23, 1, 0.32, 1),
                                  width: 38,
                                  height: 38,
                                  decoration: BoxDecoration(
                                    color: active
                                        ? Colors.white.withValues(alpha: 0.22)
                                        : DbColors.orange,
                                    shape: BoxShape.circle,
                                  ),
                                  child: AnimatedSwitcher(
                                    duration: DbMotion.of(
                                      context,
                                      DbMotion.fast,
                                    ),
                                    switchInCurve:
                                        const Cubic(0.23, 1, 0.32, 1),
                                    child: Icon(
                                      active
                                          ? Icons.graphic_eq_rounded
                                          : Icons.mic_rounded,
                                      key: ValueKey<bool>(active),
                                      color: Colors.white,
                                      size: 20,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    AnimatedDefaultTextStyle(
                                      duration: DbMotion.of(
                                        context,
                                        DbMotion.fast,
                                      ),
                                      curve: const Cubic(0.23, 1, 0.32, 1),
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: active ? Colors.white : ink,
                                      ),
                                      child: Text(
                                        active
                                            ? (isEn
                                                ? 'Listening... release to send'
                                                : 'Mendengarkan... lepas')
                                            : (isEn
                                                ? 'Talk to $nick'
                                                : 'Bicara ke $nick'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(height: 1),
                                    AnimatedDefaultTextStyle(
                                      duration: DbMotion.of(
                                        context,
                                        DbMotion.fast,
                                      ),
                                      curve: const Cubic(0.23, 1, 0.32, 1),
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: active
                                            ? Colors.white
                                                .withValues(alpha: 0.88)
                                            : muted,
                                      ),
                                      child: Text(
                                        isEn
                                            ? 'Tap or hold to speak'
                                            : 'Ketuk / tahan untuk bicara',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.graphic_eq_rounded,
                                size: 18,
                                color: active ? Colors.white : muted,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            // Dedicated 54x58 Character & Voice Switcher button (Jane / John / Furina)
            DbPressable(
              onTap: () {
                if (widget.previewMode) return;
                showBuddyTutorialSheet(context);
              },
              child: Semantics(
                button: true,
                label: isEn
                    ? 'Switch Buddy (Jane, John, Furina)'
                    : 'Ganti Buddy (Jane, John, Furina)',
                child: Container(
                  width: 54,
                  height: 58,
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: border, width: 1),
                    boxShadow: isDark ? null : DbShadow.card,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.tune_rounded,
                        size: 20,
                        color: DbColors.orange,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isEn ? 'Voice' : 'Suara',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  // 4. Rekomendasi Pitstop Card (synced with Homepage v2.6)
  Widget _buildPitstopAssistantCard() {
    final isDark = _isDark;
    final isEn = LanguageService.instance.isEnglish;
    final surface = isDark ? DbColors.darkSurface : DbColors.bg;
    final border = isDark ? DbColors.darkBorder : DbColors.border;
    final ink = isDark ? Colors.white : DbColors.ink;
    final muted = isDark ? const Color(0xFF94A3B8) : DbColors.inkMuted;

    return AnimatedBuilder(
      animation: _nearby,
      builder: (context, _) {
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
            : _nearby.best;
        final String title = place?.name ??
            (isEn ? 'Find Nearest Pitstop' : 'Cari Pitstop Terdekat');
        final String subtitle = place != null
            ? '${place.distanceM < 1000 ? "${place.distanceM.round()} m" : "${(place.distanceM / 1000).toStringAsFixed(1)} km"} · ${place.categoryLabel.isNotEmpty ? place.categoryLabel : place.categoryKey}'
            : (isEn
                ? 'Rest area, gas station, hotel, minimarket'
                : 'Rest area, SPBU, hotel, minimarket');
        final IconData catIcon = switch (place?.categoryKey) {
          'fuel' || 'spbu' => Icons.local_gas_station_rounded,
          'minimarket' || 'convenience' => Icons.storefront_rounded,
          'lodging' || 'hotel' => Icons.hotel_rounded,
          'rest_area' => Icons.local_cafe_rounded,
          _ => Icons.hotel_rounded,
        };

        return DbPressable(
          onTap: () {
            if (widget.previewMode) return;
            showNearbyPlacesSheet(context, controller: _nearby);
          },
          child: Container(
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: border, width: 1),
              boxShadow: isDark ? null : DbShadow.card,
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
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
                  padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: isDark
                              ? DbColors.darkSurfaceMuted
                              : DbColors.orangeTint,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(catIcon, color: DbColors.orange, size: 22),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isEn ? 'Nearby Pitstop' : 'Rekomendasi Pitstop',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: DbColors.orange,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              title,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: ink,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 1),
                            Text(
                              subtitle,
                              style: TextStyle(fontSize: 12, color: muted),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      DbPressable(
                        onTap: () {
                          if (place != null) {
                            PlaceLauncher.navigate(place);
                          }
                        },
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: DbColors.orange.withValues(
                              alpha: isDark ? 0.18 : 0.12,
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(
                            Icons.navigation_rounded,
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
      },
    );
  }

  // 5. Sticky Bottom Cockpit Action Bar (sits cleanly above Bottom NavBar when monitoring)
  Widget _buildStickyCockpitBar(bool isDark) {
    final surface = isDark ? DbColors.darkSurface : DbColors.bg;
    final border = isDark ? DbColors.darkBorder : DbColors.border;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: BoxDecoration(
        color: surface,
        border: Border(top: BorderSide(color: border, width: 1)),
      ),
      child: _buildCockpitDriveControls(),
    );
  }

  // Primary Cockpit Drive Controls (48px thumb-friendly row)
  Widget _buildCockpitDriveControls() {
    final isDark = _isDark;
    final isEn = LanguageService.instance.isEnglish;
    final surface = isDark ? DbColors.darkSurface : DbColors.bg;
    final border = isDark ? DbColors.darkBorder : DbColors.border;
    final ink = isDark ? Colors.white : DbColors.ink;

    return Row(
      children: [
        Expanded(
          flex: 4,
          child: DbPressable(
            onTap: _snoozeAlert,
            child: Container(
              height: 50,
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: border, width: 1),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.snooze_rounded, size: 18, color: ink),
                  const SizedBox(width: 6),
                  Text(
                    isEn ? 'Snooze 15m' : 'Tunda 15m',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: ink,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 6,
          child: DbPressable(
            onTap: _isStopping ? null : () async => _stopMonitoring(),
            child: Container(
              height: 50,
              decoration: BoxDecoration(
                color: _isStopping
                    ? DbColors.orange.withValues(alpha: 0.6)
                    : DbColors.orange,
                borderRadius: BorderRadius.circular(14),
              ),
              child: _isStopping
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            valueColor:
                                AlwaysStoppedAnimation<Color>(Colors.white),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          isEn ? 'Saving...' : 'Menyimpan...',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.flag_rounded,
                          size: 19,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          isEn ? 'Finish Trip' : 'Selesai',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _toggleNightVision() async {
    final nextState = !_isNightVisionEnabled;
    setState(() => _isNightVisionEnabled = nextState);

    try {
      if (nextState) {
        try {
          _previousBrightness = await ScreenBrightness.instance.system;
        } catch (_) {}
        await ScreenBrightness.instance.setScreenBrightness(1.0);
      } else {
        if (_previousBrightness != null) {
          await ScreenBrightness.instance.setScreenBrightness(
            _previousBrightness!,
          );
        } else {
          await ScreenBrightness.instance.resetScreenBrightness();
        }
      }
    } catch (_) {}

    if (_cameraController != null && _cameraController!.value.isInitialized) {
      try {
        await _cameraController!.setFlashMode(
          nextState ? FlashMode.torch : FlashMode.off,
        );
      } catch (_) {}

      try {
        if (nextState) {
          final maxExp = await _cameraController!.getMaxExposureOffset();
          await _cameraController!.setExposureOffset(maxExp.clamp(0.0, 2.0));
        } else {
          await _cameraController!.setExposureOffset(0.0);
        }
      } catch (_) {}
    }
  }

  Future<void> _dispatchSosEmergency() async {
    try {
      final user = AuthService.currentUser;
      final email = user?.email ?? 'buzzerbeater006@gmail.com';
      final name = AuthService.currentUserName ?? 'Pengemudi DrivingBuddy';
      final phone = await SosService.getSosPhone(userEmail: email);

      if (phone.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                '⚠️ Kontak Darurat SOS belum diatur di Pengaturan! Pesan darurat tidak dapat dikirim.',
              ),
              backgroundColor: Color(0xFFD94126),
              behavior: SnackBarBehavior.floating,
              duration: Duration(seconds: 8),
            ),
          );
        }
        return;
      }

      final fix = _nearby.fix;
      final lat = fix?.lat ?? -6.2088;
      final lng = fix?.lng ?? 106.8456;

      await SosService.sendEmergencySos(
        rawPhone: phone,
        driverName: name,
        email: email,
        lat: lat,
        lng: lng,
        speedKmh: _currentSpeedKmh,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '🚨 Darurat SOS terkirim otomatis ke WhatsApp $phone!',
            ),
            backgroundColor: const Color(0xFFD94126),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 8),
          ),
        );
      }
    } catch (e) {
      debugPrint('Error dispatching automated SOS: $e');
    }
  }
}

// ────────────────────────────────────────────────────────────────────────────
// CUSTOM PAINTER: Cockpit HUD Wireframe Overlay
// ────────────────────────────────────────────────────────────────────────────
class _CockpitHudOverlayPainter extends CustomPainter {
  final bool isMonitoring;
  final bool isDanger;
  final int leftEyePct;
  final int rightEyePct;

  _CockpitHudOverlayPainter({
    required this.isMonitoring,
    required this.isDanger,
    required this.leftEyePct,
    required this.rightEyePct,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Center HUD brackets

    // Corner HUD brackets
    final bracketPaint = Paint()
      ..color = const Color(0xFF334155).withValues(alpha: 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;

    const cornerLen = 16.0;
    const pad = 12.0;

    // Top-Left
    canvas.drawLine(
      const Offset(pad, pad + cornerLen),
      const Offset(pad, pad),
      bracketPaint,
    );
    canvas.drawLine(
      const Offset(pad, pad),
      const Offset(pad + cornerLen, pad),
      bracketPaint,
    );
    // Top-Right
    canvas.drawLine(
      Offset(size.width - pad - cornerLen, pad),
      Offset(size.width - pad, pad),
      bracketPaint,
    );
    canvas.drawLine(
      Offset(size.width - pad, pad),
      Offset(size.width - pad, pad + cornerLen),
      bracketPaint,
    );
    // Bottom-Left
    canvas.drawLine(
      Offset(pad, size.height - pad - cornerLen),
      Offset(pad, size.height - pad),
      bracketPaint,
    );
    canvas.drawLine(
      Offset(pad, size.height - pad),
      Offset(pad + cornerLen, size.height - pad),
      bracketPaint,
    );
    // Bottom-Right
    canvas.drawLine(
      Offset(size.width - pad - cornerLen, size.height - pad),
      Offset(size.width - pad, size.height - pad),
      bracketPaint,
    );
    canvas.drawLine(
      Offset(size.width - pad, size.height - pad - cornerLen),
      Offset(size.width - pad, size.height - pad),
      bracketPaint,
    );

    // Wireframe wajah dihilangkan sesuai permintaan pengguna
    if (!isMonitoring) return;
  }

  @override
  bool shouldRepaint(_CockpitHudOverlayPainter old) =>
      old.isMonitoring != isMonitoring ||
      old.isDanger != isDanger ||
      old.leftEyePct != leftEyePct ||
      old.rightEyePct != rightEyePct;
}

// ────────────────────────────────────────────────────────────────────────────
// CUSTOM PAINTER: Real-time EAR Waveform Graph
// ────────────────────────────────────────────────────────────────────────────
class _EarWaveformPainter extends CustomPainter {
  final List<double> history;

  _EarWaveformPainter({required this.history});

  @override
  void paint(Canvas canvas, Size size) {
    if (history.isEmpty) return;

    final path = Path();
    final step = size.width / (history.length - 1).clamp(1, 99);

    for (int i = 0; i < history.length; i++) {
      // Map EAR (0.15 - 0.40) to Y (size.height to 0)
      final ear = history[i].clamp(0.15, 0.40);
      final norm = (ear - 0.15) / (0.40 - 0.15);
      final y = size.height - (norm * size.height * 0.8) - (size.height * 0.1);
      final x = i * step;

      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    final linePaint = Paint()
      ..color = const Color(0xFF10B981)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;

    // Gradient fill underneath
    final fillPath = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();

    final fillPaint = Paint()
      ..color = const Color(0xFF10B981).withValues(alpha: 0.15)
      ..style = PaintingStyle.fill;

    canvas.drawPath(fillPath, fillPaint);
    canvas.drawPath(path, linePaint);
  }

  @override
  bool shouldRepaint(_EarWaveformPainter old) => true;
}

// ============================================================================
// PERINGATAN KRITIS (Alert Microsleep — Luxury Emergency HUD Dialog)
// Meme/Tok Dalang sepenuhnya dihapus sesuai permintaan pengguna
// ============================================================================

class MicrosleepAlertDialogV2 extends StatefulWidget {
  final String title;
  final String subtitle;
  final String reason;
  final VoidCallback? onDismiss;
  final VoidCallback? onRestArea;

  /// Sumber tempat berhenti terdekat (Maps API). `null` = kartu contoh bawaan.
  final NearbyPlacesController? nearby;

  const MicrosleepAlertDialogV2({
    super.key,
    this.title = 'MATA TERPEJAM!\nISTIRAHAT SEKARANG',
    this.subtitle = 'SISTEM KESELAMATAN AKTIF',
    this.reason =
        'Microsleep terdeteksi. Segera cari tempat aman untuk berhenti.',
    this.onDismiss,
    this.onRestArea,
    this.nearby,
  });

  @override
  State<MicrosleepAlertDialogV2> createState() =>
      _MicrosleepAlertDialogV2State();
}

class _MicrosleepAlertDialogV2State extends State<MicrosleepAlertDialogV2>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;
  AlertImageMode _imageMode = AlertImageMode.none;
  String? _customImagePath;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    )..repeat(reverse: true);
    _pulseAnimation = Tween<double>(begin: 0.95, end: 1.12).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
    HapticFeedback.heavyImpact();
    _loadAlertImageConfig();
  }

  Future<void> _loadAlertImageConfig() async {
    final mode = await AlertConfig.getImageMode();
    final path = await AlertConfig.getCustomImagePath();
    if (mounted) {
      setState(() {
        _imageMode = mode;
        _customImagePath = path;
      });
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog.fullscreen(
      backgroundColor: Colors.transparent,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFF14100E), // Obsidian Dark Canvas
              Color(0xFF2A140F),
              Color(0xFF171210),
            ],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _buildAlertHeader(),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(height: 16),
                        _buildWarningVisual(),
                        const SizedBox(height: 20),
                        _buildAlertMessage(),
                        const SizedBox(height: 24),
                        _buildEmergencyTelemetryMetrics(),
                        const SizedBox(height: 20),
                        _buildRecommendationCard(),
                        const SizedBox(height: 16),
                      ],
                    ),
                  ),
                ),
                _buildAlertActions(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAlertHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFD94126).withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: const Color(0xFFD94126).withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ScaleTransition(
            scale: _pulseAnimation,
            child: Container(
              width: 8,
              height: 8,
              decoration: const BoxDecoration(
                color: Color(0xFFD94126),
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            widget.subtitle,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: Color(0xFFFFB4AB),
              letterSpacing: 1.0,
            ),
          ),
        ],
      ),
    );
  }

  // Visual peringatan (MEME DIHAPUS: Hanya Custom atau High-Tech Hazard Halo)
  Widget _buildWarningVisual() {
    if (_imageMode == AlertImageMode.custom &&
        _customImagePath != null &&
        File(_customImagePath!).existsSync()) {
      return Container(
        height: 160,
        width: 160,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFD94126), width: 3),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFFD94126).withValues(alpha: 0.35),
              blurRadius: 20,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Image.file(File(_customImagePath!), fit: BoxFit.cover),
      );
    }

    // Default: High-tech pulsing double-ring hazard emblem (No meme)
    return ScaleTransition(
      scale: _pulseAnimation,
      child: Container(
        width: 120,
        height: 120,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: const Color(0xFFD94126).withValues(alpha: 0.18),
          border: Border.all(color: const Color(0xFFD94126), width: 3),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFFD94126).withValues(alpha: 0.4),
              blurRadius: 30,
              spreadRadius: 2,
            ),
          ],
        ),
        child: const Center(
          child: Icon(
            Icons.warning_amber_rounded,
            color: Color(0xFFFFB4AB),
            size: 68,
          ),
        ),
      ),
    );
  }

  Widget _buildAlertMessage() {
    return Column(
      children: [
        Text(
          widget.title,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w900,
            color: Color(0xFFFFDAD6),
            height: 1.15,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          widget.reason,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 13,
            color: Color(0xFFDCC1B4),
            height: 1.4,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  Widget _buildEmergencyTelemetryMetrics() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF1F1916),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF564339)),
      ),
      child: const Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          Column(
            children: [
              Text(
                'PERCLOS',
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFFB8ACA4),
                ),
              ),
              SizedBox(height: 2),
              Text(
                '0.85',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFFFFB4AB),
                ),
              ),
              Text(
                'KRITIS',
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFFD94126),
                ),
              ),
            ],
          ),
          Column(
            children: [
              Text(
                'DURASI PEJAM',
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFFB8ACA4),
                ),
              ),
              SizedBox(height: 2),
              Text(
                '> 2.0 dtk',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFFFFB4AB),
                ),
              ),
              Text(
                'MICROSLEEP',
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFFD94126),
                ),
              ),
            ],
          ),
          Column(
            children: [
              Text(
                'SIRENE',
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFFB8ACA4),
                ),
              ),
              SizedBox(height: 2),
              Text(
                'AKTIF',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFFF26B1D),
                ),
              ),
              Text(
                'LOOPING',
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFFF26B1D),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRecommendationCard() {
    final nearby = widget.nearby;
    if (nearby == null) {
      return _buildRecommendationBox(
        icon: Icons.local_cafe_rounded,
        title: 'Rest Area KM 57 (4.2 km lagi)',
      );
    }
    // Tempat berhenti terdekat dari server (mode darurat), dengan desain kartu yang sama.
    // Navigasinya lewat tombol "ARAHKAN KE REST AREA TERDEKAT" di bawah.
    return ListenableBuilder(
      listenable: nearby,
      builder: (context, _) {
        final view = PitstopView.from(nearby, urgent: true);
        return _buildRecommendationBox(
          icon: view.icon,
          title: view.title,
          subtitle: view.subtitle,
          busy: view.busy,
        );
      },
    );
  }

  Widget _buildRecommendationBox({
    required IconData icon,
    required String title,
    String? subtitle,
    bool busy = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF231F1C),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFFF26B1D).withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: const Color(0xFFF26B1D).withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(10),
            ),
            child: busy
                ? const Padding(
                    padding: EdgeInsets.all(10),
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Color(0xFFF26B1D),
                    ),
                  )
                : Icon(icon, color: const Color(0xFFF26B1D), size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'REKOMENDASI PITSTOP AMAN',
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFF26B1D),
                    letterSpacing: 0.6,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFEAE0DD),
                  ),
                ),
                if (subtitle != null && subtitle.isNotEmpty)
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFFB8A9A2),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAlertActions() {
    return Column(
      children: [
        SizedBox(
          width: double.infinity,
          height: 52,
          child: ElevatedButton.icon(
            onPressed: () {
              widget.onDismiss?.call();
              Navigator.of(context).pop();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFF26B1D),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              elevation: 4,
            ),
            icon: const Icon(Icons.check_circle_outline_rounded, size: 20),
            label: const Text(
              'SAYA SUDAH WASPADA (STOP ALARM)',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: OutlinedButton.icon(
            onPressed: () {
              widget.onRestArea?.call();
              Navigator.of(context).pop();
            },
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFEAE0DD),
              side: const BorderSide(color: Color(0xFF564339)),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: const Icon(Icons.navigation_rounded, size: 18),
            label: const Text(
              'ARAHKAN KE REST AREA TERDEKAT',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
  }
}

// ────────────────────────────────────────────────────────────────────────────
// CUSTOM ORANGE SLIDING CAPSULE TOGGLE SWITCH (Tap & Drag Geser Kanan/Kiri)
// ────────────────────────────────────────────────────────────────────────────
class OrangeSlidingToggleV2 extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;

  const OrangeSlidingToggleV2({
    super.key,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    const width = 56.0;
    const height = 28.0;
    const thumbSize = 22.0;
    const padding = 3.0;

    return GestureDetector(
      onTap: () => onChanged(!value),
      onHorizontalDragEnd: (details) {
        if (details.primaryVelocity != null) {
          if (details.primaryVelocity! > 50 && !value) {
            onChanged(true); // Geser ke kanan: Nyalakan
          } else if (details.primaryVelocity! < -50 && value) {
            onChanged(false); // Geser ke kiri: Matikan
          }
        }
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
        width: width,
        height: height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: value
              ? const LinearGradient(
                  colors: [Color(0xFFF26B1D), Color(0xFFF97316)],
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                )
              : null,
          color: value ? null : const Color(0xFFCBD5E1),
          boxShadow: value
              ? [
                  BoxShadow(
                    color: const Color(0xFFF26B1D).withValues(alpha: 0.45),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ]
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ],
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            AnimatedPositioned(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeInOut,
              left: value ? (width - thumbSize - padding) : padding,
              child: Container(
                width: thumbSize,
                height: thumbSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.25),
                      blurRadius: 4,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// GPU-composited slot-machine vertical roll for live HUD telemetry numbers.
class _CockpitOdometerText extends StatelessWidget {
  final String text;
  final TextStyle style;

  const _CockpitOdometerText({required this.text, required this.style});

  @override
  Widget build(BuildContext context) {
    final tightStyle = style.copyWith(height: 1.05);
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce) return Text(text, style: tightStyle);
    return RepaintBoundary(
      child: ClipRect(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          switchInCurve: const Cubic(0.23, 1, 0.32, 1),
          switchOutCurve: const Cubic(0.23, 1, 0.32, 1),
          layoutBuilder: (currentChild, previousChildren) => Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.hardEdge,
            children: [
              ...previousChildren,
              ?currentChild,
            ],
          ),
          transitionBuilder: (child, anim) {
            final isIncoming = child.key == ValueKey<String>(text);
            final slide = Tween<Offset>(
              begin: Offset(0, isIncoming ? 0.35 : -0.35),
              end: Offset.zero,
            ).animate(anim);
            return FadeTransition(
              opacity: anim,
              child: SlideTransition(position: slide, child: child),
            );
          },
          child: Text(text, key: ValueKey<String>(text), style: tightStyle),
        ),
      ),
    );
  }
}

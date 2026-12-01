import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/thresholds.dart';
import '../../models/detection_result.dart';
import '../../services/device_control_service.dart';
import '../../services/driving_notification_service.dart';
import '../../services/language_service.dart';
import '../llm_chat/llm_chat.dart';
import '../nearby_places/data/direct_osm_places_api.dart';
import '../nearby_places/data/location_provider.dart';
import '../nearby_places/logic/nearby_controller.dart';
import '../nearby_places/logic/place_launcher.dart';
import '../nearby_places/models/nearby_place.dart';
import '../nearby_places/models/place_category.dart';
import '../spotify_island/spotify_island_controller.dart';
import 'buddy_stt_service.dart';
import 'buddy_tts_service.dart';
import 'buddy_voice_config.dart';
import 'wake_word_matcher.dart';

enum SiriOrbPhase {
  hidden,
  summon,
  idle,
  listening,
  thinking,
  searchingMusic,
  speaking,
  dismissing,
}

class VoiceBuddyController extends ChangeNotifier {
  VoiceBuddyController({
    required this.nearby,
    String Function()? sessionIdProvider,
    DetectionResult Function()? driverResultProvider,
    int Function()? tripMinutesProvider,
    this.requireFirebaseAuth = true,
    LlmChatApi? chatApi,
    BuddySttService? stt,
    BuddyTtsService? tts,
  }) : _sessionIdProvider = sessionIdProvider ?? (() => 'local-driver'),
       _driverResultProvider =
           driverResultProvider ?? (() => DetectionResult.initial),
       _tripMinutesProvider = tripMinutesProvider ?? (() => 0),
       _chatApi = chatApi ?? LlmChatApi(),
       _stt = stt ?? BuddySttService(),
       _tts = tts ?? BuddyTtsService() {
    BuddyVoiceConfig.instance.addListener(_onConfigChanged);
    _stt.inputEnergy.addListener(_syncEnergy);
    _stt.inputFrequency.addListener(_syncEnergy);
    _stt.livePartialText.addListener(_onPartialChanged);
    _tts.speechEnergy.addListener(_syncEnergy);
    _tts.speechFrequency.addListener(_syncEnergy);

    if (requireFirebaseAuth) {
      try {
        _authSub = FirebaseAuth.instance.authStateChanges().listen((user) {
          if (user == null || !user.emailVerified) {
            _insideAuthenticatedApp = false;
            unawaited(_forceSilenceOnAuthExit());
          }
        });
      } catch (_) {}
    }
  }

  static const String _prefEnabledKey = 'buddy_voice_enabled';
  static const Duration _dismissAnimDuration = Duration(milliseconds: 280);

  final NearbyPlacesController nearby;
  String Function() _sessionIdProvider;
  DetectionResult Function() _driverResultProvider;
  int Function() _tripMinutesProvider;
  final bool requireFirebaseAuth;

  final LlmChatApi _chatApi;
  final BuddySttService _stt;
  final BuddyTtsService _tts;
  final DirectOsmPlacesApi _directPlaces = DirectOsmPlacesApi();
  final GeolocatorLocationProvider _fallbackGps = GeolocatorLocationProvider();
  StreamSubscription<User?>? _authSub;

  bool _enabled = false;
  bool _insideAuthenticatedApp = false;
  bool _appInForeground = true;
  bool _emergencyMuted = false;
  bool _busyTurn = false;
  bool _holdingPtt = false;
  bool _followUpListening = false;
  bool _drowsyReminderActive = false;
  bool _isDrivingActive = false;
  int _turnId = 0;
  DateTime _pttDownAt = DateTime.fromMillisecondsSinceEpoch(0);

  SiriOrbPhase _phase = SiriOrbPhase.hidden;
  String _transcriptText = '';
  String _replyText = '';
  final ValueNotifier<double> _orbEnergyNotifier = ValueNotifier<double>(0.0);
  final ValueNotifier<double> _orbFrequencyNotifier = ValueNotifier<double>(0.45);
  DateTime _lastDrowsySpeech = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _dismissTimer;
  Timer? _resumeAfterCallTimer;
  Timer? _watchdog;
  DateTime _lastTurnEnd = DateTime.fromMillisecondsSinceEpoch(0);

  static const Duration _echoGuard = Duration(milliseconds: 1200);
  static const Duration _turnWatchdog = Duration(seconds: 90);
  static const Duration _initialWakeSilenceTimeout = Duration(milliseconds: 3200);
  static const Duration _followUpSilenceTimeout = Duration(milliseconds: 4200);
  static const int _maxFollowUpTurns = 12;

  bool get isEnabled => _enabled;
  bool get isHoldingPtt => _holdingPtt;
  bool get isFollowUpListening => _followUpListening;
  bool get isDrowsyReminderActive => _drowsyReminderActive;
  SiriOrbPhase get phase => _phase;
  bool get isSheetVisible => _phase != SiriOrbPhase.hidden;
  String get transcriptText => _transcriptText;
  String get replyText => _replyText;
  double get orbEnergy => _orbEnergyNotifier.value;
  double get orbFrequency => _orbFrequencyNotifier.value;
  ValueListenable<double> get orbEnergyListenable => _orbEnergyNotifier;
  ValueListenable<double> get orbFrequencyListenable => _orbFrequencyNotifier;
  String get activeNickname => BuddyVoiceConfig.instance.activeNickname;
  BuddyVoiceProfile get voiceProfile => BuddyVoiceConfig.instance.profile;

  bool get _isAllowedInCurrentScreen {
    if (!_insideAuthenticatedApp || !_appInForeground) return false;
    if (!requireFirebaseAuth) return true;
    try {
      final u = FirebaseAuth.instance.currentUser;
      return u != null && u.emailVerified;
    } catch (_) {
      return _insideAuthenticatedApp;
    }
  }

  void setEcoMode(bool enabled) {
    _stt.setEcoMode(enabled);
  }

  Future<void> setInsideAuthenticatedApp(bool inside) async {
    if (_insideAuthenticatedApp == inside) return;
    _insideAuthenticatedApp = inside;
    if (!inside) {
      await _forceSilenceOnAuthExit();
    } else if (_enabled && _appInForeground && !_emergencyMuted && !_busyTurn) {
      await _resumePassiveWakeWatch();
    }
  }

  Future<void> _forceSilenceOnAuthExit() async {
    _turnId++;
    _dismissTimer?.cancel();
    _resumeAfterCallTimer?.cancel();
    _holdingPtt = false;
    _followUpListening = false;
    _drowsyReminderActive = false;
    _busyTurn = false;
    _stt.finishActiveCaptureNow();
    await _stt.pauseWakeWordWatch();
    await _tts.stop();
    if (_phase != SiriOrbPhase.hidden) {
      _phase = SiriOrbPhase.hidden;
      notifyListeners();
    }
  }

  void bindDrivingTelemetry({
    required String Function() sessionIdProvider,
    required DetectionResult Function() driverResultProvider,
    required int Function() tripMinutesProvider,
  }) {
    _sessionIdProvider = sessionIdProvider;
    _driverResultProvider = driverResultProvider;
    _tripMinutesProvider = tripMinutesProvider;
  }

  /// Menangani keluar aplikasi (Home, Screenshot, pindah ke Maps/Spotify, layar kunci, atau panggilan masuk):
  /// - Langsung sembunyikan Orb ke mode idle tanpa pernah salah memutar suara "Furina capek"!
  /// - Bersihkan cache gambar di memori agar RAM saat berjalan di latar belakang sangat hemat.
  /// - Otomatis kembali siaga ~1.8 detik sesudah kembali ke dalam aplikasi (dan telepon sudah selesai).
  void handleAppLifecycle(AppLifecycleState state, {bool isDriving = false}) {
    _isDrivingActive = isDriving;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _appInForeground = false;
      _resumeAfterCallTimer?.cancel();
      _turnId++;
      _dismissTimer?.cancel();
      _holdingPtt = false;
      _followUpListening = false;
      _drowsyReminderActive = false;
      _busyTurn = false;
      _stt.finishActiveCaptureNow();
      _stt.setAppBackgrounded(true, keepActiveInDrive: false);
      unawaited(_stt.pauseWakeWordWatch());
      unawaited(_tts.stop());
      if (_phase != SiriOrbPhase.hidden) {
        _phase = SiriOrbPhase.hidden;
        notifyListeners();
      }
      try {
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
      } catch (_) {}
    } else if (state == AppLifecycleState.inactive) {
      // Saat user menekan tombol Screenshot / notifikasi bar / telepon masuk mendadak:
      // bila Orb sedang terbuka, batalkan giliran dengan tenang agar socket putus tidak dianggap "capek"
      if (_phase != SiriOrbPhase.hidden) {
        _turnId++;
        _dismissTimer?.cancel();
        _holdingPtt = false;
        _followUpListening = false;
        _drowsyReminderActive = false;
        _busyTurn = false;
        _stt.finishActiveCaptureNow();
        unawaited(_tts.stop());
        _phase = SiriOrbPhase.hidden;
        notifyListeners();
      }
    } else if (state == AppLifecycleState.resumed) {
      _appInForeground = true;
      _stt.setAppBackgrounded(false, keepActiveInDrive: isDriving);
      _resumeAfterCallTimer?.cancel();
      _resumeAfterCallTimer = Timer(const Duration(milliseconds: 1800), () async {
        if (!_enabled || !_isAllowedInCurrentScreen || _emergencyMuted || _busyTurn) {
          return;
        }
        if (await DeviceControlService.instance.isInPhoneOrVoipCall()) {
          return;
        }
        await _resumePassiveWakeWatch();
      });
    }
  }

  Future<void> init({bool insideMainApp = false}) async {
    _insideAuthenticatedApp = insideMainApp;
    await BuddyVoiceConfig.instance.load();
    await SpotifyIslandController.instance.init();
    // Hangatkan audio engine & koneksi HTTP server di latar belakang agar panggilan pertama langsung responsif!
    unawaited(_tts.warmUp());
    unawaited(_chatApi.warmUpConnection());
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedEnabled = prefs.getBool(_prefEnabledKey) ?? false;
      if (savedEnabled) {
        final granted = kIsWeb || (await Permission.microphone.status).isGranted;
        if (granted) {
          _enabled = true;
          notifyListeners();
          if (_isAllowedInCurrentScreen) {
            await _resumePassiveWakeWatch();
          }
        }
      }
    } catch (_) {}
  }

  void _onConfigChanged() {
    notifyListeners();
    if (_enabled && _isAllowedInCurrentScreen && !_busyTurn && !_emergencyMuted) {
      unawaited(_resumePassiveWakeWatch());
    }
  }

  void _syncEnergy() {
    double e = 0.0;
    double f = _orbFrequencyNotifier.value;
    if (_phase == SiriOrbPhase.speaking) {
      e = _tts.speechEnergy.value;
      f = _tts.speechFrequency.value;
    } else if (_phase == SiriOrbPhase.listening) {
      e = _stt.inputEnergy.value;
      f = _stt.inputFrequency.value;
    }
    if ((e - _orbEnergyNotifier.value).abs() > 0.015) {
      _orbEnergyNotifier.value = e;
    }
    if ((f - _orbFrequencyNotifier.value).abs() > 0.02) {
      _orbFrequencyNotifier.value = f;
    }
  }

  void _onPartialChanged() {
    if (_phase == SiriOrbPhase.listening) {
      final partial = _stt.livePartialText.value.trim();
      if (partial.isNotEmpty && partial != _transcriptText) {
        _transcriptText = partial;
        notifyListeners();
      }
    }
  }

  Future<bool> setEnabled(bool wantEnabled) async {
    if (wantEnabled) {
      final granted = await _stt.ensureMicPermission();
      if (!granted) {
        _enabled = false;
        _saveEnabledPref(false);
        notifyListeners();
        return false;
      }
      _enabled = true;
      _saveEnabledPref(true);
      notifyListeners();
      if (_isAllowedInCurrentScreen && !_emergencyMuted) {
        await _resumePassiveWakeWatch();
      }
      return true;
    } else {
      _turnId++;
      _enabled = false;
      _holdingPtt = false;
      _followUpListening = false;
      _drowsyReminderActive = false;
      _saveEnabledPref(false);
      _dismissTimer?.cancel();
      await _stt.pauseWakeWordWatch();
      await _tts.stop();
      _phase = SiriOrbPhase.hidden;
      _transcriptText = '';
      _replyText = '';
      _busyTurn = false;
      notifyListeners();
      return false;
    }
  }

  void _saveEnabledPref(bool val) {
    SharedPreferences.getInstance().then((prefs) {
      prefs.setBool(_prefEnabledKey, val);
    }).catchError((_) {});
  }

  /// Saat Sirine Darurat Microsleep berbunyi:
  /// 1. Musik Spotify langsung di-pause paksa demi keselamatan pengemudi!
  /// 2. Asisten suara langsung membisu agar sirine darurat terdengar 100%.
  void setEmergencyAlertActive(bool active) {
    if (_emergencyMuted == active) return;
    _emergencyMuted = active;
    if (active) {
      _turnId++;
      _dismissTimer?.cancel();
      _holdingPtt = false;
      _followUpListening = false;
      _drowsyReminderActive = false;
      _stt.finishActiveCaptureNow();
      unawaited(_tts.stop());
      unawaited(_stt.pauseWakeWordWatch());
      unawaited(SpotifyIslandController.instance.pauseForEmergencyAlarm());
      if (_phase != SiriOrbPhase.hidden) {
        _phase = SiriOrbPhase.hidden;
        _busyTurn = false;
        notifyListeners();
      }
    } else {
      unawaited(DeviceControlService.instance.setAudioDucking(enable: false));
      if (_enabled && _isAllowedInCurrentScreen) {
        unawaited(_resumePassiveWakeWatch());
      }
    }
  }

  /// Peringatan Kantuk Halus (0ms rekaman suara lokal untuk Furina, Jane & John, tanpa teks "Silakan bicara sekarang...")
  Future<void> maybeSpeakDrowsyReminder({required int yawnCount}) async {
    if (!_enabled || !_isAllowedInCurrentScreen || _emergencyMuted || _busyTurn) {
      return;
    }
    if (await DeviceControlService.instance.isInPhoneOrVoipCall()) {
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastDrowsySpeech) < Thresholds.buddyDrowsyTtsCooldown) {
      return;
    }
    _lastDrowsySpeech = now;
    final myTurn = ++_turnId;
    _busyTurn = true;
    _drowsyReminderActive = true;
    _dismissTimer?.cancel();
    await _stt.pauseWakeWordWatch();

    final curProf = voiceProfile;
    final chosenDrowsy = _tts.pickDrowsyReminderText(
      yawnCount: yawnCount,
      profile: curProf,
    );
    _transcriptText = '';
    _replyText = chosenDrowsy;
    _setPhase(SiriOrbPhase.summon);

    if (myTurn != _turnId || !_enabled || !_isAllowedInCurrentScreen || _emergencyMuted) {
      _drowsyReminderActive = false;
      _busyTurn = false;
      return;
    }

    await _tts.speakDrowsyReminder(
      profile: curProf,
      yawnCount: yawnCount,
      chosenText: chosenDrowsy,
      onPlaybackStart: () {
        if (myTurn != _turnId) return;
        _replyText = chosenDrowsy;
        _setPhase(SiriOrbPhase.speaking);
      },
    );
    if (myTurn != _turnId) return;
    _drowsyReminderActive = false;
    _scheduleDismissAndResume();
  }

  /// Ketuk bola kaca:
  /// - TIDAK PERNAH menghilangkan Orb secara tak sengaja!
  /// - Jika asisten sedang berbicara (`speaking`), ketukan menyela pembicaraan agar pengguna bisa langsung bicara.
  /// - Jika asisten sedang mendengarkan / berpikir, hanya memicu efek kilatan cahaya kaca (*glass flare*).
  Future<void> onOrbTapped() async {
    if (!_isAllowedInCurrentScreen || _emergencyMuted) return;
    if (_phase == SiriOrbPhase.speaking && !_drowsyReminderActive) {
      _dismissTimer?.cancel();
      final myTurn = ++_turnId;
      _busyTurn = true;
      await _tts.stop();
      if (myTurn != _turnId) return;
      await _listenAndAnswerAfterWake(turnId: myTurn);
    }
  }

  Future<void> onPushToTalkDown() async {
    if (!_isAllowedInCurrentScreen || _emergencyMuted) return;
    if (await DeviceControlService.instance.isInPhoneOrVoipCall()) return;
    final granted = await _stt.ensureMicPermission();
    if (!granted) return;

    _dismissTimer?.cancel();
    _drowsyReminderActive = false;
    _pttDownAt = DateTime.now();
    _holdingPtt = true;
    notifyListeners();

    if (_phase == SiriOrbPhase.speaking) {
      await _tts.stop();
    } else if (_phase == SiriOrbPhase.listening) {
      _holdingPtt = false;
      _stt.finishActiveCaptureNow();
      notifyListeners();
      return;
    } else if (_busyTurn && _phase != SiriOrbPhase.dismissing) {
      // PTT interrupt saat AI sedang mikir/loading: batalkan giliran lama dengan aman.
      // Gunakan SATU increment saja di sini; baris myTurn = ++_turnId di bawah TIDAK akan
      // dieksekusi dua kali karena kita langsung jump ke sana.
      await _tts.stop();
      _busyTurn = false;
      // lanjut ke bawah – biarkan ++_turnId tunggal di bawah membuat giliran PTT baru
    }

    final myTurn = ++_turnId;
    _busyTurn = true;
    await _listenAndAnswerAfterWake(holdMode: true, turnId: myTurn);
  }

  void onPushToTalkUp() {
    if (!_holdingPtt) return;
    _holdingPtt = false;
    final heldMs = DateTime.now().difference(_pttDownAt).inMilliseconds;
    if (heldMs >= 420) {
      _stt.finishActiveCaptureNow();
    } else {
      _stt.releaseHoldToAutoCutoff();
    }
    notifyListeners();
  }

  Future<void> dismissSheet() async {
    _turnId++;
    _dismissTimer?.cancel();
    _holdingPtt = false;
    _followUpListening = false;
    _drowsyReminderActive = false;
    _busyTurn = false;
    _stt.finishActiveCaptureNow();
    await _tts.stop();
    // Pastikan musik di-unmute saat orb tutup
    unawaited(SpotifyIslandController.instance.setBuddySpeechDucking(false));
    if (_phase != SiriOrbPhase.hidden) {
      _setPhase(SiriOrbPhase.dismissing);
      await Future<void>.delayed(_dismissAnimDuration);
      if (_phase == SiriOrbPhase.dismissing) {
        _setPhase(SiriOrbPhase.hidden);
      }
    }
    if (_enabled && _isAllowedInCurrentScreen && !_emergencyMuted) {
      await _resumePassiveWakeWatch();
    }
  }

  bool _isWakeMatchCandidate(String candidate) {
    final m = WakeWordMatcher.match(
      candidate,
      profile: voiceProfile,
      activeNickname: activeNickname,
    );
    return m.kind == WakeMatchKind.wakeOnly ||
        m.kind == WakeMatchKind.commandWithWake;
  }

  Future<void> _resumePassiveWakeWatch() async {
    if (!_enabled || !_isAllowedInCurrentScreen || _emergencyMuted || _busyTurn) {
      return;
    }
    await _stt.startWakeWordWatch(
      onUtterance: _handlePassiveUtterance,
      isWakeCandidate: _isWakeMatchCandidate,
    );
  }

  Future<void> _handlePassiveUtterance(String transcript) async {
    if (!_enabled || !_isAllowedInCurrentScreen || _emergencyMuted || _busyTurn) {
      return;
    }
    if (await DeviceControlService.instance.isInPhoneOrVoipCall()) {
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastTurnEnd) < _echoGuard) {
      await _resumePassiveWakeWatch();
      return;
    }

    final match = WakeWordMatcher.match(
      transcript,
      profile: voiceProfile,
      activeNickname: activeNickname,
    );
    if (match.kind == WakeMatchKind.none) {
      await _resumePassiveWakeWatch();
      return;
    }
    if (match.kind == WakeMatchKind.cancel) {
      if (_phase != SiriOrbPhase.hidden) {
        await dismissSheet();
      } else {
        await _resumePassiveWakeWatch();
      }
      return;
    }

    final myTurn = ++_turnId;
    _busyTurn = true;
    _drowsyReminderActive = false;
    _dismissTimer?.cancel();

    // 1. MUTE SEKETIKA: Hentikan/mute suara musik langsung di milidetik pertama wake word valid!
    // Tidak menunggu jeda apa pun agar intro lagu berikutnya / speaker HP langsung sunyi.
    final spotifyCtrl = SpotifyIslandController.instance;
    if (spotifyCtrl.isVisible && (spotifyCtrl.isPlaying || spotifyCtrl.isBuffering)) {
      unawaited(spotifyCtrl.setBuddySpeechDucking(true, fullMute: true));
    }

    // 2. MUNCULKAN ORB SEKETIKA: Tampilkan animasi orb Siri/Jane seketika di layar!
    _transcriptText = transcript;
    _replyText = '';
    _setPhase(SiriOrbPhase.summon);

    await _stt.pauseWakeWordWatch();

    final remAlpha = match.remainingCommand.replaceAll(RegExp(r'[^a-zA-Z0-9\s]'), ' ').trim();
    final isFillerRemainder = match.kind == WakeMatchKind.commandWithWake &&
        (remAlpha.replaceAll(' ', '').length <= 2 ||
            RegExp(
              r'^(?:uh+|um+|hm+|er+m*|ah+|eh+|oh+|huh+|yo|hey|hei|hi|j)(?:\s+(?:uh+|um+|hm+|er+m*|ah+|eh+|oh+|huh+|yo|hey|hei|hi|j))*$',
              caseSensitive: false,
            ).hasMatch(remAlpha));

    if (match.kind == WakeMatchKind.wakeOnly || isFillerRemainder) {
      final chosenAck = _tts.pickWakeAckText(voiceProfile);
      _replyText = chosenAck;
      notifyListeners();
      if (myTurn != _turnId) return;
      if (!_enabled || !_isAllowedInCurrentScreen || _emergencyMuted) {
        _busyTurn = false;
        return;
      }
      await _tts.speakWakeAck(
        voiceProfile,
        chosenText: chosenAck,
        onPlaybackStart: () {
          if (myTurn != _turnId) return;
          _replyText = chosenAck;
          _setPhase(SiriOrbPhase.speaking);
        },
      );
      if (myTurn != _turnId) return;
      if (!_enabled || !_isAllowedInCurrentScreen || _emergencyMuted) {
        _busyTurn = false;
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 220));
      if (myTurn != _turnId) return;
      await _listenAndAnswerAfterWake(turnId: myTurn);
      return;
    }

    _transcriptText = match.remainingCommand;
    _replyText = '';
    notifyListeners();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    if (myTurn != _turnId) return;
    await _processCommandWithLlm(match.remainingCommand, turnId: myTurn);
  }

  Future<void> _listenAndAnswerAfterWake({
    bool holdMode = false,
    bool isFollowUp = false,
    int followUpDepth = 0,
    int? turnId,
  }) async {
    final myTurn = turnId ?? _turnId;
    if (myTurn != _turnId) return;
    if (!_isAllowedInCurrentScreen || _emergencyMuted) {
      _followUpListening = false;
      _busyTurn = false;
      return;
    }
    if (await DeviceControlService.instance.isInPhoneOrVoipCall()) {
      await dismissSheet();
      return;
    }

    final isEn = LanguageService.instance.isEnglish;
    _followUpListening = isFollowUp;
    _drowsyReminderActive = false;
    if (!isFollowUp) {
      _transcriptText = isEn ? 'Listening...' : 'Mendengarkan...';
      _replyText = '';
    }
    _setPhase(SiriOrbPhase.listening);

    // Mute penuh musik saat mikrofon aktif dan await sebelum STT mulai agar tidak ada audio bocor ke mic
    final spotifyCtrlListen = SpotifyIslandController.instance;
    final wasMusicPlaying = spotifyCtrlListen.isPlaying;
    if (wasMusicPlaying) {
      await spotifyCtrlListen.setBuddySpeechDucking(true, fullMute: true);
    }

    final query = await _stt.captureAndTranscribeCommand(
      buddyNameHint: activeNickname,
      holdMode: holdMode,
      initialSilenceTimeout:
          isFollowUp ? _followUpSilenceTimeout : _initialWakeSilenceTimeout,
    );

    // Pulihkan volume musik segera setelah selesai mendengarkan
    if (wasMusicPlaying) {
      unawaited(spotifyCtrlListen.setBuddySpeechDucking(false));
    }
    if (myTurn != _turnId) return;

    _holdingPtt = false;
    _followUpListening = false;
    if (!_isAllowedInCurrentScreen || _emergencyMuted) {
      _busyTurn = false;
      return;
    }
    if (query.trim().isEmpty) {
      await dismissSheet();
      return;
    }

    if (WakeWordMatcher.isCancelIntent(
      query,
      profile: voiceProfile,
      activeNickname: activeNickname,
    )) {
      await dismissSheet();
      return;
    }

    final stripped = WakeWordMatcher.match(
      query,
      profile: voiceProfile,
      activeNickname: activeNickname,
    );
    if (stripped.kind == WakeMatchKind.cancel) {
      await dismissSheet();
      return;
    }
    if (stripped.kind == WakeMatchKind.wakeOnly) {
      await _listenAndAnswerAfterWake(
        isFollowUp: isFollowUp,
        followUpDepth: followUpDepth,
        turnId: myTurn,
      );
      return;
    }
    final effectiveQuery = stripped.kind == WakeMatchKind.commandWithWake
        ? stripped.remainingCommand
        : query.trim();

    // Tolak gumaman/noise pendek ("uhh", "um", "J, yo J, yo J.", "Oh Rina, Yo Rina.") agar tidak langsung masuk ke "Thinking of an answer..."
    final alphaNumOnly = effectiveQuery.replaceAll(RegExp(r'[^a-zA-Z0-9\s]'), ' ').trim();
    final aliases = WakeWordMatcher.aliasesFor(voiceProfile, activeNickname);
    final queryWords = alphaNumOnly.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    
    // Cek apakah seluruh kata hanya berupa nama buddy atau greeting/filler umum
    final isOnlyNameOrGreeting = queryWords.isNotEmpty && queryWords.every((w) =>
        aliases.contains(w) ||
        const {'oh', 'yo', 'hai', 'halo', 'oi', 'oy', 'ei', 'ey', 'hei', 'hey', 'ah', 'so', 'well', 'uh', 'um', 'hm', 'j', 'rina', 'furina', 'john', 'jane'}.contains(w));

    final isPureFillerOrNoise = alphaNumOnly.replaceAll(' ', '').length <= 2 ||
        isOnlyNameOrGreeting ||
        RegExp(
          r'^(?:uh+|um+|hm+|er+m*|ah+|eh+|oh+|huh+|yo|hey|hei|hi|j|rina|jane|john)(?:\s+(?:uh+|um+|hm+|er+m*|ah+|eh+|oh+|huh+|yo|hey|hei|hi|j|rina|jane|john))*$',
          caseSensitive: false,
        ).hasMatch(alphaNumOnly);
    if (isPureFillerOrNoise) {
      if (isOnlyNameOrGreeting || RegExp(r'\b(?:yo|hey|hei|oh|oi)\s+(?:j|rina|furina|john|jane)\b', caseSensitive: false).hasMatch(alphaNumOnly)) {
        await _listenAndAnswerAfterWake(
          isFollowUp: isFollowUp,
          followUpDepth: followUpDepth,
          turnId: myTurn,
        );
      } else {
        await dismissSheet();
      }
      return;
    }

    final signOff = WakeWordMatcher.isConversationSignOff(
      effectiveQuery,
      profile: voiceProfile,
      activeNickname: activeNickname,
    );

    _transcriptText = effectiveQuery;
    _replyText = '';
    await _processCommandWithLlm(
      effectiveQuery,
      followUpDepth: followUpDepth,
      closeAfterReply: signOff,
      turnId: myTurn,
    );
  }

  Future<void> _processCommandWithLlm(
    String userMessage, {
    int followUpDepth = 0,
    bool closeAfterReply = false,
    int? turnId,
  }) async {
    final myTurn = turnId ?? _turnId;
    if (myTurn != _turnId) return;
    if (!_isAllowedInCurrentScreen || _emergencyMuted) {
      _busyTurn = false;
      return;
    }
    _followUpListening = false;
    _drowsyReminderActive = false;
    _replyText = '';
    _setPhase(SiriOrbPhase.thinking);

    final currentProf = voiceProfile;

    // 1. Cek Perintah Suara Musik Spotify ("setelkan lagu ...", "putar lagu ...", "pause lagu", "next lagu")
    final handledSpotify = await _tryHandleSpotifyVoiceCommand(
      userMessage,
      profile: currentProf,
      turnId: myTurn,
    );
    if (handledSpotify || myTurn != _turnId) return;

    // 2. Cek Perintah Navigasi Langsung ke Google Maps ("arahkan saya ke Indomaret terdekat", "buka maps ke ...")
    if (_isNavigationRequest(userMessage)) {
      await _handleDirectMapsNavigation(
        userMessage,
        profile: currentProf,
        turnId: myTurn,
      );
      return;
    }

    final places = await _gatherRelevantPlaces(userMessage);
    if (myTurn != _turnId) return;

    final det = _driverResultProvider();
    final state = LlmDriverState.fromDetection(
      det,
      tripMinutes: _tripMinutesProvider(),
    );
    final sid = LlmChatApi.sanitizeSessionId(_sessionIdProvider());

    final isEn = LanguageService.instance.isEnglish;
    final res = await _chatApi.sendSafe(
      sessionId: sid,
      message: userMessage,
      driverState: state,
      buddyName: activeNickname,
      voiceProfile: currentProf.name,
      nearbyPlaces: places,
      includeAudio: true,
      language: isEn ? 'en' : 'id',
    );
    if (myTurn != _turnId) return;
    if (!_isAllowedInCurrentScreen || _emergencyMuted || _phase == SiriOrbPhase.hidden) {
      _busyTurn = false;
      return;
    }

    // Pisahkan error putus sinyal seluler ("SOS saja" / terowongan) vs kuota server habis!
    // rate_limited = semua LLM provider kena rate-limit sementara → bukan "capek", bukan sinyal mati!
    final isNetworkSignalLost = res.fallback &&
        (res.error == 'unreachable' || res.error == 'timeout');
    final isRateLimited = res.fallback && res.error == 'rate_limited';
    if (isRateLimited) {
      // Semua provider sedang sibuk sementara → beritahu user, lalu dismiss (jangan loop "capek")
      final isEn = LanguageService.instance.isEnglish;
      final profName = currentProf == BuddyVoiceProfile.furina
          ? 'Furina'
          : (currentProf == BuddyVoiceProfile.jane ? 'Jane' : 'John');
      final busyMsg = isEn
          ? '$profName is super busy right now..., please try again in a moment.'
          : '$profName sedang sibuk banget......, coba lagi sebentar ya';
      _replyText = busyMsg;
      notifyListeners();
      await _tts.speakReply(
        profile: currentProf,
        text: busyMsg,
        onPlaybackStart: () {
          if (myTurn != _turnId) return;
          _replyText = busyMsg;
          _setPhase(SiriOrbPhase.speaking);
        },
      );
      if (myTurn != _turnId) return;
      _scheduleDismissAndResume();
      return;
    }
    if (isNetworkSignalLost) {
      final offlineMsg = BuddyTtsService.offlineSignalTextFor(
        currentProf,
        isEnglish: isEn,
      );
      _replyText = offlineMsg;
      notifyListeners();
      await _tts.speakOfflineSignalNotice(
        currentProf,
        onPlaybackStart: () {
          if (myTurn != _turnId) return;
          _replyText = offlineMsg;
          _setPhase(SiriOrbPhase.speaking);
        },
      );
      if (myTurn != _turnId) return;
      _scheduleDismissAndResume();
      return;
    }

    // "Furina capek" hanya saat semua 4 provider RVC habis (ttsError=furina_exhausted),
    // BUKAN saat LLM rate_limited → itu sudah ditangani di atas!
    final isFurinaTired =
        res.ttsError == 'furina_exhausted' &&
        currentProf == BuddyVoiceProfile.furina;
    final displayReply = isFurinaTired
        ? BuddyTtsService.furinaTiredText
        : res.reply;

    Uint8List? inlineAudioBytes;
    if (!isFurinaTired && res.audioB64 != null && res.audioB64!.isNotEmpty) {
      try {
        inlineAudioBytes = base64Decode(res.audioB64!);
      } catch (_) {}
    }

    // Tampilkan teks jawaban tepat bersamaan saat suara mulai berbunyi (sinkron tanpa jeda membingungkan!)
    final shouldSwitchToJane = await _tts.speakReply(
      profile: currentProf,
      text: res.reply,
      isTiredFallback: isFurinaTired,
      isDrowsyDriver:
          det.status == DriverStatus.drowsy || det.status == DriverStatus.sleep,
      prefetchedAudioBytes: inlineAudioBytes,
      prefetchedAudioMime: res.audioMime,
      onPlaybackStart: () {
        if (myTurn != _turnId) return;
        _replyText = displayReply;
        _setPhase(SiriOrbPhase.speaking);
      },
    );
    if (myTurn != _turnId) return;

    if (shouldSwitchToJane || isFurinaTired) {
      await BuddyTtsService.activateJaneHandoff();
      if (isFurinaTired &&
          _isAllowedInCurrentScreen &&
          !_emergencyMuted &&
          _phase != SiriOrbPhase.hidden) {
        final isEn = LanguageService.instance.isEnglish;
        final janeFollowUp = isEn
            ? 'Hi! Jane is here with you now. Drive safely and call me anytime!'
            : 'Halo! Sekarang Jane yang temenin kamu di jalan ya. Panggil Jane kapan saja!';
        _replyText = janeFollowUp;
        notifyListeners();
        await _tts.speakReply(
          profile: BuddyVoiceProfile.jane,
          text: janeFollowUp,
          onPlaybackStart: () {
            if (myTurn != _turnId) return;
            _replyText = janeFollowUp;
            _setPhase(SiriOrbPhase.speaking);
          },
        );
        if (myTurn != _turnId) return;
      }
    }

    final isFarewell = closeAfterReply ||
        WakeWordMatcher.isConversationSignOff(
          userMessage,
          profile: voiceProfile,
          activeNickname: activeNickname,
        );

    if (isFarewell || followUpDepth >= _maxFollowUpTurns) {
      _scheduleDismissAndResume();
      return;
    }

    await Future<void>.delayed(const Duration(milliseconds: 280));
    if (myTurn != _turnId) return;
    if (!_isAllowedInCurrentScreen || _emergencyMuted || _phase == SiriOrbPhase.hidden) {
      _busyTurn = false;
      return;
    }
    await _listenAndAnswerAfterWake(
      isFollowUp: true,
      followUpDepth: followUpDepth + 1,
      turnId: myTurn,
    );
  }

  Future<bool> _tryHandleSpotifyVoiceCommand(
    String userMessage, {
    required BuddyVoiceProfile profile,
    required int turnId,
  }) async {
    final trimmedMsg = userMessage.trim();
    final low = trimmedMsg.toLowerCase();
    final spotifyCtrl = SpotifyIslandController.instance;
    final isEn = LanguageService.instance.isEnglish;

    // 1. Perintah menghentikan / menutup lagu sepenuhnya (tanpa keluar aplikasi)
    final isStopOrClose = RegExp(
      r'\b(?:hentikan|stop|matikan|matiin|tutup|udahin|sudahi)\s+(?:lagu(?:nya)?|musik(?:nya)?|spotify)\b|\b(?:lagu(?:nya)?|musik(?:nya)?)\s+(?:dihentikan|distop|dimatikan|stop\s+dulu|matiin\s+aja)\b',
      caseSensitive: false,
    ).hasMatch(low);
    if (isStopOrClose && spotifyCtrl.isVisible) {
      await spotifyCtrl.closeIsland();
      final stopMsg = isEn
          ? 'Okay, I have stopped the music for you.'
          : 'Oke, musiknya udah aku hentikan ya.';
      _replyText = stopMsg;
      notifyListeners();
      await _tts.speakReply(
        profile: profile,
        text: stopMsg,
        onPlaybackStart: () {
          if (turnId != _turnId) return;
          _replyText = stopMsg;
          _setPhase(SiriOrbPhase.speaking);
        },
      );
      if (turnId != _turnId) return true;
      _scheduleDismissAndResume();
      return true;
    }

    // 2. Perintah jeda sementara (pause)
    final isPauseCmd = RegExp(
      r'\b(?:pause|jeda)\s+(?:lagu(?:nya)?|musik(?:nya)?|dulu)?\b',
      caseSensitive: false,
    ).hasMatch(low);
    if (isPauseCmd && spotifyCtrl.isVisible) {
      await spotifyCtrl.pausePlayback();
      final pauseMsg = isEn
          ? 'Paused the song for now.'
          : 'Oke, lagunya aku jeda dulu ya.';
      _replyText = pauseMsg;
      notifyListeners();
      await _tts.speakReply(
        profile: profile,
        text: pauseMsg,
        onPlaybackStart: () {
          if (turnId != _turnId) return;
          _replyText = pauseMsg;
          _setPhase(SiriOrbPhase.speaking);
        },
      );
      if (turnId != _turnId) return true;
      _scheduleDismissAndResume();
      return true;
    }

    // 3. Perintah lanjutkan lagu (resume)
    final isResumeCmd = RegExp(
      r'\b(?:lanjutkan|lanjutin|lanjut\s+putar|play\s+lagi|nyalakan\s+lagi)\s*(?:lagu(?:nya)?|musik(?:nya)?)?\b',
      caseSensitive: false,
    ).hasMatch(low);
    if (isResumeCmd && spotifyCtrl.isVisible && !spotifyCtrl.isPlaying) {
      await dismissSheet();
      await spotifyCtrl.resumePlayback();
      return true;
    }

    // 4. Perintah lagu sebelumnya / ulangi lagu
    final isPrevCmd = RegExp(
      r'\b(?:lagu\s+sebelumnya|musik\s+sebelumnya|balik\s+ke\s+lagu\s+tadi|previous\s+song|ulang\s+lagu(?:nya)?)\b',
      caseSensitive: false,
    ).hasMatch(low);
    if (isPrevCmd && spotifyCtrl.isVisible) {
      final prevTrack = await spotifyCtrl.skipPrevious();
      if (turnId != _turnId) return true;
      final prevMsg = isEn
          ? 'Going back to ${prevTrack.title} by ${prevTrack.artist}.'
          : 'Oke, balik ke lagu ${prevTrack.title} dari ${prevTrack.artist} ya.';
      _replyText = prevMsg;
      notifyListeners();
      await _tts.speakReply(
        profile: profile,
        text: prevMsg,
        onPlaybackStart: () {
          if (turnId != _turnId) return;
          _replyText = prevMsg;
          _setPhase(SiriOrbPhase.speaking);
        },
      );
      if (turnId != _turnId) return true;
      await dismissSheet();
      return true;
    }

    // 5. Perintah ganti ke lagu spesifik ATAU setel lagu baru:
    //    mis. "ganti lagu ke Last Night on Earth", "ubah lagu Cancer", "setelkan lagu ..."
    final switchSpecificMatch = RegExp(
      r'^(?:tolong\s+|coba\s+|eh\s+)?(?:ganti|gantiin|ubah|pindah(?:kan)?)\s+(?:lagu(?:nya)?|musik(?:nya)?)\s+(?:ke|jadi|dengan)?\s*(.+?)(?:\s+di\s+spotify|\s+lewat\s+spotify|\s+dong|\s+ya)?$',
      caseSensitive: false,
    ).firstMatch(trimmedMsg);

    // 6. Perintah ganti lagu berikutnya secara umum (tanpa menyebut judul spesifik)
    final isGenericNext = switchSpecificMatch == null &&
        RegExp(
          r'\b(?:next\s+lagu|next\s+musik|next\s+song|skip\s+lagu|lagu\s+selanjutnya|lagu\s+berikutnya|lagu\s+lain|ganti\s+lagu(?:nya)?|ganti\s+musik(?:nya)?)\b',
          caseSensitive: false,
        ).hasMatch(low);
    if (isGenericNext && spotifyCtrl.isVisible) {
      await spotifyCtrl.pausePlayback();
      final nextTrack = await spotifyCtrl.skipNext();
      if (turnId != _turnId) return true;
      await spotifyCtrl.pausePlayback();
      final nextMsg = isEn
          ? 'Switching to ${nextTrack.title} by ${nextTrack.artist} now.'
          : 'Oke, kita ganti ke lagu ${nextTrack.title} dari ${nextTrack.artist} ya.';
      _replyText = nextMsg;
      notifyListeners();
      await _tts.speakReply(
        profile: profile,
        text: nextMsg,
        onPlaybackStart: () {
          if (turnId != _turnId) return;
          _replyText = nextMsg;
          _setPhase(SiriOrbPhase.speaking);
        },
      );
      if (turnId != _turnId) return true;
      await dismissSheet();
      await spotifyCtrl.resumePlayback();
      return true;
    }

    final playMatch = switchSpecificMatch ??
        RegExp(
          r'(?:tolong\s+|coba\s+|bisa\s+(?:gak|nggak|ngga)\s+(?:kamu\s+)?)?(?:setelkan|setelin|setel|stelkan|stelin|stel|putarkan|putarin|putar|play|nyalakan|nyalain|mainkan|dengerin|dengarkan|listen\s+to|carikan\s+lagu|cari(?:\s+lagu)?)\s+(?:lagu\s+|musik\s+|lagu\s+yang\s+berjudul\s+|yang\s+berjudul\s+)?(.+?)(?:\s+dong|\s+ya)?[\?\!\.]*$',
          caseSensitive: false,
        ).firstMatch(trimmedMsg) ??
        (trimmedMsg.length < 80
            ? RegExp(r'^([a-zA-Z0-9\s\.&]+?\s+-\s+.+?)$').firstMatch(trimmedMsg)
            : null);

    // Cek apakah user secara eksplisit meminta "via spotify" / "lewat spotify" / "pake spotify"
    final bool requestedViaSpotify =
        low.contains('via spotify') ||
        low.contains('lewat spotify') ||
        low.contains('pake spotify') ||
        low.contains('pakai spotify') ||
        low.contains('through spotify') ||
        low.contains('using spotify');

    final bool mentionsSpotifyConnect =
        low.contains('hubungkan spotify') || low.contains('konek spotify') || low.contains('connect spotify');

    if (playMatch == null && !mentionsSpotifyConnect) {
      return false;
    }

    await spotifyCtrl.init();
    if (turnId != _turnId) return true;

    // Case 1: Jika user menyebut "hubungkan spotify" tapi bukan minta putar lagu
    if (mentionsSpotifyConnect && playMatch == null) {
      final alreadyMsg = isEn
          ? 'Just tell me what song you want to hear and I\'ll play it for you!'
          : 'Bilang aja mau diputerin lagu apa, aku langsung puterin buat kamu ya.';
      _replyText = alreadyMsg;
      notifyListeners();
      await _tts.speakReply(
        profile: profile,
        text: alreadyMsg,
        onPlaybackStart: () {
          if (turnId != _turnId) return;
          _replyText = alreadyMsg;
          _setPhase(SiriOrbPhase.speaking);
        },
      );
      if (turnId != _turnId) return true;
      await _listenAndAnswerAfterWake(isFollowUp: true, turnId: turnId);
      return true;
    }

    final rawSongQuery = (playMatch?.group(1) ?? '')
        .replaceAll(RegExp(r'\bvia\s+spotify\b|\blewat\s+spotify\b|\bpake\s+spotify\b|\bpakai\s+spotify\b|\bspotify\b', caseSensitive: false), '')
        // Hapus filler "yang judul lagunya" / "yang berjudul" bila user menyebut nama artis di depan
        .replaceAll(RegExp(r'\b(?:yang\s+judul\s+lagunya|yang\s+berjudul|judulnya|lagunya)\b', caseSensitive: false), ' ')
        // Hapus artefak Whisper: Whisper sering menambahkan "Saya"/"Aku"/"Ku" di awal transkripsi Indonesia
        .replaceAll(RegExp(r'^(?:saya|aku|ku|tolong|coba|lagu|musik)\s+', caseSensitive: false), '')
        .replaceAll(RegExp(r'[\?\!\.]'), '')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
    if (rawSongQuery.isEmpty) return false;

    // ── Klarifikasi jika permintaan lagu ambigu (misal: "Chrisye" bisa artis Chrisye atau lagu C.H.R.I.S.Y.E Diskoria)
    final lowQuery = rawSongQuery.toLowerCase();
    if (lowQuery == 'chrisye' || lowQuery == 'krisye') {
      final askMsg = isEn
          ? 'Do you mean the song C.H.R.I.S.Y.E by Diskoria, or songs by the singer Chrisye?'
          : 'Chrisye yang kamu maksud itu lagu C.H.R.I.S.Y.E dari Diskoria, atau lagu-lagu dari penyanyi Chrisye?';
      _replyText = askMsg;
      notifyListeners();
      await _tts.speakReply(
        profile: profile,
        text: askMsg,
        onPlaybackStart: () {
          if (turnId != _turnId) return;
          _replyText = askMsg;
          _setPhase(SiriOrbPhase.speaking);
        },
      );
      if (turnId != _turnId) return true;
      await _listenAndAnswerAfterWake(isFollowUp: true, turnId: turnId);
      return true;
    }

    // ── Tampilkan state khusus "Sedang mencari lagu..." selama mencari metadata
    _replyText = '';
    _setPhase(SiriOrbPhase.searchingMusic);

    // ── Ambil metadata lagu (judul, artis, preview, & antrean rekomendasi) dari backend /music/search
    // Coba query lengkap dulu, lalu fallback ke query yang dibersihkan dari filler kata
    SpotifyTrackInfo track = await spotifyCtrl.fetchTrackMetadata(rawSongQuery);
    if (turnId != _turnId) return true;

    // Jika hasil pertama tidak valid (previewUrl kosong = not found), coba strip kata-kata pengisi
    // agar "stop crying your heart out" (tanpa "oasis") bisa tetap ketemu
    if (track.previewUrl.isEmpty && track.streamPath.contains(Uri.encodeQueryComponent(rawSongQuery))) {
      // Coba bersihkan query: hapus kata sifat/penghubung yang mungkin bukan bagian judul
      final cleanedQuery = rawSongQuery
          .replaceAll(RegExp(r'\b(?:yang|dari|oleh|by|versi|cover|acoustic|live|original|remix|feat\.?|ft\.?)\b', caseSensitive: false), '')
          .replaceAll(RegExp(r'\s{2,}'), ' ')
          .trim();
      if (cleanedQuery.isNotEmpty && cleanedQuery != rawSongQuery) {
        final retryTrack = await spotifyCtrl.fetchTrackMetadata(cleanedQuery);
        if (turnId != _turnId) return true;
        if (retryTrack.previewUrl.isNotEmpty || !retryTrack.streamPath.contains(Uri.encodeQueryComponent(cleanedQuery))) {
          track = retryTrack;
        }
      }
    }

    // Jika lagu benar-benar tidak ditemukan di katalog maupun LLM fallback, jangan munculkan Dynamic Island kosong!
    if (!track.isFound) {
      final notFoundMsg = isEn
          ? 'Sorry, I couldn\'t find that song. Could you repeat the title and artist?'
          : 'Maaf, aku belum bisa nemuin lagunya. Boleh ulangi judul dan penyanyinya?';
      _replyText = notFoundMsg;
      notifyListeners();
      await _tts.speakReply(
        profile: profile,
        text: notFoundMsg,
        onPlaybackStart: () {
          if (turnId != _turnId) return;
          _replyText = notFoundMsg;
          _setPhase(SiriOrbPhase.speaking);
        },
      );
      if (turnId != _turnId) return true;
      _scheduleDismissAndResume();
      return true;
    }

    // Jika lagu berasal dari tebakan LLM (karena salah eja STT), konfirmasi dulu sebelum memutar
    if (track.needsConfirmation) {
      final hasArtist = track.artist.isNotEmpty &&
          !{'Music Stream', 'Spotify', 'spotify', 'music stream'}.contains(track.artist.trim());
      final askConfirmMsg = isEn
          ? (hasArtist
              ? 'Did you mean ${track.title} by ${track.artist}? Say Yes to play it now.'
              : 'Did you mean ${track.title}? Say Yes to play it now.')
          : (hasArtist
              ? 'Apakah yang kamu maksud adalah lagu ${track.title} yang dibawakan oleh ${track.artist}? Katakan Ya jika ingin memutar lagunya sekarang.'
              : 'Apakah yang kamu maksud adalah lagu ${track.title}? Katakan Ya jika ingin memutar lagunya sekarang.');
      _replyText = askConfirmMsg;
      notifyListeners();
      await _tts.speakReply(
        profile: profile,
        text: askConfirmMsg,
        onPlaybackStart: () {
          if (turnId != _turnId) return;
          _replyText = askConfirmMsg;
          _setPhase(SiriOrbPhase.speaking);
        },
      );
      if (turnId != _turnId) return true;

      _transcriptText = isEn ? 'Listening...' : 'Mendengarkan...';
      _setPhase(SiriOrbPhase.listening);
      final answer = (await _stt.captureAndTranscribeCommand(
        buddyNameHint: activeNickname,
        initialSilenceTimeout: _followUpSilenceTimeout,
      )).trim();
      if (turnId != _turnId) return true;
      if (answer.isEmpty) {
        await dismissSheet();
        return true;
      }

      final ansLow = answer.toLowerCase();
      final isYes = RegExp(r'\b(?:ya|iya|yes|yeah|yup|betul|benar|bener|oke|ok|putar|setel|play)\b', caseSensitive: false).hasMatch(ansLow) &&
          !RegExp(r'\b(?:bukan|tidak|nggak|gak|no|salah)\b', caseSensitive: false).hasMatch(ansLow);
      if (!isYes) {
        final corrected = answer
            .replaceAll(RegExp(r'^(?:bukan|salah|tidak|nggak|gak|no)\b[\s,]*', caseSensitive: false), '')
            .replaceAll(RegExp(r'\b(?:yang\s+kumaksud|yang\s+aku\s+maksud|maksudku|maksud\s+saya|maksudnya|itu|adalah)\b', caseSensitive: false), ' ')
            .replaceAll(RegExp(r'^(?:lagu|musik)\s+', caseSensitive: false), '')
            .replaceAll(RegExp(r'\s{2,}'), ' ')
            .trim();
        if (corrected.length >= 3) {
          return _tryHandleSpotifyVoiceCommand('putar lagu $corrected', profile: profile, turnId: turnId);
        }
        await dismissSheet();
        return true;
      }
    }

    // ── CASE 2: User meminta eksplisit "via spotify" → pakai Spotify native (perlu Premium untuk on-demand)
    if (requestedViaSpotify) {
      final isPremium = spotifyCtrl.isConnected && spotifyCtrl.isNotificationAccessGranted;

      // Jika Spotify tidak terhubung sama sekali, berikan pesan error
      if (!spotifyCtrl.isSpotifyInstalled || !spotifyCtrl.isConnected) {
        final errMsg = isEn
            ? 'Spotify is not connected. Connect Spotify on the Home screen first to use this mode.'
            : 'Spotify belum terhubung. Hubungkan Spotify di kartu beranda dulu ya untuk mode ini.';
        _replyText = errMsg;
        notifyListeners();
        await _tts.speakReply(profile: profile, text: errMsg, onPlaybackStart: () {
          if (turnId != _turnId) return;
          _replyText = errMsg;
          _setPhase(SiriOrbPhase.speaking);
        });
        if (turnId != _turnId) return true;
        _scheduleDismissAndResume();
        return true;
      }

      // Konfirmasi dulu sebelum putar
      final spotConfirmMsg = isEn
          ? 'Playing ${track.title} by ${track.artist} via Spotify!'
          : 'Oke, aku puterin ${track.title} dari ${track.artist} lewat Spotify ya!';
      _replyText = spotConfirmMsg;
      notifyListeners();
      await _tts.speakReply(profile: profile, text: spotConfirmMsg, onPlaybackStart: () {
        if (turnId != _turnId) return;
        _replyText = spotConfirmMsg;
        _setPhase(SiriOrbPhase.speaking);
      });
      if (turnId != _turnId) return true;

      if (isPremium) {
        // Premium → on-demand playback via MediaSession + Dynamic Island native
        spotifyCtrl.pauseNativePolling();
        final prevSnap = await DeviceControlService.instance.getSpotifyPlaybackState();
        final prevSig = prevSnap != null && prevSnap.hasSession
            ? '${prevSnap.title}|${prevSnap.artist}'
            : '';
        final launchStatus = await DeviceControlService.instance.playSpotifyQuery(
          track.spotifyQuery,
          title: track.title,
          artist: track.artist,
        );
        if (turnId != _turnId) return true;
        if (launchStatus == 'ok') {
          await spotifyCtrl.showIslandMetadataOnly(
            track,
            isDrivingSession: _isDrivingActive,
            previousSessionSignature: prevSig,
          );
          await dismissSheet();
          return true;
        }
        // Jika launch gagal, fallback ke in-app stream
        spotifyCtrl.resumeNativePolling();
      } else {
        // Free tier → beritahu user lagu tidak bisa diminta spesifik via Spotify Free
        // Sistem akan melanjutkan/shuffle antrean aktif Spotify terakhir
        final freeMsg = isEn
            ? 'Spotify Free doesn\'t allow song requests on demand. Resuming your current Spotify queue or station instead.'
            : 'Spotify Free tidak mendukung request lagu tertentu. Aku lanjutkan antrean atau radio Spotify kamu yang terakhir ya.';
        _replyText = freeMsg;
        notifyListeners();
        await _tts.speakReply(profile: profile, text: freeMsg, onPlaybackStart: () {
          if (turnId != _turnId) return;
          _replyText = freeMsg;
          _setPhase(SiriOrbPhase.speaking);
        });
        if (turnId != _turnId) return true;
        // Resume / play Spotify native (akan melanjutkan antrean terakhir)
        await DeviceControlService.instance.sendMediaCommand('play');
        await dismissSheet();
        return true;
      }
    }

    // ── Pre-resolve / pre-warm URL stream audio secara paralel sementara AI mengucapkan konfirmasi!
    unawaited(spotifyCtrl.prewarmTrackStream(track));

    // ── 1. Ucapkan konfirmasi AI TERLEBIH DAHULU sampai selesai.
    // Teks konfirmasi baru muncul saat suara mulai berbunyi (bukan saat masih searching).
    // Jangan sebut artis jika placeholder (Music Stream / Spotify = tidak diketahui)
    final _knownPlaceholderArtist = {'Music Stream', 'Spotify', 'spotify', 'music stream'};
    final _hasRealArtist = track.artist.isNotEmpty && !_knownPlaceholderArtist.contains(track.artist.trim());
    final confirmMsg = isEn
        ? (_hasRealArtist ? 'Okay, playing ${track.title} by ${track.artist} now!' : 'Okay, playing ${track.title} now!')
        : (_hasRealArtist ? 'Oke, aku puterin ${track.title} dari ${track.artist} sekarang ya!' : 'Oke, aku puterin ${track.title} sekarang ya!');
    await _tts.speakReply(
      profile: profile,
      text: confirmMsg,
      onPlaybackStart: () {
        if (turnId != _turnId) return;
        _replyText = confirmMsg;
        _setPhase(SiriOrbPhase.speaking);
      },
    );
    if (turnId != _turnId) return true;

    // ── 2. Langsung masuk mode idle; loading & pemutaran berlangsung di Dynamic Island
    unawaited(
      spotifyCtrl.playSongOnIsland(
        track,
        isDrivingSession: _isDrivingActive,
      ),
    );
    await dismissSheet();
    return true;
  }

  PlaceCategory? _detectPlaceCategory(String query) {
    final low = query.toLowerCase();
    if (low.contains('indomaret') ||
        low.contains('alfamart') ||
        low.contains('alfamidi') ||
        low.contains('minimarket') ||
        low.contains('warung') ||
        low.contains('beli minum')) {
      return PlaceCategory.minimarket;
    }
    if (low.contains('spbu') ||
        low.contains('bensin') ||
        low.contains('pertamina') ||
        low.contains('pom')) {
      return PlaceCategory.spbu;
    }
    if (low.contains('hotel') ||
        low.contains('menginap') ||
        low.contains('penginapan') ||
        low.contains('motel')) {
      return PlaceCategory.lodging;
    }
    if (low.contains('rest area') || low.contains('istirahat')) {
      return PlaceCategory.restArea;
    }
    return null;
  }

  Future<List<NearbyPlace>> _resolveRawPlaces(String query) async {
    final low = query.toLowerCase();
    final wantedCat = _detectPlaceCategory(query);

    List<NearbyPlace> raw = nearby.placesFor(wantedCat);
    DriverFix? fix = nearby.fix;
    if (fix == null || !fix.isValid) {
      try {
        fix = await _fallbackGps.currentFix(timeout: const Duration(seconds: 4));
      } catch (_) {}
    }

    if (raw.isEmpty && fix != null && fix.isValid) {
      try {
        final direct = await _directPlaces.nearby(
          lat: fix.lat,
          lng: fix.lng,
          category: wantedCat,
          headingDeg: fix.headingDeg,
          limit: 8,
        );
        raw = direct.places;
      } catch (_) {}
    }

    if (low.contains('indomaret')) {
      final filtered = raw
          .where((p) => p.name.toLowerCase().contains('indomaret'))
          .toList();
      if (filtered.isNotEmpty) raw = filtered;
    } else if (low.contains('alfamart')) {
      final filtered = raw
          .where((p) => p.name.toLowerCase().contains('alfamart'))
          .toList();
      if (filtered.isNotEmpty) raw = filtered;
    } else if (low.contains('alfamidi')) {
      final filtered = raw
          .where((p) => p.name.toLowerCase().contains('alfamidi'))
          .toList();
      if (filtered.isNotEmpty) raw = filtered;
    }
    return raw;
  }

  Future<List<LlmNearbyPlaceBrief>> _gatherRelevantPlaces(String query) async {
    final raw = await _resolveRawPlaces(query);
    return raw
        .take(5)
        .map(
          (p) => LlmNearbyPlaceBrief(
            name: p.name,
            category: p.categoryLabel.isNotEmpty ? p.categoryLabel : p.categoryKey,
            distanceM: p.distanceM.round(),
            address: p.address,
            ahead: p.ahead,
          ),
        )
        .toList();
  }

  bool _isNavigationRequest(String query) {
    final low = query.toLowerCase();
    return low.contains('arahkan') ||
        low.contains('arahin') ||
        low.contains('antar saya') ||
        low.contains('antarkan') ||
        low.contains('anterin') ||
        low.contains('tunjukkan jalan') ||
        low.contains('navigasi') ||
        low.contains('rute ke') ||
        low.contains('buka maps') ||
        low.contains('buka google map') ||
        low.contains('navigate to') ||
        low.contains('directions to');
  }

  String _extractCleanDestinationLabel(String query) {
    final cleaned = query
        .replaceAll(
          RegExp(
            r'^(?:tolong\s+|coba\s+)?(?:arahkan|arahin|antarkan|anterin|navigasi|tunjukkan\s+jalan|buka\s+google\s+maps?|buka\s+maps?|rute)(?:\s+saya|\s+aku)?(?:\s+ke|\s+menuju)?\s*',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    return cleaned.isNotEmpty ? cleaned : query.trim();
  }

  Future<void> _handleDirectMapsNavigation(
    String userMessage, {
    required BuddyVoiceProfile profile,
    required int turnId,
  }) async {
    final rawPlaces = await _resolveRawPlaces(userMessage);
    if (turnId != _turnId) return;

    final isEn = LanguageService.instance.isEnglish;
    final NearbyPlace? target = rawPlaces.isNotEmpty ? rawPlaces.first : null;
    final destLabel = target != null
        ? target.name
        : _extractCleanDestinationLabel(userMessage);

    final navReply = target != null
        ? (isEn
              ? 'Okay, opening Google Maps route to ${target.name}, about ${target.distanceM.round()} meters away.'
              : 'Oke, aku bukain rute Google Maps ke ${target.name} sekarang ya, jaraknya sekitar ${target.distanceM.round()} meter.')
        : (isEn
              ? 'Okay, opening Google Maps route to $destLabel now.'
              : 'Oke, aku bukain Google Maps menuju $destLabel sekarang ya.');

    _replyText = navReply;
    notifyListeners();

    await _tts.speakReply(
      profile: profile,
      text: navReply,
      onPlaybackStart: () {
        if (turnId != _turnId) return;
        _replyText = navReply;
        _setPhase(SiriOrbPhase.speaking);
      },
    );
    if (turnId != _turnId) return;

    // Munculkan notifikasi persisten/balik cepat persis seperti klik manual tempat terdekat!
    if (_isDrivingActive) {
      await DrivingNotificationService.instance.showMonitoringNotification();
    } else {
      await DrivingNotificationService.instance.showQuickReturnNotification(
        title: '📍 Navigasi ke $destLabel Aktif',
        body: 'Ketuk notifikasi ini kapan saja untuk kembali ke Driving Buddy.',
      );
    }

    // Sembunyikan asisten ke mode idle sebelum berpindah ke Google Maps
    await dismissSheet();

    if (target != null) {
      await PlaceLauncher.navigate(target);
    } else {
      final fix = nearby.fix;
      await PlaceLauncher.openLiveSearchInBrowser(
        destLabel,
        fix?.lat,
        fix?.lng,
      );
    }
  }

  void _scheduleDismissAndResume({
    Duration delay = const Duration(milliseconds: 520),
  }) {
    _dismissTimer?.cancel();
    _dismissTimer = Timer(delay, () async {
      // Unmute musik segera setelah AI selesai bicara
      unawaited(SpotifyIslandController.instance.setBuddySpeechDucking(false));
      if (_phase != SiriOrbPhase.hidden) {
        _setPhase(SiriOrbPhase.dismissing);
        await Future<void>.delayed(_dismissAnimDuration);
        if (_phase == SiriOrbPhase.dismissing) {
          _setPhase(SiriOrbPhase.hidden);
        }
      }
      _drowsyReminderActive = false;
      _busyTurn = false;
      if (_enabled && _isAllowedInCurrentScreen && !_emergencyMuted) {
        await _resumePassiveWakeWatch();
      }
    });
  }

  void _setPhase(SiriOrbPhase next) {
    if (_phase == next) return;
    _phase = next;
    _watchdog?.cancel();
    if (next == SiriOrbPhase.hidden) {
      _lastTurnEnd = DateTime.now();
    } else {
      _watchdog = Timer(_turnWatchdog, () {
        if (_phase != SiriOrbPhase.hidden) unawaited(dismissSheet());
      });
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _insideAuthenticatedApp = false;
    _dismissTimer?.cancel();
    _resumeAfterCallTimer?.cancel();
    _watchdog?.cancel();
    _authSub?.cancel();
    BuddyVoiceConfig.instance.removeListener(_onConfigChanged);
    _stt.inputEnergy.removeListener(_syncEnergy);
    _stt.inputFrequency.removeListener(_syncEnergy);
    _stt.livePartialText.removeListener(_onPartialChanged);
    _tts.speechEnergy.removeListener(_syncEnergy);
    _tts.speechFrequency.removeListener(_syncEnergy);
    _orbEnergyNotifier.dispose();
    _orbFrequencyNotifier.dispose();
    unawaited(_stt.dispose());
    unawaited(_tts.dispose());
    _directPlaces.close();
    _chatApi.close();
    super.dispose();
  }
}

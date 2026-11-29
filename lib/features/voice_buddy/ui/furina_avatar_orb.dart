import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../voice_buddy_controller.dart';

// ─────────────────────────────────────────────────────────────────────────────
// FurinaAvatarOrb — PNGTuber avatar ekspresif dengan animasi anime-style
//
// Update & Perbaikan:
//  1. Angry: sequential loop (bukan RNG), bergantian dengan halus.
//  2. Animasi loop halus & tenang: heartbeat diperhalus & diperlambat (1800ms, 1.0->1.015).
//  3. Glow & redup-terang lembut (range 0.65->0.85, tidak kedip kencang).
//  4. Dimming: HANYA saat TTS selesai / idle / listening tanpa energi suara.
//  5. Bye Bye: tidak diredupin (tetap lit ceria).
//  6. Listening: Menggunakan Furina_listening.png yang baru.
//  7. Spherical water / ripple wave di belakang ring:
//     - Efek riak air dinamis (CustomPainter).
//     - Thinking & Searching: wave lebih rapat, frekuensi tinggi & amplitude lebih dinamis (efek radar pencari).
//     - State lain: wave tenang, mengalir halus seperti air.
// ─────────────────────────────────────────────────────────────────────────────

class FurinaAvatarOrb extends StatefulWidget {
  const FurinaAvatarOrb({
    super.key,
    required this.phase,
    required this.energyListenable,
    required this.replyText,
    this.size = 216,
  });

  final SiriOrbPhase phase;
  final ValueListenable<double> energyListenable;
  final String replyText;
  final double size;

  @override
  State<FurinaAvatarOrb> createState() => _FurinaAvatarOrbState();
}

class _FurinaAvatarOrbState extends State<FurinaAvatarOrb>
    with TickerProviderStateMixin {
  // ── Controllers ────────────────────────────────────────────────────────────
  late final AnimationController _ringCtrl;      // ring rotation
  late final AnimationController _waveCtrl;      // spherical water waves
  late final AnimationController _heartCtrl;     // heartbeat pulse (gentle)
  late final AnimationController _floatCtrl;     // float/bob + tilt
  late final AnimationController _entranceCtrl;  // pop-out entrance
  late final AnimationController _exitCtrl;      // pop-in exit

  // ── Animations ─────────────────────────────────────────────────────────────
  late Animation<double> _entranceScale;
  late Animation<double> _entranceOpacity;
  late Animation<double> _exitScale;
  late Animation<double> _exitOpacity;
  late Animation<double> _heartbeat;

  // ── State ───────────────────────────────────────────────────────────────────
  Timer? _frameTimer;
  int _frameIndex = 0;
  bool _isVisible = true;
  SiriOrbPhase? _prevPhase;

  static const _base = 'assets/FurinaImg/';

  // Emil Kowalski & Apple Design curves:
  static const _easeOutStrong = Cubic(0.23, 1.0, 0.32, 1.0);
  static const _easeInOut = Cubic(0.77, 0.0, 0.175, 1.0);

  @override
  void initState() {
    super.initState();

    // ── Ring rotation controller
    _ringCtrl = AnimationController(
      vsync: this,
      duration: _ringDuration(widget.phase),
    )..repeat();

    // ── Spherical water wave controller (smooth loop)
    _waveCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3000),
    )..repeat();

    // ── Heartbeat diperhalus (1800ms, scale 1.0 -> 1.015, napas tenang)
    _heartCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    _heartbeat = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 1.015)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 35,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.015, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInCubic)),
        weight: 35,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 1.008)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 15,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.008, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInCubic)),
        weight: 15,
      ),
    ]).animate(_heartCtrl);

    // ── Float/bob: sine-wave lembut (3200ms)
    _floatCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    );

    // ── Entrance: pop-out dari tengah (scale 0.75→1.0, opacity 0→1)
    _entranceCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    );
    _entranceScale = Tween<double>(begin: 0.75, end: 1.0).animate(
      CurvedAnimation(parent: _entranceCtrl, curve: _easeOutStrong),
    );
    _entranceOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _entranceCtrl, curve: Curves.easeOut),
    );

    // ── Exit: pop-in ke tengah (scale 1.0→0.75, opacity 1→0)
    _exitCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    _exitScale = Tween<double>(begin: 1.0, end: 0.75).animate(
      CurvedAnimation(parent: _exitCtrl, curve: _easeInOut),
    );
    _exitOpacity = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(parent: _exitCtrl, curve: Curves.easeIn),
    );

    _prevPhase = widget.phase;
    _applyPhase(widget.phase);
    _entranceCtrl.forward();
    _startFrameCycle();
  }

  @override
  void didUpdateWidget(covariant FurinaAvatarOrb old) {
    super.didUpdateWidget(old);

    final phaseChanged = old.phase != widget.phase;
    final textChanged = old.replyText != widget.replyText;

    if (phaseChanged) {
      _applyPhase(widget.phase);
      _prevPhase = widget.phase;
    }

    if (phaseChanged || textChanged) {
      _frameIndex = 0;
      _startFrameCycle();
    }
  }

  // ── Phase logic ─────────────────────────────────────────────────────────────
  void _applyPhase(SiriOrbPhase phase) {
    final isLit = _isLitPhase(phase);
    final isFloating = _isFloatPhase(phase);

    // Ring speed
    final newDur = _ringDuration(phase);
    if (_ringCtrl.duration != newDur) {
      _ringCtrl.duration = newDur;
      _ringCtrl.repeat();
    }

    // Water wave speed
    final waveDur = (phase == SiriOrbPhase.searchingMusic || phase == SiriOrbPhase.thinking)
        ? const Duration(milliseconds: 1400)
        : const Duration(milliseconds: 3200);
    if (_waveCtrl.duration != waveDur) {
      _waveCtrl.duration = waveDur;
      _waveCtrl.repeat();
    }

    // Heartbeat — saat lit
    if (isLit) {
      if (!_heartCtrl.isAnimating) _heartCtrl.repeat();
    } else {
      _heartCtrl.stop();
      _heartCtrl.reset();
    }

    // Float/bob — thinking, searching, idle/listening
    if (isFloating) {
      if (!_floatCtrl.isAnimating) _floatCtrl.repeat(reverse: true);
    } else {
      _floatCtrl.stop();
      _floatCtrl.reset();
    }

    // Hide/show
    if (phase == SiriOrbPhase.hidden) {
      _playExit();
    } else if (_prevPhase == SiriOrbPhase.hidden && phase != SiriOrbPhase.hidden) {
      _playEntrance();
    }
  }

  Future<void> _playExit() async {
    _exitCtrl.reset();
    await _exitCtrl.forward();
    if (mounted) setState(() => _isVisible = false);
  }

  void _playEntrance() {
    if (mounted) setState(() => _isVisible = true);
    _entranceCtrl.reset();
    _entranceCtrl.forward();
  }

  // ── Helpers ─────────────────────────────────────────────────────────────────
  bool _isLitPhase(SiriOrbPhase p) =>
      p == SiriOrbPhase.speaking ||
      p == SiriOrbPhase.summon ||
      p == SiriOrbPhase.thinking ||
      p == SiriOrbPhase.searchingMusic ||
      p == SiriOrbPhase.dismissing; // ByeBye tetap ceria/lit

  bool _isFloatPhase(SiriOrbPhase p) =>
      p == SiriOrbPhase.thinking ||
      p == SiriOrbPhase.searchingMusic ||
      p == SiriOrbPhase.idle ||
      p == SiriOrbPhase.listening;

  Duration _ringDuration(SiriOrbPhase p) {
    if (p == SiriOrbPhase.searchingMusic || p == SiriOrbPhase.thinking) {
      return const Duration(milliseconds: 1400); // radar searching wave
    }
    if (p == SiriOrbPhase.speaking) {
      return const Duration(seconds: 7); // tenang saat berbicara
    }
    return const Duration(seconds: 4); // normal
  }

  // ── Frame cycling ───────────────────────────────────────────────────────────
  // RNG = gacha 1 gambar saat masuk state, lalu tampilkan gambar itu saja.
  // Hanya Marah (angry) dan Thinking (saat gacha jatuh ke sequential 33%) yang loop.
  bool _isAngryReply() {
    if (widget.phase != SiriOrbPhase.speaking) return false;
    final low = widget.replyText.toLowerCase();
    return low.contains('hmph') ||
        low.contains('marah') ||
        low.contains('kesal') ||
        low.contains('jangan bercanda');
  }

  void _startFrameCycle() {
    _frameTimer?.cancel();
    final frames = _resolveFrames();
    if (frames.isEmpty) return;

    if (widget.phase == SiriOrbPhase.thinking && frames.length >= 2) {
      // 33% thinking1 diam, 33% thinking2 diam, 33% thinking sequential loop
      final roll = math.Random().nextInt(3);
      if (roll < 2) {
        _frameIndex = roll;
        return;
      }
      _frameIndex = 0;
      _frameTimer = Timer.periodic(const Duration(milliseconds: 560), (_) {
        if (!mounted) return;
        setState(() {
          _frameIndex = (_frameIndex + 1) % frames.length;
        });
      });
      return;
    }

    if (_isAngryReply() && frames.length >= 2) {
      _frameIndex = 0;
      _frameTimer = Timer.periodic(const Duration(milliseconds: 560), (_) {
        if (!mounted) return;
        setState(() {
          _frameIndex = (_frameIndex + 1) % frames.length;
        });
      });
      return;
    }

    // Semua state lain: gacha 1 gambar saja, tidak berubah-ubah
    _frameIndex = math.Random().nextInt(frames.length);
  }

  @override
  void dispose() {
    _frameTimer?.cancel();
    _ringCtrl.dispose();
    _waveCtrl.dispose();
    _heartCtrl.dispose();
    _floatCtrl.dispose();
    _entranceCtrl.dispose();
    _exitCtrl.dispose();
    super.dispose();
  }

  // ── Expression resolver ─────────────────────────────────────────────────────
  List<String> _resolveFrames() {
    final low = widget.replyText.toLowerCase();

    switch (widget.phase) {
      case SiriOrbPhase.summon:
        return const [
          '${_base}Furina_wake.png',
          '${_base}Furina_wake1.png',
          '${_base}Furina_Happy.png',
        ];
      case SiriOrbPhase.thinking:
        return const [
          '${_base}Furina_thinking1.png',
          '${_base}Furina_thinking2.png',
        ];
      case SiriOrbPhase.searchingMusic:
        return const ['${_base}Furina_searching.png'];
      case SiriOrbPhase.listening:
        // Gunakan Furina_Listening.png (case-sensitive di Android)
        return const ['${_base}Furina_Listening.png'];
      case SiriOrbPhase.speaking:
        if (low.contains('e-eh') ||
            low.contains('tersipu') ||
            low.contains('malu') ||
            low.contains('suka kamu') ||
            low.contains('sayang kamu')) {
          return const ['${_base}Furina_embarassed.png'];
        }
        if (low.contains('haha') ||
            low.contains('wkwk') ||
            low.contains('hehe') ||
            low.contains('lucu')) {
          return const ['${_base}Furina_laugh.png'];
        }
        if (low.contains('hmph') ||
            low.contains('marah') ||
            low.contains('kesal') ||
            low.contains('jangan bercanda')) {
          // Angry sekarang berputar sequential
          return const [
            '${_base}Furina_angry.png',
            '${_base}Furina_angry2.png',
          ];
        }
        if (low.contains('token') ||
            low.contains('limit') ||
            low.contains('capek') ||
            low.contains('istirahat')) {
          return const [
            '${_base}Furina_tired.jpg',
            '${_base}Furina_apology1.png',
            '${_base}Furina_apology2.png',
          ];
        }
        if (low.contains('tidak menemukan') ||
            low.contains('nggak nemu') ||
            low.contains('tidak ketemu') ||
            low.contains('maaf, aku tidak')) {
          return const [
            '${_base}Furina_shocked2.png',
            '${_base}Furina_shock.png',
          ];
        }
        if (low.contains('sedih') ||
            low.contains('sayang sekali') ||
            low.contains('turut berduka')) {
          return const ['${_base}Furina_sad.png'];
        }
        if (low.contains('sampai jumpa') ||
            low.contains('hati-hati di jalan') ||
            low.contains('sama-sama') ||
            low.contains('nanti lagi')) {
          return const ['${_base}Furina_ByeBye.png'];
        }
        if (low.contains('ya? gimana') ||
            low.contains('gimana sayang') ||
            low.contains('ada apa') ||
            low.startsWith('iya?')) {
          return const [
            '${_base}Furina_wake.png',
            '${_base}Furina_wake1.png',
            '${_base}Furina_Happy.png',
          ];
        }
        if (low.contains('apakah yang kamu maksud') ||
            low.contains('maksudmu') ||
            (low.endsWith('?') && low.length > 15)) {
          return const ['${_base}Furina_askingQuestions.png'];
        }
        if (low.contains('senang') ||
            low.contains('yeay') ||
            low.contains('hore')) {
          return const ['${_base}Furina_Happy.png'];
        }
        return const [
          '${_base}Furina_speaking1.png',
          '${_base}Furina_speaking2.png',
          '${_base}Furina_speaking3.png',
          '${_base}Furina_telling.png',
        ];
      case SiriOrbPhase.dismissing:
        return const ['${_base}Furina_ByeBye.png'];
      case SiriOrbPhase.idle:
      case SiriOrbPhase.hidden:
        return const [
          '${_base}Furina_Happy.png',
          '${_base}Furina_wake1.png',
        ];
    }
  }

  // ── Build ───────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    if (!_isVisible && widget.phase == SiriOrbPhase.hidden) {
      return SizedBox(width: widget.size, height: widget.size);
    }

    final frames = _resolveFrames();
    final currentAsset = frames[_frameIndex % frames.length];
    final avatarSize = widget.size * 0.86;

    return ValueListenableBuilder<double>(
      valueListenable: widget.energyListenable,
      builder: (context, energy, _) {
        final e = energy.clamp(0.0, 1.0);
        // Dimming hanya aktif saat tts selesai / idle / listening tanpa energi bicara
        final isLit = _isLitPhase(widget.phase) ||
            (widget.phase == SiriOrbPhase.listening && e > 0.12);
        final isFloating = _isFloatPhase(widget.phase);

        return AnimatedBuilder(
          animation: Listenable.merge([
            _entranceCtrl,
            _exitCtrl,
            _heartCtrl,
            _floatCtrl,
            _ringCtrl,
            _waveCtrl,
          ]),
          builder: (context, _) {
            // ── Entrance / exit scale + opacity
            final double outerScale;
            final double outerOpacity;
            if (_exitCtrl.isAnimating || _exitCtrl.value == 1.0) {
              outerScale = _exitScale.value;
              outerOpacity = _exitOpacity.value;
            } else if (_entranceCtrl.isAnimating || _entranceCtrl.value < 1.0) {
              outerScale = _entranceScale.value;
              outerOpacity = _entranceOpacity.value;
            } else {
              outerScale = 1.0;
              outerOpacity = 1.0;
            }

            // ── Heartbeat lembut (1.0 -> 1.015)
            final heartScale = isLit ? _heartbeat.value : 1.0;

            // ── Float Y: sine-wave lembut (±4.5px)
            final floatT = _floatCtrl.value;
            final floatY = isFloating ? math.sin(floatT * math.pi) * -4.5 : 0.0;

            // ── Tilt rotation lembut (±2.2° maks)
            final maxTilt = (widget.phase == SiriOrbPhase.thinking || widget.phase == SiriOrbPhase.searchingMusic)
                ? 0.040 // ~2.3°
                : 0.022; // ~1.2°
            final tiltAngle = isFloating ? math.sin(floatT * math.pi * 0.7) * maxTilt : 0.0;

            // ── Glow opacity halus & stabil (tidak kedip kencang)
            final glowOpacity = isLit
                ? (widget.phase == SiriOrbPhase.speaking
                    ? (0.50 + e * 0.25)
                    : 0.55)
                : 0.20;

            // ── Dim amount: hanya 0.36 saat tts/diam (tidak terlalu gelap/kontras tajam)
            final dimAmount = isLit ? 0.0 : 0.36;

            // ── Audio-reactive scale saat speaking (sangat halus)
            final speakScale = isLit && widget.phase == SiriOrbPhase.speaking
                ? (1.0 + e * 0.035)
                : 1.0;

            final totalScale = outerScale * heartScale * speakScale;

            return Opacity(
              opacity: outerOpacity,
              child: Transform.translate(
                offset: Offset(0, floatY),
                child: Transform.rotate(
                  angle: tiltAngle,
                  child: Transform.scale(
                    scale: totalScale,
                    child: SizedBox(
                      width: widget.size,
                      height: widget.size,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          // ── Spherical Water / Radar Waves di belakang ring
                          CustomPaint(
                            size: Size(widget.size, widget.size),
                            painter: _SphericalWaterWavesPainter(
                              progress: _waveCtrl.value,
                              isRadarMode: widget.phase == SiriOrbPhase.searchingMusic ||
                                  widget.phase == SiriOrbPhase.thinking,
                              isLit: isLit,
                            ),
                          ),

                          // ── Ambient Glow
                          Opacity(
                            opacity: glowOpacity,
                            child: Container(
                              width: widget.size * 0.95,
                              height: widget.size * 0.95,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFFFF7A18)
                                        .withValues(alpha: isLit ? 0.40 : 0.15),
                                    blurRadius: isLit ? 28 : 14,
                                    spreadRadius: isLit ? 3 : 0,
                                  ),
                                ],
                              ),
                            ),
                          ),

                          // ── Ring Oranye Berputar
                          Transform.rotate(
                            angle: _ringCtrl.value * 2 * math.pi,
                            child: Opacity(
                              opacity: isLit ? 0.95 : 0.45,
                              child: Container(
                                width: avatarSize + 8,
                                height: avatarSize + 8,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: (widget.phase == SiriOrbPhase.searchingMusic ||
                                          widget.phase == SiriOrbPhase.thinking)
                                      ? const SweepGradient(
                                          colors: [
                                            Color(0x00FF6A00),
                                            Color(0x55FF9A3C),
                                            Color(0xFFFFD180),
                                            Color(0xFFFF6A00),
                                          ],
                                          stops: [0.0, 0.35, 0.75, 1.0],
                                        )
                                      : const SweepGradient(
                                          colors: [
                                            Color(0xFFFF6A00),
                                            Color(0xFFFF9A3C),
                                            Color(0xFFFFD180),
                                            Color(0xFFFF6A00),
                                          ],
                                        ),
                                ),
                              ),
                            ),
                          ),

                          // ── Avatar Furina (PNGTuber audio-reactive dim)
                          Container(
                            width: avatarSize,
                            height: avatarSize,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: Color(0xFF140F0A),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: ColorFiltered(
                              colorFilter: ColorFilter.mode(
                                Colors.black.withValues(alpha: dimAmount),
                                BlendMode.darken,
                              ),
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 260),
                                switchInCurve: Curves.easeOutCubic,
                                switchOutCurve: Curves.easeInCubic,
                                transitionBuilder: (child, anim) =>
                                    FadeTransition(
                                  opacity: anim,
                                  child: ScaleTransition(
                                    scale: Tween<double>(begin: 0.96, end: 1.0)
                                        .animate(anim),
                                    child: child,
                                  ),
                                ),
                                child: Image.asset(
                                  currentAsset,
                                  key: ValueKey<String>(currentAsset),
                                  width: avatarSize,
                                  height: avatarSize,
                                  fit: BoxFit.cover,
                                  alignment: const Alignment(0.0, -0.32),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// CustomPainter untuk Spherical Water / Radar Ripple Waves di belakang ring
// ─────────────────────────────────────────────────────────────────────────────
class _SphericalWaterWavesPainter extends CustomPainter {
  _SphericalWaterWavesPainter({
    required this.progress,
    required this.isRadarMode,
    required this.isLit,
  });

  final double progress;
  final bool isRadarMode;
  final bool isLit;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final baseRadius = size.width * 0.44;

    // Banyak wave: radar mode punya 4-5 riak frekuensi tinggi, normal mode 2-3 riak tenang
    final waveCount = isRadarMode ? 4 : 2;

    for (int i = 0; i < waveCount; i++) {
      final waveOffset = (progress + (i / waveCount)) % 1.0;
      final currentRadius = baseRadius + (waveOffset * (size.width * 0.16));
      final opacity = ((1.0 - waveOffset) * (isLit ? (isRadarMode ? 0.65 : 0.35) : 0.15))
          .clamp(0.0, 1.0);

      final paint = Paint()
        ..color = isRadarMode
            ? const Color(0xFFFFB03A).withValues(alpha: opacity)
            : const Color(0xFFFF8A1E).withValues(alpha: opacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = isRadarMode ? (1.8 - waveOffset * 0.8) : (1.4 - waveOffset * 0.6);

      // Spherical wave dengan sedikit modulasi sinusoidal agar terlihat seperti riak air
      final path = Path();
      const points = 36;
      for (int p = 0; p <= points; p++) {
        final angle = (p / points) * 2 * math.pi;
        final waveDistort = math.sin(angle * (isRadarMode ? 6 : 4) + (progress * 2 * math.pi)) *
            (isRadarMode ? 2.5 : 1.2) *
            (1.0 - waveOffset);
        final r = currentRadius + waveDistort;
        final x = center.dx + r * math.cos(angle);
        final y = center.dy + r * math.sin(angle);
        if (p == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      path.close();
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SphericalWaterWavesPainter old) {
    return old.progress != progress ||
        old.isRadarMode != isRadarMode ||
        old.isLit != isLit;
  }
}

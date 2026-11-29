import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../voice_buddy_controller.dart';

/// Avatar ekspresif khusus Furina dengan konsep PNGTuber (Audio-Reactive Dimming)
/// dan ring oranye bercahaya yang mengikuti fase serta energi suara.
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
    with SingleTickerProviderStateMixin {
  late final AnimationController _ringCtrl;
  Timer? _frameTimer;
  int _frameIndex = 0;

  static const _base = 'assets/FurinaImg/';

  @override
  void initState() {
    super.initState();
    _ringCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..repeat();
    _startFrameCycle();
  }

  @override
  void didUpdateWidget(covariant FurinaAvatarOrb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.phase != widget.phase ||
        oldWidget.replyText != widget.replyText) {
      _frameIndex = 0;
      _startFrameCycle();
    }
  }

  void _startFrameCycle() {
    _frameTimer?.cancel();
    final frames = _resolveFrames();
    if (frames.length <= 1) return;
    _frameTimer = Timer.periodic(const Duration(milliseconds: 420), (_) {
      if (!mounted) return;
      setState(() {
        _frameIndex = (_frameIndex + 1) % frames.length;
      });
    });
  }

  @override
  void dispose() {
    _frameTimer?.cancel();
    _ringCtrl.dispose();
    super.dispose();
  }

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
        return const ['${_base}Furina_wake.png'];
      case SiriOrbPhase.speaking:
        // Deteksi emosi dari isi balasan LLM Furina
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
        return const ['${_base}Furina_Happy.png'];
    }
  }

  @override
  Widget build(BuildContext context) {
    final frames = _resolveFrames();
    final currentAsset = frames[_frameIndex % frames.length];
    final avatarSize = widget.size * 0.88;

    return ValueListenableBuilder<double>(
      valueListenable: widget.energyListenable,
      builder: (context, energy, _) {
        final clampedEnergy = energy.clamp(0.0, 1.0);
        // Audio-Reactive Dimming (PNGTuber):
        // Terang saat berbicara / berpikir / summon / mencari, meredup saat diam menunggu.
        final bool isLit =
            widget.phase == SiriOrbPhase.speaking ||
            widget.phase == SiriOrbPhase.summon ||
            widget.phase == SiriOrbPhase.thinking ||
            widget.phase == SiriOrbPhase.searchingMusic ||
            (widget.phase == SiriOrbPhase.listening && clampedEnergy > 0.14);

        final double scale = isLit
            ? (1.0 +
                (widget.phase == SiriOrbPhase.speaking
                    ? clampedEnergy * 0.055
                    : 0.015))
            : 0.96;

        return SizedBox(
          width: widget.size,
          height: widget.size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Ambient glow di belakang avatar
              AnimatedOpacity(
                duration: const Duration(milliseconds: 240),
                opacity: isLit ? (0.45 + clampedEnergy * 0.45) : 0.18,
                child: Container(
                  width: widget.size * 0.96,
                  height: widget.size * 0.96,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFFF7A18)
                            .withValues(alpha: isLit ? 0.48 : 0.16),
                        blurRadius: isLit ? 32 : 16,
                        spreadRadius: isLit ? 4 : 0,
                      ),
                    ],
                  ),
                ),
              ),

              // Ring Oranye Berputar (Anime Energy Ring)
              AnimatedBuilder(
                animation: _ringCtrl,
                builder: (context, child) {
                  return Transform.rotate(
                    angle: _ringCtrl.value * 2 * math.pi,
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 240),
                      opacity: isLit ? 1.0 : 0.36,
                      child: Container(
                        width: avatarSize + 10,
                        height: avatarSize + 10,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: SweepGradient(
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
                  );
                },
              ),

              // Avatar Furina dengan Audio-Reactive Dimming & Transisi Anime
              AnimatedScale(
                scale: scale,
                duration: const Duration(milliseconds: 120),
                curve: Curves.easeOutCubic,
                child: Container(
                  width: avatarSize,
                  height: avatarSize,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(0xFF1A120C),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ColorFiltered(
                    colorFilter: ColorFilter.mode(
                      isLit
                          ? Colors.transparent
                          : Colors.black.withValues(alpha: 0.42),
                      BlendMode.darken,
                    ),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, anim) {
                        return FadeTransition(
                          opacity: anim,
                          child: ScaleTransition(
                            scale: Tween<double>(begin: 0.95, end: 1.0)
                                .animate(anim),
                            child: child,
                          ),
                        );
                      },
                      child: Image.asset(
                        currentAsset,
                        key: ValueKey<String>(currentAsset),
                        width: avatarSize,
                        height: avatarSize,
                        fit: BoxFit.cover,
                        alignment: const Alignment(0.0, -0.35),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

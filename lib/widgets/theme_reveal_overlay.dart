import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Circular theme reveal ("The new theme opens as a circle from the sun/moon button")
/// with glowing rim & morphing Sun/Moon glyph, 100% GPU-composited.
class ThemeRevealController {
  final GlobalKey boundaryKey = GlobalKey();
  ui.Image? _oldSnapshot;
  Offset _origin = Offset.zero;
  bool _goingDark = true;
  bool _active = false;

  bool get isActive => _active;
  ui.Image? get oldSnapshot => _oldSnapshot;
  Offset get origin => _origin;
  bool get goingDark => _goingDark;

  Future<void> trigger({
    required BuildContext context,
    required Offset tapGlobalPos,
    required bool goingDark,
    required VoidCallback applyTheme,
    required TickerProvider vsync,
    required VoidCallback onStateChanged,
  }) async {
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce) {
      applyTheme();
      return;
    }

    try {
      final boundary = boundaryKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary != null) {
        final box = boundary as RenderBox;
        _origin = box.globalToLocal(tapGlobalPos);
        _oldSnapshot?.dispose();
        _oldSnapshot = await boundary.toImage(
          pixelRatio: MediaQuery.of(context).devicePixelRatio.clamp(1.0, 2.5),
        );
      }
    } catch (_) {
      _oldSnapshot = null;
    }

    _goingDark = goingDark;
    _active = true;
    applyTheme();
    onStateChanged();
  }

  void finish(VoidCallback onStateChanged) {
    _active = false;
    _oldSnapshot?.dispose();
    _oldSnapshot = null;
    onStateChanged();
  }
}

class ThemeRevealHost extends StatefulWidget {
  final ThemeRevealController controller;
  final Widget child;

  const ThemeRevealHost({
    super.key,
    required this.controller,
    required this.child,
  });

  @override
  State<ThemeRevealHost> createState() => _ThemeRevealHostState();
}

class _ThemeRevealHostState extends State<ThemeRevealHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 560),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          widget.controller.finish(() {
            if (mounted) setState(() {});
          });
        }
      });
  }

  @override
  void didUpdateWidget(covariant ThemeRevealHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller.isActive && !_anim.isAnimating) {
      _anim.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  double _easeIO(double k) {
    final c = k.clamp(0.0, 1.0);
    return c < 0.5 ? 4 * c * c * c : 1 - math.pow(-2 * c + 2, 3) / 2.0;
  }

  double _seg(double x, double a, double b) =>
      ((x - a) / (b - a)).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    if (ctrl.isActive && !_anim.isAnimating && _anim.value == 0.0) {
      _anim.forward(from: 0.0);
    }

    return Stack(
      children: [
        RepaintBoundary(
          key: ctrl.boundaryKey,
          child: widget.child,
        ),
        if (ctrl.isActive && ctrl.oldSnapshot != null)
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _anim,
                builder: (context, _) {
                  final dt = _anim.value;
                  final p = _easeIO(_seg(dt, 0.02, 0.96));
                  final e = _easeIO(_seg(dt, 0.04, 0.78));
                  final m = ctrl.goingDark ? e : (1.0 - e);
                  final rot = ctrl.goingDark
                      ? -(math.pi / 2) * (1.0 - e)
                      : (math.pi / 2) * e;
                  final size = MediaQuery.of(context).size;
                  final maxR = math.sqrt(
                        size.width * size.width + size.height * size.height,
                      ) *
                      1.05;
                  final radius = maxR * p;

                  return Stack(
                    children: [
                      // Old theme snapshot outside the growing circle
                      CustomPaint(
                        size: size,
                        painter: _InverseCircleSnapshotPainter(
                          snapshot: ctrl.oldSnapshot!,
                          center: ctrl.origin,
                          radius: radius,
                          goingDark: ctrl.goingDark,
                          progress: p,
                        ),
                      ),
                      // Morphing + rotating Sun/Moon glyph at tap origin
                      Positioned(
                        left: ctrl.origin.dx - 24,
                        top: ctrl.origin.dy - 24,
                        width: 48,
                        height: 48,
                        child: Opacity(
                          opacity: (1.0 - _seg(dt, 0.72, 1.0)).clamp(0.0, 1.0),
                          child: Transform.rotate(
                            angle: rot,
                            child: CustomPaint(
                              painter: _SunMoonGlyphPainter(m: m),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

class _InverseCircleSnapshotPainter extends CustomPainter {
  final ui.Image snapshot;
  final Offset center;
  final double radius;
  final bool goingDark;
  final double progress;

  _InverseCircleSnapshotPainter({
    required this.snapshot,
    required this.center,
    required this.radius,
    required this.goingDark,
    required this.progress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Draw old snapshot everywhere EXCEPT inside the growing reveal circle
    final outer = Path()..addRect(Offset.zero & size);
    final hole = Path()
      ..addOval(Rect.fromCircle(center: center, radius: radius));
    final masked = Path.combine(PathOperation.difference, outer, hole);

    canvas.save();
    canvas.clipPath(masked);
    paintImage(
      canvas: canvas,
      rect: Offset.zero & size,
      image: snapshot,
      fit: BoxFit.fill,
    );
    canvas.restore();

    // 2. Glowing rim along the expanding circle edge
    if (progress > 0.005 && progress < 0.995) {
      final rimColor =
          goingDark ? const Color(0xFFA99BFF) : const Color(0xFFFFD166);
      final glowColor =
          goingDark ? const Color(0xFF6E5BFF) : const Color(0xFFF5A524);
      final alpha = (0.85 * (1.0 - progress)).clamp(0.0, 1.0);

      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = glowColor.withValues(alpha: alpha * 0.65)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
      );
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = rimColor.withValues(alpha: alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
    }
  }

  @override
  bool shouldRepaint(_InverseCircleSnapshotPainter old) =>
      old.radius != radius || old.progress != progress;
}

class _SunMoonGlyphPainter extends CustomPainter {
  final double m; // 0 = sun, 1 = moon

  _SunMoonGlyphPainter({required this.m});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final color = Color.lerp(
      const Color(0xFFDB8A0A),
      const Color(0xFFA99BFF),
      m,
    )!;

    // 8 rays
    final s = 1.0 - m;
    final rayAlpha = (2.0 * s).clamp(0.0, 1.0);
    if (rayAlpha > 0.01) {
      final rayPaint = Paint()
        ..color = color.withValues(alpha: rayAlpha)
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round;
      for (int i = 0; i < 8; i++) {
        final ang = i * (math.pi / 4);
        final r1 = 10.5;
        final r2 = 10.5 + 4.2 * s;
        canvas.drawLine(
          Offset(center.dx + r1 * math.cos(ang), center.dy + r1 * math.sin(ang)),
          Offset(center.dx + r2 * math.cos(ang), center.dy + r2 * math.sin(ang)),
          rayPaint,
        );
      }
    }

    // Core circle + destination-out crescent bite
    canvas.saveLayer(Offset.zero & size, Paint());
    final coreR = 7.0 + (10.5 - 7.0) * m;
    canvas.drawCircle(center, coreR, Paint()..color = color);

    final biteX = center.dx + (18.0 + (5.2 - 18.0) * m);
    final biteY = center.dy + (-18.0 + (-5.2 + 18.0) * m);
    final biteR = 6.0 + (9.0 - 6.0) * m;
    canvas.drawCircle(
      Offset(biteX, biteY),
      biteR,
      Paint()..blendMode = BlendMode.dstOut,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SunMoonGlyphPainter old) => old.m != m;
}

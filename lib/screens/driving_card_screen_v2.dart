import 'dart:math' as math;
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:share_plus/share_plus.dart';

import '../core/design_tokens.dart';
import '../services/firebase_service.dart';
import '../services/language_service.dart';
import '../services/road_matching_service.dart';
import '../services/theme_service.dart';
import '../features/nearby_places/nearby_places.dart';
import '../widgets/ui/db_ui.dart';

// ─────────────────────────────────────────────
//  PALETTE
// ─────────────────────────────────────────────
const _orange = Color(0xFFF26B1D);
const _green = Color(0xFF10B981);
const _yellow = Color(0xFFF59E0B);
const _red = Color(0xFFEF4444);
const _blue = Color(0xFF3B82F6);
const _purple = Color(0xFF8B5CF6);

// ─────────────────────────────────────────────
//  ACHIEVEMENT MODEL
// ─────────────────────────────────────────────
class DrivingAchievementV2 {
  final String tag;
  final String emoji;
  final Color color;
  const DrivingAchievementV2(this.tag, this.emoji, this.color);
}

List<DrivingAchievementV2> computeDrivingAchievementsV2({
  required int durationSeconds,
  required int drivingScore,
  required int totalMicrosleeps,
  required int totalDrowsy,
  required int totalYawns,
  required bool isFirstSession,
  DateTime? startedAt,
}) {
  final results = <DrivingAchievementV2>[];
  final h = (startedAt ?? DateTime.now()).toLocal().hour;

  if (drivingScore >= 85 && totalMicrosleeps == 0) {
    results.add(
      DrivingAchievementV2(LanguageService.instance.s.alertDriverTag, '', _blue),
    );
  }
  if (totalMicrosleeps == 0 && totalDrowsy == 0) {
    results.add(
      DrivingAchievementV2(LanguageService.instance.s.zeroFatigueTag, '', _green),
    );
  }
  final isEn = LanguageService.instance.isEnglish;
  if (h >= 21 || h < 5) {
    results.add(
      DrivingAchievementV2(isEn ? '#NightDriver' : '#PengemudiMalam', '', _purple),
    );
  } else if (h >= 5 && h < 8) {
    results.add(
      DrivingAchievementV2(isEn ? '#EarlyBird' : '#BangunPagi', '', _yellow),
    );
  }
  if (isFirstSession) {
    results.add(
      DrivingAchievementV2(isEn ? '#FirstDrive' : '#PertamaBergerak', '', _orange),
    );
  }

  if (results.isEmpty) {
    results.add(
      DrivingAchievementV2(LanguageService.instance.s.stayAlertTag, '', _orange),
    );
  }

  return results.take(3).toList();
}

// ─────────────────────────────────────────────
//  SCORE RING PAINTER
// ─────────────────────────────────────────────
class _ScoreRingPainter extends CustomPainter {
  final double progress;
  final Color color;
  final Color trackColor;
  _ScoreRingPainter(this.progress, this.color, this.trackColor);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 5;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = trackColor
        ..strokeWidth = 5.5
        ..style = PaintingStyle.stroke,
    );

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      Paint()
        ..color = color
        ..strokeWidth = 5.5
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_ScoreRingPainter old) =>
      old.progress != progress ||
      old.color != color ||
      old.trackColor != trackColor;
}

// ─────────────────────────────────────────────
//  POLAROID MAP CARD (Centrally Framed Photo Aesthetic)
// ─────────────────────────────────────────────
// ─────────────────────────────────────────────
//  POLAROID MAP CARD (Centrally Framed Photo Aesthetic with Interactive Pan & Zoom)
// ─────────────────────────────────────────────
class _PolaroidMapCard extends StatefulWidget {
  final double? centerLat;
  final double? centerLng;
  final double? startLat;
  final double? startLng;
  final List<Map<String, double>>? routePoints;
  final double? distanceKm;
  final bool isSharing;
  final bool isDark;
  final bool previewMode;
  final ValueChanged<bool>? onInteractionChanged;

  const _PolaroidMapCard({
    this.centerLat,
    this.centerLng,
    this.startLat,
    this.startLng,
    this.routePoints,
    this.distanceKm,
    this.isSharing = false,
    this.isDark = true,
    this.previewMode = false,
    this.onInteractionChanged,
  });

  @override
  State<_PolaroidMapCard> createState() => _PolaroidMapCardState();
}

class _PolaroidMapCardState extends State<_PolaroidMapCard> {
  double? _userCenterLat;
  double? _userCenterLng;
  int? _userZoom;
  bool _hasUserInteracted = false;

  // Gesture tracking
  Offset _scaleStartFocal = Offset.zero;
  double _scaleStartCenterLat = 0.0;
  double _scaleStartCenterLng = 0.0;
  double _scaleStartZoom = 15.0;

  static Offset _latLngToPixel(double lat, double lng, int z) {
    final n = (1 << z).toDouble() * 256.0;
    final x = (lng + 180.0) / 360.0 * n;
    final latRad = lat.clamp(-85.0511, 85.0511) * math.pi / 180.0;
    final y =
        (1.0 - math.log(math.tan(latRad) + 1.0 / math.cos(latRad)) / math.pi) /
        2.0 *
        n;
    return Offset(x, y);
  }

  static Map<String, double> _pixelToLatLng(double px, double py, int z) {
    final n = (1 << z).toDouble() * 256.0;
    final lng = (px / n) * 360.0 - 180.0;
    final u = math.pi * (1.0 - 2.0 * (py / n));
    final sinhU = (math.exp(u) - math.exp(-u)) / 2.0;
    final latRad = math.atan(sinhU);
    final lat = latRad * 180.0 / math.pi;
    return {
      'lat': lat.clamp(-85.0511, 85.0511),
      'lng': lng.clamp(-180.0, 180.0),
    };
  }

  /// Hitung zoom adaptif agar Start, Finish, dan seluruh rute memiliki ruang bernapas luas
  /// dan badge FINISH tidak mepet / mentok ke tepi atas layar.
  int _calculateAdaptiveZoom({
    required double minLat,
    required double maxLat,
    required double minLng,
    required double maxLng,
  }) {
    final latDiff = (maxLat - minLat).abs();
    final lngDiff = (maxLng - minLng).abs();
    if (latDiff < 0.0001 && lngDiff < 0.0001) {
      return 15;
    }

    // Viewport Polaroid ~310px lebar x ~224px tinggi.
    // Beri batas lega (maxSpanX: 180, maxSpanY: 110)
    // agar pin Start & Finish memiliki margin leluasa (minimal 50-60px dari border atas/bawah)
    const double maxSpanX = 180.0;
    const double maxSpanY = 110.0;

    for (int z = 16; z >= 8; z--) {
      final n = (1 << z).toDouble();
      final spanX = (lngDiff / 360.0) * n * 256.0;

      double mercatorY(double deg) {
        final rad = deg.clamp(-85.0511, 85.0511) * math.pi / 180.0;
        return (1.0 - math.log(math.tan(rad) + 1.0 / math.cos(rad)) / math.pi) /
            2.0 *
            n *
            256.0;
      }

      final spanY = (mercatorY(minLat) - mercatorY(maxLat)).abs();

      if (spanX <= maxSpanX && spanY <= maxSpanY) {
        return z;
      }
    }
    return 8;
  }

  @override
  Widget build(BuildContext context) {
    // 1. Titik Finish (Destinasi Akhir Perjalanan)
    final fLat = widget.centerLat ?? -6.2088;
    final fLng = widget.centerLng ?? 106.8456;

    // 2. Titik Start (Awal Keberangkatan)
    double sLat =
        widget.startLat ??
        (widget.routePoints != null && widget.routePoints!.isNotEmpty
            ? widget.routePoints!.first['lat']!
            : fLat);
    double sLng =
        widget.startLng ??
        (widget.routePoints != null && widget.routePoints!.isNotEmpty
            ? widget.routePoints!.first['lng']!
            : fLng);

    final double sDisplacement = haversineM(sLat, sLng, fLat, fLng);
    final bool isStationary =
        widget.distanceKm == null ||
        widget.distanceKm! < 0.10 ||
        (widget.routePoints == null || widget.routePoints!.length < 2) ||
        sDisplacement < 50.0;

    // Jika diam di tempat, satukan titik awal dan akhir tanpa offset palsu
    if (isStationary) {
      sLat = fLat;
      sLng = fLng;
    } else if ((sLat - fLat).abs() < 0.00005 &&
        (sLng - fLng).abs() < 0.00005) {
      sLat = fLat - 0.0020;
      sLng = fLng - 0.0020;
    }

    // 3. Kumpulkan semua titik untuk kalkulasi Bounding Box auto-fit
    final allPoints = <Map<String, double>>[
      {'lat': sLat, 'lng': sLng},
      {'lat': fLat, 'lng': fLng},
    ];
    if (widget.routePoints != null && widget.routePoints!.isNotEmpty) {
      for (final p in widget.routePoints!) {
        final pLat = p['lat'];
        final pLng = p['lng'];
        if (pLat != null && pLng != null && (pLat != 0.0 || pLng != 0.0)) {
          allPoints.add({'lat': pLat, 'lng': pLng});
        }
      }
    }

    double minLat = allPoints.first['lat']!;
    double maxLat = allPoints.first['lat']!;
    double minLng = allPoints.first['lng']!;
    double maxLng = allPoints.first['lng']!;

    for (final p in allPoints) {
      final pLat = p['lat']!;
      final pLng = p['lng']!;
      if (pLat < minLat) minLat = pLat;
      if (pLat > maxLat) maxLat = pLat;
      if (pLng < minLng) minLng = pLng;
      if (pLng > maxLng) maxLng = pLng;
    }

    // Titik tengah geografis default (Midpoint rute)
    final autoCenterLat = (minLat + maxLat) / 2.0;
    final autoCenterLng = (minLng + maxLng) / 2.0;

    // Zoom adaptif default
    final autoZoom = isStationary
        ? 16
        : _calculateAdaptiveZoom(
            minLat: minLat,
            maxLat: maxLat,
            minLng: minLng,
            maxLng: maxLng,
          );

    // Titik tengah & zoom efektif (mempertahankan hasil geser/zoom pengguna)
    final mapCenterLat = _userCenterLat ?? autoCenterLat;
    final mapCenterLng = _userCenterLng ?? autoCenterLng;
    final zoom = _userZoom ?? autoZoom;

    final matBg = widget.isDark
        ? DbColors.darkSurfaceMuted
        : const Color(0xFFF8FAFC);
    final matBorder = widget.isDark ? DbColors.darkBorder : DbColors.border;
    final captionInk = widget.isDark ? Colors.white : DbColors.ink;
    final captionMuted =
        widget.isDark ? const Color(0xFF94A3B8) : DbColors.inkMuted;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: matBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: matBorder, width: 1),
      ),
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Inner Interactive Map Window (Pan & Pinch-Zoom)
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: AspectRatio(
              aspectRatio: 1.42,
              child: Listener(
                onPointerDown: (_) {
                  widget.onInteractionChanged?.call(true);
                },
                onPointerUp: (_) {
                  widget.onInteractionChanged?.call(false);
                },
                onPointerCancel: (_) {
                  widget.onInteractionChanged?.call(false);
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onScaleStart: (details) {
                    _scaleStartFocal = details.localFocalPoint;
                    _scaleStartCenterLat = mapCenterLat;
                    _scaleStartCenterLng = mapCenterLng;
                    _scaleStartZoom = zoom.toDouble();
                  },
                  onScaleUpdate: (details) {
                    // 1. Pan (Pergeseran Peta)
                    final delta = details.localFocalPoint - _scaleStartFocal;
                    if (delta.dx != 0 || delta.dy != 0) {
                      final startPx = _latLngToPixel(
                        _scaleStartCenterLat,
                        _scaleStartCenterLng,
                        zoom,
                      );
                      final newPx = Offset(
                        startPx.dx - delta.dx,
                        startPx.dy - delta.dy,
                      );
                      final newCoord = _pixelToLatLng(newPx.dx, newPx.dy, zoom);
                      _userCenterLat = newCoord['lat'];
                      _userCenterLng = newCoord['lng'];
                      _hasUserInteracted = true;
                    }

                    // 2. Pinch to Zoom
                    if (details.scale != 1.0) {
                      final zDelta = (math.log(details.scale) / math.ln2);
                      final newZ = (_scaleStartZoom + zDelta).round().clamp(
                        9,
                        18,
                      );
                      if (newZ != zoom) {
                        _userZoom = newZ;
                        _hasUserInteracted = true;
                      }
                    }
                    setState(() {});
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // 1. Single High-Resolution Unified Tile Image (Pusat di mapCenter)
                      _buildTileMap(mapCenterLat, mapCenterLng, zoom),

                      // 2. Atmospheric Vignette Overlay
                      Positioned.fill(
                        child: Container(
                          decoration: BoxDecoration(
                            gradient: RadialGradient(
                              center: Alignment.center,
                              radius: 0.95,
                              colors: [
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.12),
                              ],
                            ),
                          ),
                        ),
                      ),

                      // 3. Strava-style Route Overlay (Start Pin, Finish Pin, & Glowing Polyline)
                      _buildStravaRouteOverlay(
                        mapCenterLat: mapCenterLat,
                        mapCenterLng: mapCenterLng,
                        sLat: sLat,
                        sLng: sLng,
                        fLat: fLat,
                        fLng: fLng,
                        z: zoom,
                        isStationary: isStationary,
                      ),

                      // 4. Subtle Touch Hint (hidden during share)
                      if (!widget.isSharing && !_hasUserInteracted)
                        Positioned(
                          top: 8,
                          left: 8,
                          child: IgnorePointer(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.touch_app_rounded,
                                    size: 12,
                                    color: Colors.white,
                                  ),
                                  SizedBox(width: 4),
                                  Text(
                                    'Geser / Zoom',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),

                      // 5. Floating 36px Zoom & Reset Controller Pills (hidden on PNG export)
                      if (!widget.isSharing)
                        Positioned(
                          right: 8,
                          bottom: 8,
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.16),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                InkWell(
                                  onTap: () {
                                    setState(() {
                                      _hasUserInteracted = true;
                                      _userZoom = (zoom + 1).clamp(9, 18);
                                      _userCenterLat ??= mapCenterLat;
                                      _userCenterLng ??= mapCenterLng;
                                    });
                                  },
                                  borderRadius: BorderRadius.circular(12),
                                  child: const SizedBox(
                                    width: 34,
                                    height: 34,
                                    child: Icon(
                                      Icons.add_rounded,
                                      size: 18,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                                Container(
                                  width: 1,
                                  height: 16,
                                  color: Colors.white24,
                                ),
                                InkWell(
                                  onTap: () {
                                    setState(() {
                                      _hasUserInteracted = true;
                                      _userZoom = (zoom - 1).clamp(9, 18);
                                      _userCenterLat ??= mapCenterLat;
                                      _userCenterLng ??= mapCenterLng;
                                    });
                                  },
                                  borderRadius: BorderRadius.circular(12),
                                  child: const SizedBox(
                                    width: 34,
                                    height: 34,
                                    child: Icon(
                                      Icons.remove_rounded,
                                      size: 18,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                                if (_hasUserInteracted) ...[
                                  Container(
                                    width: 1,
                                    height: 16,
                                    color: Colors.white24,
                                  ),
                                  InkWell(
                                    onTap: () {
                                      setState(() {
                                        _hasUserInteracted = false;
                                        _userCenterLat = null;
                                        _userCenterLng = null;
                                        _userZoom = null;
                                      });
                                    },
                                    borderRadius: BorderRadius.circular(12),
                                    child: const SizedBox(
                                      width: 34,
                                      height: 34,
                                      child: Icon(
                                        Icons.center_focus_strong_rounded,
                                        size: 17,
                                        color: _orange,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Adaptive Map Caption Strip (11px legible, Dark & Light Mode)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Row(
                  children: [
                    const Icon(
                      Icons.location_on_rounded,
                      size: 14,
                      color: _orange,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        '${fLat.toStringAsFixed(4)}, ${fLng.toStringAsFixed(4)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: captionMuted,
                          fontFeatures: const [ui.FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                isStationary
                    ? (LanguageService.instance.isEnglish
                        ? 'Location'
                        : 'Titik Lokasi')
                    : (LanguageService.instance.isEnglish
                        ? 'Trip Route'
                        : 'Rute Perjalanan'),
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: captionInk,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Peta OSM / CartoDB Dark & Light adaptif: tile gelap di Dark Mode, tile terang di Light Mode.
  Widget _buildTileMap(double lat, double lng, int z) {
    if (widget.previewMode) {
      return CustomPaint(
        painter: _PreviewStreetMapPainter(isDark: widget.isDark),
      );
    }
    final n = (1 << z).toDouble();
    final xf = (lng + 180.0) / 360.0 * n;
    final latRad = lat * math.pi / 180.0;
    final yf =
        (1.0 - math.log(math.tan(latRad) + 1.0 / math.cos(latRad)) / math.pi) /
        2.0 *
        n;
    final x0 = xf.floor();
    final y0 = yf.floor();
    const ts = 256.0;
    const headers = {'User-Agent': 'DrivingBuddy/1.0 (com.drivingbuddy)'};
    final fallbackBg =
        widget.isDark ? const Color(0xFF111827) : const Color(0xFFE2E8F0);

    return LayoutBuilder(
      builder: (context, c) {
        final cx = c.maxWidth / 2;
        final cy = c.maxHeight / 2;
        final tiles = <Widget>[];
        for (var dx = -2; dx <= 2; dx++) {
          for (var dy = -2; dy <= 2; dy++) {
            final tx = x0 + dx;
            final ty = y0 + dy;
            if (ty < 0 || ty >= n) continue;
            final wx = (((tx % n) + n) % n).toInt();
            final osmUrl = 'https://tile.openstreetmap.org/$z/$wx/$ty.png';
            tiles.add(
              Positioned(
                left: cx + (tx - xf) * ts,
                top: cy + (ty - yf) * ts,
                width: ts,
                height: ts,
                child: Image.network(
                  osmUrl,
                  headers: headers,
                  fit: BoxFit.fill,
                  errorBuilder: (c, e, s) => ColoredBox(color: fallbackBg),
                ),
              ),
            );
          }
        }
        final mapLayer = ClipRect(
          child: Stack(
            children: [
              Positioned.fill(child: ColoredBox(color: fallbackBg)),
              ...tiles,
            ],
          ),
        );
        if (!widget.isDark) return mapLayer;
        // Subtle dark-slate inversion matrix on free OSM tiles (zero API key needed)
        return ColorFiltered(
          colorFilter: const ColorFilter.matrix(<double>[
            -0.82, 0, 0, 0, 222,
            0, -0.82, 0, 0, 226,
            0, 0, -0.76, 0, 234,
            0, 0, 0, 1, 0,
          ]),
          child: mapLayer,
        );
      },
    );
  }

  /// Gambar rute ala Strava dengan Titik Start Hijau, Titik Finish Oranye, dan Garis Polyline GPS Asli
  Widget _buildStravaRouteOverlay({
    required double mapCenterLat,
    required double mapCenterLng,
    required double sLat,
    required double sLng,
    required double fLat,
    required double fLng,
    required int z,
    required bool isStationary,
  }) {
    if (isStationary) {
      final n = (1 << z).toDouble();
      final xf = (mapCenterLng + 180.0) / 360.0 * n;
      final latRad = mapCenterLat.clamp(-85.0511, 85.0511) * math.pi / 180.0;
      final yf =
          (1.0 -
              math.log(math.tan(latRad) + 1.0 / math.cos(latRad)) / math.pi) /
          2.0 *
          n;
      const ts = 256.0;

      return LayoutBuilder(
        builder: (context, c) {
          final cx = c.maxWidth / 2;
          final cy = c.maxHeight / 2;
          final px = (fLng + 180.0) / 360.0 * n;
          final pRad = fLat * math.pi / 180.0;
          final py =
              (1.0 -
                  math.log(math.tan(pRad) + 1.0 / math.cos(pRad)) / math.pi) /
              2.0 *
              n;
          final pinP = Offset(cx + (px - xf) * ts, cy + (py - yf) * ts);

          return Stack(
            children: [
              Positioned(
                left: pinP.dx - 18,
                top: pinP.dy - 18,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white, width: 1.5),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black45,
                        blurRadius: 5,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.location_on_rounded,
                        size: 11,
                        color: Color(0xFFF26B1D),
                      ),
                      const SizedBox(width: 3),
                      Text(
                        LanguageService.instance.isEnglish
                            ? 'LOCATION'
                            : 'LOKASI',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 7.5,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      );
    }
    final n = (1 << z).toDouble();
    final xf = (mapCenterLng + 180.0) / 360.0 * n;
    final latRad = mapCenterLat.clamp(-85.0511, 85.0511) * math.pi / 180.0;
    final yf =
        (1.0 - math.log(math.tan(latRad) + 1.0 / math.cos(latRad)) / math.pi) /
        2.0 *
        n;
    const ts = 256.0;

    return LayoutBuilder(
      builder: (context, c) {
        final cx = c.maxWidth / 2;
        final cy = c.maxHeight / 2;

        Offset toPixel(double pLat, double pLng) {
          final px = (pLng + 180.0) / 360.0 * n;
          final pRad = pLat * math.pi / 180.0;
          final py =
              (1.0 -
                  math.log(math.tan(pRad) + 1.0 / math.cos(pRad)) / math.pi) /
              2.0 *
              n;
          return Offset(cx + (px - xf) * ts, cy + (py - yf) * ts);
        }

        final startP = toPixel(sLat, sLng);
        final finishP = toPixel(fLat, fLng);

        List<Offset> polylinePixels = [];
        if (widget.routePoints != null && widget.routePoints!.length >= 2) {
          polylinePixels = widget.routePoints!
              .map((pt) => toPixel(pt['lat']!, pt['lng']!))
              .toList();
        }

        return Stack(
          children: [
            // Polyline Rute GPS (Mengikuti lekukan jalan jika ada data breadcrumbs)
            CustomPaint(
              size: Size(c.maxWidth, c.maxHeight),
              painter: _StravaRoutePainter(
                start: startP,
                finish: finishP,
                points: polylinePixels.isNotEmpty ? polylinePixels : null,
              ),
            ),

            // Titik Start (Hijau)
            Positioned(
              left: startP.dx - 14,
              top: startP.dy - 14,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF059669),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.white, width: 1.5),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black38,
                      blurRadius: 4,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.flag_rounded, size: 9, color: Colors.white),
                    SizedBox(width: 2),
                    Text(
                      'START',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 7,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Titik Finish (Oranye / Navigasi Pin)
            Positioned(
              left: finishP.dx - 16,
              top: finishP.dy - 16,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF26B1D),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white, width: 1.5),
                      boxShadow: const [
                        BoxShadow(
                          color: Colors.black45,
                          blurRadius: 5,
                          offset: Offset(0, 2),
                        ),
                      ],
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.sports_score_rounded,
                          size: 10,
                          color: Colors.white,
                        ),
                        SizedBox(width: 2),
                        Text(
                          'FINISH',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 7,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StravaRoutePainter extends CustomPainter {
  final Offset start;
  final Offset finish;
  final List<Offset>? points;

  _StravaRoutePainter({required this.start, required this.finish, this.points});

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();

    if (points != null && points!.length >= 2) {
      // Gambar Polyline GPS Asli persis mengikuti kelokan jalan
      path.moveTo(points!.first.dx, points!.first.dy);
      for (int i = 1; i < points!.length; i++) {
        path.lineTo(points![i].dx, points![i].dy);
      }
    } else {
      // Fallback kurva natural jika data breadcrumbs belum terisi penuh
      path.moveTo(start.dx, start.dy);
      final midX = (start.dx + finish.dx) / 2 + 18;
      final midY = (start.dy + finish.dy) / 2 - 14;
      path.quadraticBezierTo(midX, midY, finish.dx, finish.dy);
    }

    // Glow luar
    final glowPaint = Paint()
      ..color = const Color(0xFFF97316).withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, glowPaint);

    // Garis Utama Rute Oranye Strava
    final linePaint = Paint()
      ..color = const Color(0xFFF26B1D)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, linePaint);

    // Garis Tengah Putih Halus
    final innerPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, innerPaint);
  }

  @override
  bool shouldRepaint(_StravaRoutePainter old) =>
      old.start != start || old.finish != finish || old.points != points;
}

// ─────────────────────────────────────────────
//  MAIN SCREEN
// ─────────────────────────────────────────────
class DrivingCardScreenV2 extends StatefulWidget {
  final int durationSeconds;
  final int drivingScore;
  final int totalMicrosleeps;
  final int totalDrowsy;
  final int totalYawns;
  final double distanceKm;
  final double avgSpeedKmh;
  final double? maxSpeedKmh;
  final bool isFirstSession;
  final DateTime? startedAt;
  final String? sessionId;
  final double? lastLat;
  final double? lastLng;
  final double? startLat;
  final double? startLng;
  final List<Map<String, double>>? routePoints;
  final bool previewMode;
  final bool? previewDarkOverride;

  const DrivingCardScreenV2({
    super.key,
    required this.durationSeconds,
    required this.drivingScore,
    required this.totalMicrosleeps,
    required this.totalDrowsy,
    required this.totalYawns,
    this.distanceKm = 0,
    this.avgSpeedKmh = 0,
    this.maxSpeedKmh,
    this.isFirstSession = false,
    this.startedAt,
    this.sessionId,
    this.lastLat,
    this.lastLng,
    this.startLat,
    this.startLng,
    this.routePoints,
    this.previewMode = false,
    this.previewDarkOverride,
  });

  @override
  State<DrivingCardScreenV2> createState() => _DrivingCardScreenV2State();
}

class _DrivingCardScreenV2State extends State<DrivingCardScreenV2>
    with SingleTickerProviderStateMixin {
  final GlobalKey _cardRepaintKey = GlobalKey();
  bool _isSharing = false;
  bool _isMapInteracting = false;
  bool? _cardDarkOverride;
  late final String _randomBg;
  late final int _randomTagSeed;
  late AnimationController _ctrl;
  late Animation<double> _scoreAnim;

  static const List<String> _cardBackgrounds = [
    'assets/images/card_bg.png',
    'assets/images/CardBG0.jpg',
    'assets/images/CardBG1.jpg',
    'assets/images/CardBG2.jpg',
    'assets/images/CardBG3.jpg',
    'assets/images/CardBG4.jpg',
    'assets/images/CardBG5.jpg',
  ];

  double? _resolvedStartLat;
  double? _resolvedStartLng;
  double? _resolvedLastLat;
  double? _resolvedLastLng;
  List<Map<String, double>>? _resolvedRoutePoints;

  bool get _isDark =>
      _cardDarkOverride ??
      widget.previewDarkOverride ??
      ThemeService.instance.isDarkMode;

  @override
  void initState() {
    super.initState();
    final rng = math.Random();
    _randomBg = widget.previewMode
        ? _cardBackgrounds[2]
        : _cardBackgrounds[rng.nextInt(_cardBackgrounds.length)];
    _randomTagSeed = rng.nextInt(10000);
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 760),
    );
    _scoreAnim = CurvedAnimation(
      parent: _ctrl,
      curve: const Cubic(0.16, 1, 0.3, 1),
    );
    if (widget.previewMode) {
      _ctrl.value = 1.0;
    } else {
      _ctrl.forward();
    }

    _resolvedStartLat = widget.startLat;
    _resolvedStartLng = widget.startLng;
    _resolvedLastLat = widget.lastLat;
    _resolvedLastLng = widget.lastLng;

    if (widget.routePoints != null && widget.routePoints!.length >= 3) {
      _resolvedRoutePoints = RoadMatchingService.smoothTrajectory(
        widget.routePoints!,
      );
    } else {
      _resolvedRoutePoints = widget.routePoints;
    }

    if (!widget.previewMode) {
      _resolveGpsCoordinates();
    }
  }

  Future<void> _resolveGpsCoordinates() async {
    // Ambil koordinat awal dari breadcrumbs jika startLat masih null
    if (_resolvedStartLat == null &&
        _resolvedRoutePoints != null &&
        _resolvedRoutePoints!.isNotEmpty) {
      _resolvedStartLat = _resolvedRoutePoints!.first['lat'];
      _resolvedStartLng = _resolvedRoutePoints!.first['lng'];
    }
    if (_resolvedLastLat == null &&
        _resolvedRoutePoints != null &&
        _resolvedRoutePoints!.isNotEmpty) {
      _resolvedLastLat = _resolvedRoutePoints!.last['lat'];
      _resolvedLastLng = _resolvedRoutePoints!.last['lng'];
    }

    // 1. Cek apakah koordinat sudah ada dan valid
    final hasValidLast =
        _resolvedLastLat != null &&
        _resolvedLastLng != null &&
        (_resolvedLastLat! != -6.2088 || _resolvedLastLng! != 106.8456);
    final hasValidStart =
        _resolvedStartLat != null && _resolvedStartLng != null;

    if (hasValidLast && hasValidStart) {
      return;
    }

    // 2. Coba fetch koordinat dari Firestore session jika sessionId ada
    if (widget.sessionId != null && AuthService.isLoggedIn) {
      try {
        final uid = AuthService.currentUser?.uid;
        if (uid != null) {
          final doc = await firestore
              .collection('users')
              .doc(uid)
              .collection('sessions')
              .doc(widget.sessionId)
              .get();
          if (doc.exists && doc.data() != null) {
            final data = doc.data()!;
            final sLat = (data['startLat'] ?? data['start_lat']) as num?;
            final sLng = (data['startLng'] ?? data['start_lng']) as num?;
            final eLat =
                (data['endLat'] ??
                        data['end_lat'] ??
                        data['lastLat'] ??
                        data['last_lat'])
                    as num?;
            final eLng =
                (data['endLng'] ??
                        data['end_lng'] ??
                        data['lastLng'] ??
                        data['last_lng'])
                    as num?;
            List<Map<String, double>>? rPoints;
            if (data['routePoints'] is List) {
              rPoints = (data['routePoints'] as List)
                  .map(
                    (p) => {
                      'lat': ((p['lat'] ?? p['latitude']) as num).toDouble(),
                      'lng': ((p['lng'] ?? p['longitude']) as num).toDouble(),
                    },
                  )
                  .toList();
            }

            if (eLat != null && eLng != null) {
              if (mounted) {
                setState(() {
                  _resolvedStartLat = sLat?.toDouble();
                  _resolvedStartLng = sLng?.toDouble();
                  _resolvedLastLat = eLat.toDouble();
                  _resolvedLastLng = eLng.toDouble();
                  _resolvedRoutePoints = rPoints ?? _resolvedRoutePoints;
                });
                return;
              }
            }
          }
        }
      } catch (e) {
        debugPrint('DrivingCard fetch session GPS error: ');
      }
    }

    // 3. Fallback: Ambil posisi GPS perangkat via GeolocatorLocationProvider (bekerja di Huawei / No-GMS)
    try {
      final provider = GeolocatorLocationProvider();
      final fix = await provider.currentFix(
        timeout: const Duration(seconds: 4),
      );
      if (fix != null && fix.isValid && mounted) {
        setState(() {
          _resolvedLastLat = fix.lat;
          _resolvedLastLng = fix.lng;
          _resolvedStartLat ??= fix.lat - 0.0018;
          _resolvedStartLng ??= fix.lng - 0.0022;
        });
      }
    } catch (e) {
      debugPrint(
        'GeolocatorLocationProvider currentFix in DrivingCard error: ',
      );
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  String _formatDuration(int totalSeconds) {
    if (totalSeconds < 60) return '$totalSeconds d';
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    final s = totalSeconds % 60;
    if (h > 0) return '${h}j ${m}m';
    if (s > 0) return '${m}m ${s}d';
    return '${m}m';
  }

  Color get _scoreColor {
    final s = widget.drivingScore;
    if (s >= 80) return _green;
    if (s >= 55) return _yellow;
    return _red;
  }

  String get _scoreLabel {
    final s = widget.drivingScore;
    final strings = LanguageService.instance.s;
    if (s >= 85) return strings.statusVerySafe;
    if (s >= 70) return strings.statusSafe;
    if (s >= 50) return strings.statusCaution;
    return strings.statusRest;
  }

  @override
  Widget build(BuildContext context) {
    final dt = (widget.startedAt ?? DateTime.now()).toLocal();
    final hour = dt.hour;
    final minute = dt.minute;
    // Format 24 Jam (00:00 - 23:59)
    final timeStr =
        '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
    final monthNamesId = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'Mei',
      'Jun',
      'Jul',
      'Agu',
      'Sep',
      'Okt',
      'Nov',
      'Des',
    ];
    final monthNamesEn = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final monthNames = LanguageService.instance.isEnglish
        ? monthNamesEn
        : monthNamesId;
    final dateStr = '${dt.day} ${monthNames[dt.month - 1]} ${dt.year}';

    final isDark = _isDark;
    final isEn = LanguageService.instance.isEnglish;
    final bg = isDark ? DbColors.darkBg : const Color(0xFFF3F5F8);
    final cardSurface = isDark
        ? DbColors.darkSurface.withValues(alpha: 0.94)
        : Colors.white.withValues(alpha: 0.94);
    final border = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.08);
    final ink = isDark ? Colors.white : DbColors.ink;
    final muted = isDark ? const Color(0xFF94A3B8) : DbColors.inkMuted;

    final achievements = computeDrivingAchievementsV2(
      durationSeconds: widget.durationSeconds,
      drivingScore: widget.drivingScore,
      totalMicrosleeps: widget.totalMicrosleeps,
      totalDrowsy: widget.totalDrowsy,
      totalYawns: widget.totalYawns,
      isFirstSession: widget.isFirstSession,
      startedAt: widget.startedAt,
    );
    final featuredAchievement = achievements.isNotEmpty
        ? achievements[_randomTagSeed % achievements.length]
        : null;

    final s = LanguageService.instance.s;
    String durVal;
    String durUnit;
    if (widget.durationSeconds < 60) {
      durVal = '${widget.durationSeconds}';
      durUnit = s.secShort;
    } else {
      final h = widget.durationSeconds ~/ 3600;
      final m = (widget.durationSeconds % 3600) ~/ 60;
      final sec = widget.durationSeconds % 60;
      if (h > 0) {
        durVal = '$h${s.hourShort} $m${s.minShort}';
        durUnit = '';
      } else if (sec > 0) {
        durVal = '$m${s.minShort} $sec${s.secShort}';
        durUnit = '';
      } else {
        durVal = '$m';
        durUnit = s.minShort;
      }
    }
    final distVal = widget.distanceKm > 0
        ? widget.distanceKm.toStringAsFixed(1)
        : '0.0';
    final distUnit = s.distUnit;
    final speedVal = widget.avgSpeedKmh > 0
        ? widget.avgSpeedKmh.toStringAsFixed(0)
        : '0';
    final speedUnit = s.speedUnit;
    final double realTopSpeed =
        (widget.maxSpeedKmh != null && widget.maxSpeedKmh! > 0)
        ? widget.maxSpeedKmh!
        : (widget.avgSpeedKmh > 0 ? widget.avgSpeedKmh * 1.15 : 0.0);
    final topSpeedVal = realTopSpeed > 0
        ? realTopSpeed.toStringAsFixed(0)
        : '0';
    final topSpeedUnit = s.speedUnit;

    final screenScrimColors = isDark
        ? [
            Colors.black.withValues(alpha: 0.65),
            Colors.black.withValues(alpha: 0.40),
            Colors.black.withValues(alpha: 0.85),
          ]
        : [
            Colors.black.withValues(alpha: 0.36),
            Colors.black.withValues(alpha: 0.14),
            Colors.black.withValues(alpha: 0.42),
          ];
    final cardFrameScrimColors = isDark
        ? [
            Colors.black.withValues(alpha: 0.50),
            Colors.black.withValues(alpha: 0.28),
            Colors.black.withValues(alpha: 0.72),
          ]
        : [
            Colors.black.withValues(alpha: 0.24),
            Colors.black.withValues(alpha: 0.10),
            Colors.black.withValues(alpha: 0.32),
          ];

    return Scaffold(
      backgroundColor: bg,
      body: Stack(
        children: [
          // Full-bleed aesthetic random wallpaper behind screen
          Positioned.fill(
            child: Image.asset(_randomBg, fit: BoxFit.cover),
          ),
          // Adaptive Dark / Light scrim so top bar & CTA remain crisp
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: screenScrimColors,
                ),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                // Clean Adaptive Top Bar (Close | Title | Theme Flip)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Row(
                    children: [
                      _CircleIconButton(
                        icon: Icons.close_rounded,
                        isDark: isDark,
                        onTap: () {
                          if (!widget.previewMode) Navigator.pop(context);
                        },
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          isEn ? 'Driving Card' : 'Kartu Berkendara',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                            shadows: [
                              Shadow(
                                color: Colors.black54,
                                blurRadius: 8,
                                offset: Offset(0, 1),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      // 1-tap Card Theme toggle (Dark <-> Light) so user can share in either theme
                      _CircleIconButton(
                        icon: isDark
                            ? Icons.light_mode_outlined
                            : Icons.dark_mode_outlined,
                        isDark: isDark,
                        onTap: () => setState(() => _cardDarkOverride = !isDark),
                      ),
                    ],
                  ),
                ),

                // Center Scrollable Shareable Driving Card
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: SingleChildScrollView(
                        physics: _isMapInteracting
                            ? const NeverScrollableScrollPhysics()
                            : const BouncingScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                        child: Column(
                          children: [
                            RepaintBoundary(
                              key: _cardRepaintKey,
                              child: Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(26),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: isDark ? 0.50 : 0.18,
                                      ),
                                      blurRadius: 26,
                                      offset: const Offset(0, 12),
                                    ),
                                  ],
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(26),
                                  child: Stack(
                                    children: [
                                      // 1. Scenic Wallpaper baked into exported PNG
                                      Positioned.fill(
                                        child: Image.asset(
                                          _randomBg,
                                          fit: BoxFit.cover,
                                        ),
                                      ),
                                      // 2. Adaptive Dark / Light atmospheric gradient
                                      Positioned.fill(
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              begin: Alignment.topCenter,
                                              end: Alignment.bottomCenter,
                                              colors: cardFrameScrimColors,
                                            ),
                                          ),
                                        ),
                                      ),
                                      // 3. Floating Crisp Card Surface
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 12,
                                        ),
                                        child: Container(
                                          decoration: BoxDecoration(
                                            color: cardSurface,
                                            borderRadius: BorderRadius.circular(20),
                                            border: Border.all(
                                              color: border,
                                              width: 1,
                                            ),
                                            boxShadow: [
                                              BoxShadow(
                                                color: Colors.black.withValues(
                                                  alpha: isDark ? 0.42 : 0.12,
                                                ),
                                                blurRadius: 18,
                                                offset: const Offset(0, 8),
                                              ),
                                            ],
                                          ),
                                          clipBehavior: Clip.antiAlias,
                                          child: Column(
                              children: [
                                // Signature 2.5px Copper top accent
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
                                      // 1. Header: Adaptive Official Logo + Crisp Date/Time
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.center,
                                        children: [
                                          Image.asset(
                                            isDark
                                                ? 'assets/images/DrivingBuddyLogo_white_tight.png'
                                                : 'assets/images/DrivingBuddyLogo_tight.png',
                                            height: 30,
                                            fit: BoxFit.contain,
                                          ),
                                          Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.end,
                                            children: [
                                              Text(
                                                timeStr,
                                                style: TextStyle(
                                                  fontSize: 18,
                                                  fontWeight: FontWeight.w800,
                                                  color: DbColors.orange,
                                                  letterSpacing: -0.3,
                                                  fontFeatures: const [
                                                    ui.FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                              Text(
                                                dateStr,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w500,
                                                  color: muted,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 14),

                                      // 2. Adaptive Interactive Route Map
                                      _PolaroidMapCard(
                                        centerLat:
                                            _resolvedLastLat ?? widget.lastLat,
                                        centerLng:
                                            _resolvedLastLng ?? widget.lastLng,
                                        startLat:
                                            _resolvedStartLat ??
                                            widget.startLat,
                                        startLng:
                                            _resolvedStartLng ??
                                            widget.startLng,
                                        routePoints:
                                            _resolvedRoutePoints ??
                                            widget.routePoints,
                                        distanceKm: widget.distanceKm,
                                        isSharing: _isSharing,
                                        isDark: isDark,
                                        previewMode: widget.previewMode,
                                        onInteractionChanged: (interacting) {
                                          if (mounted) {
                                            setState(
                                              () => _isMapInteracting =
                                                  interacting,
                                            );
                                          }
                                        },
                                      ),
                                      const SizedBox(height: 16),

                                      // 3. Editorial Hero Row: Giant Strava-style Distance + Crisp Score Ring
                                      Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.center,
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Row(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment
                                                          .baseline,
                                                  textBaseline:
                                                      TextBaseline.alphabetic,
                                                  children: [
                                                    Text(
                                                      distVal,
                                                      style: TextStyle(
                                                        fontSize: 38,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color: ink,
                                                        letterSpacing: -1.4,
                                                        height: 1.0,
                                                        fontFeatures: const [
                                                          ui.FontFeature.tabularFigures(),
                                                        ],
                                                      ),
                                                    ),
                                                    const SizedBox(width: 4),
                                                    Text(
                                                      distUnit,
                                                      style: TextStyle(
                                                        fontSize: 16,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color: muted,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                                const SizedBox(height: 4),
                                                Text(
                                                  _scoreLabel,
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w700,
                                                    color: _scoreColor,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          AnimatedBuilder(
                                            animation: _scoreAnim,
                                            builder: (context, _) {
                                              final progress =
                                                  _scoreAnim.value *
                                                  widget.drivingScore /
                                                  100;
                                              return SizedBox(
                                                width: 62,
                                                height: 62,
                                                child: CustomPaint(
                                                  painter: _ScoreRingPainter(
                                                    progress,
                                                    _scoreColor,
                                                    isDark
                                                        ? DbColors
                                                              .darkSurfaceMuted
                                                        : DbColors.surfaceMuted,
                                                  ),
                                                  child: Center(
                                                    child: Text(
                                                      '${(widget.drivingScore * _scoreAnim.value).round()}',
                                                      style: TextStyle(
                                                        color: ink,
                                                        fontSize: 20,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        fontFeatures: const [
                                                          ui.FontFeature.tabularFigures(),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 14),
                                      Divider(
                                        height: 1,
                                        thickness: 1,
                                        color: border,
                                      ),
                                      const SizedBox(height: 12),

                                      // 4. Airy 3-Column Secondary Metrics (no heavy box border, bold numbers)
                                      IntrinsicHeight(
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: _buildMetric(
                                                label: isEn ? 'Time' : 'Durasi',
                                                value: durVal,
                                                unit: durUnit,
                                                ink: ink,
                                                muted: muted,
                                              ),
                                            ),
                                            VerticalDivider(
                                              width: 8,
                                              thickness: 1,
                                              color: border,
                                            ),
                                            Expanded(
                                              child: _buildMetric(
                                                label: isEn
                                                    ? 'Avg Speed'
                                                    : 'Rata-rata',
                                                value: speedVal,
                                                unit: speedUnit,
                                                ink: ink,
                                                muted: muted,
                                              ),
                                            ),
                                            VerticalDivider(
                                              width: 8,
                                              thickness: 1,
                                              color: border,
                                            ),
                                            Expanded(
                                              child: _buildMetric(
                                                label: isEn
                                                    ? 'Top Speed'
                                                    : 'Kec. Maks',
                                                value: topSpeedVal,
                                                unit: topSpeedUnit,
                                                ink: ink,
                                                muted: muted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      Divider(
                                        height: 1,
                                        thickness: 1,
                                        color: border,
                                      ),
                                      const SizedBox(height: 10),

                                      // 5. Minimal Editorial Footer: Quiet Safety Summary + Single Random Signature Tag
                                      Row(
                                        children: [
                                          Container(
                                            width: 6.5,
                                            height: 6.5,
                                            decoration: BoxDecoration(
                                              color: widget.totalMicrosleeps > 0
                                                  ? _red
                                                  : (widget.totalDrowsy > 0
                                                      ? _yellow
                                                      : _green),
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              widget.totalMicrosleeps > 0
                                                  ? '${widget.totalMicrosleeps} Microsleep · ${widget.totalDrowsy} ${isEn ? "Drowsy" : "Kantuk"}'
                                                  : '${widget.totalDrowsy} ${isEn ? "Drowsy" : "Kantuk"} · ${widget.totalYawns} ${isEn ? "Yawns" : "Menguap"}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w600,
                                                color: muted,
                                                fontFeatures: const [
                                                  ui.FontFeature.tabularFigures(),
                                                ],
                                              ),
                                            ),
                                          ),
                                          if (featuredAchievement != null) ...[
                                            const SizedBox(width: 6),
                                            Flexible(
                                              flex: 0,
                                              child: Text(
                                                featuredAchievement.tag,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: DbColors.orange,
                                                ),
                                              ),
                                            ),
                                          ],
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
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),

                        // 6. Primary Share Button (50px thumb-friendly, sole solid orange CTA)
                        DbPressable(
                          onTap: _isSharing ? null : _onShare,
                          child: Container(
                            width: double.infinity,
                            height: 50,
                            decoration: BoxDecoration(
                              color: _isSharing
                                  ? DbColors.orange.withValues(alpha: 0.65)
                                  : DbColors.orange,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (_isSharing)
                                  const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                      valueColor: AlwaysStoppedAnimation<Color>(
                                        Colors.white,
                                      ),
                                    ),
                                  )
                                else
                                  const Icon(
                                    Icons.ios_share_rounded,
                                    size: 19,
                                    color: Colors.white,
                                  ),
                                const SizedBox(width: 8),
                                Text(
                                  _isSharing
                                      ? (isEn
                                          ? 'Preparing Card...'
                                          : 'Menyiapkan Kartu...')
                                      : LanguageService
                                            .instance
                                            .s
                                            .shareDrivingCard,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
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
    );
  }

  Widget _buildMetric({
    required String label,
    required String value,
    String unit = '',
    required Color ink,
    required Color muted,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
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
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: ink,
                  fontFeatures: const [ui.FontFeature.tabularFigures()],
                ),
              ),
              if (unit.isNotEmpty) ...[
                const SizedBox(width: 2),
                Text(
                  unit,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: muted,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _onShare() async {
    if (_isSharing) return;
    setState(() => _isSharing = true);

    // Beri jeda 120ms agar Flutter merender ulang widget tree dengan isSharing: true
    // sehingga tombol kontrol zoom in, zoom out, dan relocate di peta tersembunyi
    await Future.delayed(const Duration(milliseconds: 120));
    await WidgetsBinding.instance.endOfFrame;

    final isEn = LanguageService.instance.isEnglish;
    final shareText = isEn
        ? '🚗 Driving session completed with Driving Buddy!\n'
              '⏱ Duration: ${_formatDuration(widget.durationSeconds)}\n'
              '🏆 Safety Score: ${widget.drivingScore}/100 — $_scoreLabel\n'
              '😴 Microsleep: ${widget.totalMicrosleeps}x | Drowsy: ${widget.totalDrowsy}x | Yawn: ${widget.totalYawns}x\n\n'
              'Stay focused and prioritize driving safety with DrivingBuddy!'
        : '🚗 Sesi berkendara bersama Driving Buddy selesai!\n'
              '⏱ Waktu: ${_formatDuration(widget.durationSeconds)}\n'
              '🏆 Skor Keselamatan: ${widget.drivingScore}/100 — $_scoreLabel\n'
              '😴 Microsleep: ${widget.totalMicrosleeps}x | Kantuk: ${widget.totalDrowsy}x | Menguap: ${widget.totalYawns}x\n\n'
              'Tetap fokus dan utamakan keselamatan berkendara dengan DrivingBuddy!';

    try {
      final boundary =
          _cardRepaintKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary != null) {
        final ui.Image image = await boundary.toImage(pixelRatio: 2.5);
        final ByteData? byteData = await image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (byteData != null) {
          final tempDir = await getTemporaryDirectory();
          final file = File(
            '${tempDir.path}/kartu_berkendara_${DateTime.now().millisecondsSinceEpoch}.png',
          );
          await file.writeAsBytes(byteData.buffer.asUint8List());

          if (mounted) setState(() => _isSharing = false);

          await Share.shareXFiles([XFile(file.path)], text: shareText);
          return;
        }
      }
    } catch (e) {
      debugPrint('Error export kartu berkendara image: $e');
    } finally {
      if (mounted) setState(() => _isSharing = false);
    }

    // Fallback share teks jika render gambar gagal
    await Share.share(shareText);
  }
}

class _CircleIconButton extends StatelessWidget {
  final IconData icon;
  final bool isDark;
  final VoidCallback onTap;

  const _CircleIconButton({
    required this.icon,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return DbPressable(
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: isDark ? DbColors.darkSurface : DbColors.bg,
          shape: BoxShape.circle,
          border: Border.all(
            color: isDark ? DbColors.darkBorder : DbColors.border,
          ),
        ),
        child: Icon(
          icon,
          color: isDark ? Colors.white : DbColors.ink,
          size: 19,
        ),
      ),
    );
  }
}

/// Deterministic minimalist dark/light street-map vector canvas for offline Playwright previews.
class _PreviewStreetMapPainter extends CustomPainter {
  final bool isDark;
  _PreviewStreetMapPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final bg = isDark ? const Color(0xFF101622) : const Color(0xFFEDF1F7);
    final park = isDark ? const Color(0xFF142422) : const Color(0xFFDCEEE3);
    final water = isDark ? const Color(0xFF122136) : const Color(0xFFD6E6FA);
    final majorRoad = isDark ? const Color(0xFF283449) : Colors.white;
    final minorRoad = isDark
        ? const Color(0xFF1B2436)
        : const Color(0xFFF7F9FC);

    canvas.drawRect(Offset.zero & size, Paint()..color = bg);

    // Subtle park & river polygons
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(size.width * 0.06, size.height * 0.10, size.width * 0.28, size.height * 0.30),
        const Radius.circular(14),
      ),
      Paint()..color = park,
    );
    final river = Path()
      ..moveTo(size.width * 0.72, 0)
      ..quadraticBezierTo(size.width * 0.80, size.height * 0.5, size.width * 0.68, size.height)
      ..lineTo(size.width * 0.84, size.height)
      ..quadraticBezierTo(size.width * 0.94, size.height * 0.5, size.width * 0.86, 0)
      ..close();
    canvas.drawPath(river, Paint()..color = water);

    // Minor street grid
    final minorPaint = Paint()
      ..color = minorRoad
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;
    for (double f = 0.15; f < 0.95; f += 0.18) {
      canvas.drawLine(
        Offset(0, size.height * f),
        Offset(size.width, size.height * (f + 0.05)),
        minorPaint,
      );
      canvas.drawLine(
        Offset(size.width * f, 0),
        Offset(size.width * (f - 0.04), size.height),
        minorPaint,
      );
    }

    // Major arterial roads
    final majorPaint = Paint()
      ..color = majorRoad
      ..strokeWidth = 5.5
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    canvas.drawLine(
      Offset(0, size.height * 0.62),
      Offset(size.width, size.height * 0.38),
      majorPaint,
    );
    canvas.drawLine(
      Offset(size.width * 0.36, 0),
      Offset(size.width * 0.52, size.height),
      majorPaint,
    );
  }

  @override
  bool shouldRepaint(_PreviewStreetMapPainter old) => old.isDark != isDark;
}

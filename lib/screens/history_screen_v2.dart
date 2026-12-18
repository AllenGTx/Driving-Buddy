import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../core/design_tokens.dart';
import 'driving_card_screen_v2.dart';
import '../models/account_config.dart';
import '../services/firebase_service.dart';
import '../services/language_service.dart';
import '../services/theme_service.dart';
import '../widgets/ui/db_ui.dart';
import 'settings_screen.dart';

enum HistoryFilterTab { summary, today, thisWeek, thisMonth, all }

class HistoryScreenV2 extends StatefulWidget {
  final bool isActive;
  final bool previewMode;
  final HistoryFilterTab previewTab;
  final bool? previewDarkOverride;

  const HistoryScreenV2({
    super.key,
    this.isActive = true,
    this.previewMode = false,
    this.previewTab = HistoryFilterTab.summary,
    this.previewDarkOverride,
  });

  @override
  State<HistoryScreenV2> createState() => _HistoryScreenV2State();
}

class _HistoryScreenV2State extends State<HistoryScreenV2> {
  List<Map<String, dynamic>> _sessions = [];
  bool _isLoading = true;
  String? _userName;
  late HistoryFilterTab _activeTab;
  int _tabDirection = 1;
  int _wheelAnimSeed = 0;
  final ScrollController _chipScrollCtrl = ScrollController();

  bool get _isDark =>
      widget.previewDarkOverride ?? ThemeService.instance.isDarkMode;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.previewTab;
    if (_activeTab == HistoryFilterTab.all ||
        _activeTab == HistoryFilterTab.thisMonth) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_chipScrollCtrl.hasClients) {
          _chipScrollCtrl.jumpTo(_chipScrollCtrl.position.maxScrollExtent);
        }
      });
    }
    if (widget.previewMode) {
      _userName = 'Ronova';
      _sessions = _buildPreviewSessions();
      _isLoading = false;
      return;
    }
    _loadData();
  }

  @override
  void didUpdateWidget(covariant HistoryScreenV2 oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.previewMode) return;
    if (widget.isActive && !oldWidget.isActive) {
      setState(() => _wheelAnimSeed++);
      _loadData();
    }
  }

  @override
  void dispose() {
    _chipScrollCtrl.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _buildPreviewSessions() {
    final now = DateTime.now();
    return [
      {
        'id': 'p1',
        'started_at': now.subtract(const Duration(hours: 2)).toIso8601String(),
        'duration_seconds': 2520,
        'distance_km': 28.4,
        'avg_speed_kmh': 58.0,
        'max_speed_kmh': 84.0,
        'driving_score': 94,
        'total_drowsy_events': 0,
        'total_microsleeps': 0,
        'total_yawns': 1,
        'avg_ear': 0.31,
      },
      {
        'id': 'p2',
        'started_at': now.subtract(const Duration(days: 1, hours: 3)).toIso8601String(),
        'duration_seconds': 3780,
        'distance_km': 46.2,
        'avg_speed_kmh': 62.0,
        'max_speed_kmh': 92.0,
        'driving_score': 86,
        'total_drowsy_events': 1,
        'total_microsleeps': 0,
        'total_yawns': 2,
        'avg_ear': 0.29,
      },
      {
        'id': 'p3',
        'started_at': now.subtract(const Duration(days: 4)).toIso8601String(),
        'duration_seconds': 5100,
        'distance_km': 71.5,
        'avg_speed_kmh': 66.0,
        'max_speed_kmh': 98.0,
        'driving_score': 74,
        'total_drowsy_events': 2,
        'total_microsleeps': 1,
        'total_yawns': 3,
        'avg_ear': 0.26,
      },
      {
        'id': 'p4',
        'started_at': now.subtract(const Duration(days: 12)).toIso8601String(),
        'duration_seconds': 1980,
        'distance_km': 19.8,
        'avg_speed_kmh': 48.0,
        'max_speed_kmh': 72.0,
        'driving_score': 96,
        'total_drowsy_events': 0,
        'total_microsleeps': 0,
        'total_yawns': 0,
        'avg_ear': 0.32,
      },
    ];
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      final sessions = await SessionService.getUserSessions();
      final name = await AuthService.getUserName();
      if (mounted) {
        setState(() {
          _sessions = sessions;
          _userName = name;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('Error load history: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  List<Map<String, dynamic>> _filteredSessions(HistoryFilterTab tab) {
    if (tab == HistoryFilterTab.all || tab == HistoryFilterTab.summary) {
      return _sessions;
    }
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final weekStart = todayStart.subtract(Duration(days: now.weekday - 1));
    final monthStart = DateTime(now.year, now.month, 1);

    return _sessions.where((s) {
      final raw = s['started_at'] as String?;
      if (raw == null) return false;
      final dt = DateTime.tryParse(raw)?.toLocal();
      if (dt == null) return false;
      return switch (tab) {
        HistoryFilterTab.today => !dt.isBefore(todayStart),
        HistoryFilterTab.thisWeek => !dt.isBefore(weekStart),
        HistoryFilterTab.thisMonth => !dt.isBefore(monthStart),
        _ => true,
      };
    }).toList();
  }

  Future<void> _deleteSingleSession(String sessionId) async {
    final isDark = _isDark;
    final isEn = LanguageService.instance.isEnglish;
    final surface = isDark ? DbColors.darkSurface : DbColors.bg;
    final ink = isDark ? Colors.white : DbColors.ink;
    final muted = isDark ? const Color(0xFF94A3B8) : DbColors.inkMuted;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          isEn ? 'Delete Session?' : 'Hapus Sesi?',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 17,
            color: ink,
          ),
        ),
        content: Text(
          isEn
              ? 'This trip record will be permanently removed.'
              : 'Data perjalanan ini akan dihapus permanen.',
          style: TextStyle(color: muted, fontSize: 13, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              LanguageService.instance.s.cancel,
              style: TextStyle(color: muted, fontWeight: FontWeight.w600),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: DbColors.danger,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              LanguageService.instance.s.delete,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );

    if (confirm == true) {
      if (widget.previewMode) {
        setState(() {
          _sessions.removeWhere((s) => (s['id'] ?? '').toString() == sessionId);
        });
        return;
      }
      final success = await SessionService.deleteSession(sessionId);
      if (success && mounted) {
        setState(() {
          _sessions.removeWhere((s) => (s['id'] ?? '').toString() == sessionId);
        });
        showDbToast(
          context,
          message: isEn
              ? 'Trip session deleted.'
              : 'Sesi perjalanan berhasil dihapus.',
          icon: Icons.delete_outline_rounded,
          accentColor: DbColors.danger,
        );
      }
    }
  }

  Future<void> _clearAllHistory() async {
    if (_sessions.isEmpty) return;
    final isDark = _isDark;
    final isEn = LanguageService.instance.isEnglish;
    final surface = isDark ? DbColors.darkSurface : DbColors.bg;
    final ink = isDark ? Colors.white : DbColors.ink;
    final muted = isDark ? const Color(0xFF94A3B8) : DbColors.inkMuted;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          isEn ? 'Clear All History?' : 'Bersihkan Semua Riwayat?',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 17,
            color: ink,
          ),
        ),
        content: Text(
          isEn
              ? 'All trip telemetry records will be permanently removed.'
              : 'Seluruh riwayat perjalanan akan dikosongkan permanen.',
          style: TextStyle(color: muted, fontSize: 13, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              LanguageService.instance.s.cancel,
              style: TextStyle(color: muted, fontWeight: FontWeight.w600),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: DbColors.danger,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              isEn ? 'Clear All' : 'Hapus Semua',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );

    if (confirm == true) {
      if (widget.previewMode) {
        setState(() => _sessions.clear());
        return;
      }
      setState(() => _isLoading = true);
      final success = await SessionService.clearAllSessions();
      if (success && mounted) {
        setState(() {
          _sessions.clear();
          _isLoading = false;
        });
        showDbToast(
          context,
          message: isEn
              ? 'All trip history cleared.'
              : 'Seluruh riwayat perjalanan dibersihkan.',
          icon: Icons.delete_sweep_rounded,
          accentColor: DbColors.danger,
        );
      } else if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _openDrivingCard(Map<String, dynamic> session) async {
    if (widget.previewMode) return;
    final isDark = _isDark;
    final isEn = LanguageService.instance.isEnglish;
    final hasNet = await SessionService.hasInternetConnection();
    if (!hasNet && mounted) {
      final surface = isDark ? DbColors.darkSurface : DbColors.bg;
      final ink = isDark ? Colors.white : DbColors.ink;
      final muted = isDark ? const Color(0xFF94A3B8) : DbColors.inkMuted;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          title: Row(
            children: [
              const Icon(Icons.wifi_off_rounded, color: DbColors.orange),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isEn ? 'Connection Required' : 'Koneksi Diperlukan',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                    color: ink,
                  ),
                ),
              ),
            ],
          ),
          content: Text(
            isEn
                ? 'Driving Card requires internet to load OpenStreetMap tiles.'
                : 'Kartu Berkendara membutuhkan koneksi internet untuk memuat peta OpenStreetMap.',
            style: TextStyle(fontSize: 13, height: 1.4, color: muted),
          ),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: DbColors.orange,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () => Navigator.pop(ctx),
              child: Text(
                isEn ? 'Understood' : 'Mengerti',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      );
      return;
    }
    if (!mounted) return;
    final score = (session['driving_score'] as num?)?.toInt() ?? 100;
    final duration = (session['duration_seconds'] as num?)?.toInt() ?? 0;
    final distKm = (session['distance_km'] as num?)?.toDouble() ?? 0.0;
    final avgSpeed = (session['avg_speed_kmh'] as num?)?.toDouble() ?? 0.0;
    final topSpeed =
        ((session['maxSpeedKmh'] ??
                    session['max_speed_kmh'] ??
                    (avgSpeed > 0 ? avgSpeed * 1.15 : 0.0))
                as num)
            .toDouble();
    final drowsy = (session['total_drowsy_events'] as num?)?.toInt() ?? 0;
    final micro = (session['total_microsleeps'] as num?)?.toInt() ?? 0;
    final yawn = (session['total_yawns'] as num?)?.toInt() ?? 0;

    // Native iOS interactive left-edge drag-to-go-back with list parallax
    Navigator.push(
      context,
      CupertinoPageRoute(
        builder: (_) => DrivingCardScreenV2(
          durationSeconds: duration,
          drivingScore: score,
          totalMicrosleeps: micro,
          totalDrowsy: drowsy,
          totalYawns: yawn,
          distanceKm: distKm,
          avgSpeedKmh: avgSpeed,
          maxSpeedKmh: topSpeed,
          startedAt: session['started_at'] != null
              ? DateTime.tryParse(session['started_at'] as String)
              : null,
          sessionId: session['id'] as String?,
          startLat: (session['startLat'] ?? session['start_lat']) != null
              ? ((session['startLat'] ?? session['start_lat']) as num)
                    .toDouble()
              : null,
          startLng: (session['startLng'] ?? session['start_lng']) != null
              ? ((session['startLng'] ?? session['start_lng']) as num)
                    .toDouble()
              : null,
          lastLat:
              (session['endLat'] ??
                      session['end_lat'] ??
                      session['lastLat'] ??
                      session['last_lat']) !=
                  null
              ? ((session['endLat'] ??
                        session['end_lat'] ??
                        session['lastLat'] ??
                        session['last_lat'])
                    as num)
                    .toDouble()
              : null,
          lastLng:
              (session['endLng'] ??
                      session['end_lng'] ??
                      session['lastLng'] ??
                      session['last_lng']) !=
                  null
              ? ((session['endLng'] ??
                        session['end_lng'] ??
                        session['lastLng'] ??
                        session['last_lng'])
                    as num)
                    .toDouble()
              : null,
          routePoints: (session['routePoints'] is List)
              ? (session['routePoints'] as List)
                    .map(
                      (p) => {
                        'lat': ((p['lat'] ?? p['latitude']) as num).toDouble(),
                        'lng': ((p['lng'] ?? p['longitude']) as num).toDouble(),
                      },
                    )
                    .toList()
              : null,
        ),
      ),
    );
  }

  String _formatDuration(int seconds) {
    final isEn = LanguageService.instance.isEnglish;
    if (seconds == 0) return isEn ? '0m' : '0 mnt';
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    if (h > 0) return isEn ? '${h}h ${m}m' : '${h}j ${m}m';
    return isEn ? '${m}m' : '$m mnt';
  }

  String _formatDate(String? isoDate) {
    if (isoDate == null) return '-';
    final dt = DateTime.tryParse(isoDate)?.toLocal();
    if (dt == null) return '-';
    final now = DateTime.now();
    final timeStr =
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    final dayDiff = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(dt.year, dt.month, dt.day)).inDays;
    final isEn = LanguageService.instance.isEnglish;
    if (dayDiff == 0) return isEn ? 'Today, $timeStr' : 'Hari Ini, $timeStr';
    if (dayDiff == 1) {
      return isEn ? 'Yesterday, $timeStr' : 'Kemarin, $timeStr';
    }
    const monthsId = [
      'Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun',
      'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des',
    ];
    const monthsEn = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final m = (isEn ? monthsEn : monthsId)[dt.month - 1];
    return '${dt.day} $m ${dt.year}, $timeStr';
  }

  Color _scoreColor(int score) {
    if (score >= 80) return DbColors.success;
    if (score >= 55) return DbColors.warning;
    return DbColors.danger;
  }

  String _scoreGrade(int score, bool isEn) {
    if (score >= 85) return isEn ? 'Excellent' : 'Sangat Fokus';
    if (score >= 70) return isEn ? 'Good' : 'Baik';
    if (score >= 55) return isEn ? 'Moderate' : 'Cukup';
    return isEn ? 'Needs Rest' : 'Perlu Istirahat';
  }

  int _avgScoreOf(List<Map<String, dynamic>> list) {
    if (list.isEmpty) return 0;
    final total = list.fold<int>(
      0,
      (sum, s) => sum + ((s['driving_score'] as num?)?.toInt() ?? 100),
    );
    return (total / list.length).round();
  }

  int _totalSecondsOf(List<Map<String, dynamic>> list) => list.fold<int>(
    0,
    (sum, s) => sum + ((s['duration_seconds'] as num?)?.toInt() ?? 0),
  );

  double _totalDistOf(List<Map<String, dynamic>> list) => list.fold<double>(
    0.0,
    (sum, s) => sum + ((s['distance_km'] as num?)?.toDouble() ?? 0.0),
  );

  double _avgSpeedOf(List<Map<String, dynamic>> list) {
    final moving = list
        .map((s) => (s['avg_speed_kmh'] as num?)?.toDouble() ?? 0.0)
        .where((v) => v > 0)
        .toList();
    if (moving.isEmpty) return 0.0;
    return moving.reduce((a, b) => a + b) / moving.length;
  }

  double _avgEarOf(List<Map<String, dynamic>> list) {
    final samples = list
        .map((s) => (s['avg_ear'] as num?)?.toDouble() ?? 0.0)
        .where((v) => v > 0.05)
        .toList();
    if (samples.isEmpty) return 0.30;
    return samples.reduce((a, b) => a + b) / samples.length;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        ThemeService.instance,
        LanguageService.instance,
      ]),
      builder: (context, _) {
        final isDark = _isDark;
        final isEn = LanguageService.instance.isEnglish;
        final bg = isDark ? DbColors.darkBg : const Color(0xFFF6F7F9);
        final filtered = _filteredSessions(_activeTab);

        return Scaffold(
          backgroundColor: bg,
          body: Column(
            children: [
              _buildTopBar(isDark, isEn),
              _buildFilterChipsBar(isDark, isEn),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: widget.previewMode ? () async {} : _loadData,
                  color: DbColors.orange,
                  child: _isLoading
                      ? const Center(
                          child: CircularProgressIndicator(
                            color: DbColors.orange,
                            strokeWidth: 2.5,
                          ),
                        )
                      : AnimatedSwitcher(
                          duration: DbMotion.of(
                            context,
                            const Duration(milliseconds: 220),
                          ),
                          switchInCurve: const Cubic(0.23, 1, 0.32, 1),
                          switchOutCurve: const Cubic(0.23, 1, 0.32, 1),
                          transitionBuilder: (child, anim) {
                            final reduce =
                                MediaQuery.maybeDisableAnimationsOf(context) ??
                                false;
                            if (reduce) return child;
                            final isIncoming =
                                child.key ==
                                (_activeTab == HistoryFilterTab.summary
                                    ? const ValueKey('tab_summary')
                                    : ValueKey(
                                        filtered.isEmpty
                                            ? 'empty_${_activeTab.name}'
                                            : 'list_${_activeTab.name}',
                                      ));
                            final dx = isIncoming
                                ? 0.06 * _tabDirection
                                : -0.04 * _tabDirection;
                            return FadeTransition(
                              opacity: anim,
                              child: SlideTransition(
                                position: Tween<Offset>(
                                  begin: Offset(dx, 0),
                                  end: Offset.zero,
                                ).animate(anim),
                                child: child,
                              ),
                            );
                          },
                          child: _activeTab == HistoryFilterTab.summary
                              ? _buildSummaryView(isDark, isEn)
                              : _buildFilteredListView(
                                  filtered,
                                  isDark,
                                  isEn,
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

  Widget _buildTopBar(bool isDark, bool isEn) {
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
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: [
              Image.asset(
                isDark
                    ? 'assets/images/DrivingBuddyLogo_white_tight.png'
                    : 'assets/images/DrivingBuddyLogo_tight.png',
                height: 28,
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
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      isEn ? 'History' : 'Riwayat',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: ink,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      '${_sessions.length} ${isEn ? "trips recorded" : "sesi tercatat"}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: muted,
                        fontFeatures: const [ui.FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              if (_sessions.isNotEmpty) ...[
                _DestructiveIconButton(
                  icon: Icons.delete_sweep_outlined,
                  size: 38,
                  iconSize: 19,
                  hasSurface: true,
                  isDark: isDark,
                  borderColor: border,
                  mutedColor: muted,
                  onTap: _clearAllHistory,
                ),
                const SizedBox(width: 8),
              ],
              _buildProfileAvatar(isDark),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProfileAvatar(bool isDark) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        AccountConfig.photoNotifier,
        AccountConfig.googlePhotoNotifier,
        AccountConfig.nameNotifier,
      ]),
      builder: (context, _) {
        final effective = widget.previewMode
            ? null
            : AccountConfig.resolveDisplayPhoto();
        final rawName = widget.previewMode
            ? 'Ronova'
            : (AccountConfig.nameNotifier.value.isNotEmpty
                ? AccountConfig.nameNotifier.value
                : (_userName ?? AuthService.currentUserName ?? 'P'));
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
            width: 36,
            height: 36,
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

  Widget _buildFilterChipsBar(bool isDark, bool isEn) {
    final bg = isDark ? DbColors.darkBg : const Color(0xFFF6F7F9);
    final surface = isDark ? DbColors.darkSurface : DbColors.bg;
    final border = isDark ? DbColors.darkBorder : DbColors.border;
    final muted = isDark ? const Color(0xFF94A3B8) : DbColors.inkMuted;

    final tabs = [
      (HistoryFilterTab.summary, isEn ? 'Summary' : 'Ringkasan'),
      (HistoryFilterTab.today, isEn ? 'Today' : 'Hari Ini'),
      (HistoryFilterTab.thisWeek, isEn ? 'This Week' : 'Minggu Ini'),
      (HistoryFilterTab.thisMonth, isEn ? 'This Month' : 'Bulan Ini'),
      (HistoryFilterTab.all, isEn ? 'All' : 'Semua'),
    ];

    return Container(
      color: bg,
      padding: const EdgeInsets.fromLTRB(0, 12, 0, 8),
      child: SingleChildScrollView(
        controller: _chipScrollCtrl,
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            for (int i = 0; i < tabs.length; i++) ...[
              if (i > 0) const SizedBox(width: 7),
              DbPressable(
                onTap: () {
                  final next = tabs[i].$1;
                  if (next == _activeTab) return;
                  setState(() {
                    _tabDirection = next.index >= _activeTab.index ? 1 : -1;
                    _activeTab = next;
                  });
                },
                child: AnimatedContainer(
                  duration: DbMotion.of(context, DbMotion.fast),
                  curve: const Cubic(0.23, 1, 0.32, 1),
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _activeTab == tabs[i].$1 ? DbColors.orange : surface,
                    borderRadius: BorderRadius.circular(DbRadius.pill),
                    border: Border.all(
                      color: _activeTab == tabs[i].$1
                          ? DbColors.orange
                          : border,
                      width: 1,
                    ),
                  ),
                  child: Text(
                    tabs[i].$2,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: _activeTab == tabs[i].$1
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: _activeTab == tabs[i].$1 ? Colors.white : muted,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // Tab 1: Ringkasan (Visual-First Wheel Hero + Separated Averages vs Totals + 1 Latest Trip)
  Widget _buildSummaryView(bool isDark, bool isEn) {
    final surface = isDark ? DbColors.darkSurface : DbColors.bg;
    final border = isDark ? DbColors.darkBorder : DbColors.border;
    final ink = isDark ? Colors.white : DbColors.ink;
    final muted = isDark ? const Color(0xFF94A3B8) : DbColors.inkMuted;

    final avgScore = _avgScoreOf(_sessions);
    final totalSec = _totalSecondsOf(_sessions);
    final totalDist = _totalDistOf(_sessions);
    final avgSpeed = _avgSpeedOf(_sessions);
    final avgEar = _avgEarOf(_sessions);
    final totalDrowsy = _sessions.fold<int>(
      0,
      (sum, s) =>
          sum +
          ((s['total_drowsy_events'] as num?)?.toInt() ?? 0) +
          ((s['total_microsleeps'] as num?)?.toInt() ?? 0),
    );
    final totalYawn = _sessions.fold<int>(
      0,
      (sum, s) => sum + ((s['total_yawns'] as num?)?.toInt() ?? 0),
    );
    final scoreColor = _sessions.isEmpty ? muted : _scoreColor(avgScore);

    return ListView(
      key: const ValueKey('tab_summary'),
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
      children: [
        // 1. Visual Hero Wheel Card ("Design Roda" with subtle automotive photo scrim in Dark Mode)
        Container(
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: border, width: 1),
            boxShadow: isDark ? null : DbShadow.card,
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              // Unified subtle automotive photographic backdrop in BOTH Dark & Light Mode
              Positioned.fill(
                child: Opacity(
                  opacity: isDark ? 0.22 : 0.14,
                  child: Image.asset(
                    'assets/images/hero_2.jpg',
                    fit: BoxFit.cover,
                  ),
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: isDark
                          ? [
                              DbColors.darkSurface.withValues(alpha: 0.72),
                              DbColors.darkSurface.withValues(alpha: 0.94),
                            ]
                          : [
                              Colors.white.withValues(alpha: 0.78),
                              Colors.white.withValues(alpha: 0.95),
                            ],
                    ),
                  ),
                ),
              ),
              Column(
                children: [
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
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              isEn ? 'Alertness' : 'Kewaspadaan',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: ink,
                              ),
                            ),
                            Text(
                              _sessions.isEmpty
                                  ? (isEn ? 'No data' : 'Belum ada data')
                                  : _scoreGrade(avgScore, isEn),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: scoreColor,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // Refined Automotive Wheel Gauge with clockwise speedometer sweep animation
                        RepaintBoundary(
                          child: SizedBox(
                            width: 134,
                            height: 134,
                            child: TweenAnimationBuilder<double>(
                              key: ValueKey('wheel_$_wheelAnimSeed'),
                              tween: Tween<double>(
                                begin:
                                    widget.previewMode ? avgScore / 100.0 : 0.0,
                                end: (avgScore / 100.0).clamp(0.0, 1.0),
                              ),
                              duration: DbMotion.of(
                                context,
                                const Duration(milliseconds: 900),
                              ),
                              curve: const Cubic(0.16, 1, 0.3, 1),
                              builder: (_, val, _) {
                                return CustomPaint(
                                  painter: _AlertnessWheelPainter(
                                    progress: val,
                                    trackColor: isDark
                                        ? Colors.white.withValues(alpha: 0.09)
                                        : DbColors.ink.withValues(alpha: 0.07),
                                    tickColor: isDark
                                        ? Colors.white.withValues(alpha: 0.14)
                                        : DbColors.ink.withValues(alpha: 0.10),
                                    activeColor: _sessions.isEmpty
                                        ? muted
                                        : DbColors.orange,
                                  ),
                                  child: Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.baseline,
                                          textBaseline: TextBaseline.alphabetic,
                                          children: [
                                            Text(
                                              '${(val * 100).round()}',
                                              style: TextStyle(
                                                fontSize: 30,
                                                fontWeight: FontWeight.w800,
                                                color: ink,
                                                letterSpacing: -1.0,
                                                height: 1.0,
                                                fontFeatures: const [
                                                  ui.FontFeature.tabularFigures(),
                                                ],
                                              ),
                                            ),
                                            Text(
                                              '%',
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                                color: muted,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          isEn ? 'Focus' : 'Skor Fokus',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w500,
                                            color: muted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Divider(height: 1, thickness: 1, color: border),
                        const SizedBox(height: 12),

                        // 3-Column Cumulative Totals
                        IntrinsicHeight(
                          child: Row(
                            children: [
                              Expanded(
                                child: _buildSummaryStatCol(
                                  label: isEn ? 'Trips' : 'Sesi',
                                  value: '${_sessions.length}',
                                  ink: ink,
                                  muted: muted,
                                ),
                              ),
                              VerticalDivider(
                                width: 16,
                                thickness: 1,
                                color: border,
                              ),
                              Expanded(
                                child: _buildSummaryStatCol(
                                  label: isEn ? 'Time' : 'Durasi',
                                  value: _formatDuration(totalSec),
                                  ink: ink,
                                  muted: muted,
                                ),
                              ),
                              VerticalDivider(
                                width: 16,
                                thickness: 1,
                                color: border,
                              ),
                              Expanded(
                                child: _buildSummaryStatCol(
                                  label: isEn ? 'Distance' : 'Jarak',
                                  value: '${totalDist.toStringAsFixed(1)} km',
                                  ink: ink,
                                  muted: muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. Clearly Separated Averages vs Alert Totals (compact, low-text 2-column Bento)
        Row(
          children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: border, width: 1),
                  boxShadow: isDark ? null : DbShadow.card,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isEn ? 'Averages' : 'Rata-rata',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: muted,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _buildCompactStatLine(
                      glyph: _TelemetryGlyph.ear,
                      accent: DbColors.success,
                      value: avgEar.toStringAsFixed(2),
                      unit: 'EAR',
                      isDark: isDark,
                      ink: ink,
                      muted: muted,
                    ),
                    const SizedBox(height: 10),
                    _buildCompactStatLine(
                      glyph: _TelemetryGlyph.speed,
                      accent: DbColors.orange,
                      value: avgSpeed.toStringAsFixed(0),
                      unit: 'km/j',
                      isDark: isDark,
                      ink: ink,
                      muted: muted,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: border, width: 1),
                  boxShadow: isDark ? null : DbShadow.card,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isEn ? 'Total Alerts' : 'Total Peringatan',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: muted,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _buildCompactStatLine(
                      glyph: _TelemetryGlyph.drowsy,
                      accent:
                          totalDrowsy > 0 ? DbColors.danger : DbColors.success,
                      value: '${totalDrowsy}x',
                      unit: isEn ? 'Drowsy' : 'Kantuk',
                      isDark: isDark,
                      ink: ink,
                      muted: muted,
                    ),
                    const SizedBox(height: 10),
                    _buildCompactStatLine(
                      glyph: _TelemetryGlyph.yawn,
                      accent: totalYawn > 0 ? DbColors.warning : muted,
                      value: '${totalYawn}x',
                      unit: isEn ? 'Yawns' : 'Menguap',
                      isDark: isDark,
                      ink: ink,
                      muted: muted,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),

        // 3. Single Latest Trip Preview (only 1 item + See all -> Semua tab)
        if (_sessions.isNotEmpty) ...[
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                isEn ? 'Latest Trip' : 'Terbaru',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
              DbPressable(
                onTap: () {
                  setState(() => _activeTab = HistoryFilterTab.all);
                  if (_chipScrollCtrl.hasClients) {
                    _chipScrollCtrl.animateTo(
                      _chipScrollCtrl.position.maxScrollExtent,
                      duration: DbMotion.of(context, DbMotion.fast),
                      curve: const Cubic(0.23, 1, 0.32, 1),
                    );
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    isEn ? 'See all' : 'Lihat semua',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: DbColors.orange,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: border, width: 1),
              boxShadow: isDark ? null : DbShadow.card,
            ),
            clipBehavior: Clip.antiAlias,
            child: _buildCompactTripRow(_sessions.first, isDark, isEn),
          ),
        ],
      ],
    );
  }

  Widget _buildCompactStatLine({
    required _TelemetryGlyph glyph,
    required Color accent,
    required String value,
    required String unit,
    required bool isDark,
    required Color ink,
    required Color muted,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: isDark ? 0.16 : 0.11),
            borderRadius: BorderRadius.circular(7),
          ),
          alignment: Alignment.center,
          child: CustomPaint(
            size: const Size(14, 14),
            painter: _TelemetryGlyphPainter(glyph: glyph, color: accent),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: value,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: ink,
                    fontFeatures: const [ui.FontFeature.tabularFigures()],
                  ),
                ),
                const TextSpan(text: ' '),
                TextSpan(
                  text: unit,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: muted,
                  ),
                ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryStatCol({
    required String label,
    required String value,
    required Color ink,
    required Color muted,
  }) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: ink,
            letterSpacing: -0.3,
            fontFeatures: const [ui.FontFeature.tabularFigures()],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 2),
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
      ],
    );
  }

  // Tabs 2-5: Filtered Trip List View
  Widget _buildFilteredListView(
    List<Map<String, dynamic>> list,
    bool isDark,
    bool isEn,
  ) {
    final surface = isDark ? DbColors.darkSurface : DbColors.bg;
    final border = isDark ? DbColors.darkBorder : DbColors.border;
    final ink = isDark ? Colors.white : DbColors.ink;
    final muted = isDark ? const Color(0xFF94A3B8) : DbColors.inkMuted;

    if (list.isEmpty) {
      final emptyMsg = switch (_activeTab) {
        HistoryFilterTab.today =>
          isEn ? 'No trips recorded today' : 'Belum ada perjalanan hari ini',
        HistoryFilterTab.thisWeek =>
          isEn ? 'No trips this week' : 'Belum ada perjalanan minggu ini',
        HistoryFilterTab.thisMonth =>
          isEn ? 'No trips this month' : 'Belum ada perjalanan bulan ini',
        _ =>
          isEn ? 'No trip history yet' : 'Belum ada riwayat perjalanan',
      };
      return ListView(
        key: ValueKey('empty_${_activeTab.name}'),
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 80),
        children: [
          Column(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: isDark
                      ? DbColors.darkSurfaceMuted
                      : DbColors.surfaceMuted,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.directions_car_outlined,
                  size: 28,
                  color: muted,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                emptyMsg,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                isEn
                    ? 'Start a trip in Driving Mode to see it here.'
                    : 'Mulai sesi di Mode Berkendara untuk mencatat perjalanan.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ],
          ),
        ],
      );
    }

    final avg = _avgScoreOf(list);
    final dist = _totalDistOf(list);

    return ListView(
      key: ValueKey('list_${_activeTab.name}'),
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
      children: [
        // Compact Period Summary Strip
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border, width: 1),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${list.length} ${isEn ? "trips" : "sesi"} · ${dist.toStringAsFixed(1)} km',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: ink,
                  fontFeatures: const [ui.FontFeature.tabularFigures()],
                ),
              ),
              Text(
                '${isEn ? "Avg" : "Rata-rata"} $avg%',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: _scoreColor(avg),
                  fontFeatures: const [ui.FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        // Apple Fitness / Strava-style Grouped Low-Text Trip List (tapping any row opens Driving Card)
        Container(
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: border, width: 1),
            boxShadow: isDark ? null : DbShadow.card,
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (int i = 0; i < list.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    thickness: 1,
                    indent: 70,
                    endIndent: 14,
                    color: border,
                  ),
                _buildCompactTripRow(list[i], isDark, isEn),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // Ultra-scannable Visual-First, Low-Text Trip Row (Apple Fitness / Strava pattern: mini score ring + unit-led numbers + tap whole row -> Driving Card)
  Widget _buildCompactTripRow(
    Map<String, dynamic> session,
    bool isDark,
    bool isEn,
  ) {
    final ink = isDark ? Colors.white : DbColors.ink;
    final muted = isDark ? const Color(0xFF94A3B8) : DbColors.inkMuted;

    final score = (session['driving_score'] as num?)?.toInt() ?? 100;
    final duration = (session['duration_seconds'] as num?)?.toInt() ?? 0;
    final distKm = (session['distance_km'] as num?)?.toDouble() ?? 0.0;
    final avgSpeed = (session['avg_speed_kmh'] as num?)?.toDouble() ?? 0.0;
    final drowsy = (session['total_drowsy_events'] as num?)?.toInt() ?? 0;
    final micro = (session['total_microsleeps'] as num?)?.toInt() ?? 0;
    final dateStr = _formatDate(session['started_at'] as String?);
    final sessionId = (session['id'] ?? '').toString();
    final scoreColor = _scoreColor(score);
    final alerts = drowsy + micro;

    String? alertNote;
    Color alertColor = muted;
    if (micro > 0) {
      alertNote = isEn
          ? '$micro microsleep · $drowsy drowsy'
          : '$micro microsleep · $drowsy kantuk';
      alertColor = DbColors.danger;
    } else if (alerts > 0) {
      alertNote = isEn ? '$alerts drowsy alert' : '$alerts peringatan kantuk';
      alertColor = DbColors.warning;
    }

    return DbPressable(
      onTap: () => _openDrivingCard(session),
      pressedScale: 0.985,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            // Visual mini circular score ring with subtle GPU-composited sweep
            RepaintBoundary(
              child: SizedBox(
                width: 44,
                height: 44,
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(
                    begin: widget.previewMode ? score / 100.0 : 0.0,
                    end: (score / 100.0).clamp(0.0, 1.0),
                  ),
                  duration: DbMotion.of(
                    context,
                    const Duration(milliseconds: 380),
                  ),
                  curve: const Cubic(0.23, 1, 0.32, 1),
                  builder: (_, v, child) => CustomPaint(
                    painter: _MiniScoreRingPainter(
                      progress: v,
                      trackColor: isDark
                          ? DbColors.darkSurfaceMuted
                          : DbColors.surfaceMuted,
                      activeColor: scoreColor,
                    ),
                    child: child,
                  ),
                  child: Center(
                    child: Text(
                      '$score',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: ink,
                        fontFeatures: const [ui.FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    dateStr,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: ink,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${distKm.toStringAsFixed(1)} km · ${_formatDuration(duration)} · ${avgSpeed.toStringAsFixed(0)} km/j',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: muted,
                      fontFeatures: const [ui.FontFeature.tabularFigures()],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (alertNote != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      alertNote,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: alertColor,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            if (sessionId.isNotEmpty)
              _DestructiveIconButton(
                icon: Icons.delete_outline_rounded,
                size: 34,
                iconSize: 18,
                hasSurface: false,
                isDark: isDark,
                borderColor: Colors.transparent,
                mutedColor: muted.withValues(alpha: 0.7),
                onTap: () => _deleteSingleSession(sessionId),
              ),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: muted.withValues(alpha: 0.7),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact 44px circular score ring for each trip row.
class _MiniScoreRingPainter extends CustomPainter {
  final double progress;
  final Color trackColor;
  final Color activeColor;

  _MiniScoreRingPainter({
    required this.progress,
    required this.trackColor,
    required this.activeColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - 7) / 2;
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress > 0.01) {
      final activePaint = Paint()
        ..color = activeColor
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 3.5;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        2 * math.pi * progress.clamp(0.0, 1.0),
        false,
        activePaint,
      );
    }
  }

  @override
  bool shouldRepaint(_MiniScoreRingPainter old) =>
      old.progress != progress ||
      old.trackColor != trackColor ||
      old.activeColor != activeColor;
}

/// Refined automotive wheel gauge painter ("Design Roda" moved from Home -> History Summary).
class _AlertnessWheelPainter extends CustomPainter {
  final double progress;
  final Color trackColor;
  final Color tickColor;
  final Color activeColor;

  _AlertnessWheelPainter({
    required this.progress,
    required this.trackColor,
    required this.tickColor,
    required this.activeColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - 24) / 2;

    // Subtle inner radial ticks (24 marks) for luxury automotive dial feel
    final tickPaint = Paint()
      ..color = tickColor
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    const tickCount = 24;
    for (int i = 0; i < tickCount; i++) {
      final angle = -math.pi / 2 + (2 * math.pi * i / tickCount);
      final inner = radius - 14;
      final outer = radius - 10;
      canvas.drawLine(
        Offset(
          center.dx + inner * math.cos(angle),
          center.dy + inner * math.sin(angle),
        ),
        Offset(
          center.dx + outer * math.cos(angle),
          center.dy + outer * math.sin(angle),
        ),
        tickPaint,
      );
    }

    // Track ring
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 12;
    canvas.drawCircle(center, radius, trackPaint);

    // Active progress arc + subtle luminous needle tip (speedometer sweep cue)
    if (progress > 0.005) {
      final sweep = 2 * math.pi * progress.clamp(0.0, 1.0);
      final activePaint = Paint()
        ..color = activeColor
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 12;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        sweep,
        false,
        activePaint,
      );

      // Leading tip highlight dot moving clockwise like a car speedometer needle
      final endAngle = -math.pi / 2 + sweep;
      final tip = Offset(
        center.dx + radius * math.cos(endAngle),
        center.dy + radius * math.sin(endAngle),
      );
      canvas.drawCircle(
        tip,
        3.2,
        Paint()..color = Colors.white.withValues(alpha: 0.90),
      );
    }
  }

  @override
  bool shouldRepaint(_AlertnessWheelPainter old) =>
      old.progress != progress ||
      old.trackColor != trackColor ||
      old.tickColor != tickColor ||
      old.activeColor != activeColor;
}

enum _TelemetryGlyph { ear, speed, drowsy, yawn }

/// Bespoke Apple Health / SF-Symbols-grade duotone vector icons (crisp at any DPI in Dark & Light Mode).
class _TelemetryGlyphPainter extends CustomPainter {
  final _TelemetryGlyph glyph;
  final Color color;

  _TelemetryGlyphPainter({required this.glyph, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.75
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final softFill = Paint()
      ..color = color.withValues(alpha: 0.24)
      ..style = PaintingStyle.fill;

    switch (glyph) {
      case _TelemetryGlyph.ear:
        // Precision eye aperture + solid iris pupil
        final eyePath = Path()
          ..moveTo(w * 0.08, h * 0.50)
          ..quadraticBezierTo(w * 0.50, h * 0.12, w * 0.92, h * 0.50)
          ..quadraticBezierTo(w * 0.50, h * 0.88, w * 0.08, h * 0.50)
          ..close();
        canvas.drawPath(eyePath, softFill);
        canvas.drawPath(eyePath, stroke);
        canvas.drawCircle(Offset(w * 0.50, h * 0.50), w * 0.17, fill);
        break;

      case _TelemetryGlyph.speed:
        // Automotive speedometer gauge arc + angled needle + hub
        final rect = Rect.fromCircle(
          center: Offset(w * 0.50, h * 0.58),
          radius: w * 0.42,
        );
        canvas.drawArc(rect, math.pi * 0.85, math.pi * 1.30, false, stroke);
        canvas.drawLine(
          Offset(w * 0.50, h * 0.58),
          Offset(w * 0.74, h * 0.34),
          stroke,
        );
        canvas.drawCircle(Offset(w * 0.50, h * 0.58), w * 0.11, fill);
        break;

      case _TelemetryGlyph.drowsy:
        // Closed heavy eyelid arc + 3 subtle downward lashes (unmistakable drowsiness cue)
        final lid = Path()
          ..moveTo(w * 0.10, h * 0.44)
          ..quadraticBezierTo(w * 0.50, h * 0.78, w * 0.90, h * 0.44);
        canvas.drawPath(lid, stroke);
        canvas.drawLine(
          Offset(w * 0.28, h * 0.60),
          Offset(w * 0.20, h * 0.76),
          stroke,
        );
        canvas.drawLine(
          Offset(w * 0.50, h * 0.64),
          Offset(w * 0.50, h * 0.84),
          stroke,
        );
        canvas.drawLine(
          Offset(w * 0.72, h * 0.60),
          Offset(w * 0.80, h * 0.76),
          stroke,
        );
        break;

      case _TelemetryGlyph.yawn:
        // Minimal calm face outline + distinct vertical open yawn mouth + squinted eyes
        canvas.drawCircle(Offset(w * 0.50, h * 0.50), w * 0.42, softFill);
        canvas.drawCircle(Offset(w * 0.50, h * 0.50), w * 0.42, stroke);
        // Relaxed closed eyes
        canvas.drawLine(
          Offset(w * 0.30, h * 0.39),
          Offset(w * 0.40, h * 0.39),
          stroke,
        );
        canvas.drawLine(
          Offset(w * 0.60, h * 0.39),
          Offset(w * 0.70, h * 0.39),
          stroke,
        );
        // Vertical oval open yawn mouth
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(w * 0.50, h * 0.66),
            width: w * 0.24,
            height: h * 0.30,
          ),
          fill,
        );
        break;
    }
  }

  @override
  bool shouldRepaint(_TelemetryGlyphPainter old) =>
      old.glyph != glyph || old.color != color;
}

/// Tactile destructive icon button that smoothly morphs to crimson red + subtle scale on press.
class _DestructiveIconButton extends StatefulWidget {
  final IconData icon;
  final double size;
  final double iconSize;
  final bool hasSurface;
  final bool isDark;
  final Color borderColor;
  final Color mutedColor;
  final VoidCallback onTap;

  const _DestructiveIconButton({
    required this.icon,
    required this.size,
    required this.iconSize,
    required this.hasSurface,
    required this.isDark,
    required this.borderColor,
    required this.mutedColor,
    required this.onTap,
  });

  @override
  State<_DestructiveIconButton> createState() => _DestructiveIconButtonState();
}

class _DestructiveIconButtonState extends State<_DestructiveIconButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final bg = _pressed
        ? DbColors.danger.withValues(alpha: widget.isDark ? 0.22 : 0.14)
        : (widget.hasSurface
            ? (widget.isDark
                ? DbColors.darkSurfaceMuted
                : DbColors.surfaceMuted)
            : Colors.transparent);
    final border = _pressed
        ? DbColors.danger.withValues(alpha: 0.65)
        : (widget.hasSurface ? widget.borderColor : Colors.transparent);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) {
        setState(() => _pressed = false);
        widget.onTap();
      },
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? 0.92 : 1.0,
        duration: DbMotion.of(context, DbMotion.press),
        curve: const Cubic(0.23, 1, 0.32, 1),
        child: AnimatedContainer(
          duration: DbMotion.of(context, const Duration(milliseconds: 150)),
          curve: const Cubic(0.23, 1, 0.32, 1),
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: border, width: 1),
          ),
          alignment: Alignment.center,
          child: Icon(
            widget.icon,
            size: widget.iconSize,
            color: _pressed ? DbColors.danger : widget.mutedColor,
          ),
        ),
      ),
    );
  }
}

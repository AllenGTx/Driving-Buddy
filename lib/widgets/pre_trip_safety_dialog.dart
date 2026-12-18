import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import '../routes/app_routes.dart';
import '../services/language_service.dart';
import '../services/sos_service.dart';
import '../services/theme_service.dart';

/// Validator dan Dialog Pemeriksaan Pra-Perjalanan (Pre-Trip Safety Verification)
/// Memastikan Layanan Lokasi (GPS) aktif dan minimal 1 Kontak Darurat SOS telah diisi.
class PreTripValidator {
  /// Memeriksa status kesiapan lokasi & kontak SOS.
  /// Jika siap, langsung mengembalikan true.
  /// Jika belum, menampilkan pop-up verifikasi wajib.
  static Future<bool> validateAndPrompt(BuildContext context) async {
    final status = await checkStatus();

    if (status.isLocationReady && status.hasSos) {
      return true;
    }

    if (!context.mounted) return false;

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PreTripSafetyDialog(
        initialStatus: status,
      ),
    );

    return result ?? false;
  }

  /// Cek kondisi saat ini secara asinkron
  static Future<PreTripStatus> checkStatus() async {
    bool isLocationServiceOn = false;
    LocationPermission perm = LocationPermission.denied;

    try {
      isLocationServiceOn = await Geolocator.isLocationServiceEnabled();
      perm = await Geolocator.checkPermission();
      if (isLocationServiceOn && perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
    } catch (e) {
      debugPrint('PreTripValidator location check error: $e');
    }

    final isLocationReady = isLocationServiceOn &&
        (perm == LocationPermission.always || perm == LocationPermission.whileInUse);

    bool hasSos = false;
    try {
      hasSos = await SosService.hasValidSosPhone();
    } catch (e) {
      debugPrint('PreTripValidator sos check error: $e');
    }

    return PreTripStatus(
      isLocationReady: isLocationReady,
      hasSos: hasSos,
      isGpsEnabled: isLocationServiceOn,
      permission: perm,
    );
  }
}

class PreTripStatus {
  final bool isLocationReady;
  final bool hasSos;
  final bool isGpsEnabled;
  final LocationPermission permission;

  const PreTripStatus({
    required this.isLocationReady,
    required this.hasSos,
    required this.isGpsEnabled,
    required this.permission,
  });
}

class PreTripSafetyDialog extends StatefulWidget {
  final PreTripStatus initialStatus;

  const PreTripSafetyDialog({
    super.key,
    required this.initialStatus,
  });

  @override
  State<PreTripSafetyDialog> createState() => _PreTripSafetyDialogState();
}

class _PreTripSafetyDialogState extends State<PreTripSafetyDialog>
    with WidgetsBindingObserver {
  late PreTripStatus _status;
  bool _isChecking = false;

  @override
  void initState() {
    super.initState();
    _status = widget.initialStatus;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Saat user kembali dari pengaturan lokasi atau aplikasi lain, periksa ulang otomatis
    if (state == AppLifecycleState.resumed) {
      _recheckStatus();
    }
  }

  Future<void> _recheckStatus() async {
    if (!mounted) return;
    setState(() => _isChecking = true);
    final s = await PreTripValidator.checkStatus();
    if (mounted) {
      setState(() {
        _status = s;
        _isChecking = false;
      });
      // Jika kedua syarat sudah terpenuhi setelah user menyalakan lokasi / simpan SOS
      if (_status.isLocationReady && _status.hasSos) {
        Navigator.pop(context, true);
      }
    }
  }

  Future<void> _handleEnableLocation() async {
    try {
      if (!_status.isGpsEnabled) {
        await Geolocator.openLocationSettings();
      } else if (_status.permission == LocationPermission.deniedForever) {
        await Geolocator.openAppSettings();
      } else {
        await Geolocator.requestPermission();
      }
    } catch (e) {
      debugPrint('Open location settings error: $e');
    }
    await _recheckStatus();
  }

  Future<void> _handleFillSos() async {
    // Arahkan langsung ke Pengaturan akun dengan fokus pada kartu SOS
    await Navigator.pushNamed(
      context,
      AppRoutes.settings,
      arguments: {'focus': 'sos'},
    );
    // Saat kembali dari halaman Pengaturan, cek ulang status SOS
    await _recheckStatus();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ThemeService.instance.isDarkMode;
    final isEn = LanguageService.instance.isEnglish;
    final dialogBg = isDark ? const Color(0xFF131924) : Colors.white;
    final dialogBorder = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : const Color(0xFFE2E8F0);
    final ink = isDark ? Colors.white : const Color(0xFF0F172A);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final cancelBorder = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : const Color(0xFFCBD5E1);

    final title = (!_status.isLocationReady && !_status.hasSos)
        ? (isEn ? 'Safety Verification' : 'Verifikasi Keselamatan')
        : (!_status.isLocationReady)
            ? (isEn ? 'Location (GPS) Required' : 'Layanan Lokasi (GPS) Diperlukan')
            : (isEn ? 'SOS Contact Required' : 'Kontak Darurat SOS Diperlukan');

    final subtitle = (!_status.isLocationReady && !_status.hasSos)
        ? (isEn
            ? 'Enable GPS location and set at least 1 emergency SOS contact before starting.'
            : 'Aktifkan lokasi (GPS) dan isi minimal 1 kontak darurat SOS sebelum memulai.')
        : (!_status.isLocationReady)
            ? (isEn
                ? 'Active GPS records real-time speed, route, and coordinates during emergencies.'
                : 'GPS aktif dibutuhkan untuk kecepatan, rute, dan titik koordinat darurat.')
            : (isEn
                ? 'At least 1 WhatsApp emergency contact is required for automatic microsleep alerts.'
                : 'Minimal 1 kontak WhatsApp darurat wajib diisi untuk peringatan darurat otomatis.');

    return Dialog(
      backgroundColor: dialogBg,
      elevation: isDark ? 20 : 12,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: dialogBorder),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 20, 18, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Icon Header
              Center(
                child: Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF26B1D).withValues(alpha: isDark ? 0.16 : 0.10),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0xFFF26B1D).withValues(alpha: 0.32),
                      width: 1.2,
                    ),
                  ),
                  child: const Icon(
                    Icons.shield_rounded,
                    color: Color(0xFFF26B1D),
                    size: 26,
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Title
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: ink,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 6),

              // Subtitle
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: muted,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 16),

              // ── CARD 1: SYARAT LOKASI (GPS) ──
              _buildRequirementCard(
                isDark: isDark,
                icon: Icons.location_on_rounded,
                title: isEn ? 'Location (GPS)' : 'Layanan Lokasi (GPS)',
                isReady: _status.isLocationReady,
                statusText: _status.isLocationReady
                    ? (isEn ? 'Active & Ready' : 'Aktif & Siaga')
                    : (isEn ? 'Not enabled' : 'Belum aktif'),
                actionText: isEn ? 'Enable' : 'Aktifkan',
                onAction: _handleEnableLocation,
                accentColor: const Color(0xFF3B82F6),
              ),
              const SizedBox(height: 10),

              // ── CARD 2: SYARAT KONTAK SOS ──
              _buildRequirementCard(
                isDark: isDark,
                icon: Icons.emergency_rounded,
                title: isEn ? 'Emergency SOS' : 'Kontak Darurat SOS',
                isReady: _status.hasSos,
                statusText: _status.hasSos
                    ? (isEn ? 'Contact ready' : 'Kontak terdaftar')
                    : (isEn ? 'Min. 1 number' : 'Belum diisi'),
                actionText: isEn ? 'Set up' : 'Atur',
                onAction: _handleFillSos,
                accentColor: const Color(0xFFEF4444),
              ),
              const SizedBox(height: 18),

              // ── BUTTON ACTIONS ──
              Row(
                children: [
                  // Tombol Batal
                  Expanded(
                    flex: 1,
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context, false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: muted,
                        side: BorderSide(color: cancelBorder),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: Text(
                        isEn ? 'Cancel' : 'Batal',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),

                  // Tombol Periksa / Mulai
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      onPressed: _isChecking
                          ? null
                          : () async {
                              await _recheckStatus();
                              if (_status.isLocationReady && _status.hasSos) {
                                if (context.mounted) Navigator.pop(context, true);
                              }
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: (_status.isLocationReady && _status.hasSos)
                            ? const Color(0xFF10B981)
                            : const Color(0xFFF26B1D),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        elevation: 0,
                      ),
                      icon: _isChecking
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : Icon(
                              (_status.isLocationReady && _status.hasSos)
                                  ? Icons.play_arrow_rounded
                                  : Icons.refresh_rounded,
                              size: 17,
                            ),
                      label: Text(
                        (_status.isLocationReady && _status.hasSos)
                            ? (isEn ? 'Start Trip' : 'Mulai Perjalanan')
                            : (isEn ? 'Recheck' : 'Periksa Status'),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRequirementCard({
    required bool isDark,
    required IconData icon,
    required String title,
    required bool isReady,
    required String statusText,
    required String actionText,
    required VoidCallback onAction,
    required Color accentColor,
  }) {
    final cardBg = isDark ? const Color(0xFF1B2433) : const Color(0xFFF8FAFC);
    final titleColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final readyBorder = const Color(0xFF10B981).withValues(alpha: isDark ? 0.35 : 0.30);
    final pendingBorder = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : const Color(0xFFE2E8F0);
    final statusErrorColor =
        isDark ? const Color(0xFFF87171) : const Color(0xFFDC2626);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isReady ? readyBorder : pendingBorder,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Icon Box
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: isReady
                  ? const Color(0xFF10B981).withValues(alpha: isDark ? 0.18 : 0.12)
                  : accentColor.withValues(alpha: isDark ? 0.18 : 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              isReady ? Icons.check_circle_rounded : icon,
              color: isReady ? const Color(0xFF10B981) : accentColor,
              size: 18,
            ),
          ),
          const SizedBox(width: 10),

          // Title & Status
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: titleColor,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: isReady
                            ? const Color(0xFF10B981)
                            : statusErrorColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        statusText,
                        style: TextStyle(
                          color: isReady
                              ? const Color(0xFF10B981)
                              : statusErrorColor,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),

          // Action Button if not ready
          if (!isReady)
            ElevatedButton(
              onPressed: onAction,
              style: ElevatedButton.styleFrom(
                backgroundColor: accentColor,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                elevation: 0,
              ),
              child: Text(
                actionText,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

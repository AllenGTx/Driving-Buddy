import 'package:flutter/services.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:image_picker/image_picker.dart';

import '../core/app_colors.dart';
import '../models/account_config.dart';
import '../services/alert_config.dart';
import '../services/firebase_service.dart';
import '../services/sos_service.dart';
import '../services/theme_service.dart';
import '../services/language_service.dart';
import '../routes/app_routes.dart';
import '../widgets/theme_reveal_overlay.dart';
import '../widgets/ui/db_ui.dart';

// ============================================================================
// SETTINGS SCREEN (Akun, Audio Alarm & Pengaturan — Luxury GT)
// ============================================================================

typedef SettingsScreen = AccountSettingsScreen;

class AccountSettingsScreen extends StatefulWidget {
  const AccountSettingsScreen({super.key});

  @override
  State<AccountSettingsScreen> createState() => _AccountSettingsScreenState();
}

class _AccountSettingsScreenState extends State<AccountSettingsScreen>
    with TickerProviderStateMixin {
  final ThemeRevealController _themeReveal = ThemeRevealController();
  final GlobalKey _systemTileKey = GlobalKey();
  final GlobalKey _autoTimeTileKey = GlobalKey();
  final GlobalKey _lightTileKey = GlobalKey();
  final GlobalKey _darkTileKey = GlobalKey();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _sosController1 = TextEditingController();
  final _sosController2 = TextEditingController();
  final _sosController3 = TextEditingController();
  bool _isSavingSos = false;
  bool _isSaving = false;
  bool _isLoggedIn = false;

  // --- Alert Settings State ---
  AlertAudioType _selectedAudioType = AlertAudioType.defaultSiren;
  String _audioDisplayName = 'Sirene Darurat (Bawaan)';
  String? _customAudioPath;
  final AudioPlayer _previewPlayer = AudioPlayer();
  bool _isPlayingPreview = false;

  AlertImageMode _selectedImageMode = AlertImageMode.none;
  String? _customImagePath;

  // --- Toggle Fitur Postur Kepala & Optimasi Daya ---
  bool _enableHeadTilt = true;
  bool _enableHeadBob = true;
  bool _enableBatteryOptimization = false;
  final GlobalKey _sosCardKey = GlobalKey();
  bool _highlightSos = false;

  // Foto Profil (Firebase Storage & Local Cached)
  String? _userPhotoUrl;
  bool _isUploadingPhoto = false;

  @override
  void initState() {
    super.initState();
    _loadProfile();
    _loadAlertSettings();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkFocusArgument();
    });
  }

  void _checkFocusArgument() {
    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is Map && (args['focus'] == 'sos' || args['scrollToSos'] == true)) {
      setState(() => _highlightSos = true);
      Future.delayed(const Duration(milliseconds: 350), () {
        if (!mounted) return;
        final ctx = _sosCardKey.currentContext;
        if (ctx != null && ctx.mounted) {
          Scrollable.ensureVisible(
            ctx,
            duration: const Duration(milliseconds: 650),
            curve: Curves.easeInOutCubic,
            alignment: 0.15,
          );
        }
      });
      Future.delayed(const Duration(seconds: 4), () {
        if (mounted) setState(() => _highlightSos = false);
      });
    }
  }

  Future<void> _loadAlertSettings() async {
    final audioType = await AlertConfig.getAudioType();
    final audioName = await AlertConfig.getAudioDisplayName();
    final customAudio = await AlertConfig.getCustomAudioPath();
    final imageMode = await AlertConfig.getImageMode();
    final customImage = await AlertConfig.getCustomImagePath();
    final headTilt = await AlertConfig.isHeadTiltEnabled();
    final headBob = await AlertConfig.isHeadBobEnabled();
    final batteryOpt = await AlertConfig.isBatteryOptimizationEnabled();
    if (mounted) {
      setState(() {
        _selectedAudioType = audioType;
        _audioDisplayName = audioName;
        _customAudioPath = customAudio;
        _selectedImageMode = imageMode;
        _customImagePath = customImage;
        _enableHeadTilt = headTilt;
        _enableHeadBob = headBob;
        _enableBatteryOptimization = batteryOpt;
      });
    }
  }

  Future<void> _togglePreviewAudio() async {
    if (_isPlayingPreview) {
      await _previewPlayer.stop();
      if (mounted) setState(() => _isPlayingPreview = false);
      return;
    }

    setState(() => _isPlayingPreview = true);
    try {
      if (_selectedAudioType == AlertAudioType.customFile &&
          _customAudioPath != null &&
          File(_customAudioPath!).existsSync()) {
        await _previewPlayer.play(DeviceFileSource(_customAudioPath!));
      } else if (_selectedAudioType == AlertAudioType.loudBeep) {
        await _previewPlayer.play(AssetSource('sounds/beep.wav'));
      } else if (_selectedAudioType == AlertAudioType.buzzer) {
        await _previewPlayer.play(AssetSource('sounds/buzzer.wav'));
      } else {
        try {
          await _previewPlayer.play(AssetSource('audio/alarm.mp3'));
        } catch (_) {
          await _previewPlayer.play(AssetSource('sounds/alarm.mp3'));
        }
      }

      // Otomatis stop setelah 4 detik
      Future.delayed(const Duration(seconds: 4), () {
        if (mounted && _isPlayingPreview) {
          _previewPlayer.stop();
          setState(() => _isPlayingPreview = false);
        }
      });
    } catch (e) {
      if (mounted) setState(() => _isPlayingPreview = false);
    }
  }

  Future<void> _selectAudioPreset(AlertAudioType type) async {
    if (_isPlayingPreview) await _previewPlayer.stop();
    await AlertConfig.setAudioPreset(type);
    await _loadAlertSettings();
  }

  Future<void> _pickCustomAudio() async {
    const platform = MethodChannel('com.drivingbuddy/audio_picker');
    try {
      final result = await platform.invokeMethod<Map<dynamic, dynamic>>('pickAudio');
      if (result != null && result['path'] != null) {
        final filePath = result['path'] as String;
        final fileName = (result['name'] as String?) ?? 'Audio Kustom';

        if (_isPlayingPreview) await _previewPlayer.stop();
        await AlertConfig.setCustomAudio(filePath, fileName);
        await _loadAlertSettings();

        if (mounted) {
          showDbToast(
            context,
            message: 'Suara alarm diperbarui: $fileName',
            icon: Icons.music_note_rounded,
            accentColor: AppColors.success,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal memilih audio: $e'),
            backgroundColor: AppColors.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _pickCustomImage() async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: ImageSource.gallery);
      if (picked != null) {
        await AlertConfig.setImageMode(AlertImageMode.custom,
            customPath: picked.path);
        await _loadAlertSettings();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('✅ Gambar alert berhasil diperbarui'),
              backgroundColor: AppColors.success,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal memilih gambar: $e'),
            backgroundColor: AppColors.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _removeAlertImage() async {
    await AlertConfig.removeCustomImage();
    await _loadAlertSettings();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Gambar kustom dihapus (Kembali ke Ikon Standar)'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _loadProfile() async {
    if (AuthService.isLoggedIn) {
      final user = AuthService.currentUser;
      final name = await AuthService.getUserName();
      final email = user?.email ?? '';
      final profile = await AuthService.getUserProfile();
      final cachedPhoto = await AccountConfig.getCustomPhoto(userEmail: email, uid: user?.uid);
      final firestorePhoto = (profile?['customPhotoUrl'] ?? profile?['photoUrl']) as String?;
      final authPhoto = user?.photoURL;
      
      final photo = AccountConfig.isValidPhotoSource(cachedPhoto)
          ? cachedPhoto!.trim()
          : (AccountConfig.isValidPhotoSource(firestorePhoto)
              ? firestorePhoto!.trim()
              : (AccountConfig.isValidPhotoSource(authPhoto)
                  ? authPhoto!.trim()
                  : AccountConfig.resolveDisplayPhoto()));

      if (photo != null && photo.isNotEmpty) {
        await AccountConfig.setCustomPhoto(photo, userEmail: email, uid: user?.uid);
      }

      if (mounted) {
        final sosPhones = await SosService.getSosPhoneList(userEmail: email);
        setState(() {
          _nameController.text = name;
          _emailController.text = email;
          _sosController1.text = sosPhones[0];
          _sosController2.text = sosPhones[1];
          _sosController3.text = sosPhones[2];
          _userPhotoUrl = photo;
          _isLoggedIn = true;
        });
      }
    } else {
      final profile = await AccountConfig.getProfile();
      if (mounted) {
        final offEmail = profile['email'] ?? '';
        final sosPhones = await SosService.getSosPhoneList(userEmail: offEmail);
        setState(() {
          _nameController.text = profile['name'] ?? '';
          _emailController.text = offEmail;
          _sosController1.text = sosPhones[0];
          _sosController2.text = sosPhones[1];
          _sosController3.text = sosPhones[2];
          _userPhotoUrl = profile['photoUrl']?.isNotEmpty == true ? profile['photoUrl'] : null;
          _isLoggedIn =
              _nameController.text.isNotEmpty || _emailController.text.isNotEmpty;
        });
      }
    }
  }

  @override
  void dispose() {
    _previewPlayer.dispose();
    _nameController.dispose();
    _emailController.dispose();
    _sosController1.dispose();
    _sosController2.dispose();
    _sosController3.dispose();
    super.dispose();
  }


  Future<void> _pickAndUploadPhoto() async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 512,
        maxHeight: 512,
        imageQuality: 75,
      );
      if (picked == null) return;

      setState(() => _isUploadingPhoto = true);
      final file = File(picked.path);

      // Upload ke Firebase Storage & update Firestore
      final downloadUrl = await AuthService.uploadProfileImage(file);
      final finalUrl = downloadUrl ?? picked.path;

      // Simpan juga ke local SharedPreferences per UID & email agar persisten saat restart/logout
      final curUser = AuthService.currentUser;
      await AccountConfig.setCustomPhoto(
        finalUrl,
        userEmail: curUser?.email,
        uid: curUser?.uid,
      );

      if (mounted) {
        setState(() {
          _userPhotoUrl = finalUrl;
          _isUploadingPhoto = false;
        });
        showDbToast(
          context,
          message: LanguageService.instance.isEnglish
              ? 'Profile photo updated.'
              : 'Foto profil berhasil diperbarui.',
          icon: Icons.check_circle_rounded,
          accentColor: AppColors.success,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isUploadingPhoto = false);
        showDbToast(
          context,
          message: 'Gagal mengunggah foto: $e',
          icon: Icons.error_outline_rounded,
          accentColor: AppColors.danger,
        );
      }
    }
  }

  Future<void> _saveProfile() async {
    final name = _nameController.text.trim();
    final email = _emailController.text.trim();
    setState(() => _isSaving = true);
    await AccountConfig.saveProfile(name, email);
    if (AuthService.isLoggedIn && name.isNotEmpty) {
      try {
        await AuthService.updateDisplayName(name);
      } catch (e) {
        debugPrint('AuthService updateDisplayName error: ');
      }
    }
    await SosService.saveSosPhoneList([
      _sosController1.text,
      _sosController2.text,
      _sosController3.text,
    ]);
    setState(() {
      _isSaving = false;
      _isLoggedIn = name.isNotEmpty || email.isNotEmpty;
    });
    if (mounted) {
      showDbToast(
        context,
        message: LanguageService.instance.isEnglish
            ? 'Profile & SOS contacts saved.'
            : 'Profil & Kontak SOS tersimpan.',
        icon: Icons.check_circle_rounded,
        accentColor: AppColors.success,
      );
    }
  }

  Future<void> _signOut() async {
    if (AuthService.isLoggedIn) {
      await AccountConfig.clearProfile();
      await AuthService.logout();
      if (mounted) {
        Navigator.of(context).pushNamedAndRemoveUntil(
          AppRoutes.login,
          (route) => false,
        );
      }
    } else {
      await AccountConfig.clearProfile();
      _nameController.clear();
      _emailController.clear();
      setState(() => _isLoggedIn = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(LanguageService.instance.isEnglish ? 'Successfully logged out' : 'Berhasil keluar'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([ThemeService.instance, LanguageService.instance]),
      builder: (context, _) {
        final isDark = ThemeService.instance.isDarkMode;

        return ThemeRevealHost(
          controller: _themeReveal,
          child: Scaffold(
            backgroundColor: isDark ? AppColors.darkBackground : AppColors.background,
          body: ListView(
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.zero,
            children: [
              // 1. HERO COVER ROAD BANNER DARI ATAS HINGGA TEPAT DI ATAS NAMA PENGEMUDI
              _buildHeroProfileHeader(),

              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [

                          Text(
                            LanguageService.instance.isEnglish ? 'Driver Name' : 'Nama Pengemudi',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                            ),
                          ),
                      const SizedBox(height: 8),
                      _buildTextField(
                        controller: _nameController,
                        hint: LanguageService.instance.isEnglish ? 'Enter your full name' : 'Masukkan nama kamu',
                        icon: Icons.person_rounded,
                      ),
                      const SizedBox(height: 16),

                      // Email (Read-Only agar tidak menimbulkan bug akun)
                      Text(
                        LanguageService.instance.isEnglish ? 'Registered Email' : 'Email Terdaftar',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                        decoration: BoxDecoration(
                          color: isDark ? AppColors.darkCardBgSoft : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isDark ? AppColors.darkCardBorder : const Color(0xFFCBD5E1),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.email_rounded, color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B), size: 20),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                _emailController.text.isNotEmpty
                                    ? _emailController.text
                                    : 'email@contoh.com',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? AppColors.darkTextPrimary : const Color(0xFF334155),
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: isDark ? AppColors.darkCardBg : const Color(0xFFE2E8F0),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.lock_rounded, size: 11, color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B)),
                                  const SizedBox(width: 3),
                                  Text(
                                    LanguageService.instance.isEnglish ? 'Locked' : 'Terkunci',
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w800,
                                      color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),

                      // FITUR DARURAT SOS (WHATSAPP)
                      _buildSosEmergencyCard(),
                      const SizedBox(height: 18),

                      // Simpan Profil Button
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton.icon(
                          onPressed: _isSaving ? null : _saveProfile,
                          icon: _isSaving
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.save_rounded, size: 18),
                          label: Text(_isSaving ? (LanguageService.instance.isEnglish ? 'Saving...' : 'Menyimpan...') : (LanguageService.instance.isEnglish ? 'Save Profile & SOS Contacts' : 'Simpan Profil & Kontak SOS')),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFF26B1D),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 28),
                      Divider(color: isDark ? AppColors.darkBorderLight : const Color(0xFFECEEF2)),
                const SizedBox(height: 20),

                // Bahasa Aplikasi (Bahasa Indonesia / English)
                _buildLanguageSettingsSection(),
                const SizedBox(height: 28),
                Divider(color: isDark ? AppColors.darkBorderLight : const Color(0xFFECEEF2)),
                const SizedBox(height: 20),

                // Tampilan & Tema Kabin (Otomatis Waktu / Terang / Abu-abu Gelap)
                _buildThemeSettingsSection(),
                const SizedBox(height: 28),
                Divider(color: isDark ? AppColors.darkBorderLight : const Color(0xFFECEEF2)),
                const SizedBox(height: 20),

                // Pengaturan Deteksi Postur Kepala (Head Tilt & Head Bob)
                _buildPostureSettingsSection(),
                const SizedBox(height: 28),
                Divider(color: isDark ? AppColors.darkBorderLight : const Color(0xFFECEEF2)),
                const SizedBox(height: 20),

                // Mode Optimasi Baterai (Kamera AI & GPS)
                _buildBatteryOptimizationSection(),
                const SizedBox(height: 28),
                Divider(color: isDark ? AppColors.darkBorderLight : const Color(0xFFECEEF2)),
                const SizedBox(height: 20),

                // Kustomisasi Alert & Alarm
                _buildAlertSettingsSection(),
                const SizedBox(height: 28),
                Divider(color: isDark ? AppColors.darkBorderLight : const Color(0xFFECEEF2)),
                const SizedBox(height: 20),

                Text(
                  LanguageService.instance.s.systemInfo,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 12),
                _buildInfoRow(Icons.security_rounded, LanguageService.instance.s.privacy,
                    LanguageService.instance.s.privacyDesc),
                const SizedBox(height: 8),
                _buildInfoRow(Icons.info_outline_rounded, LanguageService.instance.s.version,
                    'v1.0.0'),
                const SizedBox(height: 24),
                if (_isLoggedIn) ...[
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: OutlinedButton.icon(
                      onPressed: _signOut,
                      icon: const Icon(Icons.logout_rounded,
                          size: 18, color: Color(0xFFD94126)),
                      label: Text(
                        LanguageService.instance.s.logout,
                        style: TextStyle(color: Color(0xFFD94126), fontWeight: FontWeight.bold),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Color(0xFFD94126)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 32),
                ],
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

  Widget _buildLanguageSettingsSection() {
    final langService = LanguageService.instance;
    final currentLang = langService.currentLanguage;
    final isDark = ThemeService.instance.isDarkMode;
    final s = langService.s;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                s.appLanguage,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkChipBg : const Color(0xFFFFF1E8),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isDark ? AppColors.darkCardBorder : const Color(0xFFECEEF2),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.language_rounded,
                    size: 13,
                    color: Color(0xFFF26B1D),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    langService.isIndonesian ? 'Bahasa Indonesia' : 'English',
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFFF26B1D),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          s.appLanguageDesc,
          style: TextStyle(
            fontSize: 12,
            color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B),
          ),
        ),
        const SizedBox(height: 14),

        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkCardBg : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark ? AppColors.darkCardBorder : const Color(0xFFECEEF2),
            ),
            boxShadow: [
              BoxShadow(
                color: isDark
                    ? Colors.black.withValues(alpha: 0.3)
                    : const Color(0xFFF26B1D).withValues(alpha: 0.04),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            children: [
              _buildLanguageOptionTile(
                lang: AppLanguage.id,
                currentLang: currentLang,
                iconText: '🇮🇩',
                title: 'Bahasa Indonesia',
                subtitle: 'Gunakan Bahasa Indonesia untuk seluruh antarmuka & instruksi telemetri',
                isDark: isDark,
                onTap: () => langService.setLanguage(AppLanguage.id),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Divider(
                  color: isDark ? AppColors.darkBorderLight : const Color(0xFFFFF1E8),
                  height: 1,
                ),
              ),
              _buildLanguageOptionTile(
                lang: AppLanguage.en,
                currentLang: currentLang,
                iconText: '🇬🇧',
                title: 'English',
                subtitle: 'Use English across all telemetry, alert, and navigation interfaces',
                isDark: isDark,
                onTap: () => langService.setLanguage(AppLanguage.en),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLanguageOptionTile({
    required AppLanguage lang,
    required AppLanguage currentLang,
    required String iconText,
    required String title,
    required String subtitle,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    final isSelected = lang == currentLang;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: isSelected
                    ? const Color(0xFFF26B1D).withValues(alpha: 0.15)
                    : (isDark ? AppColors.darkSurface : const Color(0xFFF8FAFC)),
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected
                      ? const Color(0xFFF26B1D)
                      : (isDark ? AppColors.darkCardBorder : const Color(0xFFE2E8F0)),
                  width: isSelected ? 1.5 : 1,
                ),
              ),
              child: Center(
                child: Text(
                  iconText,
                  style: const TextStyle(fontSize: 18),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: isSelected ? FontWeight.w800 : FontWeight.w700,
                      color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected ? const Color(0xFFF26B1D) : (isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1)),
                  width: 2,
                ),
              ),
              child: isSelected
                  ? Center(
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: const BoxDecoration(
                          color: Color(0xFFF26B1D),
                          shape: BoxShape.circle,
                        ),
                      ),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThemeSettingsSection() {
    final themeService = ThemeService.instance;
    final currentMode = themeService.currentMode;
    final isDark = themeService.isDarkMode;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                LanguageService.instance.s.themeAndDisplay,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
              ),
            ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkChipBg : const Color(0xFFFFF1E8),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isDark ? AppColors.darkCardBorder : const Color(0xFFECEEF2),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isDark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
                    size: 13,
                    color: const Color(0xFFF26B1D),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    isDark ? LanguageService.instance.s.darkBadge : LanguageService.instance.s.lightBadge,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFFF26B1D),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          LanguageService.instance.s.themeDesc,
          style: TextStyle(
            fontSize: 12,
            color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B),
          ),
        ),
        const SizedBox(height: 14),

        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkCardBg : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark ? AppColors.darkCardBorder : const Color(0xFFECEEF2),
            ),
            boxShadow: [
              BoxShadow(
                color: isDark
                    ? Colors.black.withValues(alpha: 0.3)
                    : const Color(0xFFF26B1D).withValues(alpha: 0.04),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            children: [
              // 0. Opsi Default Sistem HP
              KeyedSubtree(
                key: _systemTileKey,
                child: _buildThemeOptionTile(
                  mode: AppThemeMode.system,
                  currentMode: currentMode,
                  icon: Icons.smartphone_rounded,
                  title: LanguageService.instance.s.themeSystem,
                  subtitle: LanguageService.instance.s.themeSystemDesc,
                  badge: LanguageService.instance.isEnglish ? 'Default' : 'Bawaan',
                  badgeColor: const Color(0xFF3B82F6),
                  isDark: isDark,
                  onTap: () => _switchThemeWithReveal(
                    AppThemeMode.system,
                    _systemTileKey,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Divider(
                  color: isDark ? AppColors.darkBorderLight : const Color(0xFFFFF1E8),
                  height: 1,
                ),
              ),
              // 1. Opsi Otomatis Waktu (16:00 - 04:00)
              KeyedSubtree(
                key: _autoTimeTileKey,
                child: _buildThemeOptionTile(
                  mode: AppThemeMode.autoTime,
                  currentMode: currentMode,
                  icon: Icons.access_time_filled_rounded,
                  title: LanguageService.instance.s.themeAutoTime,
                  subtitle: LanguageService.instance.s.themeAutoTimeDesc,
                  badge: LanguageService.instance.isEnglish ? 'Recommended' : 'Disarankan',
                  badgeColor: const Color(0xFF10B981),
                  isDark: isDark,
                  onTap: () => _switchThemeWithReveal(
                    AppThemeMode.autoTime,
                    _autoTimeTileKey,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Divider(
                  color: isDark ? AppColors.darkBorderLight : const Color(0xFFFFF1E8),
                  height: 1,
                ),
              ),

              // 2. Opsi Mode Terang
              KeyedSubtree(
                key: _lightTileKey,
                child: _buildThemeOptionTile(
                  mode: AppThemeMode.light,
                  currentMode: currentMode,
                  icon: Icons.light_mode_rounded,
                  title: LanguageService.instance.s.themeLight,
                  subtitle: LanguageService.instance.s.themeLightDesc,
                  isDark: isDark,
                  onTap: () => _switchThemeWithReveal(
                    AppThemeMode.light,
                    _lightTileKey,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Divider(
                  color: isDark ? AppColors.darkBorderLight : const Color(0xFFFFF1E8),
                  height: 1,
                ),
              ),

              // 3. Opsi Mode Abu-abu Gelap
              KeyedSubtree(
                key: _darkTileKey,
                child: _buildThemeOptionTile(
                  mode: AppThemeMode.dark,
                  currentMode: currentMode,
                  icon: Icons.dark_mode_rounded,
                  title: LanguageService.instance.s.themeDark,
                  subtitle: LanguageService.instance.s.themeDarkDesc,
                  isDark: isDark,
                  onTap: () => _switchThemeWithReveal(
                    AppThemeMode.dark,
                    _darkTileKey,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _switchThemeWithReveal(AppThemeMode nextMode, GlobalKey tileKey) {
    final ts = ThemeService.instance;
    final wasDark = ts.isDarkMode;
    final bool willBeDark;
    switch (nextMode) {
      case AppThemeMode.dark:
        willBeDark = true;
      case AppThemeMode.light:
        willBeDark = false;
      case AppThemeMode.system:
        willBeDark =
            WidgetsBinding.instance.platformDispatcher.platformBrightness ==
                Brightness.dark;
      case AppThemeMode.autoTime:
        willBeDark = ThemeService.isNightTime();
    }
    if (wasDark == willBeDark) {
      ts.setThemeMode(nextMode);
      return;
    }
    Offset origin = MediaQuery.of(context).size.center(Offset.zero);
    final box = tileKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null) {
      origin = box.localToGlobal(Offset(box.size.width - 28, box.size.height / 2));
    }
    _themeReveal.trigger(
      context: context,
      tapGlobalPos: origin,
      goingDark: willBeDark,
      applyTheme: () => ts.setThemeMode(nextMode),
      vsync: this,
      onStateChanged: () {
        if (mounted) setState(() {});
      },
    );
  }

  Widget _buildThemeOptionTile({
    required AppThemeMode mode,
    required AppThemeMode currentMode,
    required IconData icon,
    required String title,
    required String subtitle,
    String? badge,
    Color? badgeColor,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    final isSelected = currentMode == mode;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: isSelected
                    ? (isDark ? const Color(0xFF382A22) : const Color(0xFFFFF1E8))
                    : (isDark ? AppColors.darkCardBgSoft : const Color(0xFFF8FAFC)),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isSelected
                      ? const Color(0xFFF26B1D)
                      : (isDark ? AppColors.darkCardBorder : const Color(0xFFE2E8F0)),
                  width: isSelected ? 1.5 : 1.0,
                ),
              ),
              child: Icon(
                icon,
                color: isSelected
                    ? const Color(0xFFF26B1D)
                    : (isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B)),
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      if (badge != null) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.darkSuccessBg
                                : const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: isDark
                                  ? const Color(0xFF059669)
                                  : const Color(0xFFA7F3D0),
                            ),
                          ),
                          child: Text(
                            badge,
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              color: badgeColor ?? const Color(0xFF059669),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B),
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected
                      ? const Color(0xFFF26B1D)
                      : (isDark ? AppColors.darkCardBorder : const Color(0xFFCBD5E1)),
                  width: 2,
                ),
                color: isSelected ? const Color(0xFFF26B1D) : Colors.transparent,
              ),
              child: isSelected
                  ? const Icon(Icons.check, size: 14, color: Colors.white)
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    TextInputType? keyboardType,
  }) {
    final isDark = ThemeService.instance.isDarkMode;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCardBgSoft : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? AppColors.darkCardBorder : const Color(0xFFECEEF2),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.02),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
        ),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(
            color: isDark ? AppColors.darkTextMuted : Colors.grey.shade400,
            fontWeight: FontWeight.w400,
          ),
          prefixIcon: Icon(icon, color: const Color(0xFFF26B1D)),
          border: InputBorder.none,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        ),
        onChanged: (_) => setState(() {}),
      ),
    );
  }

  Widget _buildInfoRow(IconData icon, String label, String value) {
    final isDark = ThemeService.instance.isDarkMode;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCardBg : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? AppColors.darkCardBorder : const Color(0xFFFFF1E8),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.02),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: const Color(0xFFF26B1D)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 10,
                    color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B),
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAlertSettingsSection() {
    final isDark = ThemeService.instance.isDarkMode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          LanguageService.instance.isEnglish ? 'Alert & Alarm Customization' : 'Kustomisasi Peringatan (Alert & Alarm)',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          LanguageService.instance.isEnglish
              ? 'Configure default alarm tones and warning images displayed during danger'
              : 'Atur nada suara alarm bawaan dan gambar yang ditampilkan saat bahaya',
          style: TextStyle(
            fontSize: 12,
            color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B),
          ),
        ),
        const SizedBox(height: 14),

        // ── 1. SUARA ALARM CARD ──
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkCardBg : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: isDark ? AppColors.darkCardBorder : const Color(0xFFECEEF2)),
            boxShadow: [
              BoxShadow(
                color: isDark ? Colors.black.withValues(alpha: 0.25) : const Color(0xFFF26B1D).withValues(alpha: 0.04),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: isDark ? AppColors.darkCardBgSoft : const Color(0xFFFFF1E8),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: isDark ? AppColors.darkCardBorder : const Color(0xFFECEEF2)),
                    ),
                    child: const Icon(Icons.volume_up_rounded,
                        color: Color(0xFFF26B1D), size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          LanguageService.instance.isEnglish ? 'Safety Alarm Sound' : 'Suara Alarm Keselamatan',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          LanguageService.instance.isEnglish ? 'Default: Emergency Siren (customizable)' : 'Bawaan: Sirene Darurat (bisa diubah sesuai selera)',
                          style: TextStyle(
                              fontSize: 11, color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _buildAudioOptionTile(
                title: LanguageService.instance.isEnglish ? 'Emergency Siren (Default)' : 'Sirene Darurat (Bawaan)',
                subtitle: LanguageService.instance.isEnglish ? 'Standard emergency alarm siren' : 'Suara sirene alarm standar darurat',
                isSelected: _selectedAudioType == AlertAudioType.defaultSiren,
                onTap: () => _selectAudioPreset(AlertAudioType.defaultSiren),
              ),
              const SizedBox(height: 6),
              _buildAudioOptionTile(
                title: LanguageService.instance.isEnglish ? 'Fast Warning Beep' : 'Beep Peringatan Cepat',
                subtitle: LanguageService.instance.isEnglish ? 'High-frequency repeating beep tone (1050 Hz)' : 'Nada beep berulang frekuensi tinggi (1050 Hz)',
                isSelected: _selectedAudioType == AlertAudioType.loudBeep,
                onTap: () => _selectAudioPreset(AlertAudioType.loudBeep),
              ),
              const SizedBox(height: 6),
              _buildAudioOptionTile(
                title: LanguageService.instance.isEnglish ? 'Warning Horn / Buzzer' : 'Klakson / Buzzer Peringatan',
                subtitle: LanguageService.instance.isEnglish ? 'Dual emergency vehicle buzzer sound' : 'Suara buzzer ganda kendaraan darurat',
                isSelected: _selectedAudioType == AlertAudioType.buzzer,
                onTap: () => _selectAudioPreset(AlertAudioType.buzzer),
              ),
              const SizedBox(height: 6),
              _buildAudioOptionTile(
                title: _selectedAudioType == AlertAudioType.customFile
                    ? '${LanguageService.instance.isEnglish ? "Custom File:" : "File Kustom:"} $_audioDisplayName'
                    : (LanguageService.instance.isEnglish ? 'Select Audio from Phone Storage...' : 'Pilih Audio dari File HP...'),
                subtitle: _selectedAudioType == AlertAudioType.customFile
                    ? (LanguageService.instance.isEnglish ? 'Saved custom audio from phone storage' : 'Audio kustom tersimpan dari memori HP')
                    : (LanguageService.instance.isEnglish ? 'Browse or enter MP3/WAV audio file' : 'Cari atau masukkan path file audio MP3/WAV'),
                isSelected: _selectedAudioType == AlertAudioType.customFile,
                onTap: _pickCustomAudio,
                trailingIcon: Icons.folder_open_rounded,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _togglePreviewAudio,
                      icon: Icon(
                        _isPlayingPreview
                            ? Icons.stop_circle_rounded
                            : Icons.play_circle_fill_rounded,
                        size: 18,
                        color: _isPlayingPreview
                            ? const Color(0xFFD94126)
                            : const Color(0xFFF26B1D),
                      ),
                      label: Text(
                        _isPlayingPreview
                            ? (LanguageService.instance.isEnglish ? 'Stop Preview' : 'Hentikan Contoh')
                            : (LanguageService.instance.isEnglish ? 'Test Alarm Sound' : 'Tes Bunyi Alarm'),
                        style: TextStyle(
                          color: _isPlayingPreview
                              ? const Color(0xFFD94126)
                              : const Color(0xFFF26B1D),
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(
                          color: _isPlayingPreview
                              ? const Color(0xFFD94126)
                              : const Color(0xFFF26B1D),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
                  if (_selectedAudioType != AlertAudioType.defaultSiren) ...[
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: LanguageService.instance.isEnglish ? 'Reset to default siren' : 'Kembalikan ke sirene bawaan',
                      onPressed: () =>
                          _selectAudioPreset(AlertAudioType.defaultSiren),
                      icon: const Icon(Icons.refresh_rounded,
                          color: Color(0xFFF26B1D)),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

       
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkCardBg : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: isDark ? AppColors.darkCardBorder : const Color(0xFFECEEF2)),
            boxShadow: [
              BoxShadow(
                color: isDark ? Colors.black.withValues(alpha: 0.25) : const Color(0xFFF26B1D).withValues(alpha: 0.04),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: isDark ? AppColors.darkCardBgSoft : const Color(0xFFFFF1E8),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: isDark ? AppColors.darkCardBorder : const Color(0xFFECEEF2)),
                    ),
                    child: const Icon(Icons.image_rounded,
                        color: Color(0xFFF26B1D), size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          LanguageService.instance.isEnglish ? 'Visual Warning Image' : 'Gambar Peringatan Visual',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          LanguageService.instance.isEnglish ? 'Default: Standard Hazard Icon' : 'Bawaan: Ikon Bahaya Standar',
                          style: TextStyle(
                              fontSize: 11, color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Image Preview Area
              Center(
                child: Container(
                  height: 130,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: isDark ? AppColors.darkCardBgSoft : const Color(0xFFF9FAFB),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: isDark ? AppColors.darkCardBorder : const Color(0xFFFFF1E8)),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: _buildImagePreviewWidget(),
                ),
              ),

              const SizedBox(height: 14),

              // Action buttons for Image
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _pickCustomImage,
                      icon: const Icon(Icons.photo_library_rounded, size: 16),
                      label: Text(
                        LanguageService.instance.isEnglish ? 'Select Custom Image' : 'Pilih Gambar Kustom',
                        style:
                            const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        backgroundColor: const Color(0xFFF26B1D),
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ),
                  if (_selectedImageMode == AlertImageMode.custom) ...[
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: _removeAlertImage,
                      icon: const Icon(Icons.delete_outline_rounded,
                          size: 16, color: Color(0xFFD94126)),
                      label: Text(LanguageService.instance.isEnglish ? 'Delete' : 'Hapus',
                          style: const TextStyle(
                              fontSize: 12, color: Color(0xFFD94126))),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Color(0xFFD94126)),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 11),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildImagePreviewWidget() {
    if (_selectedImageMode == AlertImageMode.custom &&
        _customImagePath != null &&
        File(_customImagePath!).existsSync()) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Image.file(File(_customImagePath!), fit: BoxFit.cover),
          Positioned(
            bottom: 6,
            left: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'Gambar Kustom Aktif',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      );
    }

    // Default: Clean Safety Icon (No meme)
    final isDark = ThemeService.instance.isDarkMode;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Icon(Icons.shield_outlined, size: 40, color: Color(0xFFF26B1D)),
        const SizedBox(height: 6),
        Text(
          'Ikon Peringatan Standar Aktif',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
          ),
        ),
        Text(
          'Menampilkan animasi bahaya darurat',
          style: TextStyle(fontSize: 10.5, color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B)),
        ),
      ],
    );
  }

  Widget _buildAudioOptionTile({
    required String title,
    required String subtitle,
    required bool isSelected,
    required VoidCallback onTap,
    IconData? trailingIcon,
  }) {
    final isDark = ThemeService.instance.isDarkMode;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected
              ? (isDark ? const Color(0xFF382A22) : const Color(0xFFFFF1E8))
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected
                ? (isDark ? const Color(0xFFF26B1D) : const Color(0xFFECEEF2))
                : Colors.transparent,
          ),
        ),
        child: Row(
          children: [
            Icon(
              isSelected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              size: 18,
              color: isSelected
                  ? const Color(0xFFF26B1D)
                  : (isDark ? AppColors.darkTextSecondary : const Color(0xFF94A3B8)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight:
                          isSelected ? FontWeight.w800 : FontWeight.w600,
                      color: isDark
                          ? AppColors.darkTextPrimary
                          : (isSelected ? const Color(0xFF0F172A) : const Color(0xFF475569)),
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: isSelected
                          ? const Color(0xFFF26B1D)
                          : (isDark ? AppColors.darkTextSecondary : const Color(0xFF94A3B8)),
                    ),
                  ),
                ],
              ),
            ),
            if (trailingIcon != null)
              Icon(trailingIcon, size: 18, color: const Color(0xFFF26B1D)),
          ],
        ),
      ),
    );
  }

  Widget _buildPostureSettingsSection() {
    final isDark = ThemeService.instance.isDarkMode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          LanguageService.instance.s.headPostureDetection,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          LanguageService.instance.s.headPostureDesc,
          style: TextStyle(fontSize: 12, color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B)),
        ),
        const SizedBox(height: 14),

        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkCardBg : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: isDark ? AppColors.darkCardBorder : const Color(0xFFECEEF2)),
            boxShadow: [
              BoxShadow(
                color: isDark ? Colors.black.withValues(alpha: 0.25) : const Color(0xFFF26B1D).withValues(alpha: 0.04),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            children: [
              // 1. Head Tilt Switch
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: isDark ? AppColors.darkCardBgSoft : const Color(0xFFFFF1E8),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: isDark ? AppColors.darkCardBorder : const Color(0xFFECEEF2)),
                    ),
                    child: const Icon(
                      Icons.screen_rotation_rounded,
                      color: Color(0xFFF26B1D),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          LanguageService.instance.s.headTiltSetting,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          LanguageService.instance.isEnglish ? 'Triggers emergency alarm when head tilts > 18° for more than 1.8 seconds (lateral nod off).' : 'Memicu alarm darurat saat kepala miring > 18° selama lebih dari 1.8 detik (indikasi tertidur ke samping).',
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark ? AppColors.darkTextSecondary : Colors.grey.shade600,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Switch(
                    value: _enableHeadTilt,
                    activeTrackColor: const Color(0xFFF26B1D),
                    activeThumbColor: Colors.white,
                    inactiveThumbColor: Colors.white,
                    inactiveTrackColor: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
                    onChanged: (val) async {
                      setState(() => _enableHeadTilt = val);
                      await AlertConfig.setHeadTiltEnabled(val);
                    },
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Divider(color: isDark ? AppColors.darkBorderLight : const Color(0xFFFFF1E8), height: 1),
              ),

              // 2. Head Bob Switch
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: isDark ? AppColors.darkCardBgSoft : const Color(0xFFFFF1E8),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: isDark ? AppColors.darkCardBorder : const Color(0xFFECEEF2)),
                    ),
                    child: const Icon(
                      Icons.airline_seat_recline_extra_rounded,
                      color: Color(0xFFF26B1D),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          LanguageService.instance.s.headBobSetting,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          LanguageService.instance.isEnglish
                              ? 'Triggers alarm when 3 sudden head drops are detected within 5 minutes (severe microsleep symptom).'
                              : 'Memicu alarm saat terdeteksi 3x sentakan kepala jatuh mendadak dalam 5 menit (gejala microsleep berat).',
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark ? AppColors.darkTextSecondary : Colors.grey.shade600,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Switch(
                    value: _enableHeadBob,
                    activeTrackColor: const Color(0xFFF26B1D),
                    activeThumbColor: Colors.white,
                    inactiveThumbColor: Colors.white,
                    inactiveTrackColor: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
                    onChanged: (val) async {
                      setState(() => _enableHeadBob = val);
                      await AlertConfig.setHeadBobEnabled(val);
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

    Widget _buildAvatarFallback() {
    return Center(
      child: Text(
        _nameController.text.isNotEmpty ? _nameController.text[0].toUpperCase() : '?',
        style: const TextStyle(
          fontSize: 34,
          fontWeight: FontWeight.w900,
          color: Colors.white,
        ),
      ),
    );
  }

  /// Cover Road Banner memanjang dari paling atas (termasuk transparent AppBar)
  /// hingga tepat di atas 'Nama Pengemudi', diakhiri garis oranye pembatas.
  Widget _buildHeroProfileHeader() {
    final topPadding = MediaQuery.paddingOf(context).top;

    return Column(
      children: [
        Container(
          width: double.infinity,
          decoration: const BoxDecoration(
            image: DecorationImage(
              image: AssetImage('assets/images/profile_road_bg.jpg'),
              fit: BoxFit.cover,
            ),
          ),
          child: Container(
            width: double.infinity,
            padding: EdgeInsets.fromLTRB(16, topPadding + 6, 16, 20),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.40),
                  Colors.black.withValues(alpha: 0.80),
                ],
              ),
            ),
            child: Column(
              children: [
                // Top Transparent Custom Navigation Bar
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    InkWell(
                      onTap: () => Navigator.pop(context),
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.35),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
                        ),
                        child: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 18),
                      ),
                    ),
                    Text(
                      LanguageService.instance.s.settingsTitle,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                        letterSpacing: 0.5,
                        shadows: [
                          Shadow(color: Colors.black, blurRadius: 10, offset: Offset(0, 2)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 36), // Balance the back button
                  ],
                ),
                const SizedBox(height: 16),

                // Avatar Photo
                GestureDetector(
                  onTap: _isUploadingPhoto ? null : _pickAndUploadPhoto,
                  child: Stack(
                    children: [
                      Container(
                        width: 88,
                        height: 88,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFF26B1D), Color(0xFFD9560F)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 3.5),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.45),
                              blurRadius: 18,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: ClipOval(
                          child: _isUploadingPhoto
                              ? const Center(
                                  child: SizedBox(
                                    width: 26,
                                    height: 26,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      color: Colors.white,
                                    ),
                                  ),
                                )
                              : (_userPhotoUrl != null && _userPhotoUrl!.isNotEmpty)
                                  ? (_userPhotoUrl!.startsWith('data:image/')
                                      ? Image.memory(
                                          AccountConfig.decodeDataUri(_userPhotoUrl!)!,
                                          fit: BoxFit.cover,
                                          width: 88,
                                          height: 88,
                                          errorBuilder: (_, _, _) => _buildAvatarFallback(),
                                        )
                                      : _userPhotoUrl!.startsWith('http')
                                          ? Image.network(
                                              _userPhotoUrl!,
                                              fit: BoxFit.cover,
                                              width: 88,
                                              height: 88,
                                              errorBuilder: (_, _, _) => _buildAvatarFallback(),
                                            )
                                          : Image.file(
                                              File(_userPhotoUrl!),
                                              fit: BoxFit.cover,
                                              width: 88,
                                              height: 88,
                                              errorBuilder: (_, _, _) => _buildAvatarFallback(),
                                            ))
                                  : _buildAvatarFallback(),
                        ),
                      ),
                      Positioned(
                        bottom: 0,
                        right: 0,
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: const Color(0xFFF26B1D),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.3),
                                blurRadius: 4,
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.camera_alt_rounded,
                            size: 14,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Driver Name in Hero Banner
                Text(
                  _isLoggedIn
                      ? (_nameController.text.isNotEmpty ? _nameController.text : 'Pengemudi')
                      : (LanguageService.instance.isEnglish ? 'Guest / Offline' : 'Tamu / Offline'),
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                    letterSpacing: 0.3,
                    shadows: [
                      Shadow(color: Colors.black87, blurRadius: 8, offset: Offset(0, 2)),
                    ],
                  ),
                ),
                const SizedBox(height: 6),

                // Connected Account Pill
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(
                    color: _isLoggedIn
                        ? const Color(0xFF064E3B).withValues(alpha: 0.85)
                        : Colors.black.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _isLoggedIn ? const Color(0xFF34D399) : Colors.white24,
                    ),
                  ),
                  child: Text(
                    _isLoggedIn ? (LanguageService.instance.isEnglish ? '● Account Connected' : '● Akun Terhubung') : (LanguageService.instance.isEnglish ? '○ Guest Mode (Offline)' : '○ Mode Tamu (Offline)'),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: _isLoggedIn ? const Color(0xFFA7F3D0) : Colors.white70,
                    ),
                  ),
                ),
                const SizedBox(height: 18),

                // AI Info Card diletakkan di dalam background hero pemandangan jalan
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF14100E).withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFF564339)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.psychology_rounded,
                          color: Color(0xFFF26B1D), size: 22),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          LanguageService.instance.isEnglish
                              ? 'Real-time AI Face Mesh sensor active. Internet connection is used for GPS telemetry, trip history sync, and emergency SOS.'
                              : 'Sensor AI Face Mesh aktif real-time. '
                                'Koneksi internet digunakan untuk telemetri GPS, sinkronisasi riwayat sesi, dan darurat SOS.',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFFEAE0DD),
                            height: 1.35,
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

        // GARIS OREN PEMBATAS TEGAS TEPAT DI ATAS NAMA PENGEMUDI
        Container(
          height: 3.5,
          width: double.infinity,
          color: const Color(0xFFF26B1D),
        ),
      ],
    );
  }

  Widget _buildBatteryOptimizationSection() {
    final isDark = ThemeService.instance.isDarkMode;
    final isEn = LanguageService.instance.isEnglish;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCardBg : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: _enableBatteryOptimization
              ? const Color(0xFF10B981).withValues(alpha: 0.5)
              : (isDark ? AppColors.darkCardBorder : const Color(0xFFECEEF2)),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: const Color(0xFF10B981).withValues(alpha: 0.3),
                  ),
                ),
                child: const Icon(
                  Icons.battery_saver_rounded,
                  color: Color(0xFF10B981),
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Text(
                            isEn ? 'Battery Optimization Mode' : 'Mode Optimasi Baterai',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: _enableBatteryOptimization
                                ? const Color(0xFF10B981).withValues(alpha: 0.2)
                                : Colors.grey.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            _enableBatteryOptimization ? 'ECO' : 'OFF',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              color: _enableBatteryOptimization
                                  ? const Color(0xFF10B981)
                                  : Colors.grey,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      isEn
                          ? 'Optimizes AI frame computation (~10 FPS) to preserve battery and reduce device heat on long trips. Speed, GPS telemetry, and safety responsiveness remain 100% accurate.'
                          : 'Mengoptimalkan beban komputasi AI kamera (~10 FPS) untuk menghemat baterai & menjaga suhu perangkat tetap dingin. Kecepatan, telemetri GPS, dan deteksi keselamatan tetap 100% akurat tanpa delay.',
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? AppColors.darkTextSecondary : Colors.grey.shade600,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch(
                value: _enableBatteryOptimization,
                activeTrackColor: const Color(0xFF10B981),
                activeThumbColor: Colors.white,
                inactiveThumbColor: Colors.white,
                inactiveTrackColor: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
                onChanged: (val) async {
                  setState(() => _enableBatteryOptimization = val);
                  await AlertConfig.setBatteryOptimizationEnabled(val);
                },
              ),
            ],
          ),
          if (_enableBatteryOptimization) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.2)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.check_circle_outline_rounded, size: 16, color: Color(0xFF10B981)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isEn
                          ? 'Optimal Eco mode active: Device stays cooler, battery drain reduced, safety algorithms fully armed.'
                          : 'Mode hemat aktif: Suhu HP lebih terjaga, konsumsi daya berkurang, deteksi kantuk & SOS tetap siaga penuh.',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF059669),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSosEmergencyCard() {
    final isDark = ThemeService.instance.isDarkMode;
    final isEn = LanguageService.instance.isEnglish;

    return Container(
      key: _sosCardKey,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCardBg : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: _highlightSos
              ? const Color(0xFFF26B1D)
              : (isDark ? AppColors.darkCardBorder : const Color(0xFFECEEF2)),
          width: _highlightSos ? 2.5 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: _highlightSos
                ? const Color(0xFFF26B1D).withValues(alpha: 0.35)
                : (isDark ? Colors.black.withValues(alpha: 0.25) : const Color(0xFFF26B1D).withValues(alpha: 0.08)),
            blurRadius: _highlightSos ? 16 : 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Baris 1: Icon + Judul Kontak Darurat SOS + Badge MAKS 3 KONTAK di kanan atas
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF381E1E) : const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: isDark ? const Color(0xFF7F1D1D) : const Color(0xFFFECACA)),
                ),
                child: const Icon(Icons.emergency_rounded, color: Color(0xFFD94126), size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Baris Atas: Judul & Badge Maks 3 Kontak (Berjarak Lega, Rapi & Tidak Sempit)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Text(
                            isEn ? 'SOS Emergency Contacts' : 'Kontak Darurat SOS',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF064E3B).withValues(alpha: 0.45)
                                : const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isDark
                                  ? const Color(0xFF059669).withValues(alpha: 0.4)
                                  : const Color(0xFFA7F3D0),
                            ),
                          ),
                          child: Text(
                            isEn ? 'MAX 3 CONTACTS' : 'MAKS 3 KONTAK',
                            style: TextStyle(
                              fontSize: 8.5,
                              fontWeight: FontWeight.w800,
                              color: isDark ? const Color(0xFF34D399) : const Color(0xFF059669),
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    // Tag WhatsApp
                    Text(
                      '(WhatsApp)',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: isDark ? const Color(0xFF34D399) : const Color(0xFF059669),
                      ),
                    ),
                    const SizedBox(height: 4),
                    // Deskripsi Penjelasan SOS (Sekarang Memiliki Ruang Lebar Penuh & Bebas Mepet)
                    Text(
                      isEn
                          ? 'Automatically send GPS location & emergency signal'
                          : 'Kirim GPS lokasi & sinyal darurat otomatis',
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B),
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            LanguageService.instance.isEnglish
                ? 'If the drowsiness alarm sounds for 1 full minute without response, the system automatically sends an emergency message with GPS map location to all emergency contacts below.'
                : 'Jika alarm kantuk berbunyi selama 1 menit penuh tanpa respon tombol "Saya Sudah Bangun", sistem otomatis mengirimkan pesan darurat beserta tautan titik peta GPS ke seluruh kontak darurat di bawah ini.',
            style: TextStyle(fontSize: 11, color: isDark ? AppColors.darkTextSecondary : const Color(0xFF475569), height: 1.4),
          ),
          const SizedBox(height: 12),
          if (_sosController1.text.trim().isEmpty)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, color: Color(0xFFD94126), size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      LanguageService.instance.isEnglish
                          ? 'SOS contact not filled! Enter an emergency number so family/friends can receive your location during an emergency.'
                          : 'Kontak SOS belum diisi! Masukkan nomor darurat agar keluarga/rekan dapat menerima lokasi Anda saat darurat.',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFFB91C1C)),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 2),

          // Kontak 1 (Utama)
          _buildPhoneInputRow(LanguageService.instance.isEnglish ? 'Contact 1 (Primary)' : 'Kontak 1 (Utama)', _sosController1, hint: LanguageService.instance.isEnglish ? 'e.g. 089876543210' : 'Contoh: 089876543210'),
          const SizedBox(height: 10),

          // Kontak 2 (Cadangan)
          _buildPhoneInputRow(LanguageService.instance.isEnglish ? 'Contact 2 (Optional Backup)' : 'Kontak 2 (Cadangan Opsional)', _sosController2, hint: LanguageService.instance.isEnglish ? 'e.g. 081234567890' : 'Contoh: 081234567890'),
          const SizedBox(height: 10),

          // Kontak 3 (Cadangan)
          _buildPhoneInputRow(LanguageService.instance.isEnglish ? 'Contact 3 (Optional Backup)' : 'Kontak 3 (Cadangan Opsional)', _sosController3, hint: LanguageService.instance.isEnglish ? 'e.g. 088888888888' : 'Contoh: 088888888888'),
          const SizedBox(height: 14),

          // Single Clean Full-Width Button (Tidak Nabrak Box)
          SizedBox(
            width: double.infinity,
            height: 44,
            child: ElevatedButton.icon(
              onPressed: _isSavingSos ? null : _saveSosContacts,
              icon: _isSavingSos
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.check_circle_outline_rounded, size: 18),
              label: Text(
                LanguageService.instance.isEnglish ? 'Save SOS Emergency Contacts' : 'Simpan Kontak Darurat SOS',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFF26B1D),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPhoneInputRow(String label, TextEditingController controller, {required String hint}) {
    final isDark = ThemeService.instance.isDarkMode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: isDark ? AppColors.darkTextSecondary : const Color(0xFF475569),
          ),
        ),
        const SizedBox(height: 4),
        TextField(
          controller: controller,
          keyboardType: TextInputType.phone,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
          ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(
              color: isDark ? AppColors.darkTextMuted : Colors.grey.shade400,
              fontSize: 12,
            ),
            prefixIcon: const Icon(Icons.phone_rounded, color: Color(0xFF25D366), size: 18),
            filled: true,
            fillColor: isDark ? AppColors.darkCardBgSoft : const Color(0xFFF8FAFC),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(
                color: isDark ? AppColors.darkCardBorder : const Color(0xFFE2E8F0),
              ),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(
                color: isDark ? AppColors.darkCardBorder : const Color(0xFFE2E8F0),
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFF26B1D), width: 1.6),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _saveSosContacts() async {
    setState(() => _isSavingSos = true);
    await SosService.saveSosPhoneList([
      _sosController1.text,
      _sosController2.text,
      _sosController3.text,
    ]);
    setState(() => _isSavingSos = false);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('✅ Kontak darurat SOS WhatsApp berhasil disimpan!'),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }
}

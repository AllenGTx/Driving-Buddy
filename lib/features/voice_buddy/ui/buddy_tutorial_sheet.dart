import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../../../core/app_colors.dart';
import '../../../services/language_service.dart';
import '../../../services/theme_service.dart';
import '../buddy_voice_config.dart';

Future<void> showBuddyTutorialSheet(BuildContext context) async {
  await BuddyVoiceConfig.instance.load();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    enableDrag: true,
    isDismissible: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _BuddyTutorialSheetBody(),
  );
}

class _BuddyTutorialSheetBody extends StatefulWidget {
  const _BuddyTutorialSheetBody();

  @override
  State<_BuddyTutorialSheetBody> createState() =>
      _BuddyTutorialSheetBodyState();
}

class _BuddyTutorialSheetBodyState extends State<_BuddyTutorialSheetBody> {
  late final TextEditingController _nameCtrl;
  final AudioPlayer _previewPlayer = AudioPlayer();
  bool _testingVoice = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(
      text: BuddyVoiceConfig.instance.rawCustomNickname,
    );
    _previewPlayer.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _testingVoice = false);
    });
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _previewPlayer.dispose();
    super.dispose();
  }

  Future<void> _previewVoice(BuddyVoiceProfile profile, bool isEn) async {
    final asset = isEn
        ? 'audio/${profile.name}/preview_en.mp3'
        : 'audio/${profile.name}/preview.mp3';
    try {
      await _previewPlayer.stop();
      if (_testingVoice) {
        if (mounted) setState(() => _testingVoice = false);
        return;
      }
      if (mounted) setState(() => _testingVoice = true);
      await _previewPlayer.play(AssetSource(asset));
    } catch (_) {
      if (mounted) setState(() => _testingVoice = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        BuddyVoiceConfig.instance,
        ThemeService.instance,
        LanguageService.instance,
      ]),
      builder: (context, _) {
        final isDark = ThemeService.instance.isDarkMode;
        final isEn = LanguageService.instance.isEnglish;
        final bg = isDark ? AppColors.darkSurface : Colors.white;
        final textPrimary =
            isDark ? AppColors.darkTextPrimary : AppColors.textPrimary;
        final textSec =
            isDark ? AppColors.darkTextSecondary : AppColors.textSecondary;

        final curProfile = BuddyVoiceConfig.instance.profile;
        final activeNick = BuddyVoiceConfig.instance.activeNickname;

        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.80,
            minChildSize: 0.42,
            maxChildSize: 0.90,
            shouldCloseOnMinExtent: true,
            builder: (context, scrollController) {
              return Container(
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(24),
                  ),
                ),
                child: SingleChildScrollView(
                  controller: scrollController,
                  physics: const ClampingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: textSec.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF1E8),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(
                          Icons.record_voice_over_rounded,
                          color: Color(0xFFF26B1D),
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          isEn
                              ? 'Your Driving Buddy Guide'
                              : 'Panduan Teman Perjalananmu',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _buildGuideStep(
                    numLabel: '1',
                    title: isEn ? 'Wake Hands-Free' : 'Panggil Tanpa Sentuh',
                    desc: isEn
                        ? 'Say "$activeNick" or hold the voice bar while driving.'
                        : 'Ucapkan "$activeNick" atau tahan tombol bicara saat mengemudi.',
                    textPrimary: textPrimary,
                    textSec: textSec,
                  ),
                  const SizedBox(height: 8),
                  _buildGuideStep(
                    numLabel: '2',
                    title: isEn ? 'Find Pitstops & Chat' : 'Cari Pitstop & Ngobrol',
                    desc: isEn
                        ? 'Ask for nearby gas stations, rest stops, or casual chat.'
                        : 'Minta cari SPBU, rest area terdekat, atau teman ngobrol santai.',
                    textPrimary: textPrimary,
                    textSec: textSec,
                  ),
                  const SizedBox(height: 8),
                  _buildGuideStep(
                    numLabel: '3',
                    title: isEn ? 'Gentle Fatigue Alerts' : 'Pengingat Saat Lelah',
                    desc: isEn
                        ? '$activeNick checks in if you seem sleepy; tap the orb to interrupt.'
                        : '$activeNick menyapa lembut saat mengantuk; ketuk orb untuk menyela.',
                    textPrimary: textPrimary,
                    textSec: textSec,
                  ),
                  const SizedBox(height: 8),
                  _buildGuideStep(
                    numLabel: '4',
                    title: isEn ? 'Play Music by Voice' : 'Putar Lagu via Suara',
                    desc: isEn
                        ? 'Say "Play [song] by [artist]" to stream in Dynamic Island.'
                        : 'Ucapkan "Putar lagu [judul]" untuk tampil di Dynamic Island.',
                    textPrimary: textPrimary,
                    textSec: textSec,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    isEn ? 'Choose Your Buddy' : 'Pilih Suara Buddy Kamu',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ...BuddyVoiceProfile.values.map((p) {
                    final selected = p == curProfile;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => BuddyVoiceConfig.instance.setProfile(p),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: selected
                                  ? const Color(0xFFF26B1D)
                                  : (isDark
                                        ? AppColors.darkCardBorder
                                        : AppColors.borderLight),
                              width: selected ? 1.6 : 1.0,
                            ),
                            color: selected
                                ? const Color(0xFFF26B1D).withValues(alpha: 0.08)
                                : Colors.transparent,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                selected
                                    ? Icons.radio_button_checked_rounded
                                    : Icons.radio_button_off_rounded,
                                color: selected
                                    ? const Color(0xFFF26B1D)
                                    : textSec,
                                size: 20,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  p.localizedLabel(isEnglish: isEn),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: textPrimary,
                                  ),
                                ),
                              ),
                              TextButton.icon(
                                onPressed: _testingVoice
                                    ? null
                                    : () => _previewVoice(p, isEn),
                                icon: const Icon(
                                  Icons.volume_up_rounded,
                                  size: 16,
                                  color: Color(0xFFF26B1D),
                                ),
                                label: Text(
                                  isEn ? 'Preview' : 'Coba',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFFF26B1D),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                  const SizedBox(height: 12),
                  Text(
                    isEn ? 'Visual Appearance' : 'Tampilan Visual',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: _buildAppearanceOption(
                          label: isEn ? 'Orb' : 'Orb (Default)',
                          selected:
                              BuddyVoiceConfig.instance.avatarMode == 'orb',
                          isDark: isDark,
                          textPrimary: textPrimary,
                          onTap: () =>
                              BuddyVoiceConfig.instance.setAvatarMode('orb'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildAppearanceOption(
                          label: isEn
                              ? 'Special Avatar (Furina)'
                              : 'Avatar Spesial (Furina)',
                          selected:
                              BuddyVoiceConfig.instance.avatarMode == 'special',
                          isDark: isDark,
                          textPrimary: textPrimary,
                          onTap: () => BuddyVoiceConfig.instance
                              .setAvatarMode('special'),
                        ),
                      ),
                    ],
                  ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildAppearanceOption({
    required String label,
    required bool selected,
    required bool isDark,
    required Color textPrimary,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: selected
              ? const Color(0xFFF26B1D).withValues(alpha: 0.14)
              : (isDark ? const Color(0xFF1A2230) : const Color(0xFFF8FAFC)),
          border: Border.all(
            color: selected
                ? const Color(0xFFF26B1D)
                : (isDark
                    ? Colors.white.withValues(alpha: 0.1)
                    : Colors.black.withValues(alpha: 0.08)),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 17,
              color: selected ? const Color(0xFFF26B1D) : Colors.grey,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGuideStep({
    required String numLabel,
    required String title,
    required String desc,
    required Color textPrimary,
    required Color textSec,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFFF26B1D),
            borderRadius: BorderRadius.circular(7),
          ),
          child: Text(
            numLabel,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          ),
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
                  fontWeight: FontWeight.w800,
                  color: textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                desc,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: textSec,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

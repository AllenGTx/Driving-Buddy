import 'dart:ui' as ui;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../core/design_tokens.dart';
import '../features/nearby_places/models/nearby_place.dart';
import '../features/spotify_island/ui/spotify_logo_mark.dart';
import '../features/voice_buddy/buddy_voice_config.dart';
import '../widgets/ui/db_ui.dart';

// 1. Spotify Guide Bottom Sheet (replaces cramped text wall inside Home card)
class SpotifyGuideSheetV2 extends StatelessWidget {
  final bool isDark;
  final bool isEn;

  const SpotifyGuideSheetV2({
    super.key,
    required this.isDark,
    this.isEn = false,
  });

  @override
  Widget build(BuildContext context) {
    final surface = isDark ? const Color(0xFF131924) : Colors.white;
    final subtle = isDark ? const Color(0xFF1B2433) : const Color(0xFFF3F5F8);
    final border = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : const Color(0xFFE5E8EE);
    final ink = isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
    final inkMuted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF5B6472);

    final steps = isEn
        ? [
            (
              Icons.mic_rounded,
              'Play via Spotify Native',
              'Say "Play [Song] via Spotify" to open tracks directly in Spotify.',
            ),
            (
              Icons.music_note_rounded,
              'Play Without Premium',
              'Omit "via Spotify" to stream via the built-in Dynamic Island player.',
            ),
            (
              Icons.info_outline_rounded,
              'Spotify Free Note',
              'Free accounts resume the last active queue; specific song picks need Premium.',
            ),
          ]
        : [
            (
              Icons.mic_rounded,
              'Putar Lewat Spotify Native',
              'Ucapkan "Putar [Lagu] via Spotify" untuk memutar langsung di Spotify.',
            ),
            (
              Icons.music_note_rounded,
              'Putar Tanpa Premium',
              'Tanpa kata "via Spotify", lagu diputar lewat pemutar bawaan Dynamic Island.',
            ),
            (
              Icons.info_outline_rounded,
              'Catatan Spotify Free',
              'Akun gratis melanjutkan antrean terakhir; pilih lagu spesifik perlu Premium.',
            ),
          ];

    return Container(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: inkMuted.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              const SpotifyLogoMark(size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isEn ? 'Spotify Island Guide' : 'Panduan Spotify Island',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                        color: ink,
                      ),
                    ),
                    Text(
                      isEn
                          ? 'Premium recommended for native mode'
                          : 'Premium disarankan untuk mode native',
                      style: TextStyle(fontSize: 12, color: inkMuted),
                    ),
                  ],
                ),
              ),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: subtle,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.close_rounded, size: 18, color: inkMuted),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Container(
            decoration: BoxDecoration(
              color: subtle,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: border),
            ),
            child: Column(
              children: [
                for (int i = 0; i < steps.length; i++) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 15,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(
                            steps[i].$1,
                            size: 18,
                            color: i == 2 ? DbColors.warning : DbColors.orange,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                steps[i].$2,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: ink,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                steps[i].$3,
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.45,
                                  color: inkMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (i < steps.length - 1)
                    Divider(height: 1, indent: 14, endIndent: 14, color: border),
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton(
              onPressed: () => Navigator.pop(context),
              style: FilledButton.styleFrom(
                backgroundColor: DbColors.orange,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(
                isEn ? 'Got It' : 'Mengerti',
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// 2. Voice Buddy Guide Bottom Sheet (compact 1-line tips + instant local offline voice preview)
class BuddyTutorialSheetV2 extends StatefulWidget {
  final bool isDark;
  final bool isEn;
  final BuddyVoiceProfile selected;
  final ValueChanged<BuddyVoiceProfile>? onSelectProfile;

  const BuddyTutorialSheetV2({
    super.key,
    required this.isDark,
    this.isEn = false,
    this.selected = BuddyVoiceProfile.furina,
    this.onSelectProfile,
  });

  @override
  State<BuddyTutorialSheetV2> createState() => _BuddyTutorialSheetV2State();
}

class _BuddyTutorialSheetV2State extends State<BuddyTutorialSheetV2> {
  final AudioPlayer _previewPlayer = AudioPlayer();
  BuddyVoiceProfile? _playingProfile;

  @override
  void initState() {
    super.initState();
    _previewPlayer.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _playingProfile = null);
    });
  }

  @override
  void dispose() {
    _previewPlayer.dispose();
    super.dispose();
  }

  Future<void> _playLocalPreview(BuddyVoiceProfile profile) async {
    final asset = widget.isEn
        ? 'audio/${profile.name}/preview_en.mp3'
        : 'audio/${profile.name}/preview.mp3';
    try {
      await _previewPlayer.stop();
      if (_playingProfile == profile) {
        if (mounted) setState(() => _playingProfile = null);
        return;
      }
      if (mounted) setState(() => _playingProfile = profile);
      await _previewPlayer.play(AssetSource(asset));
    } catch (_) {
      if (mounted) setState(() => _playingProfile = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final isEn = widget.isEn;
    final selected = widget.selected;
    final surface = isDark ? const Color(0xFF131924) : Colors.white;
    final subtle = isDark ? const Color(0xFF1B2433) : const Color(0xFFF3F5F8);
    final border = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : const Color(0xFFE5E8EE);
    final ink = isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
    final inkMuted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF5B6472);

    final tips = isEn
        ? [
            ('Call by name', 'Say "Yo Rina" or tap Push-to-Talk.'),
            ('Find pitstops', 'Ask for the nearest rest area or gas station.'),
            ('Fatigue check', 'Tap the voice orb anytime to interrupt.'),
            ('Play music', 'Say "Play [song] by [artist]" hands-free.'),
          ]
        : [
            ('Panggil namanya', 'Ucapkan "Yo Rina" atau tahan tombol Mic.'),
            ('Cari pitstop', 'Tanya rest area, SPBU, atau hotel terdekat.'),
            ('Teguran kantuk', 'Ketuk orb suara kapan saja untuk memotong.'),
            ('Putar musik', 'Ucapkan "Putar [lagu]" tanpa sentuh layar.'),
          ];

    return Container(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: inkMuted.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: DbColors.orange.withValues(alpha: isDark ? 0.16 : 0.12),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(
                  Icons.record_voice_over_rounded,
                  color: DbColors.orange,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  isEn ? 'Driving Buddy Guide' : 'Panduan Voice Buddy',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: ink,
                  ),
                ),
              ),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: subtle,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.close_rounded, size: 18, color: inkMuted),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: subtle,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: border),
            ),
            child: Column(
              children: [
                for (int i = 0; i < tips.length; i++) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: DbColors.orange.withValues(
                              alpha: isDark ? 0.20 : 0.14,
                            ),
                            borderRadius: BorderRadius.circular(7),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            '${i + 1}',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: DbColors.orange,
                            ),
                          ),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              style: const TextStyle(height: 1.4),
                              children: [
                                TextSpan(
                                  text: '${tips[i].$1}: ',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: ink,
                                  ),
                                ),
                                TextSpan(
                                  text: tips[i].$2,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: inkMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (i < tips.length - 1) Divider(height: 1, color: border),
                ],
              ],
            ),
          ),
          const SizedBox(height: 20),
          Text(
            isEn ? 'Choose Your Buddy' : 'Pilih Asisten Suara',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: inkMuted,
            ),
          ),
          const SizedBox(height: 10),
          for (final profile in BuddyVoiceProfile.values) ...[
            _buildProfileTile(
              profile: profile,
              isSelected: profile == selected,
              isDark: isDark,
              isEn: isEn,
              subtle: subtle,
              border: border,
              ink: ink,
              inkMuted: inkMuted,
              nestedAvatarSelector: profile == BuddyVoiceProfile.furina &&
                  selected == BuddyVoiceProfile.furina,
            ),
            const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }

  Widget _buildAvatarStyleSelector({
    required bool isDark,
    required bool isEn,
    required Color subtle,
    required Color border,
    required Color ink,
    required Color inkMuted,
  }) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.black.withValues(alpha: 0.22)
            : Colors.black.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 36,
              decoration: BoxDecoration(
                color: DbColors.orange.withValues(alpha: isDark ? 0.22 : 0.14),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.blur_circular_rounded,
                    size: 16,
                    color: DbColors.orange,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isEn ? 'Classic Orb' : 'Orb Klasik',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: DbColors.orange,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: SizedBox(
              height: 36,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.person_rounded,
                    size: 16,
                    color: inkMuted,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isEn ? 'Furina Avatar' : 'Avatar Furina',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: ink,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProfileTile({
    required BuddyVoiceProfile profile,
    required bool isSelected,
    required bool isDark,
    required bool isEn,
    required Color subtle,
    required Color border,
    required Color ink,
    required Color inkMuted,
    bool nestedAvatarSelector = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isSelected
            ? DbColors.orange.withValues(alpha: isDark ? 0.11 : 0.07)
            : subtle,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: isSelected ? DbColors.orange : border,
          width: isSelected ? 1.4 : 1.0,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                isSelected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                size: 20,
                color: isSelected ? DbColors.orange : inkMuted,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  profile.localizedLabel(isEnglish: isEn),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _playLocalPreview(profile),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _playingProfile == profile
                            ? Icons.stop_circle_outlined
                            : Icons.volume_up_rounded,
                        size: 16,
                        color: DbColors.orange,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _playingProfile == profile
                            ? (isEn ? 'Stop' : 'Stop')
                            : (isEn ? 'Preview' : 'Coba'),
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
          ),
          if (nestedAvatarSelector) ...[
            const SizedBox(height: 12),
            Divider(height: 1, color: border),
            const SizedBox(height: 10),
            _buildAvatarStyleSelector(
              isDark: isDark,
              isEn: isEn,
              subtle: subtle,
              border: border,
              ink: ink,
              inkMuted: inkMuted,
            ),
          ],
        ],
      ),
    );
  }
}

// 3. Nearby Places Sheet (5 cinematic HD thumbnails live here!)
class NearbyPlacesSheetV2 extends StatelessWidget {
  final bool isDark;
  final bool isEn;

  const NearbyPlacesSheetV2({
    super.key,
    required this.isDark,
    this.isEn = false,
  });

  static String _imageFor(NearbyPlace p) {
    final name = p.name.toLowerCase();
    final cat = p.categoryKey.toLowerCase();
    if (name.contains('indomaret')) return 'assets/images/pitstops/pitstop_indomaret.jpg';
    if (name.contains('alfamart') || name.contains('alfamidi')) {
      return 'assets/images/pitstops/pitstop_alfamart.jpg';
    }
    if (cat == 'spbu' || name.contains('spbu') || name.contains('pertamina')) {
      return 'assets/images/pitstops/pitstop_spbu.jpg';
    }
    if (cat == 'lodging' || name.contains('hotel') || name.contains('inn')) {
      return 'assets/images/pitstops/pitstop_hotel.jpg';
    }
    if (cat == 'minimarket') return 'assets/images/pitstops/pitstop_indomaret.jpg';
    return 'assets/images/pitstops/pitstop_rest_area.jpg';
  }

  @override
  Widget build(BuildContext context) {
    final surface = isDark ? const Color(0xFF131924) : Colors.white;
    final subtle = isDark ? const Color(0xFF1B2433) : const Color(0xFFF3F5F8);
    final border = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : const Color(0xFFE5E8EE);
    final ink = isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
    final inkMuted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF5B6472);

    const samplePlaces = [
      (
        NearbyPlace(
          id: '1',
          name: 'Smart Budget Hotel',
          categoryKey: 'lodging',
          categoryLabel: 'Hotel/Motel',
          address: 'Jl. Taman Muara Mas XIII, Semarang',
          lat: -6.96,
          lng: 110.4,
          distanceM: 160,
        ),
        'Timur Laut',
      ),
      (
        NearbyPlace(
          id: '2',
          name: 'SPBU Pertamina 44.501',
          categoryKey: 'spbu',
          categoryLabel: 'SPBU',
          address: 'Jl. Raya Kaligawe KM 4, Semarang',
          lat: -6.96,
          lng: 110.4,
          distanceM: 320,
        ),
        'Barat',
      ),
      (
        NearbyPlace(
          id: '3',
          name: 'Indomaret Telaga Mas',
          categoryKey: 'minimarket',
          categoryLabel: 'Minimarket',
          address: 'Jl. Telaga Mas Raya No. 7-8',
          lat: -6.96,
          lng: 110.4,
          distanceM: 430,
        ),
        'Selatan',
      ),
      (
        NearbyPlace(
          id: '4',
          name: 'Rest Area KM 429',
          categoryKey: 'rest_area',
          categoryLabel: 'Rest Area',
          address: 'Tol Semarang - Solo, Ungaran',
          lat: -7.1,
          lng: 110.4,
          distanceM: 1800,
        ),
        'Selatan',
      ),
    ];

    final chips = [
      (isEn ? 'All' : 'Semua', true),
      ('Rest Area', false),
      ('SPBU', false),
      ('Hotel', false),
      ('Minimarket', false),
    ];

    return Container(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: inkMuted.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isEn ? 'Nearby Pitstops' : 'Tempat Terdekat',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                        color: ink,
                      ),
                    ),
                    Text(
                      isEn ? 'Sorted by closest distance' : 'Diurutkan dari yang terdekat',
                      style: TextStyle(fontSize: 12, color: inkMuted),
                    ),
                  ],
                ),
              ),
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: subtle,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(Icons.refresh_rounded, size: 20, color: ink),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: chips.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final (label, active) = chips[i];
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: active ? DbColors.orange : subtle,
                    borderRadius: BorderRadius.circular(999),
                    border: active ? null : Border.all(color: border),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: active ? Colors.white : ink,
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          // Clean 1-line Google Maps fallback bar (zero truncated subtitle)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: subtle,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: border),
            ),
            child: Row(
              children: [
                Icon(Icons.map_outlined, size: 18, color: inkMuted),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    isEn
                        ? 'Search live directly in Google Maps'
                        : 'Cari langsung di Google Maps',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: ink,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  isEn ? 'Open ›' : 'Buka ›',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: DbColors.orange,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          for (final (place, dir) in samplePlaces) ...[
            _buildPlaceRow(
              place: place,
              direction: dir,
              isDark: isDark,
              subtle: subtle,
              border: border,
              ink: ink,
              inkMuted: inkMuted,
            ),
            const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }

  Widget _buildPlaceRow({
    required NearbyPlace place,
    required String direction,
    required bool isDark,
    required Color subtle,
    required Color border,
    required Color ink,
    required Color inkMuted,
  }) {
    final distText = place.distanceM < 1000
        ? '${place.distanceM.round()} m'
        : '${(place.distanceM / 1000).toStringAsFixed(1)} km';

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: subtle,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          // 56x56 Cinematic HD Category Thumbnail!
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 56,
              height: 56,
              child: Image.asset(_imageFor(place), fit: BoxFit.cover),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  place.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.1,
                    color: ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$distText · $direction · ${place.categoryLabel}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: DbColors.orange,
                    fontFeatures: [ui.FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  place.address,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: inkMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          DbPressable(
            onTap: () {},
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: DbColors.orange.withValues(alpha: isDark ? 0.16 : 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.near_me_rounded,
                size: 20,
                color: DbColors.orange,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

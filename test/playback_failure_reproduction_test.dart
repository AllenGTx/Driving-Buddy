import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import 'package:driving_buddy/features/voice_buddy/buddy_voice_config.dart';
import 'package:driving_buddy/features/voice_buddy/wake_word_matcher.dart';

void main() {
  group('Comprehensive Verification Test Suite: 15 Kasus Bug (HIJAU)', () {

    // =========================================================================
    // KELOMPOK 1: USECASE MUSIK VIA IOS_PRODUCER ENGINE (200 OK & Unduh Cepat)
    // =========================================================================
    group('Kelompok 1: Verifikasi Playback Musik Lancar & Bebas 403', () {
      final songsToTest = [
        {'title': 'Last Night on Earth', 'artist': 'Green Day', 'videoId': '7_vDnvX49IU'},
        {'title': 'Hard Times', 'artist': 'Paramore', 'videoId': 'AEB6ibtdPZc'},
        {'title': 'Misery Business', 'artist': 'Paramore', 'videoId': 'aCyGvGEtOwc'},
      ];

      const iosProducerClient = YoutubeApiClient(
        {
          'context': {
            'client': {
              'clientName': 'IOS_PRODUCER',
              'clientVersion': '0.147.945',
              'deviceMake': 'Apple',
              'deviceModel': 'iPhone16,2',
              'userAgent':
                  'com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
              'osName': 'iPhone',
              'osVersion': '18.3.2.22D82',
              'hl': 'en',
              'gl': 'US',
            },
          },
        },
        'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
        headers: {
          'User-Agent':
              'com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
        },
      );

      for (final song in songsToTest) {
        test('1.1 Direct GET audio "${song['title']}" via IOS_PRODUCER berhasil (Status 200 OK)', () async {
          final yt = YoutubeExplode();
          try {
            final manifest = await yt.videos.streamsClient.getManifest(
              song['videoId']!,
              ytClients: [iosProducerClient],
            );
            final audioStreams = manifest.audioOnly.where((s) => s.container == StreamContainer.mp4).toList();
            expect(audioStreams, isNotEmpty);

            final streamUrl = audioStreams.first.url.toString();
            final req = http.Request('GET', Uri.parse(streamUrl));
            req.headers['User-Agent'] =
                'com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';
            req.headers['Range'] = 'bytes=0-1000';
            final response = await req.send();

            expect(
              response.statusCode,
              anyOf([200, 206]),
              reason: 'Stream "${song['title']}" harus 200/206 OK dengan client IOS_PRODUCER',
            );
          } finally {
            yt.close();
          }
        });

        test('1.2 Unduh file utuh itag=140 (128kbps) untuk "${song['title']}" via IOS_PRODUCER streamsClient.get', () async {
          final yt = YoutubeExplode();
          try {
            final manifest = await yt.videos.streamsClient.getManifest(
              song['videoId']!,
              ytClients: [iosProducerClient],
            );
            final m4aStreams = manifest.audioOnly.where((s) => s.container == StreamContainer.mp4).toList();
            // Pilih itag 140 (128kbps AAC M4A) seperti implementasi spotify_island_controller
            final audioStream = m4aStreams.firstWhere((s) => s.tag == 140, orElse: () => m4aStreams.last);

            int totalBytes = 0;
            await for (final chunk in yt.videos.streamsClient.get(audioStream).timeout(const Duration(seconds: 15))) {
              totalBytes += chunk.length;
              if (totalBytes > 2000000) break;
            }

            expect(
              totalBytes,
              greaterThan(2000000),
              reason: 'Download audio 128kbps "${song['title']}" harus tembus > 2 MB tanpa throttled!',
            );
          } finally {
            yt.close();
          }
        });
      }
    });

    // =========================================================================
    // KELOMPOK 2: USECASE WAKE WORD (Oh Rina, Yo Rina dikenali sebagai wakeOnly)
    // =========================================================================
    group('Kelompok 2: Bug Wake Word Salah Deteksi Langsung Thinking', () {
      final wakeCases = [
        'Oh Rina, Yo Rina.',
        'Oh rina',
        'oh rina.',
        'Ah Rina',
        'So Rina',
        'Well Rina',
      ];

      for (final phrase in wakeCases) {
        test('2.1 Panggilan wake-only "$phrase" match sebagai wakeOnly', () {
          final result = WakeWordMatcher.match(
            phrase,
            profile: BuddyVoiceProfile.furina,
            activeNickname: 'Rina',
          );

          expect(
            result.kind,
            WakeMatchKind.wakeOnly,
            reason: 'Frasa "$phrase" harus dikenali sebagai wake greeting!',
          );
        });
      }
    });

    // =========================================================================
    // KELOMPOK 3: USECASE GREETING DI DALAM SESI AKTIF (Panggilan Berulang)
    // =========================================================================
    group('Kelompok 3: Input Panggilan Berulang di Mic Aktif Tidak Boleh ke LLM', () {
      final repeatedCalls = [
        'Oh Rina, Yo Rina.',
        'rina rina',
        'yo rina rina',
        'hai rina halo rina',
      ];

      for (final input in repeatedCalls) {
        test('3.1 Input "$input" ditandai safe wake greeting (0 LLM Token)', () {
          final match = WakeWordMatcher.match(
            input,
            profile: BuddyVoiceProfile.furina,
            activeNickname: 'Rina',
          );

          bool isSafeWakeGreeting = false;
          if (match.kind == WakeMatchKind.wakeOnly) {
            isSafeWakeGreeting = true;
          } else if (match.kind == WakeMatchKind.commandWithWake) {
            final cleanRem = match.remainingCommand.replaceAll(RegExp(r'[^a-zA-Z0-9\s]'), ' ').trim();
            final aliases = WakeWordMatcher.aliasesFor(BuddyVoiceProfile.furina, 'Rina');
            final words = cleanRem.toLowerCase().split(RegExp(r'\s+'));
            final remainingHasRealCommand = words.any((w) => !aliases.contains(w) && !['oh', 'yo', 'hai', 'halo', 'oi'].contains(w));
            isSafeWakeGreeting = !remainingHasRealCommand;
          }

          expect(
            isSafeWakeGreeting,
            isTrue,
            reason: 'Input "$input" tidak boleh dikirim ke LLM!',
          );
        });
      }
    });

    // =========================================================================
    // KELOMPOK 4: USECASE REGEX PERINTAH MUSIK USER
    // =========================================================================
    group('Kelompok 4: Parsing Perintah Suara Lagu User', () {
      final musicCommands = [
        {'input': 'setelkan saya Hard Times', 'expectedSong': 'Hard Times'},
        {'input': 'setelkan saya lagu Last Night on Earth', 'expectedSong': 'Last Night on Earth'},
        {'input': 'putar lagu Misery Business Paramore', 'expectedSong': 'Misery Business Paramore'},
      ];

      for (final cmd in musicCommands) {
        test('4.1 Ekstraksi judul lagu dari ucapan "${cmd['input']}"', () {
          final text = cmd['input']!.toLowerCase();
          final musicMatch = RegExp(
            r'^(?:setelkan(?:\s+saya)?|putar(?:kan)?|mainkan)\s+(?:lagu\s+)?(.+)$',
            caseSensitive: false,
          ).firstMatch(text);

          expect(musicMatch, isNotNull);
          final extracted = musicMatch!.group(1)!.trim();
          expect(
            extracted.toLowerCase(),
            contains(cmd['expectedSong']!.toLowerCase().split(' ').first),
          );
        });
      }
    });

  });
}

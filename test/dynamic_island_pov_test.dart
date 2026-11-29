import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

void main() {
  group('POV User Dynamic Island Test Suite (Edge Cases & Red Tests)', () {
    final client = http.Client();
    const baseUrl = 'https://allengt-driving-buddy.hf.space';

    final testCatalog = [
      {'q': 'Komang Raim Laode', 'lang': 'ID', 'genre': 'Pop/Indie'},
      {'q': 'Sial Mahalini', 'lang': 'ID', 'genre': 'Pop Ballad'},
      {'q': 'Gala Bunga Matahari Sal Priadi', 'lang': 'ID', 'genre': 'Indie Folk'},
      {'q': 'Birds of a Feather Billie Eilish', 'lang': 'EN', 'genre': 'Pop'},
      {'q': 'Hotel California Eagles', 'lang': 'EN', 'genre': 'Classic Rock'},
    ];

    tearDownAll(() {
      client.close();
    });

    // -----------------------------------------------------------------------
    // TEST 1: COVER ART INTEGRITY (POV User: Cover tidak boleh blank/empty)
    // -----------------------------------------------------------------------
    for (final song in testCatalog) {
      test('POV Cover Art: "${song['q']}" (${song['genre']}) memiliki cover valid dan resolusi tinggi', () async {
        final encodedQ = Uri.encodeQueryComponent(song['q']!);
        final uri = Uri.parse('$baseUrl/music/search?q=$encodedQ');
        final resp = await client.get(uri).timeout(const Duration(seconds: 10));
        expect(resp.statusCode, equals(200), reason: 'Search endpoint harus mengembalikan status 200');

        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        String coverUrl = (data['cover_url'] ?? '').toString();
        final rawTracks = data['tracks'] as List?;
        if (rawTracks != null && rawTracks.isNotEmpty && rawTracks.first is Map) {
          coverUrl = (rawTracks.first['cover_url'] ?? coverUrl).toString();
        }

        expect(coverUrl, isNotEmpty, reason: 'Cover URL tidak boleh kosong agar piringan/thumbnail tidak blank');
        expect(coverUrl.startsWith('http'), isTrue, reason: 'Cover URL harus format HTTP(S) valid');

        // Pastikan URL gambar cover benar-benar bisa di-GET (200 OK)
        final headResp = await client.head(Uri.parse(coverUrl)).timeout(const Duration(seconds: 8));
        expect(headResp.statusCode, equals(200), reason: 'File gambar cover art harus bisa di-load oleh Image.network');
      });
    }

    // -----------------------------------------------------------------------
    // TEST 2: DURATION INTEGRITY (POV User: Durasi harus lagu utuh, bukan 0 atau 30 detik preview)
    // -----------------------------------------------------------------------
    for (final song in testCatalog) {
      test('POV Durasi: "${song['q']}" mengembalikan durasi lagu penuh (>= 120s, bukan preview 30s)', () async {
        final encodedQ = Uri.encodeQueryComponent(song['q']!);
        final searchUri = Uri.parse('$baseUrl/music/search?q=$encodedQ');
        final searchResp = await client.get(searchUri).timeout(const Duration(seconds: 10));
        expect(searchResp.statusCode, equals(200));

        final data = jsonDecode(searchResp.body) as Map<String, dynamic>;
        int trackDur = 0;
        final rawTracks = data['tracks'] as List?;
        if (rawTracks != null && rawTracks.isNotEmpty && rawTracks.first is Map) {
          trackDur = (rawTracks.first['duration_s'] ?? 0) as int;
        }

        final streamUri = Uri.parse('$baseUrl/music/stream?q=$encodedQ&dur=$trackDur&mode=url');
        final streamResp = await client.get(streamUri).timeout(const Duration(seconds: 10));
        expect(streamResp.statusCode, equals(200));

        final streamData = jsonDecode(streamResp.body) as Map<String, dynamic>;
        final resolvedDur = (streamData['duration_s'] as num?)?.toInt() ?? 0;
        final effectiveDur = resolvedDur > 0 ? resolvedDur : trackDur;

        expect(effectiveDur, greaterThanOrEqualTo(120), reason: 'Lagu "${song['q']}" harus memiliki durasi lagu penuh (> 2 menit), bukan preview 30 detik!');
      });
    }

    // -----------------------------------------------------------------------
    // TEST 3: DIRECT URLSOURCE 403 DETECTION (RED TEST UNTUK TIMEOUT 8 DETIK)
    // POV User: Memutar direct Googlevideo URL di Android tanpa client headers
    // menghasilkan 403 Forbidden. Memanggil _playUrlAndVerifyStarted membuang waktu 8 detik.
    // -----------------------------------------------------------------------
    test('POV Buffering Delay: Direct stream URL tanpa User-Agent resmi ditolak (403/Forbidden) oleh YouTube server', () async {
      final yt = YoutubeExplode();
      try {
        final manifest = await yt.videos.streamsClient.getManifest('NkHDA7z7N4A'); // Komang
        final audioStreams = manifest.audioOnly.where((s) => s.container == StreamContainer.mp4).toList();
        expect(audioStreams, isNotEmpty);

        final directStreamUrl = audioStreams.first.url.toString();

        // Simulasi MediaPlayer Android: request UrlSource biasa tanpa header iOS Producer
        final req = http.Request('GET', Uri.parse(directStreamUrl));
        req.headers['Range'] = 'bytes=0-100';
        // Note: MediaPlayer default Android tidak menyertakan User-Agent IOS_PRODUCER
        final res = await req.send();

        // URL direct stream googlevideo tanpa header terikat akan return 403
        // Ini membuktikan bahwa mencoba memutar direct UrlSource di HP akan gagal dan buang 8 detik!
        expect(
          res.statusCode,
          anyOf([403, 400]),
          reason: 'Direct URL GoogleVideo tanpa header Producer ditolak 403. Maka bypass langsung ke Fast Chunk Download wajib dilakukan!',
        );
      } finally {
        yt.close();
      }
    });

  });
}

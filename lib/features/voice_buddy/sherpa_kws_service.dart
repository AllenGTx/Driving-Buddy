import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

/// Local offline keyword spotter (<200ms) using Sherpa-ONNX.
/// Detects wake-up phrases for John, Jane, and Furina/Rina without cloud calls.
class SherpaKwsService {
  SherpaKwsService._();
  static final SherpaKwsService instance = SherpaKwsService._();

  static const String _assetDir = 'assets/models/kws';
  static const List<String> _modelFiles = [
    'encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx',
    'decoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx',
    'joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx',
    'tokens.txt',
    'bpe.model',
    'keywords.txt',
  ];

  sherpa_onnx.KeywordSpotter? _kws;
  sherpa_onnx.OnlineStream? _stream;
  AudioRecorder? _recorder;
  StreamSubscription<Uint8List>? _audioSub;
  bool _isRunning = false;
  bool _bindingsInited = false;
  DateTime _lastTriggerAt = DateTime.fromMillisecondsSinceEpoch(0);

  bool get isRunning => _isRunning;

  Future<String> _ensureModelDir() async {
    final supportDir = await getApplicationSupportDirectory();
    final targetDir = Directory('${supportDir.path}/sherpa_kws_v1');
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    for (final name in _modelFiles) {
      final outFile = File('${targetDir.path}/$name');
      if (!await outFile.exists()) {
        final data = await rootBundle.load('$_assetDir/$name');
        await outFile.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
      }
    }
    return targetDir.path;
  }

  Future<bool> _ensureInitialized() async {
    if (_kws != null) return true;
    try {
      if (!_bindingsInited) {
        sherpa_onnx.initBindings();
        _bindingsInited = true;
      }
      final dir = await _ensureModelDir();
      final config = sherpa_onnx.KeywordSpotterConfig(
        model: sherpa_onnx.OnlineModelConfig(
          transducer: sherpa_onnx.OnlineTransducerModelConfig(
            encoder: '$dir/encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx',
            decoder: '$dir/decoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx',
            joiner: '$dir/joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx',
          ),
          tokens: '$dir/tokens.txt',
          // bpe.model diperlukan agar KWS bisa decode keyword BPE dengan benar
          bpeVocab: '$dir/bpe.model',
          numThreads: 2,
          provider: 'cpu',
        ),
        keywordsFile: '$dir/keywords.txt',
        // Per-keyword :score #threshold sudah di-set langsung di keywords.txt (:2.0 #0.15)
        // Global fallback: score=1.0, threshold=0.1 (threshold per-keyword override ini)
        keywordsScore: 1.0,
        keywordsThreshold: 0.10,
      );
      _kws = sherpa_onnx.KeywordSpotter(config);
      return true;
    } catch (e) {
      debugPrint('[SherpaKWS] Init failed: $e');
      return false;
    }
  }

  /// Starts listening to microphone PCM16 16kHz and calls [onDetected]
  /// immediately (<200ms) when a wake-up phrase is spotted.
  Future<bool> start({required void Function(String keyword) onDetected}) async {
    if (_isRunning) return true;
    final ok = await _ensureInitialized();
    if (!ok || _kws == null) return false;

    try {
      _recorder ??= AudioRecorder();
      if (!await _recorder!.hasPermission()) return false;

      _stream?.free();
      _stream = _kws!.createStream();

      final micStream = await _recorder!.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
        ),
      );

      _isRunning = true;
      _audioSub = micStream.listen(
        (Uint8List bytes) {
          if (!_isRunning || _kws == null || _stream == null) return;
          final samples = _pcm16ToFloat32(bytes);
          if (samples.isEmpty) return;

          _stream!.acceptWaveform(samples: samples, sampleRate: 16000);
          while (_kws!.isReady(_stream!)) {
            _kws!.decode(_stream!);
          }
          final result = _kws!.getResult(_stream!);
          final kw = result.keyword.trim();
          if (kw.isNotEmpty) {
            final now = DateTime.now();
            if (now.difference(_lastTriggerAt).inMilliseconds > 1500) {
              _lastTriggerAt = now;
              _kws!.reset(_stream!);
              onDetected(kw);
            }
          }
        },
        onError: (Object err) {
          debugPrint('[SherpaKWS] Stream error: $err');
        },
      );
      return true;
    } catch (e) {
      debugPrint('[SherpaKWS] Start failed: $e');
      await stop();
      return false;
    }
  }

  Future<void> stop() async {
    _isRunning = false;
    await _audioSub?.cancel();
    _audioSub = null;
    try {
      if (_recorder != null && await _recorder!.isRecording()) {
        await _recorder!.stop();
      }
    } catch (_) {}
    _stream?.free();
    _stream = null;
  }

  Future<void> dispose() async {
    await stop();
    await _recorder?.dispose();
    _recorder = null;
    _kws?.free();
    _kws = null;
  }

  Float32List _pcm16ToFloat32(Uint8List bytes) {
    final count = bytes.lengthInBytes ~/ 2;
    if (count == 0) return Float32List(0);
    final bd = ByteData.sublistView(bytes);
    final out = Float32List(count);
    for (var i = 0; i < count; i++) {
      out[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return out;
  }
}

import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// All sound assets are generated from tools/audio_catalog.json.
class GameAudio {
  final _sources = <String, AudioSource>{};
  final List<Map<String, dynamic>> cueList = [];
  final _tts = FlutterTts();
  bool ready = false, speechEnabled = false, muted = false;
  double masterVolume = .85;
  int _speechSequence = 0;

  Future<void> initialize() async {
    if (ready) return;
    await SoLoud.instance.init(channels: Channels.stereo);
    final jsonText = await rootBundle.loadString('assets/audio/manifest.json');
    final manifest = (jsonDecode(jsonText) as List<dynamic>)
        .cast<Map<String, dynamic>>();
    cueList..clear()..addAll(manifest);
    for (final row in manifest) {
      _sources[row['id'] as String] =
          await SoLoud.instance.loadAsset(row['asset'] as String);
    }
    try {
      await _tts.setLanguage('zh-CN');
      await _tts.setSpeechRate(.52);
    } catch (_) {
      // Audio effects remain playable when OS speech voices are missing.
    }
    ready = true;
  }

  void play(String key, {double pan = 0, double gain = 1}) {
    if (!ready || muted) return;
    final source = _sources[key];
    if (source == null) return;
    try {
      SoLoud.instance.play(source,
          pan: pan.clamp(-1.0, 1.0).toDouble(),
          volume: (masterVolume * gain).clamp(0.0, 1.0).toDouble());
    } catch (_) {
      // Headset changes must never break combat or input.
    }
  }

  Future<void> speak(String value, {bool interrupt = false}) async {
    if (!speechEnabled) return;
    final seq = ++_speechSequence;
    try {
      if (interrupt) await _tts.stop();
      if (seq != _speechSequence) return;
      await _tts.speak(value);
    } catch (_) {}
  }

  void cancelSpeech() {
    _speechSequence++;
    unawaited(_tts.stop());
  }

  Future<void> dispose() async {
    cancelSpeech();
    if (ready) {
      ready = false;
      SoLoud.instance.deinit();
    }
  }
}

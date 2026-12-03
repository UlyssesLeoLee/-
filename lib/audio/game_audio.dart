import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// Process-wide, ref-counted audio engine shared by offline and online routes.
/// Every cue is loaded once, and leaving an online screen cannot mute training.
class GameAudio {
  static Future<void>? _pending;
  static bool _engineReady = false;
  static int _owners = 0;
  static final Map<String, AudioSource> _sources = {};
  static final List<Map<String, dynamic>> _catalog = [];
  final List<Map<String, dynamic>> cueList = [];
  final _tts = FlutterTts();
  bool ready = false, speechEnabled = true, muted = false;
  double masterVolume = .85, speechRate = .52;
  int _speechSequence = 0;

  static Future<void> _loadShared() async {
    try {
      await SoLoud.instance.init(channels: Channels.stereo);
      final text = await rootBundle.loadString('assets/audio/manifest.json');
      final manifest = (jsonDecode(text) as List<dynamic>)
          .cast<Map<String, dynamic>>();
      for (final row in manifest) {
        _sources[row['id'] as String] =
            await SoLoud.instance.loadAsset(row['asset'] as String);
      }
      _catalog..clear()..addAll(manifest);
      _engineReady = true;
    } catch (_) {
      _engineReady = false;
      _sources.clear();
      _catalog.clear();
      SoLoud.instance.deinit();
      rethrow;
    }
  }

  Future<void> initialize() async {
    if (ready) return;
    _pending ??= _loadShared();
    try {
      await _pending;
    } catch (_) {
      _pending = null;
      rethrow;
    }
    if (!_engineReady) {
      throw StateError('Audio engine failed to initialize');
    }
    cueList..clear()..addAll(_catalog);
    try {
      await _tts.setLanguage('zh-CN');
      await _tts.setSpeechRate(speechRate);
    } catch (_) {
      // Sounds still work if the device has no Chinese TTS voice installed.
    }
    _owners++;
    ready = true;
  }

  void play(String key, {double pan = 0, double gain = 1}) {
    if (!ready || muted || !_engineReady) return;
    final source = _sources[key];
    if (source == null) return;
    try {
      SoLoud.instance.play(source,
          pan: pan.clamp(-1.0, 1.0).toDouble(),
          volume: (masterVolume * gain).clamp(0.0, 1.0).toDouble());
    } catch (_) {
      // Headset/device changes should never crash combat state.
    }
  }

  Future<void> speak(String value, {bool interrupt = false}) async {
    if (!speechEnabled) return;
    final current = ++_speechSequence;
    try {
      if (interrupt) await _tts.stop();
      if (current != _speechSequence) return;
      await _tts.speak(value);
    } catch (_) {}
  }

  void cancelSpeech() {
    _speechSequence++;
    unawaited(_tts.stop());
  }

  Future<void> changeSpeechRate(double value) async {
    speechRate=value.clamp(.25,.75).toDouble();
    try{await _tts.setSpeechRate(speechRate);}
    catch(_){/* OS voice not available; native accessibility still works. */}
  }
  Future<void> dispose() async {
    cancelSpeech();
    if (!ready) return;
    ready = false;
    _owners--;
    if (_owners == 0 && _engineReady) {
      SoLoud.instance.deinit();
      _sources.clear();
      _catalog.clear();
      _engineReady = false;
      _pending = null;
    }
  }
}

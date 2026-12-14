import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

/// One finished recording, kept in memory only.
class VoiceRecording {
  const VoiceRecording(this.bytes, this.mimeType);

  final Uint8List bytes;
  final String mimeType;
}

/// Microphone access, separated from the screen so tests can replace it.
abstract interface class VoiceRecorder {
  /// False where this device or platform cannot record audio.
  Future<bool> isSupported();

  /// Asks for microphone access when needed. False when refused.
  Future<bool> requestPermission();

  Future<void> start();

  /// Stops and returns the whole recording, untouched.
  Future<VoiceRecording?> stop();

  /// Stops and throws the recording away.
  Future<void> cancel();

  Future<void> dispose();
}

/// Records AAC in an M4A file, which the server can measure exactly. The
/// recording is not trimmed or processed: silences are kept and counted.
class DeviceVoiceRecorder implements VoiceRecorder {
  final _recorder = AudioRecorder();
  String? _path;

  static const _config = RecordConfig(
    encoder: AudioEncoder.aacLc,
    sampleRate: 16000,
    numChannels: 1,
    bitRate: 48000,
    autoGain: false,
    echoCancel: false,
    noiseSuppress: false,
  );

  @override
  Future<bool> isSupported() async {
    if (kIsWeb) return false;
    try {
      return await _recorder.isEncoderSupported(_config.encoder);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestPermission() async {
    try {
      return await _recorder.hasPermission();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> start() async {
    final folder = await Directory.systemTemp.createTemp('voice');
    final path = '${folder.path}/recording.m4a';
    _path = path;
    await _recorder.start(_config, path: path);
  }

  @override
  Future<VoiceRecording?> stop() async {
    final path = await _recorder.stop() ?? _path;
    _path = null;
    if (path == null) return null;
    final file = File(path);
    try {
      return VoiceRecording(await file.readAsBytes(), 'audio/mp4');
    } finally {
      await _remove(file);
    }
  }

  @override
  Future<void> cancel() async {
    final path = _path;
    _path = null;
    try {
      await _recorder.cancel();
    } finally {
      if (path != null) await _remove(File(path));
    }
  }

  @override
  Future<void> dispose() async {
    await cancel().catchError((Object _) {});
    await _recorder.dispose();
  }

  Future<void> _remove(File file) async {
    try {
      await file.parent.delete(recursive: true);
    } catch (_) {
      // The system clears its temporary folder later.
    }
  }
}

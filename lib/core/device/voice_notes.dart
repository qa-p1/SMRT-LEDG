import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';

/// Records and plays short voice notes, in memory only. Nothing is written to the device.
class VoiceNotes {
  static const maxLength = Duration(minutes: 2);
  static const mimeType = 'audio/aac';
  static const _channel = MethodChannel('com.smrtledger/phone_tools');

  static bool get supported =>
      !kIsWeb &&
      const [TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.macOS]
          .contains(defaultTargetPlatform);

  final _recorder = AudioRecorder();
  final _bytes = BytesBuilder(copy: false);
  StreamSubscription<Uint8List>? _sound;

  /// False when the user does not allow the microphone.
  Future<bool> start() async {
    if (!await _recorder.hasPermission()) return false;
    _bytes.clear();
    final stream = await _recorder.startStream(const RecordConfig(
      encoder: AudioEncoder.aacLc,
      sampleRate: 16000,
      numChannels: 1,
      bitRate: 32000,
    ));
    _sound = stream.listen(_bytes.add);
    return true;
  }

  Future<Uint8List> stop() async {
    await _recorder.stop();
    await _sound?.cancel();
    _sound = null;
    return _bytes.takeBytes();
  }

  Future<void> dispose() async {
    await _sound?.cancel();
    await _recorder.dispose();
  }

  /// [onFinished] is called when the note has played to its end, not when it is stopped.
  static Future<void> play(Uint8List bytes, {required VoidCallback onFinished}) async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'audioFinished') onFinished();
    });
    await _channel.invokeMethod<void>('playAudio', {'bytes': bytes});
  }

  static Future<void> stopPlaying() => _channel.invokeMethod<void>('stopAudio');
}

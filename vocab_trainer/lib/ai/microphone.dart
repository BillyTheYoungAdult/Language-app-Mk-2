// The microphone, for pronunciation grading. Behind an interface so the
// grader can be tested on the laptop with made-up sound.

import 'package:flutter/services.dart';
import 'package:record/record.dart';

abstract class Microphone {
  /// Whether the user has allowed the app to use the microphone.
  Future<bool> hasPermission();

  /// Asks the user (Android's pop-up) if not allowed yet. True if allowed.
  Future<bool> requestPermission();

  /// Starts listening: raw sound, 16 kHz, 16-bit little-endian mono.
  Future<Stream<Uint8List>> start();

  /// Stops listening.
  Future<void> stop();

  /// A session with grading is starting / has ended. On Android this
  /// starts and stops a small "microphone" service, without which Android
  /// gives a locked-screen app only silence.
  Future<void> sessionStarted();
  Future<void> sessionEnded();
}

/// The phone's microphone, through the `record` package.
class PhoneMicrophone implements Microphone {
  final _recorder = AudioRecorder();

  /// The AI app's own Android code (see MicService.kt).
  static const _service = MethodChannel('vocab_trainer/mic_service');

  @override
  Future<bool> hasPermission() => _recorder.hasPermission(request: false);

  @override
  Future<bool> requestPermission() => _recorder.hasPermission();

  @override
  Future<Stream<Uint8List>> start() => _recorder.startStream(
    const RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: 16000,
      numChannels: 1,
      // Don't take "audio focus": that would tell the app's own player
      // (and any other) to stop.
      audioInterruption: AudioInterruptionMode.none,
      androidConfig: AndroidRecordConfig(
        // The phone's own mic. With Bluetooth headphones, using their mic
        // would switch them to call mode (mono, call-quality sound).
        manageBluetooth: false,
        audioSource: AndroidAudioSource.mic,
      ),
    ),
  );

  @override
  Future<void> stop() async {
    await _recorder.stop();
  }

  @override
  Future<void> sessionStarted() => _call('start');

  @override
  Future<void> sessionEnded() => _call('stop');

  Future<void> _call(String method) async {
    try {
      await _service.invokeMethod<void>(method);
    } on PlatformException {
      // Without the service, grading still works with the screen on.
    } on MissingPluginException {
      // Not built with the AI flavor's Android code (e.g. in tests).
    }
  }
}

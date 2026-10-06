// Tells, from the microphone's raw sound, when you start speaking and when
// you've stopped. It goes by loudness alone: the sound is cut into 20 ms
// frames, and a frame counts as speech when it's well above the background
// noise. Pure Dart, tested with made-up sound in
// test/ai/speech_detector_test.dart.

import 'dart:math' as math;
import 'dart:typed_data';

enum SpeechEvent {
  /// You started speaking.
  started,

  /// You've been quiet for the chosen pause since speaking.
  finished,

  /// The recording reached its maximum length.
  tooLong,
}

class SpeechDetector {
  SpeechDetector({
    required this.silenceToFinish,
    this.maxLength = const Duration(seconds: 15),
    this.sampleRate = 16000,
  });

  /// How long a pause after speaking counts as finished.
  final Duration silenceToFinish;

  /// When to give up, speech or not.
  final Duration maxLength;

  final int sampleRate;

  static const _frameMs = 20;

  /// Speech must be this many dB above the background noise...
  static const _aboveNoise = 15.0;

  /// ...and at least this loud (dB below full scale), so a silent room's
  /// faint hiss doesn't count.
  static const _minimumLevel = -50.0;

  /// Frames of speech in a row needed to count as speaking (60 ms), so a
  /// click or a bump doesn't.
  static const _framesToStart = 3;

  int get _frameSamples => sampleRate * _frameMs ~/ 1000;

  /// Samples read so far.
  int _samples = 0;

  /// A frame's worth of bytes not yet complete.
  final _pending = BytesBuilder();

  /// The background noise level, in dB: drops at once to any quieter frame,
  /// and creeps up slowly (so it follows a noisier room, but not speech).
  /// It starts by assuming a quiet room, so speaking straight away still
  /// counts (the first sound might be you, not the background).
  double _noise = _startingNoise;

  static const _startingNoise = -55.0;

  int _loudRun = 0;
  int _quietMs = 0;
  bool _speaking = false;
  bool _done = false;

  /// Where speech began, in samples from the start; null until it does.
  int? speechStart;

  bool get heardSpeech => speechStart != null;

  /// Reads the next chunk of 16-bit little-endian mono sound and returns
  /// what happened in it (usually nothing). Each event happens at most
  /// once; after `finished` or `tooLong`, nothing more.
  List<SpeechEvent> add(Uint8List chunk) {
    if (_done) return const [];
    final events = <SpeechEvent>[];
    _pending.add(chunk);
    final bytes = _pending.takeBytes();
    final frameBytes = _frameSamples * 2;
    var offset = 0;
    for (; offset + frameBytes <= bytes.length; offset += frameBytes) {
      final event = _frame(
        ByteData.sublistView(bytes, offset, offset + frameBytes),
      );
      if (event != null) {
        events.add(event);
        if (event != SpeechEvent.started) {
          _done = true;
          break;
        }
      }
    }
    if (!_done) _pending.add(Uint8List.sublistView(bytes, offset));
    return events;
  }

  SpeechEvent? _frame(ByteData frame) {
    final level = _level(frame);
    // Rises 2.5 dB a second at most.
    final noise = _noise = math.min(_noise + 0.05, level);
    final loud = level > math.max(noise + _aboveNoise, _minimumLevel);
    _samples += _frameSamples;

    SpeechEvent? event;
    if (loud) {
      _loudRun++;
      _quietMs = 0;
      if (!_speaking && _loudRun >= _framesToStart) {
        _speaking = true;
        speechStart = _samples - _loudRun * _frameSamples;
        event = SpeechEvent.started;
      }
    } else {
      _loudRun = 0;
      if (_speaking) {
        _quietMs += _frameMs;
        if (_quietMs >= silenceToFinish.inMilliseconds) {
          event = SpeechEvent.finished;
        }
      }
    }
    if (event == null &&
        _samples * 1000 ~/ sampleRate >= maxLength.inMilliseconds) {
      event = SpeechEvent.tooLong;
    }
    return event;
  }

  /// A frame's loudness in dB below full scale (0 = as loud as possible).
  static double _level(ByteData frame) {
    var sum = 0.0;
    final count = frame.lengthInBytes ~/ 2;
    for (var i = 0; i < count; i++) {
      final s = frame.getInt16(i * 2, Endian.little);
      sum += s * s;
    }
    final rms = math.sqrt(sum / count);
    return rms < 1 ? -100 : 20 * math.log(rms / 32768) / math.ln10;
  }
}

// Tests the speech detector and the WAV header with made-up sound: quiet
// hiss for silence, a loud tone for speech.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vocab_trainer/grading/speech_detector.dart';
import 'package:vocab_trainer/grading/wav.dart';

const rate = 16000;

/// [ms] of sound at [amplitude] (out of 32767), as 16-bit little-endian.
Uint8List sound(int ms, int amplitude) {
  final samples = rate * ms ~/ 1000;
  final data = ByteData(samples * 2);
  for (var i = 0; i < samples; i++) {
    // A 200 Hz tone (for quiet amplitudes, a faint hiss stands in for it).
    final value = (amplitude * math.sin(2 * math.pi * 200 * i / rate)).round();
    data.setInt16(i * 2, value, Endian.little);
  }
  return data.buffer.asUint8List();
}

Uint8List quiet(int ms) => sound(ms, 30); // About -60 dB.
Uint8List speech(int ms) => sound(ms, 8000); // About -15 dB.

/// Feeds [chunks] in pieces of [piece] bytes (like the microphone, whose
/// pieces don't line up with the detector's frames), collecting events.
List<SpeechEvent> feed(
  SpeechDetector d,
  List<Uint8List> chunks, {
  int piece = 1000,
}) {
  final all = BytesBuilder()..addAll(chunks);
  final bytes = all.takeBytes();
  final events = <SpeechEvent>[];
  for (var i = 0; i < bytes.length; i += piece) {
    events.addAll(
      d.add(Uint8List.sublistView(bytes, i, math.min(i + piece, bytes.length))),
    );
  }
  return events;
}

extension on BytesBuilder {
  void addAll(List<Uint8List> chunks) => chunks.forEach(add);
}

void main() {
  SpeechDetector detector({int silenceMs = 1000, int maxSeconds = 15}) =>
      SpeechDetector(
        silenceToFinish: Duration(milliseconds: silenceMs),
        maxLength: Duration(seconds: maxSeconds),
      );

  test('speech, then a long enough pause: started, then finished', () {
    final d = detector();
    expect(feed(d, [quiet(500), speech(800), quiet(1100)]), [
      SpeechEvent.started,
      SpeechEvent.finished,
    ]);
    // Speech began half a second in.
    expect(d.speechStart, rate ~/ 2);
  });

  test('speaking straight away is still heard', () {
    final d = detector();
    expect(feed(d, [speech(500), quiet(1100)]), [
      SpeechEvent.started,
      SpeechEvent.finished,
    ]);
    expect(d.speechStart, 0);
  });

  test('a pause shorter than the setting doesn\'t finish', () {
    final d = detector(silenceMs: 1500);
    expect(feed(d, [quiet(300), speech(500), quiet(1000), speech(500)]), [
      SpeechEvent.started,
    ]);
    expect(feed(d, [quiet(1600)]), [SpeechEvent.finished]);
  });

  test('silence never starts, but runs out at the maximum', () {
    final d = detector(maxSeconds: 2);
    expect(feed(d, [quiet(1900)]), isEmpty);
    expect(d.heardSpeech, isFalse);
    expect(feed(d, [quiet(200)]), [SpeechEvent.tooLong]);
    expect(feed(d, [speech(500)]), isEmpty); // Done: nothing more.
  });

  test('a click (one loud frame) isn\'t speech', () {
    final d = detector();
    expect(feed(d, [quiet(300), speech(20), quiet(1500)]), isEmpty);
  });

  test('WAV header', () {
    final pcm = Uint8List.fromList([1, 2, 3, 4]);
    final wav = wavFromPcm16(pcm);
    final data = ByteData.sublistView(wav);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(data.getUint32(4, Endian.little), 36 + 4);
    expect(String.fromCharCodes(wav.sublist(8, 16)), 'WAVEfmt ');
    expect(data.getUint32(24, Endian.little), 16000);
    expect(data.getUint16(34, Endian.little), 16);
    expect(String.fromCharCodes(wav.sublist(36, 40)), 'data');
    expect(data.getUint32(40, Endian.little), 4);
    expect(wav.sublist(44), pcm);
  });
}

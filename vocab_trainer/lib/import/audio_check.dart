// Checks which audio files the app can actually play, by trying to load each
// one into a player. That catches formats the phone doesn't support and
// damaged files alike, which looking at the file name couldn't.

import 'package:just_audio/just_audio.dart';

abstract class AudioChecker {
  /// The paths among [paths] that can't be played.
  Future<Set<String>> unplayable(List<String> paths);
}

/// The real check: loads each file into a just_audio player (without playing
/// it). The phone's player handles MP3, M4A/AAC, OGG, Opus, FLAC and WAV.
class PlayerAudioChecker implements AudioChecker {
  @override
  Future<Set<String>> unplayable(List<String> paths) async {
    // One player for the whole batch: loading is quick, creating players
    // isn't.
    final player = AudioPlayer();
    final bad = <String>{};
    try {
      for (final path in paths) {
        try {
          await player.setFilePath(path);
        } catch (_) {
          bad.add(path);
        }
      }
    } finally {
      await player.dispose();
    }
    return bad;
  }
}

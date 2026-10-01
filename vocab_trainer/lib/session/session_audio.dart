// The small audio interface the session controller uses. Keeping audio behind
// it means the controller can be tested on the laptop with a fake player.

import '../audio/app_audio_handler.dart';

abstract class SessionAudio {
  /// Plays the file at [path] from the start, replacing whatever was playing.
  Future<void> play(String path);

  Future<void> pause();

  Future<void> resume();

  Future<void> stop();

  /// Fires each time the clip started by [play] plays to its end.
  Stream<void> get finished;
}

/// The real implementation, playing through the app's media session.
class HandlerSessionAudio implements SessionAudio {
  HandlerSessionAudio(this._handler);

  final AppAudioHandler _handler;

  @override
  Future<void> play(String path) => _handler.playFile(path);

  @override
  Future<void> pause() => _handler.pausePlayback();

  @override
  Future<void> resume() => _handler.resumePlayback();

  @override
  Future<void> stop() => _handler.stopPlayback();

  @override
  Stream<void> get finished => _handler.completions;
}

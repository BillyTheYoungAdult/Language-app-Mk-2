// The app's one media session. audio_service allows a single audio handler
// per app, so the probe and the session player share this one.
//
// It does two jobs and nothing more:
//   1. Plays audio (a card's files, or the probe's looping tick).
//   2. Reports every raw signal Android sends to the session (headphone
//      buttons, remote-volume presses) on the [inputs] stream.
// It never decides what a signal *means*. The probe just logs them; the
// session's MediaButtonCommandSource turns them into commands.

import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

/// The media commands Android can deliver to the session.
enum MediaSignal {
  clickMedia('click media'),
  clickNext('click next'),
  clickPrevious('click previous'),
  play('play'),
  pause('pause'),
  skipToNext('skip to next'),
  skipToPrevious('skip to previous'),
  fastForward('fast forward'),
  rewind('rewind'),
  stop('stop');

  const MediaSignal(this.label);

  /// Short description, as shown in the probe's log.
  final String label;
}

/// A raw signal from the media session, before any meaning is attached.
///
/// `sealed` means the subclasses below are the only ones that can exist, so
/// a `switch` over a RawInput can be checked for completeness by the compiler.
sealed class RawInput {
  const RawInput();

  String get label;
}

/// Channel 1: a media button (headphone play/pause, next, ...).
final class MediaInput extends RawInput {
  const MediaInput(this.signal);

  final MediaSignal signal;

  @override
  String get label => signal.label;
}

/// Channel 2: a volume key while volume keys are captured. [direction] is
/// +1 (up), -1 (down) or 0 ("same", sent when the key is released).
final class RemoteVolumeAdjust extends RawInput {
  const RemoteVolumeAdjust(this.direction);

  final int direction;

  @override
  String get label => direction > 0
      ? 'volume UP'
      : direction < 0
          ? 'volume DOWN'
          : 'volume same';
}

/// Channel 2: a request to set an absolute volume (rare; some Bluetooth
/// devices send it).
final class RemoteVolumeSet extends RawInput {
  const RemoteVolumeSet(this.volumeIndex);

  final int volumeIndex;

  @override
  String get label => 'set volume to $volumeIndex';
}

class AppAudioHandler extends BaseAudioHandler {
  final AudioPlayer _player = AudioPlayer();

  // A broadcast StreamController lets several listeners subscribe to the same
  // stream of events, like a list of callbacks you can add to and remove from.
  final _inputs = StreamController<RawInput>.broadcast();

  /// Every raw signal the media session receives.
  Stream<RawInput> get inputs => _inputs.stream;

  /// Fires each time a clip started with [playFile] plays to its end.
  Stream<void> get completions => _player.processingStateStream
      .where((state) => state == ProcessingState.completed);

  /// The remote volume reported while capturing volume keys. It never
  /// changes: a key only tells us up or down, and mid-range leaves room both
  /// ways.
  static const _remoteVolume = 5;
  static const _remoteMaxVolume = 10;

  /// Which screen currently holds the media session (see [activate]).
  int _lease = 0;

  /// Claims the media session, so Android routes headphone buttons here and
  /// keeps the app running with the screen locked. [title] and [subtitle]
  /// show in the notification and on the lock screen.
  ///
  /// Returns a *lease*: a number the screen hands back to [deactivate]. Only
  /// the screen holding the latest lease can release the session. This
  /// matters when one screen replaces another (e.g. "Map commands" moving to
  /// the next command): Flutter cleans up the old screen *after* the new one
  /// has claimed the session, and without leases that clean-up would release
  /// the new screen's session.
  ///
  /// The session is reported as "playing" until [deactivate], even during
  /// silent gaps such as the "your turn" countdown or a pause. If it reported
  /// "paused", Android could stop the background service and the app could
  /// be closed while you're mid-session.
  int activate({
    required String title,
    String? subtitle,
    required bool captureVolumeKeys,
  }) {
    _lease++;
    setNowPlaying(title: title, subtitle: subtitle);
    setCaptureVolumeKeys(captureVolumeKeys);
    playbackState.add(PlaybackState(
      playing: true,
      processingState: AudioProcessingState.ready,
      // The commands the session accepts. Listing them all means Android
      // doesn't filter any out before they reach us.
      systemActions: const {
        MediaAction.playPause,
        MediaAction.play,
        MediaAction.pause,
        MediaAction.skipToNext,
        MediaAction.skipToPrevious,
        MediaAction.fastForward,
        MediaAction.rewind,
      },
    ));
    return _lease;
  }

  /// Updates what the notification and lock screen show.
  void setNowPlaying({required String title, String? subtitle}) =>
      mediaItem.add(MediaItem(id: 'now-playing', title: title, artist: subtitle));

  /// Stops playback and releases the media session and its notification, if
  /// [lease] (from [activate]) is still the current one. Without a lease it
  /// always releases (used when the app is swiped away).
  Future<void> deactivate([int? lease]) async {
    if (lease != null && lease != _lease) return; // Someone newer holds it.
    await _player.stop();
    androidPlaybackInfo.add(LocalAndroidPlaybackInfo());
    // processingState idle tells audio_service to remove the notification
    // and stop the background service.
    playbackState.add(playbackState.value.copyWith(
      playing: false,
      processingState: AudioProcessingState.idle,
    ));
  }

  /// Channel 2 on or off. On: Android sends volume keys to us as
  /// [RemoteVolumeAdjust] instead of changing the loudness. Off: the keys
  /// change the loudness as normal.
  void setCaptureVolumeKeys(bool capture) {
    androidPlaybackInfo.add(capture
        ? RemoteAndroidPlaybackInfo(
            volumeControlType: AndroidVolumeControlType.relative,
            maxVolume: _remoteMaxVolume,
            volume: _remoteVolume,
          )
        : LocalAndroidPlaybackInfo());
  }

  /// Plays a file once, from the start, replacing whatever was playing.
  Future<void> playFile(String path) async {
    await _player.setLoopMode(LoopMode.off);
    await _player.setFilePath(path);
    // play() only completes when playback stops, so don't wait for it.
    unawaited(_player.play());
  }

  /// Plays a bundled asset on repeat (the probe's tick).
  Future<void> loopAsset(String assetPath) async {
    await _player.setLoopMode(LoopMode.one);
    await _player.setAsset(assetPath);
    unawaited(_player.play());
  }

  Future<void> pausePlayback() => _player.pause();

  Future<void> resumePlayback() async => unawaited(_player.play());

  Future<void> stopPlayback() => _player.stop();

  // ---- What Android sends to the session ----------------------------------
  // audio_service calls these. A music app would act on them; we only pass
  // them on as raw inputs and let the listeners decide.

  void _report(RawInput input) => _inputs.add(input);

  @override
  Future<void> click([MediaButton button = MediaButton.media]) async =>
      _report(MediaInput(switch (button) {
        MediaButton.media => MediaSignal.clickMedia,
        MediaButton.next => MediaSignal.clickNext,
        MediaButton.previous => MediaSignal.clickPrevious,
      }));

  @override
  Future<void> play() async => _report(const MediaInput(MediaSignal.play));

  @override
  Future<void> pause() async => _report(const MediaInput(MediaSignal.pause));

  @override
  Future<void> skipToNext() async =>
      _report(const MediaInput(MediaSignal.skipToNext));

  @override
  Future<void> skipToPrevious() async =>
      _report(const MediaInput(MediaSignal.skipToPrevious));

  @override
  Future<void> fastForward() async =>
      _report(const MediaInput(MediaSignal.fastForward));

  @override
  Future<void> rewind() async => _report(const MediaInput(MediaSignal.rewind));

  @override
  Future<void> stop() async => _report(const MediaInput(MediaSignal.stop));

  @override
  Future<void> androidAdjustRemoteVolume(
          AndroidVolumeDirection direction) async =>
      _report(RemoteVolumeAdjust(direction.index));

  @override
  Future<void> androidSetRemoteVolume(int volumeIndex) async =>
      _report(RemoteVolumeSet(volumeIndex));

  /// Called when you swipe the app away from the recent-apps screen.
  @override
  Future<void> onTaskRemoved() => deactivate();
}

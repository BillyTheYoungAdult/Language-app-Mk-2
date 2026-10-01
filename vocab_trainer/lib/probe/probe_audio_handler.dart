// The probe's media session: plays the looping tick and logs every command
// Android sends to the session (channels 1 and 2).
//
// audio_service calls the methods below when something happens to the media
// session: a headphone button, a Bluetooth command, a volume key while
// "remote volume" is on. A normal music app would act on them (play, pause,
// skip). The probe only writes them to the log, and the tick keeps playing no
// matter what is pressed, so the session is never lost mid-test.

import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

import 'probe_log.dart';

class ProbeAudioHandler extends BaseAudioHandler {
  ProbeAudioHandler(this._log);

  final ProbeLog _log;
  final AudioPlayer _player = AudioPlayer();

  /// The remote volume we report to Android while capturing volume keys.
  /// It never changes: a volume key only tells us "up" or "down", and staying
  /// mid-range means there is always room to go either way.
  static const _remoteVolume = 5;
  static const _remoteMaxVolume = 10;

  /// Whether the probe is currently running (the tick is playing).
  bool get isRunning => playbackState.value.playing;

  /// Starts the tick and claims the media session.
  Future<void> startProbe({required bool captureVolumeKeys}) async {
    await _player.setAsset('assets/probe_tone.wav');
    await _player.setLoopMode(LoopMode.one);

    // What the media notification and lock screen show.
    mediaItem.add(MediaItem(id: 'probe', title: 'Controls probe'));
    setCaptureVolumeKeys(captureVolumeKeys);

    // Telling Android "this session is playing" is what makes it route
    // headphone buttons here. systemActions lists the commands the session
    // accepts, so Android doesn't filter any of them out before they reach us.
    playbackState.add(PlaybackState(
      playing: true,
      processingState: AudioProcessingState.ready,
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

    // play() only completes when playback ends, so don't wait for it.
    unawaited(_player.play());
    _log.add(ProbeChannel.info,
        'probe started, capture volume keys ${captureVolumeKeys ? 'ON' : 'OFF'}');
  }

  /// Stops the tick and releases the media session.
  Future<void> stopProbe() async {
    await _player.stop();
    androidPlaybackInfo.add(LocalAndroidPlaybackInfo());
    // processingState idle tells audio_service to drop the notification and
    // stop the background service.
    playbackState.add(playbackState.value.copyWith(
      playing: false,
      processingState: AudioProcessingState.idle,
    ));
    _log.add(ProbeChannel.info, 'probe stopped');
  }

  /// Switches channel 2 on or off.
  ///
  /// On ("remote volume"): Android sends volume keys to [androidAdjustRemoteVolume]
  /// instead of changing the loudness. Side effect: the keys stop changing the
  /// loudness while the probe runs.
  /// Off ("local volume"): the keys change the loudness as normal, and show up
  /// on channel 3 instead.
  void setCaptureVolumeKeys(bool capture) {
    androidPlaybackInfo.add(capture
        ? RemoteAndroidPlaybackInfo(
            volumeControlType: AndroidVolumeControlType.relative,
            maxVolume: _remoteMaxVolume,
            volume: _remoteVolume,
          )
        : LocalAndroidPlaybackInfo());
  }

  // ---- Channel 1: media session commands -----------------------------------
  // Headphone buttons normally arrive as click(). Some headphones and Bluetooth
  // stacks send play/pause/skip commands directly instead, so those are logged
  // too, on the same channel.

  @override
  Future<void> click([MediaButton button = MediaButton.media]) async =>
      _log.add(ProbeChannel.mediaButton, 'click ${button.name}');

  @override
  Future<void> play() async => _log.add(ProbeChannel.mediaButton, 'play');

  @override
  Future<void> pause() async => _log.add(ProbeChannel.mediaButton, 'pause');

  @override
  Future<void> skipToNext() async =>
      _log.add(ProbeChannel.mediaButton, 'skip to next');

  @override
  Future<void> skipToPrevious() async =>
      _log.add(ProbeChannel.mediaButton, 'skip to previous');

  @override
  Future<void> fastForward() async =>
      _log.add(ProbeChannel.mediaButton, 'fast forward');

  @override
  Future<void> rewind() async => _log.add(ProbeChannel.mediaButton, 'rewind');

  @override
  Future<void> stop() async {
    _log.add(ProbeChannel.mediaButton, 'stop');
    await stopProbe();
  }

  // ---- Channel 2: remote volume --------------------------------------------

  @override
  Future<void> androidAdjustRemoteVolume(
      AndroidVolumeDirection direction) async {
    final name = direction == AndroidVolumeDirection.raise
        ? 'volume UP'
        : direction == AndroidVolumeDirection.lower
            ? 'volume DOWN'
            : 'volume same';
    _log.add(ProbeChannel.remoteVolume, name);
  }

  @override
  Future<void> androidSetRemoteVolume(int volumeIndex) async =>
      _log.add(ProbeChannel.remoteVolume, 'set volume to $volumeIndex');

  /// Called when you swipe the app away from the recent-apps screen.
  @override
  Future<void> onTaskRemoved() async {
    if (isRunning) await stopProbe();
  }
}

// Keeps the app working with the screen off while it makes a course's audio.
// Android lets an app work in the background like this only while it shows a
// notification (a "foreground service"; see WorkService.kt in the AI app's
// Android code). Behind an interface so tests can do without it.

import 'package:flutter/services.dart';

abstract class BackgroundWork {
  /// Shows the notification with [text] and keeps the app working.
  Future<void> start(String text);

  /// Changes the notification's text (e.g. "Deck 3 of 8: Eating out").
  Future<void> update(String text);

  /// Done: the notification goes, and the app can sleep again.
  Future<void> stop();
}

/// The real thing, on Android.
class AndroidBackgroundWork implements BackgroundWork {
  static const _channel = MethodChannel('vocab_trainer/background_work');

  @override
  Future<void> start(String text) => _call('start', text);

  @override
  Future<void> update(String text) => _call('update', text);

  @override
  Future<void> stop() => _call('stop');

  Future<void> _call(String method, [String? text]) async {
    try {
      await _channel.invokeMethod<void>(method, text);
    } on PlatformException {
      // Without it, the work still goes on while the app is on screen.
    } on MissingPluginException {
      // Not built with the AI app's Android code (e.g. in tests).
    }
  }
}

/// For tests: does nothing.
class NoBackgroundWork implements BackgroundWork {
  const NoBackgroundWork();

  @override
  Future<void> start(String text) async {}

  @override
  Future<void> update(String text) async {}

  @override
  Future<void> stop() async {}
}

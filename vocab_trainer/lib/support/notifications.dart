// Permission to show notifications (Android 13 and later asks you first). The
// app asks once, the first time it makes audio, so the "Making audio"
// notification can show while the phone is locked; Settings → Notifications
// turns them on later. Later, review reminders will use it too.
//
// The asking happens in Android code (MainActivity.kt), reached over a
// MethodChannel, like a function call into another language.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/settings.dart';

abstract class NotificationAccess {
  /// Whether the app may show notifications now.
  Future<bool> enabled();

  /// Shows Android's "Allow notifications?" and returns the answer. Android
  /// stops showing it after you've said no twice; then it just says no.
  Future<bool> request();

  /// Opens this app's page in Android's notification settings.
  Future<void> openSettings();
}

class AndroidNotificationAccess implements NotificationAccess {
  static const _channel = MethodChannel('vocab_trainer/notifications');

  @override
  Future<bool> enabled() => _ask('enabled');

  @override
  Future<bool> request() => _ask('request');

  @override
  Future<void> openSettings() async {
    try {
      await _channel.invokeMethod<void>('openSettings');
    } on MissingPluginException {
      // No Android code to answer (e.g. in tests).
    }
  }

  Future<bool> _ask(String method) async {
    try {
      return await _channel.invokeMethod<bool>(method) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

/// For tests: notifications are always allowed.
class AllowedNotifications implements NotificationAccess {
  const AllowedNotifications();

  @override
  Future<bool> enabled() async => true;

  @override
  Future<bool> request() async => true;

  @override
  Future<void> openSettings() async {}
}

/// The first time the app makes audio: asks for notifications. If you say
/// no, says where to turn them on later. After that, never asks again.
Future<void> askForNotificationsOnce(
  BuildContext context,
  Settings settings,
  NotificationAccess access,
) async {
  if (settings.notificationsAsked) return;
  await settings.markNotificationsAsked();
  final allowed = await access.request();
  if (allowed || !context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text(
        'Notifications are off, so you won\'t see how the audio is going '
        'while the phone is locked (it still gets made). You can turn them '
        'on in Settings → Notifications.',
      ),
    ),
  );
}

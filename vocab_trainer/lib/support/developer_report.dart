// "Tell the developer": opens the user's email app with a message about audio
// files the app couldn't play, ready to send. Nothing is sent without the user
// tapping Send, and the audio itself is never attached.
//
// Later (CLAUDE.md, "Later"): send this automatically through the server the
// AI features will need.

import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// PLACEHOLDER: the address the message goes to. It's built into the app, so
/// anyone using it can see it. Replace before sharing the app.
const developerEmail = 'developer@example.com';

/// Opens the email app with the report. Returns false if there's no email
/// app to open.
Future<bool> emailUnsupportedAudioReport(List<String> fileNames) async {
  final message = unsupportedAudioMessage(
    fileNames: fileNames,
    phone: await _phoneDescription(),
    appVersion: await _appVersion(),
  );
  // mailto: links need spaces as %20 (not '+'), hence encodeComponent rather
  // than Uri's own query encoding.
  final uri = Uri.parse('mailto:$developerEmail'
      '?subject=${Uri.encodeComponent(message.subject)}'
      '&body=${Uri.encodeComponent(message.body)}');
  return launchUrl(uri);
}

/// The email's subject and body. Pure Dart, so it's unit-tested.
({String subject, String body}) unsupportedAudioMessage({
  required List<String> fileNames,
  required String phone,
  required String appVersion,
}) {
  final types = audioTypeSummary(fileNames);
  return (
    subject: 'Vocab Trainer: unsupported audio ($types)',
    body: 'Hi,\n\n'
        'Vocab Trainer couldn\'t play some audio files I tried to import.\n\n'
        'File types: $types\n'
        'Phone: $phone\n'
        'App version: $appVersion\n\n'
        '(Sent from the "Tell the developer" button. No audio is attached.)',
  );
}

/// e.g. ".wma (3 files), .aiff (1 file)": types only, never file names, which
/// might say something about the user.
String audioTypeSummary(List<String> fileNames) {
  final counts = <String, int>{};
  for (final name in fileNames) {
    final dot = name.lastIndexOf('.');
    final type = dot < 0 ? '(no extension)' : name.substring(dot).toLowerCase();
    counts[type] = (counts[type] ?? 0) + 1;
  }
  return [
    for (final MapEntry(key: type, value: n) in counts.entries)
      '$type ($n file${n == 1 ? '' : 's'})',
  ].join(', ');
}

Future<String> _phoneDescription() async {
  final info = DeviceInfoPlugin();
  if (Platform.isAndroid) {
    final a = await info.androidInfo;
    return '${a.manufacturer} ${a.model}, Android ${a.version.release}';
  }
  if (Platform.isIOS) {
    final i = await info.iosInfo;
    return '${i.utsname.machine}, iOS ${i.systemVersion}';
  }
  return Platform.operatingSystem;
}

Future<String> _appVersion() async {
  final package = await PackageInfo.fromPlatform();
  return '${package.version} (build ${package.buildNumber})';
}

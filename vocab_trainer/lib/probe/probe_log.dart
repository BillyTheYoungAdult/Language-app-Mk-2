// The probe's log: an in-memory list of everything that reached the app.
//
// This file has no audio or Android code in it, so it can be unit-tested on
// the laptop (see test/probe_log_test.dart).

import 'package:flutter/foundation.dart';

/// The route a button press took to reach the app.
///
/// The probe listens on all four at once. Which one fires for a given press
/// (and whether any does) depends on the phone, the headphones and whether
/// the screen is locked, which is exactly what the probe is here to find out.
enum ProbeChannel {
  /// 1. Headphone play/pause/next/previous, delivered by Android to the app
  /// that holds the active media session. Works with the screen locked.
  mediaButton('1 media btn'),

  /// 2. Volume keys redirected to the app because the media session says it
  /// controls its own volume ("remote volume"). Only active while the
  /// "Capture volume keys" switch is on.
  remoteVolume('2 remote vol'),

  /// 3. The system volume level changed. Catches headphones that change the
  /// volume without sending a key press to the phone.
  systemVolume('3 system vol'),

  /// 4. A raw key event seen by Flutter. Only arrives while the app is open
  /// on screen.
  keyEvent('4 key event'),

  /// Not a button press: a note from the probe itself (started, stopped...).
  info('info');

  // In Dart an enum can carry data, a bit like a Python Enum whose values are
  // tuples. `label` is the short name printed in each log line.
  const ProbeChannel(this.label);

  final String label;
}

/// One line of the log.
class ProbeEntry {
  ProbeEntry({
    required this.time,
    required this.channel,
    required this.detail,
    this.sincePrevious,
  });

  final DateTime time;
  final ProbeChannel channel;
  final String detail;

  /// Time since the previous entry on the same channel, recorded only when it
  /// is short (see [ProbeLog.multiPressWindow]). This is what reveals double
  /// and triple presses: two entries 250 ms apart were probably one
  /// double-press.
  final Duration? sincePrevious;

  /// The entry as a single line, e.g. `14:03:07.412  1 media btn  click media  +312 ms`.
  String format() {
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp = '${two(time.hour)}:${two(time.minute)}:${two(time.second)}'
        '.${time.millisecond.toString().padLeft(3, '0')}';
    final gap = sincePrevious == null
        ? ''
        : '  +${sincePrevious!.inMilliseconds} ms';
    return '$stamp  ${channel.label}  $detail$gap';
  }
}

/// The list of entries, which the screen redraws whenever it changes.
///
/// `ChangeNotifier` is Flutter's simple observer pattern: widgets subscribe,
/// and `notifyListeners()` tells them to rebuild. In Python terms it is like
/// an object that keeps a list of callbacks and calls them all on every change.
class ProbeLog extends ChangeNotifier {
  /// [clock] exists so tests can control the time. The app uses the real one.
  ProbeLog({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  /// Presses closer together than this get a "+N ms" gap in the log.
  static const multiPressWindow = Duration(seconds: 2);

  final DateTime Function() _clock;
  final List<ProbeEntry> _entries = [];
  final Map<ProbeChannel, DateTime> _lastTimeByChannel = {};

  /// Oldest first. Read-only, so only [add] and [clear] can change the log.
  List<ProbeEntry> get entries => List.unmodifiable(_entries);

  void add(ProbeChannel channel, String detail) {
    final now = _clock();
    final previous = _lastTimeByChannel[channel];
    final gap = previous == null ? null : now.difference(previous);
    _entries.add(ProbeEntry(
      time: now,
      channel: channel,
      detail: detail,
      sincePrevious: gap != null && gap < multiPressWindow ? gap : null,
    ));
    _lastTimeByChannel[channel] = now;
    notifyListeners();
  }

  /// Number of marks added since the log was last cleared.
  int _markCount = 0;

  /// Adds a numbered divider (`--- mark 1 ---`), so one copied log can hold
  /// several tests: tap Mark, run a test, tap Mark, run the next one.
  void addMark() {
    _markCount++;
    add(ProbeChannel.info, '--- mark $_markCount ---');
  }

  void clear() {
    _entries.clear();
    _lastTimeByChannel.clear();
    _markCount = 0;
    notifyListeners();
  }

  /// The whole log as plain text, oldest first, for copying out of the app.
  String asText() => _entries.map((e) => e.format()).join('\n');
}

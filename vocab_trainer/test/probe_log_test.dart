// Unit tests for the probe log. They run on the laptop with `flutter test`;
// no phone needed, because ProbeLog is plain Dart.
//
// `test` and `expect` work like pytest's test functions and `assert`.

import 'package:flutter_test/flutter_test.dart';
import 'package:vocab_trainer/probe/probe_log.dart';

void main() {
  // A fake clock the tests move forward by hand, so timings are exact.
  late DateTime now;
  late ProbeLog log;

  setUp(() {
    now = DateTime(2026, 9, 30, 14, 3, 7, 412);
    log = ProbeLog(clock: () => now);
  });

  test('formats an entry with a millisecond timestamp and channel', () {
    log.add(ProbeChannel.mediaButton, 'click media');

    expect(log.entries.single.format(), '14:03:07.412  1 media btn  click media');
  });

  test('shows the gap between quick presses on the same channel', () {
    log.add(ProbeChannel.mediaButton, 'click media');
    now = now.add(const Duration(milliseconds: 312));
    log.add(ProbeChannel.mediaButton, 'click media');

    expect(log.entries.last.sincePrevious, const Duration(milliseconds: 312));
    expect(log.entries.last.format(), endsWith('+312 ms'));
  });

  test('no gap when presses are far apart', () {
    log.add(ProbeChannel.mediaButton, 'click media');
    now = now.add(const Duration(seconds: 3));
    log.add(ProbeChannel.mediaButton, 'click media');

    expect(log.entries.last.sincePrevious, isNull);
  });

  test('gaps are tracked per channel', () {
    log.add(ProbeChannel.mediaButton, 'click media');
    now = now.add(const Duration(milliseconds: 100));
    log.add(ProbeChannel.remoteVolume, 'volume UP');

    // The first press on channel 2 has nothing to compare with.
    expect(log.entries.last.sincePrevious, isNull);
  });

  test('clear empties the log and forgets previous presses', () {
    log.add(ProbeChannel.mediaButton, 'click media');
    log.clear();
    log.add(ProbeChannel.mediaButton, 'click media');

    expect(log.entries, hasLength(1));
    expect(log.entries.single.sincePrevious, isNull);
  });

  test('marks are numbered and the numbering restarts after clear', () {
    log.addMark();
    log.addMark();
    expect(log.entries.last.detail, '--- mark 2 ---');

    log.clear();
    log.addMark();
    expect(log.entries.single.detail, '--- mark 1 ---');
  });

  test('notifies listeners on every change', () {
    var calls = 0;
    log.addListener(() => calls++);

    log.add(ProbeChannel.info, 'probe started');
    log.clear();

    expect(calls, 2);
  });
}

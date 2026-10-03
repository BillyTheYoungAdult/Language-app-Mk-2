// Tests the workload forecast (reviews per day) and the warning message.

import 'package:flutter_test/flutter_test.dart';
import 'package:vocab_trainer/scheduling/workload.dart';

void main() {
  // Local times, so the calendar days are the phone's own days.
  final now = DateTime(2026, 10, 1, 15);

  WorkloadForecast forecastOf(List<DateTime> dueTimes) =>
      WorkloadForecast.fromDueTimes(dueTimes, now);

  test('buckets due times into today, tomorrow and the next two days', () {
    final forecast = forecastOf([
      DateTime(2026, 9, 28, 9), // Overdue: counts as today.
      DateTime(2026, 10, 1, 8), // Earlier today.
      DateTime(2026, 10, 1, 23, 59), // Later today.
      DateTime(2026, 10, 2, 0, 1), // Tomorrow.
      DateTime(2026, 10, 4, 12), // In 3 days.
      DateTime(2026, 10, 5, 12), // Beyond the forecast: left out.
    ]);

    expect(forecast.perDay, [3, 1, 0, 1]);
  });

  test('no message when every day is under the threshold', () {
    expect(WorkloadForecast([4, 4, 0, 1]).warningMessage(5), isNull);
  });

  test('a day exactly at the threshold warns', () {
    expect(WorkloadForecast([0, 5, 0, 0]).warningMessage(5),
        endsWith('review 5 tomorrow.'));
  });

  test('the message names each day at or over the threshold', () {
    expect(
      WorkloadForecast([62, 3, 55, 0]).warningMessage(50),
      'Just to let you know before you start learning even MORE words, '
      'you\'re already set to review 62 by the end of the day and 55 the '
      'day after tomorrow.',
    );
    expect(
      WorkloadForecast([0, 51, 52, 53]).warningMessage(50),
      endsWith('review 51 tomorrow, 52 the day after tomorrow and 53 in 3 '
          'days.'),
    );
  });

  test('chart day labels', () {
    // 1 October 2026 is a Thursday.
    expect([for (var d = 0; d < 4; d++) dayLabel(d, now)],
        ['Today', 'Tomorrow', 'Sat 3', 'Sun 4']);
    expect(dayLabel(6, now), 'Wed 7');
  });

  test('startOfDay is local midnight', () {
    expect(startOfDay(DateTime(2026, 10, 1, 23, 30)), DateTime(2026, 10, 1));
  });
}

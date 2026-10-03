// The workload forecast: how many reviews are coming over the next few days,
// and whether that's enough to warn before learning more. The week-ahead
// chart uses the same forecast over seven days. Pure Dart, tested in
// test/scheduling/workload_test.dart.

/// Reviews due per day: [perDay][0] is today (including anything overdue),
/// [perDay][1] tomorrow, and so on.
class WorkloadForecast {
  WorkloadForecast(this.perDay);

  /// Buckets due times into calendar days in the phone's time zone, starting
  /// with today. Times beyond the last day are left out.
  factory WorkloadForecast.fromDueTimes(
    Iterable<DateTime> dueTimes,
    DateTime now, {
    int days = 4,
  }) {
    final perDay = List.filled(days, 0);
    final today = startOfDay(now);
    for (final due in dueTimes) {
      final index = _daysBetween(today, startOfDay(due));
      if (index < days) perDay[index < 0 ? 0 : index]++;
    }
    return WorkloadForecast(perDay);
  }

  final List<int> perDay;

  /// The warning message if any day has [threshold] or more reviews, or null
  /// if none does.
  String? warningMessage(int threshold) {
    final busy = [
      for (var day = 0; day < perDay.length; day++)
        if (perDay[day] >= threshold) '${perDay[day]} ${_when(day)}',
    ];
    if (busy.isEmpty) return null;
    return 'Just to let you know before you start learning even MORE words, '
        'you\'re already set to review ${_joinWithAnd(busy)}.';
  }

  static String _when(int day) => switch (day) {
        0 => 'by the end of the day',
        1 => 'tomorrow',
        2 => 'the day after tomorrow',
        _ => 'in $day days',
      };
}

/// The chart's name for a forecast day: "Today", "Tomorrow", then e.g.
/// "Sat 5".
String dayLabel(int dayIndex, DateTime now) {
  if (dayIndex == 0) return 'Today';
  if (dayIndex == 1) return 'Tomorrow';
  final today = startOfDay(now);
  final day = DateTime(today.year, today.month, today.day + dayIndex);
  const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  // DateTime.weekday runs from 1 (Monday) to 7 (Sunday).
  return '${weekdays[day.weekday - 1]} ${day.day}';
}

/// Midnight at the start of [time]'s day, in the phone's own time zone.
DateTime startOfDay(DateTime time) {
  final local = time.toLocal();
  return DateTime(local.year, local.month, local.day);
}

/// Whole days from one midnight to another. Rounded, because a day with a
/// clock change is 23 or 25 hours long.
int _daysBetween(DateTime fromMidnight, DateTime toMidnight) =>
    (toMidnight.difference(fromMidnight).inHours / 24).round();

/// "a", "a and b", "a, b and c".
String _joinWithAnd(List<String> parts) => parts.length == 1
    ? parts.single
    : '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';

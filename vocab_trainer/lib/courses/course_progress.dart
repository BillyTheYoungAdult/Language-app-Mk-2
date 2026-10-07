// Whether a course is on track, as a colour: plain arithmetic, no database,
// tested in test/courses/course_progress_test.dart.
//
//   goal so far = words learned when progress started (the base)
//                 + daily goal × days since then, counting today
//   learned     = answered at least once, or marked "I know this"
//
//   purple  finished: every word learned
//   blue    more than 10 words ahead of the goal
//   green   at today's goal, or up to 10 ahead
//   amber   below today's goal (say, before today's session)
//   red     more than 3 days' worth behind
//
// The base moves to today whenever the pace changes, so a new plan starts
// fresh rather than in the red.

import 'dart:math';

import '../data/models.dart';

enum Track {
  finished('Finished'),
  ahead('Ahead'),
  onTrack('On track'),
  behindToday('Today\'s goal to go'),
  farBehind('Behind'),

  /// No daily goal (or no words yet), so nothing to measure against.
  untracked('');

  const Track(this.label);

  final String label;
}

class CourseProgress {
  CourseProgress({
    required this.course,
    required this.total,
    required this.learned,
    required DateTime now,
  }) : today = DateTime(now.year, now.month, now.day);

  final Course course;

  /// Every word in the course.
  final int total;

  /// Answered at least once, or marked "I know this".
  final int learned;
  final DateTime today;

  /// How many words ahead counts as "ahead" rather than "on track".
  static const aheadBy = 10;

  /// How many days' worth behind counts as "behind" (red).
  static const behindDays = 3;

  /// Days in the first week, when the off-track message doesn't show.
  static const graceDays = 7;

  double? get dailyGoal => course.dailyGoal;
  int get remaining => max(0, total - learned);

  /// Which day of the plan today is: 1 on the day progress started.
  int get day {
    final base = course.baseDate ?? today;
    return max(1, daysBetween(base, today) + 1);
  }

  /// Where the plan says you'd be by the end of today, or null without a
  /// daily goal.
  int? get goalSoFar {
    final goal = dailyGoal;
    if (goal == null || goal <= 0) return null;
    // Less a hair before rounding up, so 45/7 a day for 7 days is 45, not
    // 46 (fractions aren't exact in floating point).
    return min(total, course.baseLearned + (goal * day - 1e-9).ceil());
  }

  /// Words learned minus the goal so far (negative when behind).
  int get difference => learned - (goalSoFar ?? learned);

  Track get track {
    if (total > 0 && learned >= total) return Track.finished;
    final goal = dailyGoal;
    if (goalSoFar == null || goal == null || total == 0) return Track.untracked;
    final diff = difference;
    if (diff > aheadBy) return Track.ahead;
    if (diff >= 0) return Track.onTrack;
    if (-diff > behindDays * goal) return Track.farBehind;
    return Track.behindToday;
  }

  /// How many words behind the plan (0 if not behind).
  int get behindBy => max(0, -difference);

  /// Whether to show the off-track message: behind (red), past the first
  /// week, and not put off with "Not now".
  bool shouldWarn(DateTime now) =>
      track == Track.farBehind &&
      day > graceDays &&
      (course.snoozedUntil == null || now.isAfter(course.snoozedUntil!));

  /// Words learned a day since progress started.
  double get actualPace => (learned - course.baseLearned) / day;

  /// When you'd finish at your actual pace, or null if you haven't started
  /// (or have finished).
  DateTime? get projectedFinish {
    if (remaining == 0 || actualPace <= 0) return null;
    // By the calendar, not by 24-hour days (which a clock change shifts).
    return DateTime(
      today.year,
      today.month,
      today.day + (remaining / actualPace).ceil(),
    );
  }

  /// Days left until the end date, counting today (0 once it's passed), or
  /// null without one.
  int? get daysLeft {
    final end = course.endDate;
    if (end == null) return null;
    return max(0, daysBetween(today, end) + 1);
  }

  /// New words a day needed to finish by the end date, or null.
  double? get neededPerDay {
    final left = daysLeft;
    if (left == null || left == 0) return null;
    return remaining / left;
  }
}

/// Whole days from one date to another (negative if [to] is earlier).
/// Rounded, because a day with a clock change is 23 or 25 hours long.
int daysBetween(DateTime from, DateTime to) {
  final a = DateTime(from.year, from.month, from.day);
  final b = DateTime(to.year, to.month, to.day);
  return (b.difference(a).inHours / 24).round();
}

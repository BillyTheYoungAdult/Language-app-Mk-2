// The progress colours, from the rules agreed in COURSE_PLANNER.md:
//
//   purple  finished
//   blue    more than 10 words ahead of the goal so far
//   green   at today's goal, or up to 10 ahead
//   amber   below today's goal
//   red     more than 3 days' worth behind
//
// and the off-track message (red, after the first week, not snoozed).

import 'package:flutter_test/flutter_test.dart';
import 'package:vocab_trainer/courses/course_progress.dart';
import 'package:vocab_trainer/data/models.dart';

void main() {
  final start = DateTime(2026, 10, 6);

  Course course({
    double? goal = 10,
    DateTime? end,
    int baseLearned = 0,
    DateTime? snoozedUntil,
  }) => Course(
    id: 1,
    title: 'Barcelona',
    languageCode: 'es-ES',
    description: '',
    onHome: true,
    createdAt: start,
    dailyGoal: goal,
    endDate: end,
    baseDate: start,
    baseLearned: baseLearned,
    snoozedUntil: snoozedUntil,
  );

  /// Progress on [day] (1 = the day it started), with [learned] of 300.
  CourseProgress on(int day, int learned, {Course? c}) => CourseProgress(
    course: c ?? course(),
    total: 300,
    learned: learned,
    now: start.add(Duration(days: day - 1, hours: 15)),
  );

  test('the goal so far counts today', () {
    expect(on(1, 0).goalSoFar, 10);
    expect(on(3, 0).goalSoFar, 30);
    // From where progress was measured from.
    expect(on(3, 0, c: course(baseLearned: 50)).goalSoFar, 80);
    // Never more than the whole course.
    expect(on(100, 0).goalSoFar, 300);
  });

  test('each colour', () {
    // Day 3: the goal so far is 30.
    expect(on(3, 300).track, Track.finished);
    expect(on(3, 41).track, Track.ahead); // 11 ahead.
    expect(on(3, 40).track, Track.onTrack); // 10 ahead.
    expect(on(3, 30).track, Track.onTrack); // Exactly on it.
    expect(on(3, 29).track, Track.behindToday);
    expect(on(3, 0).track, Track.behindToday); // 30 behind: 3 days' worth.
    expect(on(4, 9).track, Track.farBehind); // 31 behind.
    // No daily goal: nothing to measure against (unless it's finished).
    expect(on(3, 10, c: course(goal: null)).track, Track.untracked);
    expect(on(3, 300, c: course(goal: null)).track, Track.finished);
  });

  test('a goal from a weekly pace (e.g. 45 a week) rounds up each day', () {
    final weekly = course(goal: 45 / 7);
    expect(on(1, 0, c: weekly).goalSoFar, 7);
    expect(on(7, 0, c: weekly).goalSoFar, 45);
  });

  test('the off-track message: red, after the first week, not snoozed', () {
    // Day 7, far behind: still the first week.
    expect(on(7, 0).shouldWarn(start.add(const Duration(days: 6))), isFalse);
    final day8 = start.add(const Duration(days: 7, hours: 15));
    expect(on(8, 0).shouldWarn(day8), isTrue);
    // Behind, but not by 3 days' worth.
    expect(on(8, 60).shouldWarn(day8), isFalse);
    // "Not now" until day 10.
    final snoozed = course(snoozedUntil: start.add(const Duration(days: 9)));
    expect(on(8, 0, c: snoozed).shouldWarn(day8), isFalse);
    expect(
      on(11, 0, c: snoozed).shouldWarn(start.add(const Duration(days: 10))),
      isTrue,
    );
  });

  test('pace, projected finish and what\'s needed to finish on time', () {
    final c = course(end: DateTime(2026, 10, 15));
    final p = on(5, 40, c: c); // 10 October.
    expect(p.actualPace, 8);
    // 260 to go at 8 a day: 33 days.
    expect(p.projectedFinish, DateTime(2026, 10, 10 + 33));
    // 15 October is 6 days away, counting today.
    expect(p.daysLeft, 6);
    expect(p.neededPerDay, closeTo(260 / 6, 1e-9));
    // Not started: no projection.
    expect(on(5, 0).projectedFinish, isNull);
  });

  test('daysBetween ignores the time of day', () {
    expect(
      daysBetween(DateTime(2026, 10, 6, 23), DateTime(2026, 10, 7, 1)),
      1,
    );
    expect(daysBetween(DateTime(2026, 10, 7), DateTime(2026, 10, 6)), -1);
  });
}

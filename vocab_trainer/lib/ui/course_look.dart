// How a course looks wherever it appears (its Home tile, its screen): the
// progress colour and the words that go with it.

import 'package:flutter/material.dart';

import '../courses/course_progress.dart';
import '../data/models.dart';
import 'core_screens.dart';

/// The colour for how a course is going (see course_progress.dart).
Color trackColor(Track track) => switch (track) {
  Track.finished => Colors.purple,
  Track.ahead => Colors.blue,
  Track.onTrack => Colors.green,
  Track.behindToday => Colors.amber.shade700,
  Track.farBehind => Colors.red,
  Track.untracked => Colors.blueGrey,
};

/// A course with what its tile and screen show.
class CourseSummary {
  const CourseSummary({
    required this.course,
    required this.progress,
    required this.deckCount,
    required this.toLearn,
    required this.due,
  });

  final Course course;
  final CourseProgress progress;
  final int deckCount;

  /// Words Learn can play now (they have audio).
  final int toLearn;

  /// Due for review now.
  final int due;

  /// e.g. "87 of 180 words learned · On track".
  String get line {
    final p = progress;
    final words = '${p.learned} of ${p.total} word${p.total == 1 ? '' : 's'} '
        'learned';
    final label = p.track.label;
    return label.isEmpty ? words : '$words · $label';
  }
}

Future<CourseSummary> summarise(CoreScreens screens, Course course) async {
  final courses = screens.courses;
  return CourseSummary(
    course: course,
    progress: CourseProgress(
      course: course,
      total: await courses.cardCount(course.id),
      learned: await courses.learnedCount(course.id),
      now: DateTime.now(),
    ),
    deckCount: (await courses.decks(course.id)).length,
    toLearn: await screens.queues.newCountInCourse(course.id),
    due: await screens.queues.dueCount(courseId: course.id),
  );
}

/// "Mon 27 Oct".
String shortDate(DateTime day) {
  const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${weekdays[day.weekday - 1]} ${day.day} ${months[day.month - 1]}';
}

/// A daily goal for showing: "10", or "6.5" for a goal from a weekly pace.
String formatGoal(double goal) => goal == goal.roundToDouble()
    ? goal.round().toString()
    : goal.toStringAsFixed(1);

/// The pace line under a course's progress, e.g. "Goal: 10 new words a day
/// · ends Mon 27 Oct", and when you'd finish at your actual pace.
List<String> paceLines(CourseProgress p) {
  final goal = p.dailyGoal;
  final end = p.course.endDate;
  final lines = <String>[
    [
      if (goal != null) 'Goal: ${formatGoal(goal)} new words a day',
      if (end != null) 'ends ${shortDate(end)}',
    ].join(' · '),
  ];
  final finish = p.projectedFinish;
  if (finish != null && p.track != Track.finished && p.day > 1) {
    lines.add('At your pace so far, you\'d finish around ${shortDate(finish)}');
  }
  return [
    for (final line in lines)
      if (line.isNotEmpty) line,
  ];
}

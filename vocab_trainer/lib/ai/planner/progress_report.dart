// The progress report the app writes when you press "Edit course": how the
// course is going, from the real numbers (reviews logged, words marked "I
// know this"), so Claude can re-plan with them. It goes into the chat as
// your turn (sent with your next message), and shows there as a card.

import '../../courses/course_progress.dart';
import '../../data/course_store.dart';
import '../../data/models.dart';
import 'planner_client.dart';

class ProgressReport {
  const ProgressReport({required this.forClaude, required this.forYou});

  /// The report as Claude reads it: dates, numbers, and each deck's id.
  final String forClaude;

  /// The same, shorter, for the card in the chat.
  final String forYou;

  static Future<ProgressReport> build({
    required CourseStore courses,
    required Course course,
    required String brief,
    DateTime? now,
  }) async {
    final today = now ?? DateTime.now();
    final total = await courses.cardCount(course.id);
    final learned = await courses.learnedCount(course.id);
    final p = CourseProgress(
      course: course,
      total: total,
      learned: learned,
      now: today,
    );
    final decks = await courses.decks(course.id);
    final perDeck = await courses.deckProgress(course.id, today);
    final known = perDeck.values.fold<int>(0, (sum, d) => sum + d.known);
    final accuracy = await courses.accuracySince(
      course.id,
      today.subtract(const Duration(days: 14)),
    );
    final started = PlannerClient.dateText(course.baseDate ?? today);
    final goal = p.dailyGoal;
    final end = course.endDate;
    final left = p.daysLeft;

    String deckLine(Deck deck) {
      final d = perDeck[deck.id];
      final cards = d?.cards ?? 0;
      final learnedHere = d?.learned ?? 0;
      final state = d == null || cards == 0
          ? 'no words yet'
          : d.finished
          ? 'finished'
          : d.started
          ? 'started'
          : 'not started';
      final practise = d == null || d.toPractise == 0
          ? ''
          : ', ${d.toPractise} still marked "to practise"';
      return '- ${deck.id}, ${deck.name}: $learnedHere of $cards learned'
          '$practise ($state)';
    }

    final pace = [
      if (goal != null) 'about ${_one(goal)} new words a day',
      if (end != null)
        'end date ${PlannerClient.dateText(end)}'
            '${left == null ? '' : ' ($left day${left == 1 ? '' : 's'} left, counting today)'}',
    ].join('; ');

    final forClaude = StringBuffer()
      ..writeln('[Written by the app, not by me: my progress so far.]')
      ..writeln(
        'Today: ${PlannerClient.dateText(p.today)}. Progress is counted '
        'from $started (day ${p.day}).',
      )
      ..writeln('Planned: ${pace.isEmpty ? 'no pace set' : pace}.')
      ..writeln(
        'Learned so far: $learned of $total words'
        '${known > 0 ? ' ($known of them marked "I know this")' : ''}. '
        'That\'s ${_one(p.actualPace)} a day since $started'
        '${p.goalSoFar == null ? '' : '; the plan expected ${p.goalSoFar} by today'}.',
      )
      ..writeln(
        accuracy == null
            ? 'No answers in the last 14 days.'
            : 'Answers marked correct in the last 14 days: '
                  '${(accuracy * 100).round()}%.',
      )
      ..writeln('The decks now (id, title: progress):');
    for (final deck in decks) {
      forClaude.writeln(deckLine(deck));
    }
    forClaude
      ..writeln()
      ..writeln('The course\'s current brief:')
      ..writeln(brief)
      ..writeln()
      // Said here (not only when Update overview is pressed) so Claude knows
      // in the chat what it can change. The report is written afresh for
      // each edit, so this reaches courses started before it existed.
      ..writeln(
        'What you can change when I press "Update overview": the decks '
        '(keep them, rewrite the words I haven\'t learned yet, drop ones I '
        'haven\'t started, add new ones); which of a deck\'s words I haven\'t '
        'learned yet are marked "to practise" rather than "to learn" (more or '
        'fewer: you re-choose them, and the words stay); the pace, the end '
        'date, the description and the brief. Words I\'ve learned stay as '
        'they are. So if I ask for any of these, say you\'ll do it in the '
        'revised overview.',
      )
      ..writeln()
      ..write(
        'I\'d like to change my course. Ask me what\'s changed, then I\'ll '
        'press "Update overview".',
      );

    final forYou = [
      '$learned of $total words learned'
          '${known > 0 ? ' ($known known already)' : ''}',
      if (goal != null)
        'Goal ${_one(goal)} a day; your pace ${_one(p.actualPace)} a day',
      ?(left == null ? null : '$left day${left == 1 ? '' : 's'} left'),
      for (final deck in decks) deckLine(deck).replaceFirst('- ${deck.id}, ', '• '),
    ].join('\n');

    return ProgressReport(forClaude: forClaude.toString(), forYou: forYou);
  }

  /// One decimal place at most: "6", "6.4".
  static String _one(double n) {
    final rounded = (n * 10).round() / 10;
    return rounded == rounded.roundToDouble()
        ? '${rounded.round()}'
        : rounded.toStringAsFixed(1);
  }
}

// Rough estimates of what a course will cost and how long it'll take to
// make, shown with the overview so nobody is nervous about pressing Accept.
// Ranges, not promises: the numbers are guesses at how many tokens each step
// takes, to be recalibrated from real usage (every reply reports what it
// used; see claude_api.dart).

import 'course_overview.dart';
import 'effort.dart';

class DeckEstimate {
  const DeckEstimate({required this.low, required this.high});

  /// US dollars for Claude to write the deck's words.
  final double low;
  final double high;
}

class CourseEstimate {
  const CourseEstimate({
    required this.planningSoFar,
    required this.decks,
    required this.audioMinutes,
    required this.audioShareOfFreeTier,
  });

  /// What the chat and overviews have actually cost so far.
  final double planningSoFar;

  /// Writing each deck's words, in the overview's order.
  final List<DeckEstimate> decks;

  double get wordsLow => decks.fold(0, (sum, d) => sum + d.low);
  double get wordsHigh => decks.fold(0, (sum, d) => sum + d.high);

  /// Making every card's audio on Azure's free tier (about 20 clips a
  /// minute; each card has two).
  final int audioMinutes;

  /// The share of the free tier's monthly text-to-speech allowance
  /// (500,000 characters) that uses, from 0 to 1.
  final double audioShareOfFreeTier;

  // Rough sizes, in tokens (about ¾ of a word each).
  static const _rulesTokens = 700;
  static const _tokensPerKnownWord = 4;
  static const _tokensPerCardLow = 25;
  static const _tokensPerCardHigh = 40;
  static const _thinkingTokens = {'low': 500, 'medium': 2000, 'high': 5000};

  /// Text-to-speech: about 35 characters per card (prompt and answer).
  static const _charactersPerCard = 35;
  static const _freeTierCharacters = 500000;
  static const _clipsPerMinute = 20;

  /// [knownWords]: cards already in the app in this language (each deck's
  /// request lists them, so Claude avoids repeats).
  factory CourseEstimate.of({
    required CourseOverview overview,
    required EffortLevel effort,
    required double planningSoFar,
    int knownWords = 0,
  }) {
    final choice = effort.words;
    final model = choice.model;
    final thinking = _thinkingTokens[choice.effort] ?? 2000;
    // The part of every deck's request that's the same (rules, course
    // description, your words): full price the first time, then read back
    // from the cache when decks are written one after another.
    final shared =
        _rulesTokens +
        overview.description.length ~/ 4 +
        knownWords * _tokensPerKnownWord;
    double dollars(int input, int cached, int output) =>
        (input * model.input +
            cached * model.cacheRead +
            output * model.output) /
        1e6;

    final decks = [
      for (final (i, deck) in overview.decks.indexed)
        () {
          final own = deck.instructions.length ~/ 4 + 50;
          return DeckEstimate(
            // Best case: the shared part cached (except for the first deck),
            // a short reply, light thinking.
            low: dollars(
              own + (i == 0 ? shared : 0),
              i == 0 ? 0 : shared,
              deck.targetWords * _tokensPerCardLow + thinking ~/ 2,
            ),
            // Worst case: nothing cached, a long reply, heavy thinking.
            high: dollars(
              own + shared,
              0,
              deck.targetWords * _tokensPerCardHigh + thinking * 3 ~/ 2,
            ),
          );
        }(),
    ];

    final cards = overview.plannedWords;
    return CourseEstimate(
      planningSoFar: planningSoFar,
      decks: decks,
      audioMinutes: (cards * 2 / _clipsPerMinute).ceil(),
      audioShareOfFreeTier: cards * _charactersPerCard / _freeTierCharacters,
    );
  }
}

/// Making audio for [cards] cards on Azure's free tier: roughly how many
/// minutes, and what share of the monthly allowance (0 to 1).
({int minutes, double share}) audioEstimate(int cards) => (
  minutes: (cards * 2 / CourseEstimate._clipsPerMinute).ceil(),
  share:
      cards *
      CourseEstimate._charactersPerCard /
      CourseEstimate._freeTierCharacters,
);

/// US dollars for showing: "$0.12", or "under $0.01".
String formatDollars(double dollars) =>
    dollars < 0.01 ? 'under \$0.01' : '\$${dollars.toStringAsFixed(2)}';

/// A range: "$0.08–$0.20", or one amount when both ends round the same.
String formatDollarRange(double low, double high) {
  final a = formatDollars(low);
  final b = formatDollars(high);
  return a == b ? a : '$a–${b.replaceFirst('under ', '')}';
}

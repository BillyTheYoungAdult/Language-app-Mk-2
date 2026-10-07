// Courses against a real database: their decks and order, Learn and Review
// over a course, what counts as learned, the marks (I know this / Practise
// this / Don't know), and deleting.

import 'package:flutter_test/flutter_test.dart';
import 'package:fsrs/fsrs.dart' show Rating;
import 'package:vocab_trainer/data/card_store.dart';
import 'package:vocab_trainer/data/models.dart';
import 'package:vocab_trainer/scheduling/card_scheduler.dart';
import 'package:vocab_trainer/scheduling/study_queues.dart';

import '../helpers/core_harness.dart';

void main() {
  late CoreHarness h;
  final now = DateTime(2026, 10, 6, 12);
  final scheduler = CardScheduler(enableFuzzing: false);

  setUp(() async => h = await CoreHarness.open(clock: () => now));
  tearDown(() => h.close());

  /// Answers [card] [rating] at [at], as a session would.
  Future<void> answer(VocabCard card, Rating rating, DateTime at) =>
      h.store.recordReview(
        cardId: card.id,
        rating: rating.value,
        reviewedAt: at,
        inputMethod: 'button',
        schedule: scheduler.review(
          cardId: card.id,
          current: card.schedule,
          rating: rating,
          at: at,
        ),
      );

  test('a course\'s decks keep their order; Learn follows it', () async {
    final first = await h.deck('Basics', ['hola', 'adiós'], withAudio: true);
    final second = await h.deck('Food', ['pan', 'vino'], withAudio: true);
    final loose = await h.deck('Mine', ['gato'], withAudio: true);
    final id = await h.courses.create(
      title: 'Spanish',
      languageCode: 'es-ES',
      dailyGoal: 5,
      deckIds: [second, first],
      now: now,
    );

    expect([for (final d in await h.courses.decks(id)) d.id], [second, first]);
    final deck = (await h.store.deck(first))!;
    expect(deck.courseId, id);
    expect(deck.coursePosition, 1);
    expect((await h.store.deck(loose))!.courseId, isNull);

    // Learn takes the next words in course order: Food first.
    await h.settings.setCardsPerSession(3);
    final queues = StudyQueues(store: h.store, settings: h.settings);
    final batch = await queues.batchFor(
      SessionPlan.learn(courseId: id, language: 'es', title: 'Spanish'),
    );
    expect([for (final c in batch) c.answerText], ['pan', 'vino', 'hola']);
    expect(await queues.newCountInCourse(id), 4);

    // Reorder, and take a deck out: it stays, on its own.
    await h.courses.setDecks(id, [first]);
    expect([for (final d in await h.courses.decks(id)) d.id], [first]);
    expect((await h.store.deck(second))!.courseId, isNull);
  });

  test('learned: answered at least once, or known; Review over a course', () async {
    final deckId = await h.deck('Basics', ['a', 'b', 'c', 'd'], withAudio: true);
    final id = await h.courses.create(
      title: 'Spanish',
      languageCode: 'es-ES',
      deckIds: [deckId],
      now: now,
    );
    final [a, b, c, _] = await h.store.cardsInDeck(deckId);
    await answer(a, Rating.good, now.subtract(const Duration(days: 3)));
    await h.store.setMark(b.id, CardMark.known, now);
    expect(await h.courses.cardCount(id), 4);
    expect(await h.courses.learnedCount(id), 2);
    final progress = (await h.courses.deckProgress(id, now))[deckId]!;
    expect(progress.learned, 2);
    expect(progress.known, 1);
    expect(progress.answered, 1);
    expect(progress.toLearn, 2); // c and d.
    expect(progress.started, isTrue);
    expect(progress.finished, isFalse);

    // "a" is due for review again by now, within the course.
    expect(await h.store.countDue(courseId: id, now: now), 1);
    expect(await h.store.countNewInCourse(id), 2);

    // When each was learned, for the graph.
    final times = await h.courses.learnedTimes(id);
    expect(times, hasLength(2));
    expect(c.isNew, isTrue);
  });

  test('a card without audio, or known, is never played', () async {
    final deckId = await h.deck('Text only', ['uno', 'dos']);
    final withAudio = await h.deck('Audio', ['tres', 'cuatro'], withAudio: true);
    final [tres, cuatro] = await h.store.cardsInDeck(withAudio);
    expect(await h.store.countNew(deckId), 0);
    expect(await h.store.countNew(withAudio), 2);

    await h.store.setMark(tres.id, CardMark.known, now);
    expect(await h.store.countNew(withAudio), 1);

    // A known card that was due isn't reviewed either.
    await answer(cuatro, Rating.again, now.subtract(const Duration(hours: 1)));
    expect(await h.store.countDue(deckId: withAudio, now: now), 1);
    await h.store.setMark(cuatro.id, CardMark.known, now);
    expect(await h.store.countDue(deckId: withAudio, now: now), 0);
  });

  group('marks', () {
    late List<VocabCard> cards;
    late int deckId;

    setUp(() async {
      deckId = await h.deck('Basics', ['hola', 'adiós'], withAudio: true);
      cards = await h.store.cardsInDeck(deckId);
    });

    Future<VocabCard> fresh(VocabCard card) async =>
        (await h.store.card(card.id))!;

    test('Practise this records a Hard answer; Don\'t know takes it back', () async {
      await h.marks.set(cards[0], CardMark.practise, answered: false);
      var card = await fresh(cards[0]);
      expect(card.mark, CardMark.practise);
      expect(card.isNew, isFalse); // Straight into review.
      expect(await h.store.reviewHistory(deckId), {
        card.id: [Rating.hard.value],
      });
      // It doesn't count as answered in a session.
      expect(await h.store.answeredCards(deckId), isEmpty);

      await h.marks.set(card, null, answered: false);
      card = await fresh(card);
      expect(card.mark, isNull);
      expect(card.isNew, isTrue);
      expect(await h.store.reviewHistory(deckId), isEmpty);
    });

    test('a text-only card gets its Practise answer when its audio is made', () async {
      final textDeck = await h.deck('Later', ['luego']);
      final card = (await h.store.cardsInDeck(textDeck)).single;
      await h.marks.set(card, CardMark.practise, answered: false);
      expect((await fresh(card)).isNew, isTrue);

      await h.audio.generate([(await h.store.deck(textDeck))!]);
      final made = await fresh(card);
      expect(made.hasAudio, isTrue);
      expect(made.isNew, isFalse);
    });

    test('once answered, only "I know this" (and undoing it) changes', () async {
      await answer(cards[1], Rating.good, now);
      final answered = await fresh(cards[1]);
      expect(await h.store.answeredCards(deckId), {answered.id});

      // Practise does nothing to an answered card's history.
      await h.marks.set(answered, CardMark.practise, answered: true);
      expect((await fresh(answered)).mark, isNull);
      await h.marks.set(answered, CardMark.known, answered: true);
      expect((await fresh(answered)).mark, CardMark.known);
      await h.marks.set(await fresh(answered), null, answered: true);
      final again = await fresh(answered);
      expect(again.mark, isNull);
      expect(again.isNew, isFalse); // Its schedule stays.
    });
  });

  test('deleting a course keeps its decks unless they go first', () async {
    final deckId = await h.deck('Basics', ['hola']);
    final id = await h.courses.create(
      title: 'Spanish',
      languageCode: 'es-ES',
      deckIds: [deckId],
      now: now,
    );
    await h.courses.delete(id);
    expect(await h.courses.course(id), isNull);
    expect((await h.store.deck(deckId))!.courseId, isNull);
  });

  test('pace changes start the progress afresh', () async {
    final deckId = await h.deck('Basics', ['a', 'b'], withAudio: true);
    final id = await h.courses.create(
      title: 'Spanish',
      languageCode: 'es-ES',
      dailyGoal: 5,
      deckIds: [deckId],
      now: now,
    );
    var course = (await h.courses.course(id))!;
    expect(course.baseLearned, 0);
    expect(course.baseDate, DateTime(2026, 10, 6));

    await answer(
      (await h.store.cardsInDeck(deckId)).first,
      Rating.good,
      now,
    );
    await h.courses.setPace(
      id,
      dailyGoal: 2,
      endDate: DateTime(2026, 11, 1),
      now: DateTime(2026, 10, 9),
    );
    course = (await h.courses.course(id))!;
    expect(course.dailyGoal, 2);
    expect(course.endDate, DateTime(2026, 11, 1));
    expect(course.baseDate, DateTime(2026, 10, 9));
    expect(course.baseLearned, 1);
  });

  test('NewCardRow marks are saved with the card', () async {
    final deckId = await h.store.insertDeck(
      name: 'Marked',
      languageCode: 'es-ES',
      createdAt: now,
    );
    await h.store.insertCards(
      deckId: deckId,
      languageCode: 'es-ES',
      origin: CardOrigin.ai,
      cards: [
        NewCardRow(promptText: 'hi', answerText: 'hola', mark: CardMark.known),
        NewCardRow(promptText: 'bye', answerText: 'adiós'),
      ],
      createdAt: now,
    );
    final [known, plain] = await h.store.cardsInDeck(deckId);
    expect(known.isKnown, isTrue);
    expect(known.markedAt, isNotNull);
    expect(plain.mark, isNull);
  });
}

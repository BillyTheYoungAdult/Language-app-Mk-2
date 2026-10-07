// Database version 5, as it happens on your phone the first time this version
// opens: "to practise" cards lose the Hard answer recorded up front (and wait
// for their deck again), Claude's "known" guesses become "to practise" (marks
// you set yourself stay), and courses count their progress afresh.

import 'package:flutter_test/flutter_test.dart';
import 'package:fsrs/fsrs.dart' show Rating;
import 'package:vocab_trainer/data/card_store.dart';
import 'package:vocab_trainer/data/database.dart';
import 'package:vocab_trainer/data/models.dart';
import 'package:vocab_trainer/scheduling/card_scheduler.dart';

import '../helpers/core_harness.dart';

void main() {
  test('to practise and Claude\'s known guesses are reworked', () async {
    final h = await CoreHarness.open();
    addTearDown(h.close);
    final store = h.store;
    final made = DateTime(2026, 10, 6, 9);
    final deckId = await store.insertDeck(
      name: 'Eating out',
      languageCode: 'es-CO',
      createdAt: made,
    );
    await store.insertCards(
      deckId: deckId,
      languageCode: 'es-CO',
      origin: CardOrigin.ai,
      cards: [
        // Claude's guesses, saved with the cards.
        NewCardRow(
          promptAudioPath: 'p1',
          answerAudioPath: 'a1',
          answerText: 'la cuenta',
          mark: CardMark.practise,
        ),
        NewCardRow(
          promptAudioPath: 'p2',
          answerAudioPath: 'a2',
          answerText: 'el menú',
          mark: CardMark.known,
        ),
        NewCardRow(promptAudioPath: 'p3', answerAudioPath: 'a3',
            answerText: 'la mesa'),
        NewCardRow(promptAudioPath: 'p4', answerAudioPath: 'a4',
            answerText: 'el vino'),
      ],
      createdAt: made,
    );
    final [practised, guessedKnown, yoursKnown, answered] =
        await store.cardsInDeck(deckId);
    final scheduler = CardScheduler(enableFuzzing: false);
    Future<void> review(VocabCard card, Rating rating, String input) =>
        store.recordReview(
          cardId: card.id,
          rating: rating.value,
          reviewedAt: made,
          inputMethod: input,
          schedule: scheduler.review(
            cardId: card.id,
            current: null,
            rating: rating,
            at: made,
          ),
        );
    // The old way: a Hard answer recorded for "to practise" up front.
    await review(practised, Rating.hard, CardStore.markedInput);
    // You marked one known yourself, later; and answered one in a session.
    await store.setMark(yoursKnown.id, CardMark.known, DateTime(2026, 10, 7));
    await review(answered, Rating.good, 'button');
    final courseId = await h.courses.create(
      title: 'Colombia',
      languageCode: 'es-CO',
      dailyGoal: 10,
      deckIds: [deckId],
      now: made,
    );
    // All four counted as learned before.
    expect((await h.courses.course(courseId))!.baseLearned, 4);

    await upgradeToVersion5(h.db);

    final after = {for (final c in await store.cardsInDeck(deckId)) c.id: c};
    VocabCard card(int id) => after[id]!;
    expect(card(practised.id).isNew, isTrue);
    expect(card(practised.id).mark, CardMark.practise);
    expect(card(guessedKnown.id).mark, CardMark.practise);
    expect(card(yoursKnown.id).mark, CardMark.known);
    expect(card(answered.id).isNew, isFalse);
    expect(await store.reviewHistory(deckId), {
      answered.id: [Rating.good.value],
    });
    // Counted afresh from today: your known word and the answered one.
    final course = (await h.courses.course(courseId))!;
    expect(course.baseLearned, 2);
    final today = DateTime.now();
    expect(course.baseDate, DateTime(today.year, today.month, today.day));
  });
}

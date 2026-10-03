// Tests the Learn and Review batches and the workload warning against a
// real SQLite database.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fsrs/fsrs.dart' show Rating;
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vocab_trainer/controls/button_mapping.dart';
import 'package:vocab_trainer/data/card_store.dart';
import 'package:vocab_trainer/data/database.dart';
import 'package:vocab_trainer/data/models.dart';
import 'package:vocab_trainer/data/settings.dart';
import 'package:vocab_trainer/scheduling/card_scheduler.dart';
import 'package:vocab_trainer/scheduling/study_queues.dart';
import 'package:vocab_trainer/ui/workload_warning.dart';

void main() {
  // Midday, local time, so "earlier today" and "yesterday" are unambiguous.
  final now = DateTime(2026, 10, 1, 12);
  final scheduler = CardScheduler(enableFuzzing: false);

  late Directory temp;
  late Database db;
  late CardStore store;
  late Settings settings;
  late StudyQueues queues;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('study_queues_test');
    db = await openAppDatabase(
        factory: databaseFactoryFfi, path: p.join(temp.path, 'test.db'));
    store = CardStore(db);
    settings = await Settings.load(store);
    await settings.setCardsPerSession(2);
    queues = StudyQueues(store: store, settings: settings, clock: () => now);
  });

  tearDown(() async {
    await db.close();
    await temp.delete(recursive: true);
  });

  /// Creates a deck with [count] new cards and returns the cards.
  Future<List<VocabCard>> deckWith(int count,
      {String language = 'fr-FR'}) async {
    final deckId = await store.insertDeck(
        name: 'Deck', languageCode: language, createdAt: now);
    await store.insertCards(
      deckId: deckId,
      languageCode: language,
      origin: CardOrigin.imported,
      cards: [
        for (var i = 0; i < count; i++)
          NewCardRow(promptAudioPath: 'p$i', answerAudioPath: 'a$i'),
      ],
      createdAt: now,
    );
    return store.cardsInDeck(deckId);
  }

  /// Grades a card [rating] at [at], saving the review and its new schedule.
  Future<void> grade(VocabCard card, Rating rating, DateTime at) async {
    // Re-read the card: an earlier grade may have changed its schedule since
    // [card] was loaded.
    final fresh = (await store.cardsInDeck(card.deckId))
        .firstWhere((c) => c.id == card.id);
    await store.recordReview(
      cardId: card.id,
      rating: rating.value,
      reviewedAt: at,
      inputMethod: 'button',
      schedule: scheduler.review(
          cardId: card.id, current: fresh.schedule, rating: rating, at: at),
    );
  }

  List<int> ids(List<VocabCard> cards) => [for (final c in cards) c.id];

  test('learn: new cards in import order, a session\'s worth at a time',
      () async {
    final cards = await deckWith(5);
    await grade(cards[0], Rating.good, now.subtract(const Duration(hours: 1)));
    final plan = SessionPlan.learn(
        deckId: cards.first.deckId, language: 'fr', title: 'Deck');

    expect(ids(await queues.batchFor(plan)), [cards[1].id, cards[2].id]);
    expect(await queues.newCount(cards.first.deckId), 4);
    expect(await queues.remainingFor(plan), 4);
  });

  test('there is no daily limit on learning', () async {
    final cards = await deckWith(3);
    // Two cards already learned today; the third is still offered.
    for (final card in cards.take(2)) {
      await grade(card, Rating.good, now.subtract(const Duration(hours: 2)));
      await grade(card, Rating.good, now.subtract(const Duration(hours: 1)));
    }
    final plan = SessionPlan.learn(
        deckId: cards.first.deckId, language: 'fr', title: 'Deck');

    expect(ids(await queues.batchFor(plan)), [cards[2].id]);
  });

  test('review: due cards only, most overdue first, a session\'s worth',
      () async {
    final cards = await deckWith(4);
    final yesterday = now.subtract(const Duration(days: 1));
    await grade(cards[2], Rating.again, yesterday); // Due yesterday + 1 min.
    await grade(cards[0], Rating.again, yesterday.add(const Duration(hours: 1)));
    await grade(cards[1], Rating.again, yesterday.add(const Duration(hours: 2)));

    final batch = await queues.batchFor(const SessionPlan.review(title: 'All'));

    expect(ids(batch), [cards[2].id, cards[0].id]); // Never new cards.
    expect(await queues.dueCount(), 3);
  });

  test('review all decks mixes decks in due order; one deck stays in its deck',
      () async {
    final deckA = await deckWith(2);
    final deckB = await deckWith(2);
    final twoDaysAgo = now.subtract(const Duration(days: 2));
    await grade(deckA[0], Rating.again, now.subtract(const Duration(days: 1)));
    await grade(deckB[0], Rating.again, twoDaysAgo);

    final all = await queues.batchFor(const SessionPlan.review(title: 'All'));
    final onlyA = await queues.batchFor(
        SessionPlan.review(deckId: deckA.first.deckId, title: 'A'));

    expect(ids(all), [deckB[0].id, deckA[0].id]);
    expect(ids(onlyA), [deckA[0].id]);
  });

  /// Grades every card wrong a day ago, so all are due now.
  Future<void> allDue(List<VocabCard> cards) async {
    for (final card in cards) {
      await grade(card, Rating.again, now.subtract(const Duration(days: 1)));
    }
  }

  test('review for a language covers fr, fr-FR, fr-CA but not German',
      () async {
    final french = await deckWith(1, language: 'fr-FR');
    final canadian = await deckWith(1, language: 'fr-CA');
    final german = await deckWith(1, language: 'de-DE');
    await allDue([...french, ...canadian, ...german]);

    final batch = await queues.batchFor(
        const SessionPlan.review(language: 'fr', title: 'French'));

    expect(ids(batch).toSet(), {french.single.id, canadian.single.id});
    expect(await queues.dueCount(language: 'de'), 1);
  });

  test('a deck left out of Review is skipped there, but not on its own',
      () async {
    final kept = await deckWith(1);
    final retired = await deckWith(1);
    await allDue([...kept, ...retired]);
    await store.setDeckInReviewAll(retired.single.deckId, false);

    final all = await queues.batchFor(
        const SessionPlan.review(language: 'fr', title: 'French'));
    final ownScreen = await queues.batchFor(
        SessionPlan.review(deckId: retired.single.deckId, title: 'Cooking'));

    expect(ids(all), [kept.single.id]);
    expect(ids(ownScreen), [retired.single.id]);
    expect((await store.decks()).map((d) => d.inReviewAll).toSet(),
        {true, false});
  });

  test('continuous mode takes everything due, not a session\'s worth',
      () async {
    final cards = await deckWith(5); // Cards per session is 2 in these tests.
    await allDue(cards);
    await settings.setContinuousReview(true);

    final batch = await queues.batchFor(
        const SessionPlan.review(language: 'fr', title: 'French'));

    expect(batch, hasLength(5));
  });

  test('review order: hardest first, and shuffled', () async {
    final cards = await deckWith(3);
    await allDue(cards);
    // Wrong twice more makes card 1 the hardest (highest FSRS difficulty).
    await grade(cards[1], Rating.again, now.subtract(const Duration(hours: 5)));
    await grade(cards[1], Rating.again, now.subtract(const Duration(hours: 4)));
    await settings.setCardsPerSession(3);
    const plan = SessionPlan.review(language: 'fr', title: 'French');

    await settings.setReviewOrder(ReviewOrder.hardestFirst);
    expect(ids(await queues.batchFor(plan)).first, cards[1].id);

    await settings.setReviewOrder(ReviewOrder.shuffled);
    expect(ids(await queues.batchFor(plan)).toSet(), ids(cards).toSet());
  });

  group('workload warning', () {
    late WorkloadGuard guard;

    setUp(() async {
      await settings.setWarningThreshold(2);
      guard = WorkloadGuard(store: store, settings: settings, clock: () => now);
    });

    test('quiet when every day is under the threshold', () async {
      final cards = await deckWith(1);
      await grade(cards.single, Rating.again, now); // 1 due today.

      expect(await guard.pendingWarning(language: 'fr'), isNull);
    });

    test('warns when a day reaches the threshold, and not once switched off',
        () async {
      final cards = await deckWith(2);
      for (final card in cards) {
        await grade(card, Rating.again, now); // Both due today.
      }

      expect(await guard.pendingWarning(language: 'fr'),
          contains('review 2 by the end of the day'));

      await settings.setWorkloadWarning(false);
      expect(await guard.pendingWarning(language: 'fr'), isNull);
    });

    test('only counts that language, and not decks left out of Review',
        () async {
      final french = await deckWith(1);
      final german = await deckWith(2, language: 'de-DE');
      final retired = await deckWith(2);
      for (final card in [...french, ...german, ...retired]) {
        await grade(card, Rating.again, now);
      }
      await store.setDeckInReviewAll(retired.first.deckId, false);

      // French: 1 card counts (the retired deck's 2 don't); German: 2.
      expect(await guard.pendingWarning(language: 'fr'), isNull);
      expect(await guard.pendingWarning(language: 'de'), isNotNull);
      expect((await guard.forecast(language: 'fr', days: 7)).perDay,
          [1, 0, 0, 0, 0, 0, 0]);
    });
  });

  test('continuous mode is offered on the 3rd Review in a row', () {
    expect(settings.noteSessionStart(isReviewAll: true), isFalse);
    expect(settings.noteSessionStart(isReviewAll: true), isFalse);
    expect(settings.noteSessionStart(isReviewAll: true), isTrue); // 3rd.

    // Another kind of session resets the count.
    settings.noteSessionStart(isReviewAll: false);
    expect(settings.noteSessionStart(isReviewAll: true), isFalse);

    // "No thanks" stops the offer until the app is next opened.
    settings
      ..noteSessionStart(isReviewAll: true)
      ..declineContinuousOffer();
    expect(settings.noteSessionStart(isReviewAll: true), isFalse);
  });

  test('settings are saved and come back after a restart', () async {
    await settings.setCardsPerSession(7);
    await settings.setWarningThreshold(40);
    await settings.setWorkloadWarning(false);
    expect(settings.gradeAnytime, isFalse); // Off by default.
    await settings.setGradeAnytime(true);
    expect(settings.reviewOrder, ReviewOrder.mostOverdue); // The default.
    await settings.setReviewOrder(ReviewOrder.hardestFirst);
    expect(settings.continuousReview, isFalse); // Off by default.
    await settings.setContinuousReview(true);
    await settings.setHomeLanguage('de');
    expect(settings.customLanguages, isEmpty);
    await settings.addCustomLanguage('gd', 'Gaelic');
    await settings.addCustomLanguage('qaa', 'Klingon');
    await settings.addCustomLanguage('gd', 'Scottish Gaelic'); // Renamed.

    final reloaded = await Settings.load(store);

    expect(reloaded.cardsPerSession, 7);
    expect(reloaded.warningThreshold, 40);
    expect(reloaded.workloadWarning, isFalse);
    expect(reloaded.gradeAnytime, isTrue);
    expect(reloaded.reviewOrder, ReviewOrder.hardestFirst);
    expect(reloaded.continuousReview, isTrue);
    expect(reloaded.homeLanguage, 'de');
    expect(reloaded.customLanguages,
        {'gd': 'Scottish Gaelic', 'qaa': 'Klingon'});
  });

  test('unreadable custom languages are ignored rather than crashing',
      () async {
    await store.setSetting('custom_languages', 'not json');
    expect((await Settings.load(store)).customLanguages, isEmpty);
  });

  test('button settings are saved; the intro shows before sessions 1 and 2',
      () async {
    expect(settings.buttonMapping.assignments,
        ButtonMapping.defaults.assignments);
    expect(settings.onScreenOnly, isFalse);
    await settings.setButtonMapping(ButtonMapping.defaults
        .withAssignment(ControlAction.replay,
            const ButtonPress(PhysicalButton.next)));
    await settings.setOnScreenOnly(true);

    expect(settings.showButtonsIntro, isTrue); // Before the first session.
    await settings.recordSessionStart();
    expect(settings.showButtonsIntro, isTrue); // Before the second.
    await settings.recordSessionStart();
    expect(settings.showButtonsIntro, isFalse); // Not before the third.

    final reloaded = await Settings.load(store);
    expect(reloaded.buttonMapping.pressFor(ControlAction.replay),
        const ButtonPress(PhysicalButton.next));
    expect(reloaded.onScreenOnly, isTrue);
    expect(reloaded.sessionsStarted, 2);
  });

  test('opening Customise buttons stops the intro early', () async {
    await settings.markButtonsIntroDone();

    expect(settings.showButtonsIntro, isFalse);
    expect((await Settings.load(store)).showButtonsIntro, isFalse);
  });

  test('debug threshold is off (the real default of 50)', () {
    expect(debugLowWarningThreshold, isFalse);
    expect(Settings.defaultThreshold, 50);
  });
}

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
  Future<List<VocabCard>> deckWith(int count) async {
    final deckId = await store.insertDeck(
        name: 'Deck', languageCode: 'fr-FR', createdAt: now);
    await store.insertCards(
      deckId: deckId,
      languageCode: 'fr-FR',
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
    final plan = SessionPlan.learn(deckId: cards.first.deckId, title: 'Deck');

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
    final plan = SessionPlan.learn(deckId: cards.first.deckId, title: 'Deck');

    expect(ids(await queues.batchFor(plan)), [cards[2].id]);
  });

  test('review: due cards only, most overdue first, a session\'s worth',
      () async {
    final cards = await deckWith(4);
    final yesterday = now.subtract(const Duration(days: 1));
    await grade(cards[2], Rating.again, yesterday); // Due yesterday + 10 s.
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

  group('workload warning', () {
    late WorkloadGuard guard;

    setUp(() async {
      await settings.setWarningThreshold(2);
      guard = WorkloadGuard(store: store, settings: settings, clock: () => now);
    });

    test('quiet when every day is under the threshold', () async {
      final cards = await deckWith(1);
      await grade(cards.single, Rating.again, now); // 1 due today.

      expect(await guard.pendingWarning(), isNull);
    });

    test('warns when a day reaches the threshold, and not once switched off',
        () async {
      final cards = await deckWith(2);
      for (final card in cards) {
        await grade(card, Rating.again, now); // Both due today.
      }

      expect(await guard.pendingWarning(),
          contains('review 2 by the end of the day'));

      await settings.setWorkloadWarning(false);
      expect(await guard.pendingWarning(), isNull);
    });
  });

  test('settings are saved and come back after a restart', () async {
    await settings.setCardsPerSession(7);
    await settings.setWarningThreshold(40);
    await settings.setWorkloadWarning(false);
    expect(settings.gradeAnytime, isFalse); // Off by default.
    await settings.setGradeAnytime(true);

    final reloaded = await Settings.load(store);

    expect(reloaded.cardsPerSession, 7);
    expect(reloaded.warningThreshold, 40);
    expect(reloaded.workloadWarning, isFalse);
    expect(reloaded.gradeAnytime, isTrue);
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

  test('debug threshold is on (switch off before real use)', () {
    expect(debugLowWarningThreshold, isTrue);
    expect(Settings.defaultThreshold, 5);
  });
}

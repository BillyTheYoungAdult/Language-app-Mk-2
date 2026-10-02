// Tests today's queue against a real SQLite database: due cards first in due
// order, then new cards up to each deck's daily allowance.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fsrs/fsrs.dart' show Rating;
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vocab_trainer/data/card_store.dart';
import 'package:vocab_trainer/data/database.dart';
import 'package:vocab_trainer/data/models.dart';
import 'package:vocab_trainer/data/settings.dart';
import 'package:vocab_trainer/scheduling/card_scheduler.dart';
import 'package:vocab_trainer/scheduling/daily_queue.dart';

void main() {
  // Midday, local time, so "earlier today" and "yesterday" are unambiguous.
  final now = DateTime(2026, 10, 1, 12);
  final scheduler = CardScheduler(enableFuzzing: false);

  late Directory temp;
  late Database db;
  late CardStore store;
  late DailyQueueBuilder queues;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('daily_queue_test');
    db = await openAppDatabase(
        factory: databaseFactoryFfi, path: p.join(temp.path, 'test.db'));
    store = CardStore(db);
    final settings = await Settings.load(store);
    await settings.setNewCardsPerDay(2);
    queues = DailyQueueBuilder(store: store, settings: settings, clock: () => now);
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

  test('due cards first, earliest due first, then new cards up to the limit',
      () async {
    final cards = await deckWith(5);
    // Both first graded yesterday, so both are due now. Card 0 (correct, due
    // 30 s later) fell due before card 1 (wrong an hour later, due 10 s
    // after that).
    final yesterday = now.subtract(const Duration(days: 1));
    await grade(cards[0], Rating.good, yesterday);
    await grade(cards[1], Rating.again, yesterday.add(const Duration(hours: 1)));

    final queue = await queues.build(deckId: cards.first.deckId);

    expect(ids(queue), [cards[0].id, cards[1].id, cards[2].id, cards[3].id]);
    final summary = await queues.summary(deckId: cards.first.deckId);
    expect((summary.due, summary.newCards), (2, 2));
  });

  test('new cards already started today count against the limit', () async {
    final cards = await deckWith(5);
    // Card 0 was new and first graded this morning; it's not due again yet.
    await grade(cards[0], Rating.good, now.subtract(const Duration(hours: 1)));
    await grade(cards[0], Rating.good, now.subtract(const Duration(minutes: 59)));

    final queue = await queues.build(deckId: cards.first.deckId);

    expect(ids(queue), [cards[1].id]); // Only one new card left today.
  });

  test('cards first graded yesterday don\'t count against today', () async {
    final cards = await deckWith(3);
    final yesterday = now.subtract(const Duration(days: 1));
    await grade(cards[0], Rating.good, yesterday);
    await grade(cards[0], Rating.good, yesterday.add(const Duration(minutes: 1)));

    final queue = await queues.build(deckId: cards.first.deckId);

    expect(ids(queue), [cards[1].id, cards[2].id]); // Full allowance of 2.
  });

  test('all decks: due cards across decks in due order, then each deck\'s new '
      'cards', () async {
    final deckA = await deckWith(3);
    final deckB = await deckWith(3);
    final yesterday = now.subtract(const Duration(days: 1));
    final twoDaysAgo = now.subtract(const Duration(days: 2));
    // Both graded wrong, so each is due 10 s after its review. Deck B's
    // review was earlier, so it fell due first.
    await grade(deckA[0], Rating.again, yesterday);
    await grade(deckB[0], Rating.again, twoDaysAgo);

    final queue = await queues.build();

    expect(ids(queue), [
      deckB[0].id, // Due since two days ago.
      deckA[0].id, // Due since yesterday.
      deckA[1].id, deckA[2].id, // Deck A's new cards (oldest deck first).
      deckB[1].id, deckB[2].id, // Deck B's new cards.
    ]);
  });
}

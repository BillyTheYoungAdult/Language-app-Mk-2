// Tests which card the session plays next, with a clock the test moves by
// hand.

import 'package:flutter_test/flutter_test.dart';
import 'package:vocab_trainer/data/models.dart';
import 'package:vocab_trainer/session/session_queue.dart';

void main() {
  late DateTime now;
  setUp(() => now = DateTime.utc(2026, 10, 1, 12));

  VocabCard card(int id, {Duration? dueIn}) => VocabCard(
        id: id,
        deckId: 1,
        promptAudioPath: 'p$id',
        answerAudioPath: 'a$id',
        promptText: null,
        answerText: null,
        languageCode: 'fr-FR',
        origin: CardOrigin.imported,
        createdAt: DateTime(2026),
        schedule: dueIn == null
            ? null
            : CardSchedule(
                state: 1,
                step: 0,
                stability: 1,
                difficulty: 5,
                due: now.add(dueIn),
                lastReview: now,
              ),
      );

  SessionQueue queueOf(List<VocabCard> cards) =>
      SessionQueue(cards, clock: () => now);

  test('plays today\'s cards in order, then is done', () {
    final queue = queueOf([card(1), card(2)]);

    expect(queue.next()!.id, 1);
    expect(queue.next()!.id, 2);
    expect(queue.next(), isNull);
  });

  test('a returning card waits until it is due...', () {
    final queue = queueOf([card(1), card(2), card(3)]);
    queue.next(); // Card 1 plays and is graded wrong.
    queue.graded(card(1, dueIn: const Duration(seconds: 10)));

    expect(queue.next()!.id, 2); // Not due yet.

    now = now.add(const Duration(seconds: 11));
    expect(queue.next()!.id, 1); // Now due: ahead of card 3.
    expect(queue.next()!.id, 3);
  });

  test('...but plays early when nothing else is left', () {
    final queue = queueOf([card(1)]);
    queue.next();
    queue.graded(card(1, dueIn: const Duration(seconds: 30)));

    expect(queue.remaining, 1);
    expect(queue.next()!.id, 1);
  });

  test('returning cards come back earliest-due first', () {
    final queue = queueOf([card(1), card(2)]);
    queue.next();
    queue.graded(card(1, dueIn: const Duration(seconds: 30)));
    queue.next();
    queue.graded(card(2, dueIn: const Duration(seconds: 10)));

    expect(queue.next()!.id, 2);
    expect(queue.next()!.id, 1);
  });

  test('cards due beyond the learn-ahead window wait for another session',
      () {
    final queue = queueOf([card(1)]);
    queue.next();
    queue.graded(card(1, dueIn: const Duration(days: 2)));

    expect(queue.remaining, 0);
    expect(queue.next(), isNull);
  });
}

// Making decks' audio (against a fake Azure): the queue, each card saved as
// it's made, Stop keeping what's made, a failure, carrying on after a
// restart, and keeping the next deck of a course ready.

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:vocab_trainer/data/models.dart';

import '../helpers/core_harness.dart';

void main() {
  late CoreHarness h;

  /// What the fake Azure does with a text-to-speech request.
  late Future<http.Response> Function(http.Request) speak;

  setUp(() async {
    speak = (_) async => http.Response.bytes([1, 2, 3], 200);
    h = await CoreHarness.open(azure: fakeAzure(speak: (r) => speak(r)));
  });
  tearDown(() => h.close());

  Future<Deck> deck(int id) async => (await h.store.deck(id))!;

  test('Generate makes each card\'s audio, deck by deck', () async {
    final first = await h.deck('Basics', ['hola', 'gracias']);
    final second = await h.deck('Food', ['pan']);
    await h.audio.generate([await deck(first), await deck(second)]);

    for (final id in [first, second]) {
      final d = await deck(id);
      expect(d.withoutAudio, 0);
      expect(d.audioQueued, isFalse);
      expect(d.audioError, isNull);
    }
    final card = (await h.store.cardsInDeck(first)).first;
    expect(h.library.audioFile(card.promptAudioPath).readAsBytesSync(), [
      1,
      2,
      3,
    ]);
    expect(await h.store.countNew(first), 2);
    // The notification came and went.
    expect(h.work.calls.first, 'start');
    expect(h.work.calls, contains('update: Basics (1 more after this)'));
    expect(h.work.calls.last, 'stop');
    expect(h.audio.running, isFalse);
  });

  test('Stop keeps the cards already made, and empties the queue', () async {
    final first = await h.deck('Basics', ['hola', 'gracias', 'adiós']);
    final second = await h.deck('Food', ['pan']);
    var clips = 0;
    speak = (_) async {
      // Stop pressed during the second card's answer.
      if (++clips == 4) await h.audio.stop();
      return http.Response.bytes([1, 2, 3], 200);
    };
    await h.audio.generate([await deck(first), await deck(second)]);

    final stopped = await deck(first);
    expect(stopped.withoutAudio, 1); // Two made, one left.
    expect(stopped.audioQueued, isFalse);
    expect((await deck(second)).withoutAudio, 1);
    expect((await deck(second)).audioQueued, isFalse);
    expect(h.work.calls.last, 'stop');
  });

  test('a deck that fails says why; the next one still gets made', () async {
    final first = await h.deck('Basics', ['hola']);
    final second = await h.deck('Food', ['pan']);
    var requests = 0;
    speak = (_) async {
      // The first deck's first clip: Azure refuses.
      if (++requests == 1) return http.Response('', 403);
      return http.Response.bytes([1, 2, 3], 200);
    };
    await h.audio.generate([await deck(first), await deck(second)]);

    final failed = await deck(first);
    expect(failed.audioError, contains('didn\'t accept the key'));
    expect(failed.needsAudio, isTrue);
    expect((await deck(second)).needsAudio, isFalse);

    // Retry works.
    await h.audio.generate([failed]);
    expect((await deck(first)).needsAudio, isFalse);
    expect((await deck(first)).audioError, isNull);
  });

  test('carries on after the app was closed part-way', () async {
    final first = await h.deck('Basics', ['hola']);
    final second = await h.deck('Food', ['pan']);
    await h.store.queueAudio([first, second], DateTime.now());

    await h.audio.resume();

    expect((await deck(first)).needsAudio, isFalse);
    expect((await deck(second)).needsAudio, isFalse);
  });

  test('keep the next deck ready: the deck you\'re on and the one after', () async {
    final ids = [
      await h.deck('One', ['uno'], withAudio: true),
      await h.deck('Two', ['dos']),
      await h.deck('Three', ['tres']),
      await h.deck('Four', ['cuatro']),
    ];
    final course = await h.courses.create(
      title: 'Spanish',
      languageCode: 'es-ES',
      deckIds: ids,
      now: DateTime.now(),
    );
    // You're on deck One (nothing learned yet): it has audio; Two gets it.
    await h.audio.keepAhead(course);
    expect([for (final id in ids) (await deck(id)).needsAudio], [
      false,
      false,
      true,
      true,
    ]);

    // Off: nothing more is made.
    await h.settings.setKeepNextDeckReady(false);
    final card = (await h.store.cardsInDeck(ids[0])).single;
    await h.store.setMark(card.id, CardMark.known, DateTime.now());
    await h.audio.keepAhead(course);
    expect((await deck(ids[2])).needsAudio, isTrue);

    // On again: One is learned, so you're on Two; Three gets its audio.
    await h.settings.setKeepNextDeckReady(true);
    await h.audio.keepAhead(course);
    expect([for (final id in ids) (await deck(id)).needsAudio], [
      false,
      false,
      false,
      true,
    ]);
  });

  test('without an Azure key, nothing is queued', () async {
    final none = await CoreHarness.open(withAzure: false);
    addTearDown(none.close);
    final id = await none.deck('Basics', ['hola']);
    await none.audio.generate([(await none.store.deck(id))!]);
    expect((await none.store.deck(id))!.audioQueued, isFalse);
    expect(none.audio.canMakeAudio, isFalse);
  });
}

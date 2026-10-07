// Text-only decks (cards waiting for their audio), saving a card's audio,
// deleting a card, and the settings that moved into the core app.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vocab_trainer/data/card_store.dart';
import 'package:vocab_trainer/data/database.dart';
import 'package:vocab_trainer/data/deck_library.dart';
import 'package:vocab_trainer/data/models.dart';
import 'package:vocab_trainer/data/settings.dart';
import 'package:vocab_trainer/grading/grading_settings.dart';
import 'package:vocab_trainer/grading/pronunciation_grader.dart'
    show maxListening;
import 'package:vocab_trainer/import/audio_check.dart';
import 'package:vocab_trainer/import/folder_card_source.dart';
import 'package:vocab_trainer/import/local_folder.dart';

class _AllPlayable implements AudioChecker {
  @override
  Future<Set<String>> unplayable(List<String> paths) async => {};
}

void main() {
  late Directory temp;
  late Database db;
  late CardStore store;
  late DeckLibrary library;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('text_deck_test');
    db = await openAppDatabase(
      factory: databaseFactoryFfi,
      path: p.join(temp.path, 'test.db'),
    );
    store = CardStore(db);
    library = DeckLibrary(
      store: store,
      root: await Directory(p.join(temp.path, 'app')).create(),
      audioChecker: _AllPlayable(),
    );
  });

  tearDown(() async {
    await db.close();
    await temp.delete(recursive: true);
  });

  test('a text-only card can\'t be learned until its audio is made', () async {
    final deckId = await library.createTextDeck(
      name: 'Kitchen words',
      languageCode: 'fr-FR',
      origin: CardOrigin.ai,
      cards: [
        NewCardRow(promptText: 'the kitchen', answerText: 'la cuisine'),
        NewCardRow(promptText: 'the oven', answerText: 'le four'),
      ],
    );
    final deck = (await store.deck(deckId))!;
    expect(deck.cardCount, 2);
    expect(deck.withoutAudio, 2);
    expect(await store.countNew(deckId), 0);

    final first = (await store.cardsInDeck(deckId)).first;
    expect(first.hasAudio, isFalse);
    await library.saveCardAudio(
      first,
      prompt: Uint8List.fromList([1]),
      answer: Uint8List.fromList([2, 2]),
    );

    final saved = (await store.card(first.id))!;
    expect(saved.hasAudio, isTrue);
    expect(library.audioFile(saved.answerAudioPath).readAsBytesSync(), [2, 2]);
    expect((await store.deck(deckId))!.withoutAudio, 1);
    expect(await store.countNew(deckId), 1);

    // Deleting it takes its audio too.
    await library.deleteCard(saved);
    expect(library.audioFile(saved.answerAudioPath).existsSync(), isFalse);
    expect((await store.deck(deckId))!.cardCount, 1);
  });

  test('a folder with only text columns imports as text-only cards', () async {
    final folder = await Directory(p.join(temp.path, 'Food')).create();
    File(p.join(folder.path, 'deck.csv')).writeAsStringSync(
      'prompt_text,answer_text\nbread,le pain\n,le vin\n',
    );

    final result = await library.importDeck(
      name: 'Food',
      languageCode: 'fr-FR',
      source: FolderCardSource(LocalFolder(folder)),
    );

    expect(result.importedCount, 1);
    expect(result.problems, ['Row 3: prompt_text is blank.']);
    final card = (await store.cardsInDeck(result.deckId!)).single;
    expect(card.answerText, 'le pain');
    expect(card.hasAudio, isFalse);
  });

  test('settings: your language (moved from the AI app) and audio', () async {
    // Chosen in the AI app before it moved.
    await store.setSetting('ai_your_language', 'de-DE');
    final s = await Settings.load(store);
    expect(s.yourLanguage, 'de-DE');
    expect(s.keepNextDeckReady, isTrue);
    expect(s.notificationsAsked, isFalse);

    await s.setYourLanguage('es-ES');
    await s.setKeepNextDeckReady(false);
    await s.markNotificationsAsked();
    final reloaded = await Settings.load(store);
    expect(reloaded.yourLanguage, 'es-ES');
    expect(reloaded.keepNextDeckReady, isFalse);
    expect(reloaded.notificationsAsked, isTrue);
  });

  test('grading settings: defaults, then saved and reloaded', () async {
    final s = await GradingSettings.load(store);
    expect(s.grading, isFalse);
    expect(s.finishMode, FinishMode.silence);
    expect(s.silenceMs, 3000);
    expect(s.passMark, 60);
    expect(s.gradingExplained, isFalse);

    await s.markGradingExplained();
    await s.setGrading(true);
    await s.setFinishMode(FinishMode.button);
    await s.setSilenceMs(1750);
    await s.setPassMark(75);

    final reloaded = await GradingSettings.load(store);
    expect(reloaded.grading, isTrue);
    expect(reloaded.finishMode, FinishMode.button);
    expect(reloaded.silenceMs, 1750);
    expect(reloaded.passMark, 75);
    expect(reloaded.gradingExplained, isTrue);

    // Listening stretches with a long silence, so it can't cut one off.
    expect(maxListening(3000), const Duration(seconds: 15));
    expect(maxListening(10000), const Duration(seconds: 20));
  });
}

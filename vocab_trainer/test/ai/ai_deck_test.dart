// Tests that the AI settings are saved, and that an AI-made deck is saved
// like any import (audio files, texts, source `ai`).

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vocab_trainer/ai/ai_card_source.dart';
import 'package:vocab_trainer/ai/ai_settings.dart';
import 'package:vocab_trainer/data/card_store.dart';
import 'package:vocab_trainer/data/database.dart';
import 'package:vocab_trainer/data/deck_library.dart';
import 'package:vocab_trainer/data/models.dart';
import 'package:vocab_trainer/import/audio_check.dart';
import 'package:vocab_trainer/import/card_source.dart';

class _AllPlayable implements AudioChecker {
  @override
  Future<Set<String>> unplayable(List<String> paths) async => {};
}

void main() {
  late Directory temp;
  late Database db;
  late CardStore store;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('ai_deck_test');
    db = await openAppDatabase(
      factory: databaseFactoryFfi,
      path: p.join(temp.path, 'test.db'),
    );
    store = CardStore(db);
  });

  tearDown(() async {
    await db.close();
    await temp.delete(recursive: true);
  });

  test('AI settings: defaults, then saved and reloaded', () async {
    final s = await AiSettings.load(store);
    expect(s.yourLanguage, 'en-GB');
    expect(s.grading, isFalse);
    expect(s.finishMode, FinishMode.silence);
    expect(s.silenceMs, 1000);
    expect(s.passMark, 60);
    expect(s.gradingExplained, isFalse);

    await s.markGradingExplained();
    await s.setYourLanguage('de-DE');
    await s.setGrading(true);
    await s.setFinishMode(FinishMode.button);
    await s.setSilenceMs(1750);
    await s.setPassMark(75);

    final reloaded = await AiSettings.load(store);
    expect(reloaded.yourLanguage, 'de-DE');
    expect(reloaded.grading, isTrue);
    expect(reloaded.finishMode, FinishMode.button);
    expect(reloaded.silenceMs, 1750);
    expect(reloaded.passMark, 75);
    expect(reloaded.gradingExplained, isTrue);
  });

  test('an AI-made deck is saved like an import', () async {
    final library = DeckLibrary(
      store: store,
      root: await Directory(p.join(temp.path, 'app')).create(),
      audioChecker: _AllPlayable(),
    );
    Uint8List mp3(int n) => Uint8List.fromList([n, n, n]);

    final result = await library.importDeck(
      name: 'Kitchen words',
      languageCode: 'fr-FR',
      source: AiCardSource([
        NewCard(
          promptAudio: BytesSourceFile('card_001_prompt.mp3', mp3(1)),
          answerAudio: BytesSourceFile('card_001_answer.mp3', mp3(2)),
          promptText: 'the kitchen',
          answerText: 'la cuisine',
        ),
      ]),
    );

    expect(result.importedCount, 1);
    final card = (await store.cardsInDeck(result.deckId!)).single;
    expect(card.origin, CardOrigin.ai);
    expect(card.promptText, 'the kitchen');
    expect(card.answerText, 'la cuisine');
    expect(library.audioFile(card.answerAudioPath).readAsBytesSync(), [
      2,
      2,
      2,
    ]);
  });
}

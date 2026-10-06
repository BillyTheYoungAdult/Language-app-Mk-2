// Tests the whole import on the laptop: a real SQLite database (through
// sqflite_common_ffi, which runs SQLite on the desktop) and real files in a
// temporary folder standing in for the phone's shared folder.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vocab_trainer/data/card_store.dart';
import 'package:vocab_trainer/data/database.dart';
import 'package:vocab_trainer/data/deck_library.dart';
import 'package:vocab_trainer/data/models.dart';
import 'package:vocab_trainer/import/audio_check.dart';
import 'package:vocab_trainer/import/card_source.dart';
import 'package:vocab_trainer/import/folder_card_source.dart';
import 'package:vocab_trainer/import/local_folder.dart';

/// Pretends files with the given names can't be played; everything else can.
class FakeAudioChecker implements AudioChecker {
  FakeAudioChecker([this.badNames = const {}]);

  final Set<String> badNames;

  @override
  Future<Set<String>> unplayable(List<String> paths) async =>
      {for (final path in paths) if (badNames.contains(p.basename(path))) path};
}

void main() {
  late Directory temp;
  late Directory sourceDir; // Plays the folder the user picks.
  late Directory root; // Plays the app's private storage.
  late Database db;
  late DeckLibrary library;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('vocab_trainer_test');
    sourceDir = await Directory(p.join(temp.path, 'French basics')).create();
    root = await Directory(p.join(temp.path, 'app')).create();
    db = await openAppDatabase(
      factory: databaseFactoryFfi,
      path: p.join(temp.path, 'test.db'),
    );
    library = DeckLibrary(
        store: CardStore(db), root: root, audioChecker: FakeAudioChecker());
  });

  tearDown(() async {
    await db.close();
    await temp.delete(recursive: true);
  });

  /// Writes a file into the source folder. Audio content doesn't matter here.
  void write(String name, String content) =>
      File(p.join(sourceDir.path, name)).writeAsStringSync(content);

  Future<ImportResult> import() => library.importDeck(
        name: 'French basics',
        languageCode: 'fr-FR',
        source: FolderCardSource(LocalFolder(sourceDir)),
      );

  test('imports cards, copies audio and stores relative paths', () async {
    write('deck.csv', 'prompt_file,answer_file,prompt_text,answer_text\n'
        'hello.mp3,bonjour.mp3,hello,bonjour\n'
        'cat.mp3,chat.mp3,,\n');
    for (final name in ['hello.mp3', 'bonjour.mp3', 'cat.mp3', 'chat.mp3']) {
      write(name, 'audio:$name');
    }

    final result = await import();

    expect(result.importedCount, 2);
    expect(result.problems, isEmpty);
    final decks = await library.store.decks();
    expect(decks.single.name, 'French basics');
    expect(decks.single.cardCount, 2);

    final cards = await library.store.cardsInDeck(result.deckId!);
    final first = cards.first;
    expect(first.promptAudioPath, 'decks/${result.deckId}/hello.mp3');
    expect(first.answerText, 'bonjour');
    expect(first.languageCode, 'fr-FR');
    expect(first.origin, CardOrigin.imported);
    expect(cards.last.promptText, isNull);
    expect(library.audioFile(first.answerAudioPath).readAsStringSync(),
        'audio:bonjour.mp3');
  });

  test('skips rows with missing audio but imports the rest', () async {
    write('deck.csv', 'prompt_file,answer_file\n'
        'hello.mp3,bonjour.mp3\n'
        'cat.mp3,chat.mp3\n');
    write('hello.mp3', '');
    write('bonjour.mp3', '');
    write('cat.mp3', '');

    final result = await import();

    expect(result.importedCount, 1);
    expect(result.problems, ['Row 3: chat.mp3 not found in the folder.']);
  });

  test('matches file names regardless of case', () async {
    write('deck.csv', 'prompt_file,answer_file\nHello.MP3,bonjour.mp3\n');
    write('hello.mp3', '');
    write('Bonjour.mp3', '');

    expect((await import()).importedCount, 1);
  });

  test('creates no deck when nothing is importable', () async {
    write('deck.csv', 'prompt_file,answer_file\nhello.mp3,bonjour.mp3\n');

    final result = await import();

    expect(result.deckId, isNull);
    expect(await library.store.decks(), isEmpty);
  });

  test('a folder without a manifest is an error', () async {
    write('hello.mp3', '');

    expect(import(), throwsA(isA<ImportException>()));
  });

  test('reviewHistory gives each card its ratings, oldest first', () async {
    write('deck.csv', 'prompt_file,answer_file\n'
        'hello.mp3,bonjour.mp3\n'
        'cat.mp3,chat.mp3\n');
    for (final name in ['hello.mp3', 'bonjour.mp3', 'cat.mp3', 'chat.mp3']) {
      write(name, '');
    }
    final deckId = (await import()).deckId!;
    final [first, second] = await library.store.cardsInDeck(deckId);
    final store = library.store;

    // Logged out of order, to check they come back sorted by time.
    await store.insertReview(
        cardId: first.id,
        rating: 3,
        reviewedAt: DateTime.utc(2026, 10, 1, 10),
        inputMethod: 'button');
    await store.insertReview(
        cardId: first.id,
        rating: 1,
        reviewedAt: DateTime.utc(2026, 10, 1, 9),
        inputMethod: 'button');

    // The second card was never reviewed, so it is left out.
    expect(await store.reviewHistory(deckId), {
      first.id: [1, 3],
    });
    expect(second.id, isNot(first.id));
  });

  group('unplayable audio', () {
    /// A deck of two cards where chat.wma can't be played.
    Future<PreparedImport> prepare() async {
      write('deck.csv', 'prompt_file,answer_file\n'
          'hello.mp3,bonjour.mp3\n'
          'cat.mp3,chat.wma\n');
      for (final name in ['hello.mp3', 'bonjour.mp3', 'cat.mp3', 'chat.wma']) {
        write(name, 'audio:$name');
      }
      library = DeckLibrary(
        store: library.store,
        root: root,
        audioChecker: FakeAudioChecker({'chat.wma'}),
      );
      return library.prepareImport(
        name: 'French basics',
        languageCode: 'fr-FR',
        source: FolderCardSource(LocalFolder(sourceDir)),
      );
    }

    test('preparing lists unplayable files and saves nothing yet', () async {
      final prepared = await prepare();

      expect(prepared.unplayableFiles, ['chat.wma']);
      expect(await library.store.decks(), isEmpty);
    });

    test('going ahead imports the rest and leaves the bad files out',
        () async {
      final result = await (await prepare()).commit();

      expect(result.importedCount, 1);
      expect(result.problems.single, contains('chat.wma can\'t be played'));
      final deckDir = Directory(p.join(root.path, 'decks', '${result.deckId}'));
      final kept = [
        for (final f in deckDir.listSync()) p.basename(f.path),
      ]..sort();
      // cat.mp3 only belonged to the skipped card, so it goes too.
      expect(kept, ['bonjour.mp3', 'hello.mp3']);
    });

    test('"No, I made a mistake" leaves no deck and no files', () async {
      final prepared = await prepare();

      await prepared.discard();

      expect(await library.store.decks(), isEmpty);
      expect(Directory(p.join(root.path, 'importing', 'current')).existsSync(),
          isFalse);
    });

    test('a leftover from an interrupted import is cleaned up', () async {
      final leftover =
          File(p.join(root.path, 'importing', 'old', 'stale.mp3'))
            ..createSync(recursive: true);

      await (await prepare()).discard();

      expect(leftover.existsSync(), isFalse);
    });

    test('two imports at once don\'t clear each other\'s files', () async {
      // E.g. a course's audio being saved while you import a folder.
      final first = await prepare();
      final second = await library.prepareImport(
        name: 'Second',
        languageCode: 'fr-FR',
        source: FolderCardSource(LocalFolder(sourceDir)),
      );

      final result = await first.commit();
      expect(result.importedCount, 1); // Its files were still there.
      await second.discard();
      expect(Directory(p.join(root.path, 'importing')).listSync(), isEmpty);
    });
  });

  test('deleting a deck removes its cards, reviews and audio', () async {
    write('deck.csv', 'prompt_file,answer_file\nhello.mp3,bonjour.mp3\n');
    write('hello.mp3', '');
    write('bonjour.mp3', '');
    final deckId = (await import()).deckId!;
    final card = (await library.store.cardsInDeck(deckId)).single;
    await db.insert('reviews', {
      'card_id': card.id,
      'rating': 3,
      'reviewed_at': DateTime.now().toUtc().toIso8601String(),
      'input_method': 'button',
    });

    await library.deleteDeck(deckId);

    expect(await library.store.decks(), isEmpty);
    expect(await db.query('cards'), isEmpty);
    expect(await db.query('reviews'), isEmpty);
    expect(library.audioFile(card.promptAudioPath).existsSync(), isFalse);
  });
}

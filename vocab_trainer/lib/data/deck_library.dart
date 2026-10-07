// Decks as the user sees them: rows in the database plus audio files in the
// app's storage. Importing and deleting go through here so the two never get
// out of step.

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../import/audio_check.dart';
import '../import/card_source.dart';
import 'card_store.dart';
import 'models.dart';

/// What an import did, for the summary screen.
class ImportResult {
  ImportResult({
    required this.deckId,
    required this.importedCount,
    required this.problems,
  });

  /// Null when nothing could be imported (no deck was created).
  final int? deckId;
  final int importedCount;
  final List<String> problems;
}

class DeckLibrary {
  DeckLibrary({
    required this.store,
    required this.root,
    required this.audioChecker,
  });

  final CardStore store;

  /// The app's private documents folder (from path_provider). Audio lives in
  /// `<root>/decks/<deck id>/`.
  final Directory root;

  /// Tells which imported audio files can actually be played.
  final AudioChecker audioChecker;

  /// Where an import's audio waits while the user decides what to do about
  /// unplayable files. Nothing in here belongs to a deck yet. Each import
  /// has its own folder inside it, because two can overlap (e.g. a course's
  /// audio being made in the background while you import a folder).
  static const _stagingFolder = 'importing';

  /// The staging folders of imports still in progress in this run of the
  /// app: anything else in there is a leftover, safe to delete.
  final _inProgress = <String>{};
  int _imports = 0;

  /// The real file for a stored relative path such as `decks/3/bonjour.mp3`.
  ///
  /// Paths are stored relative to [root], as CLAUDE.md asks, because Android
  /// can move an app's storage folder (e.g. after a restore), which would
  /// break absolute paths.
  File audioFile(String relativePath) =>
      File(p.joinAll([root.path, ...relativePath.split('/')]));

  /// Imports in one go, skipping any cards whose audio can't be played. (The
  /// import screen uses [prepareImport] instead, so it can ask first.)
  Future<ImportResult> importDeck({
    required String name,
    required String languageCode,
    required CardSource source,
  }) async =>
      (await prepareImport(
              name: name, languageCode: languageCode, source: source))
          .commit();

  /// Step 1 of an import: reads the source, copies its audio into a staging
  /// folder and checks every file can be played. Nothing is saved as a deck
  /// until [PreparedImport.commit]; [PreparedImport.discard] throws it all
  /// away. Throws [ImportException] if the source can't be read at all.
  Future<PreparedImport> prepareImport({
    required String name,
    required String languageCode,
    required CardSource source,
  }) async {
    final batch = await source.load();
    final problems = [...batch.problems];

    // Leftovers from imports the app was closed in the middle of (but not
    // other imports still going on).
    final stagingRoot = Directory(p.join(root.path, _stagingFolder));
    if (await stagingRoot.exists()) {
      await for (final entity in stagingRoot.list()) {
        if (!_inProgress.contains(p.basename(entity.path))) {
          await entity.delete(recursive: true);
        }
      }
    }
    final folder = '${DateTime.now().microsecondsSinceEpoch}_${_imports++}';
    _inProgress.add(folder);
    final staging = await Directory(p.join(stagingRoot.path, folder))
        .create(recursive: true);

    try {
      // Several cards may share one audio file; copy it only once. Keys are
      // lower-case names (Android's shared storage ignores case).
      final copied = <String, String>{};
      Future<String> copyIn(SourceFile? file) async {
        if (file == null) return ''; // A text-only card: no audio yet.
        final key = file.name.toLowerCase();
        final existing = copied[key];
        if (existing != null) return existing;
        final fileName = p.basename(file.name);
        await file.copyTo(p.join(staging.path, fileName));
        copied[key] = fileName;
        return fileName;
      }

      final cards = <_StagedCard>[];
      for (final card in batch.cards) {
        try {
          cards.add(_StagedCard(
            promptFile: await copyIn(card.promptAudio),
            answerFile: await copyIn(card.answerAudio),
            promptText: card.promptText,
            answerText: card.answerText,
          ));
        } on Exception catch (e) {
          problems.add('Couldn\'t copy ${card.promptAudio?.name} or '
              '${card.answerAudio?.name}: $e');
        }
      }

      final badPaths = await audioChecker.unplayable(
          [for (final name in copied.values) p.join(staging.path, name)]);
      return PreparedImport._(
        library: this,
        name: name,
        languageCode: languageCode,
        origin: source.origin,
        staging: staging,
        cards: cards,
        problems: problems,
        unplayableFiles: [for (final path in badPaths) p.basename(path)]
          ..sort(),
      );
    } catch (_) {
      await staging.delete(recursive: true);
      _inProgress.remove(folder);
      rethrow;
    }
  }

  /// An import has finished with its staging folder (saved or discarded).
  void _finished(Directory staging) =>
      _inProgress.remove(p.basename(staging.path));

  /// Saves a deck of text-only cards (their audio is made later, by
  /// Generate) and returns its id. Used by the AI app's planner and Create
  /// with AI.
  Future<int> createTextDeck({
    required String name,
    required String languageCode,
    required CardOrigin origin,
    required List<NewCardRow> cards,
  }) async {
    final now = DateTime.now();
    final deckId = await store.insertDeck(
        name: name, languageCode: languageCode, createdAt: now);
    await store.insertCards(
      deckId: deckId,
      languageCode: languageCode,
      origin: origin,
      cards: cards,
      createdAt: now,
    );
    return deckId;
  }

  /// Saves a card's newly made audio (MP3s) in its deck's folder.
  Future<void> saveCardAudio(
    VocabCard card, {
    required Uint8List prompt,
    required Uint8List answer,
  }) async {
    final dir = await _deckDir(card.deckId).create(recursive: true);
    final promptName = 'card_${card.id}_prompt.mp3';
    final answerName = 'card_${card.id}_answer.mp3';
    await File(p.join(dir.path, promptName)).writeAsBytes(prompt);
    await File(p.join(dir.path, answerName)).writeAsBytes(answer);
    await store.setCardAudio(
      card.id,
      prompt: 'decks/${card.deckId}/$promptName',
      answer: 'decks/${card.deckId}/$answerName',
    );
  }

  /// Deletes one card, its reviews, and its audio (unless another card in
  /// the deck shares the file).
  Future<void> deleteCard(VocabCard card) async {
    await store.deleteCard(card.id);
    for (final path in {card.promptAudioPath, card.answerAudioPath}) {
      if (path.isEmpty) continue;
      if (await store.cardsUsingAudio(card.deckId, path) > 0) continue;
      final file = audioFile(path);
      if (await file.exists()) await file.delete();
    }
  }

  /// Deletes a deck, its cards, their reviews and its audio files.
  Future<void> deleteDeck(int deckId) async {
    await store.deleteDeck(deckId);
    final dir = _deckDir(deckId);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  Directory _deckDir(int deckId) =>
      Directory(p.join(root.path, 'decks', '$deckId'));
}

/// A card whose audio is in the staging folder, waiting to be saved.
class _StagedCard {
  _StagedCard({
    required this.promptFile,
    required this.answerFile,
    this.promptText,
    this.answerText,
  });

  /// '' for a text-only card.
  final String promptFile;
  final String answerFile;
  final String? promptText;
  final String? answerText;
}

/// An import that's been checked but not saved yet.
class PreparedImport {
  PreparedImport._({
    required this._library,
    required this.name,
    required this.languageCode,
    required this._origin,
    required this._staging,
    required this._cards,
    required this.problems,
    required this.unplayableFiles,
  });

  final DeckLibrary _library;
  final String name;
  final String languageCode;
  final CardOrigin _origin;
  final Directory _staging;
  final List<_StagedCard> _cards;

  /// Rows already skipped (missing files, blank names, failed copies).
  final List<String> problems;

  /// Audio files the app can't play, by name. Cards using them are skipped
  /// if the import goes ahead.
  final List<String> unplayableFiles;

  /// Step 2: saves the deck with every card whose audio can be played.
  /// If none can, no deck is created.
  Future<ImportResult> commit() async {
    final bad = unplayableFiles.toSet();
    final usable = <_StagedCard>[];
    final allProblems = [...problems];
    for (final card in _cards) {
      final unplayable = [card.promptFile, card.answerFile]
          .where((f) => f.isNotEmpty && bad.contains(f))
          .toSet();
      if (unplayable.isEmpty) {
        usable.add(card);
      } else {
        allProblems.add('${card.promptFile} / ${card.answerFile}: skipped, '
            '${unplayable.join(' and ')} can\'t be played.');
      }
    }
    if (usable.isEmpty) {
      await discard();
      return ImportResult(deckId: null, importedCount: 0, problems: allProblems);
    }

    final store = _library.store;
    final now = DateTime.now();
    final deckId = await store.insertDeck(
        name: name, languageCode: languageCode, createdAt: now);
    try {
      // Move the staged audio into place as the deck's folder.
      final deckDir = _library._deckDir(deckId);
      await deckDir.parent.create(recursive: true);
      await _staging.rename(deckDir.path);
      _library._finished(_staging);

      // Delete files no imported card uses (the unplayable ones, and any
      // partner of an unplayable file).
      final used = {for (final c in usable) ...[c.promptFile, c.answerFile]};
      await for (final entity in deckDir.list()) {
        if (entity is File && !used.contains(p.basename(entity.path))) {
          await entity.delete();
        }
      }

      await store.insertCards(
        deckId: deckId,
        languageCode: languageCode,
        origin: _origin,
        cards: [
          for (final c in usable)
            NewCardRow(
              promptAudioPath:
                  c.promptFile.isEmpty ? '' : 'decks/$deckId/${c.promptFile}',
              answerAudioPath:
                  c.answerFile.isEmpty ? '' : 'decks/$deckId/${c.answerFile}',
              promptText: c.promptText,
              answerText: c.answerText,
            ),
        ],
        createdAt: now,
      );
      return ImportResult(
          deckId: deckId, importedCount: usable.length, problems: allProblems);
    } catch (_) {
      // Something unexpected: undo the half-made deck, then let the error
      // reach the screen.
      await _library.deleteDeck(deckId);
      rethrow;
    }
  }

  /// Throws the whole import away ("No, I made a mistake").
  Future<void> discard() async {
    if (await _staging.exists()) await _staging.delete(recursive: true);
    _library._finished(_staging);
  }
}

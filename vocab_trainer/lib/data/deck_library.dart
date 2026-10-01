// Decks as the user sees them: rows in the database plus audio files in the
// app's storage. Importing and deleting go through here so the two never get
// out of step.

import 'dart:io';

import 'package:path/path.dart' as p;

import '../import/card_source.dart';
import 'card_store.dart';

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
  DeckLibrary({required this.store, required this.root});

  final CardStore store;

  /// The app's private documents folder (from path_provider). Audio lives in
  /// `<root>/decks/<deck id>/`.
  final Directory root;

  /// The real file for a stored relative path such as `decks/3/bonjour.mp3`.
  ///
  /// Paths are stored relative to [root], as CLAUDE.md asks, because Android
  /// can move an app's storage folder (e.g. after a restore), which would
  /// break absolute paths.
  File audioFile(String relativePath) =>
      File(p.joinAll([root.path, ...relativePath.split('/')]));

  /// Saves the cards from [source] as a new deck.
  ///
  /// Cards that can't be used are skipped and listed in
  /// [ImportResult.problems]; the rest are still imported. If no card at all
  /// is usable, no deck is created. Throws [ImportException] if the source
  /// can't be read at all (e.g. no manifest).
  Future<ImportResult> importDeck({
    required String name,
    required String languageCode,
    required CardSource source,
  }) async {
    final batch = await source.load();
    final problems = [...batch.problems];
    if (batch.cards.isEmpty) {
      return ImportResult(deckId: null, importedCount: 0, problems: problems);
    }

    final now = DateTime.now();
    final deckId = await store.insertDeck(
        name: name, languageCode: languageCode, createdAt: now);
    await _deckDir(deckId).create(recursive: true);

    try {
      // Several cards may share one audio file; copy it only once.
      final copied = <String, String>{};
      Future<String> copyIn(SourceFile file) async {
        final key = file.name.toLowerCase();
        final existing = copied[key];
        if (existing != null) return existing;
        final relative = 'decks/$deckId/${p.basename(file.name)}';
        await file.copyTo(audioFile(relative).path);
        copied[key] = relative;
        return relative;
      }

      final rows = <NewCardRow>[];
      for (final card in batch.cards) {
        try {
          rows.add(NewCardRow(
            promptAudioPath: await copyIn(card.promptAudio),
            answerAudioPath: await copyIn(card.answerAudio),
            promptText: card.promptText,
            answerText: card.answerText,
          ));
        } on Exception catch (e) {
          problems.add('Couldn\'t copy ${card.promptAudio.name} or '
              '${card.answerAudio.name}: $e');
        }
      }

      if (rows.isEmpty) {
        await deleteDeck(deckId);
        return ImportResult(deckId: null, importedCount: 0, problems: problems);
      }
      await store.insertCards(
        deckId: deckId,
        languageCode: languageCode,
        origin: source.origin,
        cards: rows,
        createdAt: now,
      );
      return ImportResult(
          deckId: deckId, importedCount: rows.length, problems: problems);
    } catch (_) {
      // Something unexpected: undo the half-made deck, then let the error
      // reach the screen.
      await deleteDeck(deckId);
      rethrow;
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

// The CardSource abstraction from CLAUDE.md: anything that produces new cards.
// Folder import is the first; in-app recording and AI-generated lists will be
// others. They all hand their cards to DeckLibrary.importDeck, which saves
// them the same way.

import 'dart:typed_data';

import '../data/models.dart';

/// A file a CardSource can read or copy, wherever it lives (an Android
/// shared folder, a local file in tests, later a fresh recording).
abstract class SourceFile {
  String get name;

  Future<Uint8List> readBytes();

  /// Copies the file to [destPath] in the app's own storage.
  Future<void> copyTo(String destPath);
}

/// A card a source has produced but that isn't saved yet.
class NewCard {
  NewCard({
    this.promptAudio,
    this.answerAudio,
    this.promptText,
    this.answerText,
  });

  /// Both null for a text-only card (its audio is made later, by Generate).
  final SourceFile? promptAudio;
  final SourceFile? answerAudio;
  final String? promptText;
  final String? answerText;
}

/// What a source produced: the good cards, plus human-readable problems for
/// anything it had to skip (e.g. "Row 4: audio file chat.mp3 not found").
class CardBatch {
  CardBatch({required this.cards, required this.problems});

  final List<NewCard> cards;
  final List<String> problems;
}

/// Anything that produces cards.
///
/// `abstract class` is Dart's equivalent of a Python ABC: it defines what
/// every source must provide, and each kind of source fills it in.
abstract class CardSource {
  /// Recorded in each card's `source` column.
  CardOrigin get origin;

  Future<CardBatch> load();
}

/// An import problem that stops the whole import, with a message meant for
/// the user (e.g. "No .csv manifest found").
class ImportException implements Exception {
  ImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

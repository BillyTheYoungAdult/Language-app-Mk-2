// Importing a course: a folder with a folder for each deck, in name order.
//
//   Barcelona in 3 weeks/
//     about.txt             (optional) the course's description
//     01 Survival basics/   a deck folder, as for Import a deck: a .csv,
//       deck.csv            and the audio it names (or just the text
//       hello.mp3 ...       columns, to make the audio in the app)
//     02 Eating out/
//       ...
//
// Number the folders to set the order; the number is left off the deck's
// name ("01 Survival basics" → "Survival basics").

import 'dart:convert';

import '../data/course_store.dart';
import '../data/deck_library.dart';
import 'card_source.dart';
import 'folder_card_source.dart';

/// "01 Survival basics" → "Survival basics" (also "1. ", "01_", "01-").
String deckNameFromFolder(String folderName) {
  final stripped =
      folderName.replaceFirst(RegExp(r'^\s*\d+\s*[.)_\-–]?\s*'), '').trim();
  return stripped.isEmpty ? folderName.trim() : stripped;
}

/// What's in a course folder.
class CourseFolder {
  CourseFolder({
    required this.name,
    required this.decks,
    required this.description,
    required this.skipped,
  });

  /// The folder's name: the course's title, to start with.
  final String name;

  /// Its deck folders, in order.
  final List<FolderAccess> decks;

  /// about.txt, if there is one.
  final String? description;

  /// Folders left out, and why.
  final List<String> skipped;

  /// Reads a course folder: which of its folders are decks (they hold a
  /// .csv), and its description.
  static Future<CourseFolder> read(FolderAccess folder) async {
    final folders = await folder.listFolders()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final decks = <FolderAccess>[];
    final skipped = <String>[];
    for (final sub in folders) {
      final files = await sub.listFiles();
      if (files.any((f) => f.name.toLowerCase().endsWith('.csv'))) {
        decks.add(sub);
      } else {
        skipped.add('${sub.name}: no .csv list in it.');
      }
    }
    String? description;
    for (final file in await folder.listFiles()) {
      if (file.name.toLowerCase() == 'about.txt') {
        try {
          description = utf8.decode(await file.readBytes()).trim();
        } on FormatException {
          skipped.add('about.txt isn\'t saved as UTF-8 text, so it was left '
              'out.');
        }
      }
    }
    return CourseFolder(
      name: folder.name,
      decks: decks,
      description: description,
      skipped: skipped,
    );
  }
}

/// A course import that's been read and checked but not saved yet.
class PreparedCourse {
  PreparedCourse._(this._decks, this.problems);

  final List<PreparedImport> _decks;

  /// Decks that couldn't be read, and why.
  final List<String> problems;

  int get deckCount => _decks.length;

  /// Audio files the app can't play, across every deck (cards using them
  /// are left out if the import goes ahead).
  List<String> get unplayableFiles =>
      [for (final deck in _decks) ...deck.unplayableFiles];

  /// Step 1: reads every deck folder and copies its audio in. Nothing is
  /// saved yet.
  static Future<PreparedCourse> prepare({
    required DeckLibrary library,
    required CourseFolder folder,
    required String languageCode,
  }) async {
    final decks = <PreparedImport>[];
    final problems = [...folder.skipped];
    for (final deckFolder in folder.decks) {
      try {
        decks.add(await library.prepareImport(
          name: deckNameFromFolder(deckFolder.name),
          languageCode: languageCode,
          source: FolderCardSource(deckFolder),
        ));
      } on ImportException catch (e) {
        problems.add('${deckFolder.name}: ${e.message}');
      }
    }
    return PreparedCourse._(decks, problems);
  }

  /// Step 2: saves every deck, then the course with them in order. Returns
  /// the course's id (null if no deck could be saved), how many cards were
  /// imported, and what was skipped.
  Future<({int? courseId, int cards, List<String> problems})> commit({
    required CourseStore courses,
    required String title,
    required String languageCode,
    required String description,
    double? dailyGoal,
    DateTime? endDate,
  }) async {
    final deckIds = <int>[];
    final problems = [...this.problems];
    var cards = 0;
    for (final deck in _decks) {
      final result = await deck.commit();
      cards += result.importedCount;
      for (final problem in result.problems) {
        problems.add('${deck.name}: $problem');
      }
      if (result.deckId case final id?) deckIds.add(id);
    }
    if (deckIds.isEmpty) return (courseId: null, cards: 0, problems: problems);
    final courseId = await courses.create(
      title: title,
      languageCode: languageCode,
      description: description,
      dailyGoal: dailyGoal,
      endDate: endDate,
      deckIds: deckIds,
      now: DateTime.now(),
    );
    return (courseId: courseId, cards: cards, problems: problems);
  }

  /// Throws it all away.
  Future<void> discard() async {
    for (final deck in _decks) {
      await deck.discard();
    }
  }
}

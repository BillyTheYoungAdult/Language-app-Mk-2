// The first CardSource: a folder holding one CSV manifest plus the audio files
// it names. The folder itself is behind the small FolderAccess interface, so
// the same logic runs on the phone (SafFolder) and in laptop tests
// (LocalFolder).

import 'dart:convert';

import '../data/models.dart';
import 'card_source.dart';
import 'manifest.dart';

/// A folder the app can list and read.
abstract class FolderAccess {
  /// The folder's name, used as the default deck name.
  String get name;

  /// The files directly inside the folder (not in subfolders).
  Future<List<SourceFile>> listFiles();

  /// The folders directly inside it (a course folder's decks).
  Future<List<FolderAccess>> listFolders();
}

class FolderCardSource implements CardSource {
  FolderCardSource(this.folder);

  final FolderAccess folder;

  @override
  CardOrigin get origin => CardOrigin.imported;

  @override
  Future<CardBatch> load() async {
    final files = await folder.listFiles();
    final manifest = _findManifest(files);

    final String text;
    try {
      text = utf8.decode(await manifest.readBytes());
    } on FormatException {
      throw ImportException(
          '${manifest.name} isn\'t saved as UTF-8 text. In Excel, use '
          'Save As → "CSV UTF-8".');
    }

    final ParsedManifest parsed;
    try {
      parsed = parseManifest(text);
    } on ManifestFormatException catch (e) {
      throw ImportException('${manifest.name}: ${e.message}');
    }

    // Look files up by lower-case name: Android's shared storage ignores
    // case, so Bonjour.mp3 and bonjour.mp3 are the same file to the user.
    final byName = {for (final f in files) f.name.toLowerCase(): f};
    final cards = <NewCard>[];
    final problems = [...parsed.problems];
    for (final row in parsed.rows) {
      if (row.textOnly) {
        cards.add(NewCard(
          promptText: row.promptText,
          answerText: row.answerText,
        ));
        continue;
      }
      final prompt = byName[row.promptFile!.toLowerCase()];
      final answer = byName[row.answerFile!.toLowerCase()];
      if (prompt == null || answer == null) {
        final missing = [
          if (prompt == null) row.promptFile,
          if (answer == null) row.answerFile,
        ].join(' and ');
        problems.add('Row ${row.rowNumber}: $missing not found in the folder.');
        continue;
      }
      cards.add(NewCard(
        promptAudio: prompt,
        answerAudio: answer,
        promptText: row.promptText,
        answerText: row.answerText,
      ));
    }
    return CardBatch(cards: cards, problems: problems);
  }

  /// The folder must hold exactly one .csv file, or several with one named
  /// manifest.csv.
  SourceFile _findManifest(List<SourceFile> files) {
    final csvs =
        files.where((f) => f.name.toLowerCase().endsWith('.csv')).toList();
    if (csvs.isEmpty) {
      throw ImportException(
          'No .csv manifest found in "${folder.name}". Add one listing '
          'prompt_file, answer_file, prompt_text, answer_text (or just '
          'prompt_text, answer_text, to make the audio in the app).');
    }
    if (csvs.length == 1) return csvs.single;
    for (final f in csvs) {
      if (f.name.toLowerCase() == 'manifest.csv') return f;
    }
    throw ImportException(
        '"${folder.name}" has ${csvs.length} .csv files. Keep one, or name '
        'the right one manifest.csv.');
  }
}

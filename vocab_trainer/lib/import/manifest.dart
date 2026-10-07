// Reads the CSV manifest that describes a deck:
//
//   prompt_file,answer_file,prompt_text,answer_text
//   hello_en.mp3,bonjour_fr.mp3,hello,bonjour
//   how_en.mp3,how_fr.mp3,"how are you?","comment ça va ?"
//
// A row needs either both audio files, or (with no files) both texts: a
// text-only card, whose audio Generate makes later. So a deck can be just
// prompt_text and answer_text, with no audio at all. Columns can be in any
// order. Plain Dart, so it is unit-tested on the laptop
// (test/import/manifest_test.dart).

import 'package:csv/csv.dart';

/// One usable row of the manifest.
class ManifestRow {
  ManifestRow({
    required this.rowNumber,
    this.promptFile,
    this.answerFile,
    this.promptText,
    this.answerText,
  });

  /// The row as numbered in a spreadsheet (the header is row 1), for error
  /// messages.
  final int rowNumber;

  /// Both null for a text-only card.
  final String? promptFile;
  final String? answerFile;
  final String? promptText;
  final String? answerText;

  bool get textOnly => promptFile == null;
}

class ParsedManifest {
  ParsedManifest({required this.rows, required this.problems});

  final List<ManifestRow> rows;

  /// Rows that were skipped, with the reason.
  final List<String> problems;
}

/// The manifest can't be used at all (empty, or the header row is wrong).
class ManifestFormatException implements Exception {
  ManifestFormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

const _promptFile = 'prompt_file';
const _answerFile = 'answer_file';
const _promptText = 'prompt_text';
const _answerText = 'answer_text';

ParsedManifest parseManifest(String text) {
  // Excel's "CSV UTF-8" adds an invisible byte-order mark at the start, which
  // would otherwise become part of the first column name.
  if (text.startsWith('﻿')) text = text.substring(1);

  // Blank lines are kept here (and skipped below) so that row numbers match
  // what you see in a spreadsheet.
  final table = Csv(autoDetect: false, skipEmptyLines: false).decode(text);
  final nonBlank = table.where((row) => !_isBlank(row));
  if (nonBlank.isEmpty) {
    throw ManifestFormatException('The manifest is empty.');
  }

  final header =
      table.first.map((cell) => '$cell'.trim().toLowerCase()).toList();
  final promptFileCol = header.indexOf(_promptFile);
  final answerFileCol = header.indexOf(_answerFile);
  final promptTextCol = header.indexOf(_promptText);
  final answerTextCol = header.indexOf(_answerText);
  final hasFiles = promptFileCol >= 0 && answerFileCol >= 0;
  final hasTexts = promptTextCol >= 0 && answerTextCol >= 0;
  if (!hasFiles && !hasTexts) {
    // Name what's missing from the audio columns if any are there (or
    // neither text column is), otherwise from the text columns.
    final aboutFiles = promptFileCol >= 0 ||
        answerFileCol >= 0 ||
        (promptTextCol < 0 && answerTextCol < 0);
    final missing = aboutFiles
        ? [
            if (promptFileCol < 0) _promptFile,
            if (answerFileCol < 0) _answerFile,
          ].join(' and ')
        : [
            if (promptTextCol < 0) _promptText,
            if (answerTextCol < 0) _answerText,
          ].join(' and ');
    throw ManifestFormatException(
      'The first row must name the columns: $_promptFile, $_answerFile, '
      '$_promptText, $_answerText (missing: $missing). Without audio files, '
      'the two text columns are enough.',
    );
  }

  final rows = <ManifestRow>[];
  final problems = <String>[];
  for (var i = 1; i < table.length; i++) {
    final row = table[i];
    if (_isBlank(row)) continue;
    final rowNumber = i + 1;

    // A local function, like a nested def in Python: reads one cell, trimmed,
    // treating a missing or blank cell as null.
    String? cell(int col) {
      if (col < 0 || col >= row.length) return null;
      final value = '${row[col]}'.trim();
      return value.isEmpty ? null : value;
    }

    final promptFile = cell(promptFileCol);
    final answerFile = cell(answerFileCol);
    final promptText = cell(promptTextCol);
    final answerText = cell(answerTextCol);
    if (promptFile == null && answerFile == null) {
      // Text only: its audio is made later.
      if (promptText != null && answerText != null) {
        rows.add(ManifestRow(
          rowNumber: rowNumber,
          promptText: promptText,
          answerText: answerText,
        ));
      } else {
        problems.add(hasFiles
            ? 'Row $rowNumber: no audio files, and not both texts.'
            : 'Row $rowNumber: ${promptText == null ? _promptText : _answerText} '
                'is blank.');
      }
      continue;
    }
    if (promptFile == null || answerFile == null) {
      final which = promptFile == null ? _promptFile : _answerFile;
      problems.add('Row $rowNumber: $which is blank.');
      continue;
    }
    rows.add(ManifestRow(
      rowNumber: rowNumber,
      promptFile: promptFile,
      answerFile: answerFile,
      promptText: promptText,
      answerText: answerText,
    ));
  }
  return ParsedManifest(rows: rows, problems: problems);
}

bool _isBlank(List<dynamic> row) => row.every((cell) => '$cell'.trim().isEmpty);

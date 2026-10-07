// Tests for the CSV manifest parser. Plain Dart, no phone needed.

import 'package:flutter_test/flutter_test.dart';
import 'package:vocab_trainer/import/manifest.dart';

void main() {
  test('reads files and text, treating blank text as null', () {
    final parsed = parseManifest(
      'prompt_file,answer_file,prompt_text,answer_text\n'
      'hello.mp3,bonjour.mp3,hello,bonjour\n'
      'cat.mp3,chat.mp3,,\n',
    );

    expect(parsed.problems, isEmpty);
    expect(parsed.rows, hasLength(2));
    expect(parsed.rows[0].promptFile, 'hello.mp3');
    expect(parsed.rows[0].answerText, 'bonjour');
    expect(parsed.rows[1].promptText, isNull);
    expect(parsed.rows[1].answerText, isNull);
  });

  test('handles quoted text containing commas and quotes', () {
    final parsed = parseManifest(
      'prompt_file,answer_file,prompt_text,answer_text\n'
      'a.mp3,b.mp3,"how are you?","ça va, merci"\n'
      'c.mp3,d.mp3,"say ""hi""",salut\n',
    );

    expect(parsed.rows[0].answerText, 'ça va, merci');
    expect(parsed.rows[1].promptText, 'say "hi"');
  });

  test('columns can be in any order and text columns can be absent', () {
    final parsed = parseManifest(
      'answer_file,prompt_file\n'
      'bonjour.mp3,hello.mp3\n',
    );

    expect(parsed.rows.single.promptFile, 'hello.mp3');
    expect(parsed.rows.single.answerFile, 'bonjour.mp3');
    expect(parsed.rows.single.promptText, isNull);
  });

  test('ignores an Excel byte-order mark, header case and spaces', () {
    final parsed = parseManifest(
      '﻿ Prompt_File , ANSWER_FILE \r\n'
      ' hello.mp3 , bonjour.mp3 \r\n',
    );

    expect(parsed.rows.single.promptFile, 'hello.mp3');
    expect(parsed.rows.single.answerFile, 'bonjour.mp3');
  });

  test('skips blank lines; row numbers match the spreadsheet', () {
    final parsed = parseManifest(
      'prompt_file,answer_file\n'
      'a.mp3,b.mp3\n'
      '\n'
      'c.mp3,\n',
    );

    expect(parsed.rows, hasLength(1));
    expect(parsed.problems, ['Row 4: answer_file is blank.']);
  });

  test('rejects a missing header column', () {
    expect(
      () => parseManifest('prompt_file,text\nhello.mp3,hi\n'),
      throwsA(isA<ManifestFormatException>().having(
          (e) => e.message, 'message', contains('missing: answer_file'))),
    );
  });

  test('the text columns alone make text-only rows (audio made later)', () {
    final parsed = parseManifest(
      'prompt_text,answer_text\n'
      'hello,bonjour\n'
      ',merci\n',
    );
    expect(parsed.rows.single.textOnly, isTrue);
    expect(parsed.rows.single.answerText, 'bonjour');
    expect(parsed.problems, ['Row 3: prompt_text is blank.']);
  });

  test('a row with no files but both texts is text-only, among others', () {
    final parsed = parseManifest(
      'prompt_file,answer_file,prompt_text,answer_text\n'
      'a.mp3,b.mp3,hello,bonjour\n'
      ',,thanks,merci\n'
      ',,,non\n',
    );
    expect([for (final r in parsed.rows) r.textOnly], [false, true]);
    expect(parsed.problems, ['Row 4: no audio files, and not both texts.']);
  });

  test('rejects an empty manifest', () {
    expect(() => parseManifest('\n\n'), throwsA(isA<ManifestFormatException>()));
  });
}

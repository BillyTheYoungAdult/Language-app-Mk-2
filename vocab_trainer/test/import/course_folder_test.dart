// Importing a course folder: a folder for each deck, in name order, with an
// optional about.txt; decks with audio and text-only decks.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocab_trainer/import/course_folder.dart';
import 'package:vocab_trainer/import/local_folder.dart';

import '../helpers/core_harness.dart';

void main() {
  test('deck names lose their number', () {
    expect(deckNameFromFolder('01 Greetings'), 'Greetings');
    expect(deckNameFromFolder('1. Food'), 'Food');
    expect(deckNameFromFolder('02_Getting around'), 'Getting around');
    expect(deckNameFromFolder('10 - Numbers'), 'Numbers');
    expect(deckNameFromFolder('Colours'), 'Colours');
    // Only a number: kept as it is.
    expect(deckNameFromFolder('2026'), '2026');
  });

  late CoreHarness h;
  late Directory folder;

  setUp(() async {
    h = await CoreHarness.open();
    folder = await Directory(p.join(h.temp.path, 'Barcelona')).create();
  });
  tearDown(() => h.close());

  void write(String path, String content) {
    final file = File(p.join(folder.path, path));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  test('a course folder becomes a course, decks in order', () async {
    write('about.txt', 'A week in Barcelona.\n');
    // Out of order on purpose: the numbers decide.
    write('02 Food/food.csv', 'prompt_text,answer_text\nbread,el pan\n');
    write(
      '01 Greetings/deck.csv',
      'prompt_file,answer_file,prompt_text,answer_text\n'
          'hi.mp3,hola.mp3,hi,hola\n',
    );
    write('01 Greetings/hi.mp3', 'a');
    write('01 Greetings/hola.mp3', 'b');
    write('Photos/readme.md', 'not a deck');

    final read = await CourseFolder.read(LocalFolder(folder));
    expect(read.name, 'Barcelona');
    expect([for (final d in read.decks) d.name], ['01 Greetings', '02 Food']);
    expect(read.description, 'A week in Barcelona.');
    expect(read.skipped.single, contains('Photos'));

    final prepared = await PreparedCourse.prepare(
      library: h.library,
      folder: read,
      languageCode: 'es-ES',
    );
    expect(prepared.deckCount, 2);
    final result = await prepared.commit(
      courses: h.courses,
      title: 'Barcelona',
      languageCode: 'es-ES',
      description: read.description!,
      dailyGoal: 5,
    );

    expect(result.cards, 2);
    final course = (await h.courses.course(result.courseId!))!;
    expect(course.title, 'Barcelona');
    expect(course.description, 'A week in Barcelona.');
    expect(course.dailyGoal, 5);
    final decks = await h.courses.decks(course.id);
    expect([for (final d in decks) d.name], ['Greetings', 'Food']);
    // Greetings came with audio; Food is text only, waiting for Generate.
    expect([for (final d in decks) d.needsAudio], [false, true]);
  });

  test('a folder with no decks imports nothing', () async {
    write('notes.txt', 'nothing here');
    final read = await CourseFolder.read(LocalFolder(folder));
    expect(read.decks, isEmpty);
    final prepared = await PreparedCourse.prepare(
      library: h.library,
      folder: read,
      languageCode: 'es-ES',
    );
    final result = await prepared.commit(
      courses: h.courses,
      title: 'Empty',
      languageCode: 'es-ES',
      description: '',
    );
    expect(result.courseId, isNull);
    expect(await h.courses.courses(), isEmpty);
  });
}

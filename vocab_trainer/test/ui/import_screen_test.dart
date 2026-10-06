// Checks the import screen's "Custom…" language: it stays in the list while
// filtering, opens the Custom box with what was typed, and is remembered.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vocab_trainer/data/card_store.dart';
import 'package:vocab_trainer/data/database.dart';
import 'package:vocab_trainer/data/deck_library.dart';
import 'package:vocab_trainer/data/languages.dart';
import 'package:vocab_trainer/data/settings.dart';
import 'package:vocab_trainer/import/audio_check.dart';
import 'package:vocab_trainer/ui/import_screen.dart';

/// This test doesn't import audio, so every file counts as playable.
class _AllPlayable implements AudioChecker {
  @override
  Future<Set<String>> unplayable(List<String> paths) async => {};
}

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('Custom… adds a language and remembers it', (tester) async {
    // Real files and a real database need real time, so the setup runs
    // outside the test's fake clock.
    final (temp, db, settings) =
        await tester.runAsync(() async {
              final temp = await Directory.systemTemp.createTemp(
                'import_screen_test',
              );
              final db = await openAppDatabase(
                factory: databaseFactoryFfi,
                path: p.join(temp.path, 'test.db'),
              );
              return (temp, db, await Settings.load(CardStore(db)));
            })
            as (Directory, Database, Settings);
    final library = DeckLibrary(
      store: CardStore(db),
      root: temp,
      audioChecker: _AllPlayable(),
    );

    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
      }
    }

    /// Settles at least once, then until [done] (giving up after 100
    /// rounds): saving to the real database can take longer than one
    /// [settle] when the laptop is busy. (At least once, so the screen
    /// always redraws before the next tap.)
    Future<void> settleUntil(bool Function() done) async {
      var rounds = 0;
      do {
        await settle();
      } while (!done() && ++rounds < 100);
    }

    await tester.pumpWidget(
      MaterialApp(
        home: ImportScreen(library: library, settings: settings),
      ),
    );
    final languageBox = find.descendant(
      of: find.byType(DropdownMenu<LanguageOption>),
      matching: find.byType(TextField),
    );
    TextField box() => tester.widget<TextField>(languageBox);
    Finder entry(String label) => find.widgetWithText(MenuItemButton, label);

    // Type a language that isn't listed: only "Custom…" is left.
    await tester.tap(languageBox);
    await tester.enterText(languageBox, 'Klingon');
    await settle();
    expect(entry('French (fr-FR)'), findsNothing);
    expect(entry('Custom…'), findsOneWidget);

    // Choose it: the Custom box opens with the name filled in.
    await tester.tap(entry('Custom…'));
    await settle();
    expect(find.text('Custom language'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Klingon'), findsOneWidget);

    // Add it without a code: it gets a made-up one, and the box shows the
    // name.
    await tester.tap(find.text('Add'));
    await settleUntil(() => box().controller!.text == 'Klingon');
    expect(find.text('Custom language'), findsNothing);
    expect(box().controller!.text, 'Klingon');
    expect(settings.customLanguages, {'qaa': 'Klingon'});

    // Cancelling the Custom box clears "Custom…" from the language box.
    // (Typing opens the list.)
    await tester.enterText(languageBox, 'Elvish');
    await settle();
    await tester.tap(entry('Custom…'));
    await settle();
    await tester.tap(find.text('Cancel'));
    await settle();
    expect(box().controller!.text, isEmpty);

    // Next time, Klingon is in the list with the others.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(
        home: ImportScreen(library: library, settings: settings),
      ),
    );
    await tester.tap(languageBox);
    await settle();
    expect(entry('Klingon'), findsOneWidget);

    await tester.runAsync(() async {
      await db.close();
      await temp.delete(recursive: true);
    });
  });
}

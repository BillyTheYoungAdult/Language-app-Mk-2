// Checks the "How pronunciation grading works" pop-ups: once when grading is
// first turned on (with a way to back out), and from the ⓘ any time.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vocab_trainer/grading/grading_settings.dart';
import 'package:vocab_trainer/grading/grading_section.dart';
import 'package:vocab_trainer/grading/microphone.dart';
import 'package:vocab_trainer/data/card_store.dart';
import 'package:vocab_trainer/data/database.dart';

/// Allows the microphone, and counts how often it was asked.
class _Mic implements Microphone {
  int asked = 0;

  @override
  Future<bool> requestPermission() async {
    asked++;
    return true;
  }

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<Stream<Uint8List>> start() async => const Stream.empty();

  @override
  Future<void> stop() async {}

  @override
  Future<void> sessionStarted() async {}

  @override
  Future<void> sessionEnded() async {}
}

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('explains grading the first time it\'s turned on, and on ⓘ', (
    tester,
  ) async {
    // Real files and a real database need real time, so the setup runs
    // outside the test's fake clock.
    final (temp, db, settings) =
        await tester.runAsync(() async {
              final temp = await Directory.systemTemp.createTemp('ai_section');
              final db = await openAppDatabase(
                factory: databaseFactoryFfi,
                path: p.join(temp.path, 'test.db'),
              );
              return (temp, db, await GradingSettings.load(CardStore(db)));
            })
            as (Directory, Database, GradingSettings);
    final mic = _Mic();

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
        home: Scaffold(
          body: SingleChildScrollView(
            child: GradingSection(settings: settings, mic: mic),
          ),
        ),
      ),
    );
    final toggle = find.widgetWithText(
      SwitchListTile,
      'Grade my pronunciation',
    );
    const title = 'How pronunciation grading works';

    // First time: the explanation, and "Not now" leaves it off.
    await tester.tap(find.byType(Switch));
    await settle();
    expect(find.text(title), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await settle();
    expect(settings.grading, isFalse);
    expect(mic.asked, 0);

    // Again: "Turn it on" asks for the microphone and turns it on.
    await tester.tap(find.byType(Switch));
    await settle();
    await tester.tap(find.text('Turn it on'));
    await settleUntil(() => settings.grading);
    expect(settings.grading, isTrue);
    expect(mic.asked, 1);

    // Off and on again: no explanation this time.
    await tester.tap(find.byType(Switch));
    await settleUntil(() => !settings.grading);
    await tester.tap(find.byType(Switch));
    await settleUntil(() => settings.grading);
    expect(find.text(title), findsNothing);
    expect(settings.grading, isTrue);

    // The ⓘ shows it any time.
    await tester.tap(
      find.descendant(of: toggle, matching: find.byIcon(Icons.info_outline)),
    );
    await settle();
    expect(find.text(title), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await settle();
    expect(find.text(title), findsNothing);

    await tester.runAsync(() async {
      await db.close();
      await temp.delete(recursive: true);
    });
  });
}

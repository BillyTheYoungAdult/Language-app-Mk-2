// Checks the whole Settings screen, grading section included, can be
// scrolled to the bottom on a small phone with large text (the Jelly Star's
// screen) without a layout error. It once went blank there: the "Your
// language" dropdown, squeezed in at the end of its row, was wider than the
// screen.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vocab_trainer/add_ons/add_on.dart';
import 'package:vocab_trainer/data/card_store.dart';
import 'package:vocab_trainer/data/database.dart';
import 'package:vocab_trainer/data/settings.dart';
import 'package:vocab_trainer/grading/grading_section.dart';
import 'package:vocab_trainer/grading/grading_settings.dart';
import 'package:vocab_trainer/grading/microphone.dart';
import 'package:vocab_trainer/support/notifications.dart';
import 'package:vocab_trainer/ui/settings_screen.dart';

class _Mic implements Microphone {
  @override
  Future<bool> requestPermission() async => true;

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

/// Just the grading Settings section.
class _GradingSection extends AddOn {
  _GradingSection(this.settings);

  final GradingSettings settings;

  @override
  Widget? buildSettings(BuildContext context) =>
      GradingSection(settings: settings, mic: _Mic());
}

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('Settings scrolls to the end on a small phone', (tester) async {
    // The Jelly Star: 480 x 854 pixels at 220 dpi, with Android's text size
    // set to 1.3 (as on the phone this was found on).
    tester.view.physicalSize = const Size(480, 854);
    tester.view.devicePixelRatio = 220 / 160;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final (temp, db, settings, gradingSettings) =
        await tester.runAsync(() async {
              final temp = await Directory.systemTemp.createTemp('settings');
              final db = await openAppDatabase(
                factory: databaseFactoryFfi,
                path: p.join(temp.path, 'test.db'),
              );
              final store = CardStore(db);
              return (
                temp,
                db,
                await Settings.load(store),
                await GradingSettings.load(store),
              );
            })
            as (Directory, Database, Settings, GradingSettings);

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          settings: settings,
          buildButtons: (_) => const SizedBox(),
          addOns: [_GradingSection(gradingSettings)],
          notifications: const AllowedNotifications(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // The Audio section's language list passes on the way down.
    await tester.scrollUntilVisible(find.text('Your language'), 200);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(find.text('Pass mark'), 200);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Pass mark'), findsOneWidget);

    await tester.runAsync(() async {
      await db.close();
      await temp.delete(recursive: true);
    });
  });
}

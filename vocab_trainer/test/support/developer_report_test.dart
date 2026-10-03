// Tests the "Tell the developer" email's wording. (Opening the email app
// itself needs a phone.)

import 'package:flutter_test/flutter_test.dart';
import 'package:vocab_trainer/support/developer_report.dart';

void main() {
  test('summarises file types, never file names', () {
    final summary =
        audioTypeSummary(['chat.WMA', 'dog.wma', 'Ma voix perso.aiff', 'x']);

    expect(summary, '.wma (2 files), .aiff (1 file), (no extension) (1 file)');
    expect(summary, isNot(contains('voix')));
  });

  test('the message includes types, phone and app version', () {
    final message = unsupportedAudioMessage(
      fileNames: ['chat.wma'],
      phone: 'Unihertz Jelly Star, Android 13',
      appVersion: '1.0.0 (build 1)',
    );

    expect(message.subject, 'Vocab Trainer: unsupported audio (.wma (1 file))');
    expect(message.body, contains('File types: .wma (1 file)'));
    expect(message.body, contains('Phone: Unihertz Jelly Star, Android 13'));
    expect(message.body, contains('App version: 1.0.0 (build 1)'));
    expect(message.body, isNot(contains('chat')));
  });

  test('the address is still the placeholder (swap before sharing)', () {
    expect(developerEmail, 'developer@example.com');
  });
}

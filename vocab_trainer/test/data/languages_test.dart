// Tests the language list, display names and the guess from a deck's name.

import 'package:flutter_test/flutter_test.dart';
import 'package:vocab_trainer/data/languages.dart';

void main() {
  test('base language and display names', () {
    expect(baseLanguage('fr-FR'), 'fr');
    expect(baseLanguage('PT-br'), 'pt');
    expect(languageName('fr'), 'French');
    expect(languageName('pt'), 'Portuguese'); // Region dropped.
    expect(languageName('zh'), 'Chinese');
    expect(languageName('gd'), 'gd'); // Not in the list: shown as is.
  });

  group('Custom languages', () {
    const custom = {'gd-GB': 'Scottish Gaelic', 'qaa': 'Klingon'};

    test('custom names are shown; listed names win', () {
      expect(languageName('gd', custom), 'Scottish Gaelic');
      expect(languageName('QAA', custom), 'Klingon');
      expect(languageName('fr', {'fr-BE': 'Belgian French'}), 'French');
    });

    test('a code given is kept, unless the list has it already', () {
      final gaelic = customLanguage(name: ' Scottish Gaelic ', code: 'gd ');
      expect((gaelic.code, gaelic.name), ('gd', 'Scottish Gaelic'));
      expect(gaelic.label, 'Scottish Gaelic (gd)');
      expect(customLanguage(name: 'Deutsch', code: 'de-de').code, 'de-DE');
    });

    test('no code: a known name picks that language', () {
      expect(customLanguage(name: 'german').code, 'de-DE');
      expect(customLanguage(name: 'Portuguese').code, 'pt-PT');
      expect(customLanguage(name: 'klingon', custom: custom).code, 'qaa');
    });

    test('no code, new name: the first free made-up code', () {
      final elvish = customLanguage(name: 'Elvish');
      expect(elvish.code, 'qaa');
      expect(elvish.label, 'Elvish'); // Made-up codes aren't shown.
      expect(customLanguage(name: 'Elvish', custom: custom).code, 'qab');
      expect(
        customLanguage(name: 'Elvish', custom: {'qaa': 'A', 'qab': 'B'}).code,
        'qac',
      );
    });

    test('made-up codes and valid codes', () {
      expect(isMadeUpCode('qaa'), isTrue);
      expect(isMadeUpCode('qtz'), isTrue);
      expect(isMadeUpCode('quz'), isFalse); // Quechua, a real language.
      expect(isMadeUpCode('fr'), isFalse);
      for (final ok in ['gd', 'gd-GB', 'zh-Hant-TW', 'haw']) {
        expect(isLanguageCode(ok), isTrue, reason: ok);
      }
      for (final bad in ['', 'Klingon', 'g', 'gd_GB', 'gd-']) {
        expect(isLanguageCode(bad), isFalse, reason: bad);
      }
    });

    test('the deck-name guess checks custom languages first', () {
      const custom = [
        LanguageOption('gsw', 'Swiss German'),
        LanguageOption('qaa', 'Klingon'),
      ];
      expect(suggestLanguage('Swiss German phrases', custom)?.code, 'gsw');
      expect(suggestLanguage('Klingon battle words', custom)?.code, 'qaa');
      expect(suggestLanguage('German verbs', custom)?.code, 'de-DE');
    });
  });

  test('every listed code is valid and appears once', () {
    final codes = [for (final l in commonLanguages) l.code];
    expect(codes.toSet(), hasLength(codes.length));
    for (final code in codes) {
      expect(code, matches(RegExp(r'^[a-z]{2,3}(-[A-Z]{2})?$')), reason: code);
    }
  });

  String? guess(String name) => suggestLanguage(name)?.code;

  test('guesses from English names', () {
    expect(guess('French basics'), 'fr-FR');
    expect(guess('GERMAN verbs 2'), 'de-DE');
    expect(guess('spanish_food'), 'es-ES');
    expect(guess('Brazilian Portuguese'), 'pt-PT'); // First listed match.
  });

  test('guesses from the language\'s own name', () {
    expect(guess('Vocabulario español'), 'es-ES');
    expect(guess('Wortschatz Deutsch'), 'de-DE');
    expect(guess('日本語 N5'), 'ja-JP');
    expect(guess('中文 HSK1'), 'zh-CN');
  });

  test('only whole words count, and nothing matches nonsense', () {
    expect(guess('Frenchay trip'), isNull);
    expect(guess('Holiday words'), isNull);
    expect(guess(''), isNull);
  });
}

// Language names and codes: the list offered when importing a deck, display
// names for the home screen's language switcher, and a guess at a deck's
// language from its name. Plain Dart, tested in test/data/languages_test.dart.

/// A language as offered in the import picker.
class LanguageOption {
  const LanguageOption(this.code, this.name, [this.alsoKnownAs = const []]);

  /// BCP-47 code, e.g. `fr-FR`.
  final String code;

  /// English name, e.g. "French".
  final String name;

  /// Other words that name it: the language's own name ("Français") and
  /// variants ("Brazilian"), all lower case. Used to guess from deck names.
  final List<String> alsoKnownAs;

  /// e.g. "French (fr-FR)", as shown in the picker.
  String get label => '$name ($code)';

  /// The part before the first hyphen, lower case: `fr` for `fr-FR`.
  String get base => baseLanguage(code);
}

/// Common languages, with the region most learners mean as the main entry
/// and a few common alternatives.
const commonLanguages = [
  LanguageOption('ar', 'Arabic', ['العربية', 'arabic']),
  LanguageOption('bn-BD', 'Bengali', ['বাংলা', 'bangla']),
  LanguageOption('ca-ES', 'Catalan', ['català']),
  LanguageOption('zh-CN', 'Chinese (Mandarin, Simplified)',
      ['中文', '普通话', 'mandarin', 'chinese']),
  LanguageOption('zh-TW', 'Chinese (Mandarin, Traditional)', ['繁體中文']),
  LanguageOption('zh-HK', 'Chinese (Cantonese)', ['粵語', 'cantonese']),
  LanguageOption('cs-CZ', 'Czech', ['čeština', 'cesky']),
  LanguageOption('da-DK', 'Danish', ['dansk']),
  LanguageOption('nl-NL', 'Dutch', ['nederlands', 'dutch']),
  LanguageOption('en-GB', 'English (UK)', ['english', 'british']),
  LanguageOption('en-US', 'English (US)', ['american']),
  LanguageOption('fi-FI', 'Finnish', ['suomi']),
  LanguageOption('fr-FR', 'French', ['français', 'francais']),
  LanguageOption('fr-CA', 'French (Canada)', ['québécois', 'quebecois']),
  LanguageOption('de-DE', 'German', ['deutsch']),
  LanguageOption('el-GR', 'Greek', ['ελληνικά', 'ellinika']),
  LanguageOption('he-IL', 'Hebrew', ['עברית', 'ivrit']),
  LanguageOption('hi-IN', 'Hindi', ['हिन्दी', 'हिंदी']),
  LanguageOption('hu-HU', 'Hungarian', ['magyar']),
  LanguageOption('id-ID', 'Indonesian', ['bahasa indonesia']),
  LanguageOption('ga-IE', 'Irish', ['gaeilge']),
  LanguageOption('it-IT', 'Italian', ['italiano']),
  LanguageOption('ja-JP', 'Japanese', ['日本語', 'nihongo']),
  LanguageOption('ko-KR', 'Korean', ['한국어', 'hangul']),
  LanguageOption('ms-MY', 'Malay', ['bahasa melayu']),
  LanguageOption('nb-NO', 'Norwegian', ['norsk']),
  LanguageOption('fa-IR', 'Persian', ['فارسی', 'farsi']),
  LanguageOption('pl-PL', 'Polish', ['polski']),
  LanguageOption('pt-PT', 'Portuguese (Portugal)', ['português', 'portugues']),
  LanguageOption('pt-BR', 'Portuguese (Brazil)', ['brasileiro', 'brazilian']),
  LanguageOption('ro-RO', 'Romanian', ['română', 'romana']),
  LanguageOption('ru-RU', 'Russian', ['русский', 'russkiy']),
  LanguageOption('es-ES', 'Spanish (Spain)', ['español', 'espanol', 'castellano']),
  LanguageOption('es-MX', 'Spanish (Latin America)', ['mexican', 'latino']),
  LanguageOption('sw-KE', 'Swahili', ['kiswahili']),
  LanguageOption('sv-SE', 'Swedish', ['svenska']),
  LanguageOption('tl-PH', 'Tagalog', ['filipino']),
  LanguageOption('th-TH', 'Thai', ['ภาษาไทย']),
  LanguageOption('tr-TR', 'Turkish', ['türkçe', 'turkce']),
  LanguageOption('uk-UA', 'Ukrainian', ['українська']),
  LanguageOption('ur-PK', 'Urdu', ['اردو']),
  LanguageOption('vi-VN', 'Vietnamese', ['tiếng việt', 'tieng viet']),
  LanguageOption('cy-GB', 'Welsh', ['cymraeg']),
];

/// The base language of a code, lower case: `fr` for `fr-FR` or `FR-ca`.
String baseLanguage(String code) => code.split('-').first.toLowerCase();

/// A display name for a base language (`fr` → "French"), for grouping decks
/// on the home screen. Regional details are dropped ("Portuguese", not
/// "Portuguese (Brazil)"). Unknown codes are shown as they are.
String languageName(String base) {
  for (final option in commonLanguages) {
    if (option.base == base.toLowerCase()) {
      final bracket = option.name.indexOf(' (');
      return bracket < 0 ? option.name : option.name.substring(0, bracket);
    }
  }
  return base;
}

/// A guess at the language from a deck or folder name, e.g. "French basics"
/// or "Vocabulario español" → the French or Spanish option. Null if nothing
/// matches. Matches whole words, so "Frenchay" doesn't count.
LanguageOption? suggestLanguage(String deckName) {
  final text = deckName.toLowerCase();
  // Split into words on anything that isn't a letter (Unicode-aware).
  final words = text.split(RegExp(r'[^\p{L}]+', unicode: true)).toSet();
  for (final option in commonLanguages) {
    // The English name's first word ("Chinese" from "Chinese (Mandarin...)")
    // and every alternative name.
    final names = [
      option.name.split(' ').first.toLowerCase(),
      ...option.alsoKnownAs,
    ];
    for (final name in names) {
      // Multi-word names ("bahasa indonesia") and scripts written without
      // spaces (中文, ภาษาไทย) are found anywhere in the text; ordinary
      // single words must match a whole word.
      final matches = name.contains(' ') || _writtenWithoutSpaces(name)
          ? text.contains(name)
          : words.contains(name);
      if (matches) return option;
    }
  }
  return null;
}

/// Chinese, Japanese, Korean and Thai don't put spaces between words.
bool _writtenWithoutSpaces(String text) => text.runes.any((r) =>
    r >= 0x2E80 || // CJK scripts and Hangul
    (r >= 0x0E00 && r <= 0x0E7F)); // Thai

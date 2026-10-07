// Makes a deck's missing audio with Azure's text-to-speech: for each card
// that's text only, the prompt read by a voice for your language and the
// answer by a voice for the deck's language. Each card is saved as soon as
// both its clips are made, so stopping part-way keeps what's done.

import '../data/deck_library.dart';
import '../data/languages.dart';
import '../data/models.dart';
import '../data/settings.dart';
import '../scheduling/card_marks.dart';
import '../support/service_exception.dart';
import 'azure_speech.dart';

class DeckAudioMaker {
  DeckAudioMaker({
    required this._azure,
    required this._library,
    required this._settings,
    required this._marks,
  });

  final AzureSpeech _azure;
  final DeckLibrary _library;
  final Settings _settings;
  final CardMarks _marks;

  /// Reads aloud every card in [deck] that has no audio, saving each one as
  /// it's made. [onClip] hears about each clip (two per card); [stopped] is
  /// asked between clips, and if it says yes, the rest is left for later.
  /// Returns how many cards it finished. Throws [ServiceException] if Azure
  /// can't do it.
  Future<int> fill(
    Deck deck, {
    void Function(int made, int total)? onClip,
    bool Function()? stopped,
  }) async {
    final cards = [
      for (final card in await _library.store.cardsWithoutAudio(deck.id))
        // Nothing to read aloud without both texts (an import's card always
        // has them when it has no audio, so this is only a safeguard).
        if ((card.promptText ?? '').trim().isNotEmpty &&
            (card.answerText ?? '').trim().isNotEmpty)
          card,
    ];
    if (cards.isEmpty) return 0;
    final voices = await _azure.voices();
    final answerVoice = AzureSpeech.pickVoice(voices, deck.languageCode) ??
        (throw ServiceException(
          'Azure has no voice for ${_describe(deck.languageCode)}, so it '
          'can\'t read the answers aloud.',
        ));
    final yourLanguage = _settings.yourLanguage;
    final promptVoice = AzureSpeech.pickVoice(voices, yourLanguage) ??
        (throw ServiceException(
          'Azure has no voice for ${_describe(yourLanguage)} (Settings → '
          'Your language).',
        ));

    final total = cards.length * 2;
    var made = 0;
    var done = 0;
    for (final card in cards) {
      if (stopped?.call() ?? false) break;
      final prompt = await _azure.speak(card.promptText!.trim(), promptVoice);
      onClip?.call(++made, total);
      if (stopped?.call() ?? false) break;
      final answer = await _azure.speak(card.answerText!.trim(), answerVoice);
      onClip?.call(++made, total);
      await _library.saveCardAudio(card, prompt: prompt, answer: answer);
      if (card.mark == CardMark.practise) {
        // Its recorded Hard answer waited for the audio.
        final saved = await _library.store.card(card.id);
        if (saved != null) await _marks.applyPractise(saved);
      }
      done++;
    }
    return done;
  }

  /// e.g. "French (fr-FR)".
  static String _describe(String code) =>
      commonLanguages.where((o) => o.code == code).firstOrNull?.label ?? code;
}

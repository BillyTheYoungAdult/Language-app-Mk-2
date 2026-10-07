// Writes an accepted course's words, one deck at a time, first to last.
//
// For each deck: mark it "writing" → gather the words you already have in
// the language (outside the course) and in the course (its other decks, and
// this deck's learned words when it's rewritten) → DeckWriter asks Claude →
// the duplicate check leaves out any word already there → the deck's
// unlearned cards are replaced by the new words, as text-only cards (their
// audio comes later), with Claude's guesses as marks: known → I know this,
// rusty → Practise this.
//
// It belongs to the AI add-on rather than a screen, so writing carries on
// while you look at a deck or switch tabs; screens listen to it to redraw.
// If the app is closed part-way, the planner calls writeAll again when it
// opens, and it carries on with the decks still waiting.

import 'package:flutter/foundation.dart';

import '../../data/card_store.dart';
import '../../data/deck_library.dart';
import '../../data/languages.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../ai_keys.dart';
import '../claude_api.dart';
import 'deck_writer.dart';
import 'duplicates.dart';
import 'planner_store.dart';

class CourseWriter extends ChangeNotifier {
  CourseWriter({
    required this._planner,
    required this._writer,
    required this._library,
    required this._settings,
    this._onDeckWritten,
  });

  final PlannerStore _planner;

  /// Null without a Claude key.
  final DeckWriter? _writer;
  final DeckLibrary _library;
  final Settings _settings;

  /// Called after each deck is written, with the planner's course.
  final void Function(PlannedCourse course)? _onDeckWritten;

  CardStore get _store => _library.store;

  bool _running = false;

  /// Whether a deck is being written right now.
  bool get running => _running;

  bool get canWrite => _writer != null;

  /// Writes every deck still waiting (or interrupted), first to last.
  Future<void> writeAll(PlannedCourse course) async {
    if (_running || _writer == null || course.overview == null) return;
    _running = true;
    notifyListeners();
    try {
      for (final deck in await _planner.courseDecks(course.id)) {
        if (deck.status == DeckStatus.planned ||
            deck.status == DeckStatus.writing) {
          await _write(course, deck);
        } else if (deck.status == DeckStatus.remark) {
          await _remark(course, deck);
        }
      }
    } finally {
      _running = false;
      notifyListeners();
    }
  }

  /// "Rewrite this deck", or Retry after a failure. Your learned words stay;
  /// the rest are replaced, checked against every other deck.
  Future<void> rewrite(PlannedCourse course, CourseDeck deck) async {
    if (_running || _writer == null || course.overview == null) return;
    _running = true;
    notifyListeners();
    try {
      await _write(course, deck);
    } finally {
      _running = false;
      notifyListeners();
    }
  }

  Future<void> _write(PlannedCourse course, CourseDeck deck) async {
    final overview = course.overview!;
    await _planner.setDeckStatus(deck.id, DeckStatus.writing);
    notifyListeners();
    try {
      final real = await _store.deck(deck.deckId);
      if (real == null) return; // Deleted meanwhile.
      final cards = await _store.cardsInDeck(deck.deckId);
      // Learned words stay: answered at least once, or known.
      final keep = [
        for (final card in cards)
          if (!card.isNew || card.isKnown) card,
      ];
      final alreadyHave = await _wordsOutside(real);
      final inCourse = [
        ...await _wordsInCourse(real),
        for (final card in keep) ?card.answerText,
      ];
      final (reply, words) = await _writer!.write(
        overview: overview,
        deck: deck,
        yourLanguage: _describe(_settings.yourLanguage),
        alreadyHave: alreadyHave,
        inCourse: inCourse,
        effort: course.effort,
        count: keep.isEmpty
            ? null
            : (deck.targetWords - keep.length).clamp(1, 500),
      );
      // Claude was told to avoid these; this catches any it didn't.
      final filter = DuplicateFilter([
        ...alreadyHave,
        ...inCourse,
      ], language: overview.languageCode);
      final kept = [
        for (final word in words)
          if (filter.add(word.answer)) word,
      ];
      // Out with the unlearned words, in with the new.
      for (final card in cards) {
        if (!keep.contains(card)) await _library.deleteCard(card);
      }
      await _store.insertCards(
        deckId: deck.deckId,
        languageCode: real.languageCode,
        origin: CardOrigin.ai,
        cards: [
          for (final word in kept)
            NewCardRow(
              promptText: word.prompt,
              answerText: word.answer,
              mark: CardMark.fromDb(PlannerStore.markForGuess(word.guess)),
            ),
        ],
        createdAt: DateTime.now(),
      );
      await _planner.markWritten(
        deck.id,
        model: ClaudeModel.byId(reply.model),
        usage: reply.usage,
        duplicatesRemoved: words.length - kept.length,
      );
      _onDeckWritten?.call(course);
    } on AiException catch (e) {
      await _planner.setDeckStatus(deck.id, DeckStatus.failed, error: e.message);
    } on Object catch (e) {
      await _planner.setDeckStatus(deck.id, DeckStatus.failed, error: '$e');
    }
    notifyListeners();
  }

  /// Re-chooses which of a deck's words you haven't learned yet are "to
  /// practise" (asked for in Edit course). The words stay; so does any you
  /// marked "I know this".
  Future<void> _remark(PlannedCourse course, CourseDeck deck) async {
    try {
      final cards = [
        for (final card in await _store.cardsInDeck(deck.deckId))
          if (card.isNew && !card.isKnown && card.answerText != null) card,
      ];
      if (cards.isNotEmpty) {
        final practise = await _writer!.remark(
          overview: course.overview!,
          deck: deck,
          words: [
            for (final c in cards)
              (prompt: c.promptText ?? '', answer: c.answerText!),
          ],
          effort: course.effort,
        );
        final now = DateTime.now();
        for (final card in cards) {
          final mark = practise.contains(card.answerText!.trim())
              ? CardMark.practise
              : null;
          if (mark != card.mark) await _store.setMark(card.id, mark, now);
        }
      }
      await _planner.setDeckStatus(deck.id, DeckStatus.written);
      _onDeckWritten?.call(course);
    } on Object catch (e) {
      // Left waiting: it's tried again the next time the course is written
      // (when the planner opens it). The words are fine as they are.
      await _planner.setDeckStatus(
        deck.id,
        DeckStatus.remark,
        error: e is AiException ? e.message : '$e',
      );
    }
    notifyListeners();
  }

  /// The answers on every card you have in [deck]'s language outside its
  /// course (cards imported without text can't be listed). The same for
  /// every deck of the course, so Claude's cache can reuse it.
  Future<List<String>> _wordsOutside(Deck deck) async {
    final base = baseLanguage(deck.languageCode);
    final answers = <String>[];
    for (final other in await _store.decks()) {
      if (baseLanguage(other.languageCode) != base) continue;
      if (other.courseId != null && other.courseId == deck.courseId) continue;
      for (final card in await _store.cardsInDeck(other.id)) {
        final answer = card.answerText?.trim();
        if (answer != null && answer.isNotEmpty) answers.add(answer);
      }
    }
    return answers;
  }

  /// The answers in the course's other decks.
  Future<List<String>> _wordsInCourse(Deck deck) async {
    final courseId = deck.courseId;
    if (courseId == null) return const [];
    final answers = <String>[];
    for (final other in await _store.decks()) {
      if (other.courseId != courseId || other.id == deck.id) continue;
      for (final card in await _store.cardsInDeck(other.id)) {
        final answer = card.answerText?.trim();
        if (answer != null && answer.isNotEmpty) answers.add(answer);
      }
    }
    return answers;
  }

  /// e.g. "English (UK) (en-GB)".
  static String _describe(String code) =>
      commonLanguages.where((o) => o.code == code).firstOrNull?.label ?? code;
}

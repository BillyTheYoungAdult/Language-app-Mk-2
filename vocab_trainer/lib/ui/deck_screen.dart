// One deck: Review and Learn buttons with their counts, its audio (Generate
// when cards are waiting for it), and its cards with play buttons, last
// results and when each is due. Each card's ⋮ menu marks it I know this /
// To practise / To learn, or deletes it; known cards are greyed out.
// Also where a deck is deleted. Add-ons can put something at the top (the AI
// app's planner: the deck's instructions, Edit deck and Rewrite).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fsrs/fsrs.dart' show Rating;
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;

import '../data/languages.dart';
import '../data/models.dart';
import '../scheduling/study_queues.dart';
import 'core_screens.dart';
import 'due_label.dart';

class DeckScreen extends StatefulWidget {
  const DeckScreen({super.key, required this.screens, required this.deck});

  final CoreScreens screens;
  final Deck deck;

  @override
  State<DeckScreen> createState() => _DeckScreenState();
}

/// The deck as it is now, its cards, each card's review history ({card id:
/// ratings, oldest first}), the cards answered in a session, how many are
/// due for review, and how many are left to learn.
///
/// `(A, B, ...)` is a Dart *record*: a small fixed group of values, like a
/// Python tuple, with types checked by the compiler.
typedef _DeckData = (
  Deck deck,
  List<VocabCard> cards,
  Map<int, List<int>> history,
  Set<int> answered,
  int due,
  int toLearn,
);

/// What a card's ⋮ menu can do.
enum _CardChoice { known, practise, dontKnow, drillAgain, delete }

class _DeckScreenState extends State<DeckScreen> {
  CoreScreens get _screens => widget.screens;
  late Future<_DeckData> _data = _load();

  /// Whether the home screen's Review includes this deck.
  late bool _inReviewAll = widget.deck.inReviewAll;

  @override
  void initState() {
    super.initState();
    _screens.changes.addListener(_reload);
    // Redraw on each clip made, for the progress line.
    _screens.audio.addListener(_redraw);
  }

  Future<_DeckData> _load() async {
    final store = _screens.library.store;
    final id = widget.deck.id;
    return (
      await store.deck(id) ?? widget.deck,
      await store.cardsInDeck(id),
      await store.reviewHistory(id),
      await store.answeredCards(id),
      await _screens.queues.dueCount(deckId: id),
      await _screens.queues.newCount(id),
    );
  }

  void _reload() {
    if (!mounted) return;
    // Braces, not `=>`: setState refuses callbacks that return a Future.
    setState(() {
      _data = _load();
    });
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  Future<void> _setInReviewAll(bool value) async {
    setState(() => _inReviewAll = value);
    await _screens.library.store.setDeckInReviewAll(widget.deck.id, value);
  }

  /// A simple player just for previewing, made the first time you press
  /// play. The session player plays through audio_service instead, so it
  /// keeps going when locked.
  AudioPlayer? _player;

  @override
  void dispose() {
    _screens.changes.removeListener(_reload);
    _screens.audio.removeListener(_redraw);
    _player?.dispose();
    super.dispose();
  }

  Future<void> _play(String relativePath) async {
    final player = _player ??= AudioPlayer();
    try {
      await player.setFilePath(_screens.library.audioFile(relativePath).path);
      unawaited(player.play());
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Couldn\'t play: $e')));
    }
  }

  Future<void> _start(SessionPlan plan) async {
    await _player?.stop(); // Don't let a preview overlap the session.
    if (!mounted) return;
    await _screens.startSession(context, plan);
    _reload();
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "${widget.deck.name}"?'),
        content: const Text(
            'This deletes its cards, their review history and audio.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _screens.library.deleteDeck(widget.deck.id);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _choose(VocabCard card, bool answered, _CardChoice choice) async {
    final marks = _screens.marks;
    switch (choice) {
      case _CardChoice.known:
        await marks.set(card, CardMark.known, answered: answered);
      case _CardChoice.practise:
        await marks.set(card, CardMark.practise, answered: answered);
      case _CardChoice.dontKnow || _CardChoice.drillAgain:
        await marks.set(card, null, answered: answered);
      case _CardChoice.delete:
        await _screens.library.deleteCard(card);
    }
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.deck.name),
        actions: [
          IconButton(
            tooltip: 'Delete deck',
            icon: const Icon(Icons.delete_outline),
            onPressed: _confirmDelete,
          ),
        ],
      ),
      body: FutureBuilder<_DeckData>(
        future: _data,
        builder: (context, snapshot) {
          final data = snapshot.data;
          if (data == null) {
            return const Center(child: CircularProgressIndicator());
          }
          // Unpack the record, like `a, b, c = values` in Python.
          final (deck, cards, history, answered, due, toLearn) = data;
          final now = DateTime.now();
          final headers = [
            for (final addOn in _screens.addOns)
              ?addOn.buildDeckHeader(context, deck),
          ];
          return ListView.separated(
            // One extra item at the top: the buttons, the audio and the
            // "Include in Review" switch.
            itemCount: cards.length + 1,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) {
              if (i == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ...headers,
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                      child: Row(
                        children: [
                          Expanded(
                            child: FilledButton(
                              onPressed: due == 0
                                  ? null
                                  : () => _start(SessionPlan.review(
                                      deckId: deck.id, title: deck.name)),
                              child: Text('Review · $due due'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton.tonal(
                              onPressed: toLearn == 0
                                  ? null
                                  : () => _start(SessionPlan.learn(
                                      deckId: deck.id,
                                      language:
                                          baseLanguage(deck.languageCode),
                                      title: deck.name)),
                              child: Text('Learn · $toLearn'),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (deck.needsAudio) _buildAudio(context, deck),
                    SwitchListTile(
                      dense: true,
                      title: const Text('Include in Review'),
                      subtitle: const Text(
                          'The home screen\'s Review button covers this '
                          'deck. Off: review it from here only.'),
                      value: _inReviewAll,
                      onChanged: _setInReviewAll,
                    ),
                  ],
                );
              }
              final card = cards[i - 1];
              final wasAnswered = answered.contains(card.id);
              return _CardTile(
                card: card,
                history: history[card.id] ?? const [],
                answered: wasAnswered,
                dueLabel: card.isKnown
                    ? 'known'
                    : !card.hasAudio
                        ? 'no audio yet'
                        : card.isNew && card.mark == CardMark.practise
                            ? 'to practise'
                            : describeDue(card.schedule, now),
                onPlay: _play,
                onChoose: (choice) => _choose(card, wasAnswered, choice),
              );
            },
          );
        },
      ),
    );
  }

  /// Cards waiting for their audio: Generate, or how it's going.
  Widget _buildAudio(BuildContext context, Deck deck) {
    final theme = Theme.of(context);
    final audio = _screens.audio;
    final making = audio.currentDeckId == deck.id;
    final n = deck.withoutAudio;
    final failed = deck.audioError != null && !deck.audioQueued;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (making) ...[
            LinearProgressIndicator(
              value: audio.clipsTotal == 0
                  ? null
                  : audio.clipsMade / audio.clipsTotal,
            ),
            const SizedBox(height: 4),
            Text('Making the audio: ${audio.clipsMade} of '
                '${audio.clipsTotal} clips'),
          ] else if (deck.audioQueued)
            const Text('Waiting for its turn to get audio…')
          else ...[
            Text(
              '$n card${n == 1 ? ' has' : 's have'} no audio yet, so '
              '${n == 1 ? 'it' : 'they'} can\'t be learned.',
            ),
            if (failed)
              Text(
                'Last time: ${deck.audioError}',
                style: TextStyle(color: theme.colorScheme.error),
              ),
            const SizedBox(height: 4),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.graphic_eq),
              label: Text(failed ? 'Try the audio again' : 'Generate audio'),
              onPressed: audio.canMakeAudio
                  ? () => _screens.generate(context, [deck])
                  : null,
            ),
            if (!audio.canMakeAudio)
              Text(
                'Add your Azure key to ai_keys.json to make the audio.',
                style: TextStyle(color: theme.colorScheme.error),
              ),
          ],
        ],
      ),
    );
  }
}

/// One row: the card's text (or file names when there's no text), a play
/// button for each side, its history strip, when it's next due, and its ⋮
/// menu. Greyed out if it's marked "I know this".
class _CardTile extends StatelessWidget {
  const _CardTile({
    required this.card,
    required this.history,
    required this.answered,
    required this.dueLabel,
    required this.onPlay,
    required this.onChoose,
  });

  final VocabCard card;

  /// The card's ratings, oldest first (empty if never graded).
  final List<int> history;

  /// Whether you've answered it in a session.
  final bool answered;

  /// When the card is next due, e.g. "new", "due now", "in 3 days".
  final String dueLabel;
  final void Function(String relativePath) onPlay;
  final void Function(_CardChoice) onChoose;

  @override
  Widget build(BuildContext context) {
    final prompt = card.promptText ?? p.basename(card.promptAudioPath);
    final answer = card.answerText ?? p.basename(card.answerAudioPath);
    final playable = card.hasAudio;
    final row = Padding(
      padding: const EdgeInsets.only(left: 12, top: 4, bottom: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Side(
                  label: prompt,
                  onPlay: playable ? () => onPlay(card.promptAudioPath) : null,
                ),
                _Side(
                  label: answer,
                  onPlay: playable ? () => onPlay(card.answerAudioPath) : null,
                  muted: true,
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (history.isNotEmpty) _HistoryStrip(history),
              const SizedBox(height: 4),
              Text(dueLabel, style: Theme.of(context).textTheme.labelSmall),
            ],
          ),
          _menu(context),
        ],
      ),
    );
    return card.isKnown ? Opacity(opacity: 0.45, child: row) : row;
  }

  Widget _menu(BuildContext context) {
    final mark = card.mark;
    PopupMenuItem<_CardChoice> item(_CardChoice choice, String label,
            {bool checked = false}) =>
        CheckedPopupMenuItem(value: choice, checked: checked, child: Text(label));
    return PopupMenuButton<_CardChoice>(
      tooltip: 'Mark or delete',
      onSelected: onChoose,
      itemBuilder: (_) => [
        if (answered) ...[
          // FSRS has your answers for it: only stop or restart drilling it.
          if (mark == CardMark.known)
            item(_CardChoice.drillAgain, 'Drill it again')
          else
            item(_CardChoice.known, 'I know this: stop drilling it'),
        ] else ...[
          item(_CardChoice.known, 'I know this', checked: mark == CardMark.known),
          item(_CardChoice.practise, 'To practise',
              checked: mark == CardMark.practise),
          item(_CardChoice.dontKnow, 'To learn', checked: mark == null),
        ],
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: _CardChoice.delete,
          child: Text('Delete card'),
        ),
      ],
    );
  }
}

/// A card's recent results as a row of thin marks, oldest on the left:
/// green for correct, red for wrong.
class _HistoryStrip extends StatelessWidget {
  const _HistoryStrip(this.ratings);

  final List<int> ratings;

  /// How many of the most recent results to show (the strip has to fit next
  /// to the card's text on a small screen).
  static const _shown = 12;

  @override
  Widget build(BuildContext context) {
    final recent = ratings.length > _shown
        ? ratings.sublist(ratings.length - _shown)
        : ratings;
    final wrong = recent.where((r) => r == Rating.again.value).length;
    return Semantics(
      // Read aloud by screen readers instead of describing each mark.
      label: '${recent.length - wrong} correct, $wrong wrong recently',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final rating in recent)
            Container(
              width: 4,
              height: 14,
              margin: const EdgeInsets.only(left: 2),
              decoration: BoxDecoration(
                color: rating == Rating.again.value
                    ? Colors.red
                    : Colors.green,
                borderRadius: BorderRadius.circular(1),
              ),
            ),
        ],
      ),
    );
  }
}

class _Side extends StatelessWidget {
  const _Side({required this.label, required this.onPlay, this.muted = false});

  final String label;

  /// Null while the card has no audio.
  final VoidCallback? onPlay;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        IconButton(
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.play_arrow),
          onPressed: onPlay,
        ),
        Expanded(
          child: Text(
            label,
            style: muted
                ? theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)
                : theme.textTheme.bodyLarge,
          ),
        ),
      ],
    );
  }
}

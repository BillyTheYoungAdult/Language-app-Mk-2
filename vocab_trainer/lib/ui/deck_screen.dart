// One deck: Review and Learn buttons with their counts, and the deck's cards
// with play buttons, last result and when each is due. Also where a deck is
// deleted.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fsrs/fsrs.dart' show Rating;
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;

import '../data/deck_library.dart';
import '../data/languages.dart';
import '../data/models.dart';
import '../data/settings.dart';
import '../scheduling/study_queues.dart';
import 'due_label.dart';
import 'start_session.dart';
import 'workload_warning.dart';

class DeckScreen extends StatefulWidget {
  const DeckScreen({
    super.key,
    required this.library,
    required this.queues,
    required this.guard,
    required this.settings,
    required this.deck,
    required this.buildButtons,
    required this.buildSession,
  });

  final DeckLibrary library;
  final StudyQueues queues;
  final WorkloadGuard guard;
  final Settings settings;
  final Deck deck;
  final WidgetBuilder buildButtons;
  final SessionBuilder buildSession;

  @override
  State<DeckScreen> createState() => _DeckScreenState();
}

/// The deck's cards, each card's review history ({card id: ratings, oldest
/// first}), how many are due for review, and how many are left to learn.
///
/// `(A, B, C, D)` is a Dart *record*: a small fixed group of values, like a
/// Python tuple, with types checked by the compiler.
typedef _DeckData = (
  List<VocabCard> cards,
  Map<int, List<int>> history,
  int due,
  int toLearn,
);

class _DeckScreenState extends State<DeckScreen> {
  late Future<_DeckData> _data = _load();

  /// Whether the home screen's Review includes this deck.
  late bool _inReviewAll = widget.deck.inReviewAll;

  Future<_DeckData> _load() async {
    final store = widget.library.store;
    final id = widget.deck.id;
    return (
      await store.cardsInDeck(id),
      await store.reviewHistory(id),
      await widget.queues.dueCount(deckId: id),
      await widget.queues.newCount(id),
    );
  }

  Future<void> _setInReviewAll(bool value) async {
    setState(() => _inReviewAll = value);
    await widget.library.store.setDeckInReviewAll(widget.deck.id, value);
  }

  /// A simple player just for previewing. The session player plays through
  /// audio_service instead, so it keeps going when locked.
  final _player = AudioPlayer();

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Future<void> _play(String relativePath) async {
    try {
      await _player.setFilePath(widget.library.audioFile(relativePath).path);
      unawaited(_player.play());
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Couldn\'t play: $e')));
    }
  }

  Future<void> _start(SessionPlan plan) async {
    await _player.stop(); // Don't let a preview overlap the session.
    if (!mounted) return;
    await startSession(
      context,
      plan: plan,
      queues: widget.queues,
      guard: widget.guard,
      settings: widget.settings,
      buildButtons: widget.buildButtons,
      buildSession: widget.buildSession,
    );
    // Reload to show the session's grades. Braces, not `=>` (see NOTES.md).
    if (mounted) {
      setState(() {
        _data = _load();
      });
    }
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
    await widget.library.deleteDeck(widget.deck.id);
    if (mounted) Navigator.of(context).pop();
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
          // Unpack the record, like `a, b, c, d = values` in Python.
          final (cards, history, due, toLearn) = data;
          final deck = widget.deck;
          final now = DateTime.now();
          return ListView.separated(
            // One extra item at the top: the Review and Learn buttons, and
            // the "Include in Review" switch.
            itemCount: cards.length + 1,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) => i == 0
                ? Column(
                    children: [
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
                  )
                : _CardTile(
                    card: cards[i - 1],
                    history: history[cards[i - 1].id] ?? const [],
                    dueLabel: describeDue(cards[i - 1].schedule, now),
                    onPlay: _play,
                  ),
          );
        },
      ),
    );
  }
}

/// One row: the card's text (or file names when there's no text), a play
/// button for each side, its history strip and when it's next due.
class _CardTile extends StatelessWidget {
  const _CardTile({
    required this.card,
    required this.history,
    required this.dueLabel,
    required this.onPlay,
  });

  final VocabCard card;

  /// The card's ratings, oldest first (empty if never graded).
  final List<int> history;

  /// When the card is next due, e.g. "new", "due now", "in 3 days".
  final String dueLabel;
  final void Function(String relativePath) onPlay;

  @override
  Widget build(BuildContext context) {
    final prompt = card.promptText ?? p.basename(card.promptAudioPath);
    final answer = card.answerText ?? p.basename(card.answerAudioPath);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Side(
                    label: prompt, onPlay: () => onPlay(card.promptAudioPath)),
                _Side(
                  label: answer,
                  onPlay: () => onPlay(card.answerAudioPath),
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
        ],
      ),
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
  final VoidCallback onPlay;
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

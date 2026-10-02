// One deck: a Review button with today's counts, and the deck's cards with
// play buttons, last result and when each is due. Also where a deck is
// deleted.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fsrs/fsrs.dart' show Rating;
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;

import '../data/deck_library.dart';
import '../data/models.dart';
import '../scheduling/daily_queue.dart';
import 'due_label.dart';

/// Builds the session screen for a queue of cards. [title] is the deck's
/// name or "All decks". Passed down from main.dart, so the deck screens
/// don't need to know about the audio handler or settings.
typedef SessionBuilder = Widget Function(String title, List<VocabCard> cards);

class DeckScreen extends StatefulWidget {
  const DeckScreen({
    super.key,
    required this.library,
    required this.queues,
    required this.deck,
    required this.buildSession,
  });

  final DeckLibrary library;
  final DailyQueueBuilder queues;
  final Deck deck;
  final SessionBuilder buildSession;

  @override
  State<DeckScreen> createState() => _DeckScreenState();
}

/// The deck's cards, each card's latest rating ({card id: rating}), and
/// today's counts.
///
/// `(A, B, C)` is a Dart *record*: a small fixed group of values, like a
/// Python tuple, with types checked by the compiler.
typedef _DeckData = (
  List<VocabCard> cards,
  Map<int, int> lastRatings,
  QueueSummary today,
);

class _DeckScreenState extends State<DeckScreen> {
  late Future<_DeckData> _data = _load();

  Future<_DeckData> _load() async {
    final store = widget.library.store;
    final id = widget.deck.id;
    return (
      await store.cardsInDeck(id),
      await store.lastRatings(id),
      await widget.queues.summary(deckId: id),
    );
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

  Future<void> _startSession() async {
    await _player.stop(); // Don't let a preview overlap the session.
    final queue = await widget.queues.build(deckId: widget.deck.id);
    if (!mounted || queue.isEmpty) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => widget.buildSession(widget.deck.name, queue),
    ));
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
          // Unpack the record, like `a, b, c = triple` in Python.
          final (cards, lastRatings, today) = data;
          final now = DateTime.now();
          return ListView.separated(
            // One extra item at the top: the Review button.
            itemCount: cards.length + 1,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) => i == 0
                ? Padding(
                    padding: const EdgeInsets.all(12),
                    child: FilledButton.icon(
                      icon: const Icon(Icons.play_circle_outline),
                      label: Text(today.total == 0
                          ? 'Nothing to review right now'
                          : 'Review · Due ${today.due} · New ${today.newCards}'),
                      onPressed: today.total == 0 ? null : _startSession,
                    ),
                  )
                : _CardTile(
                    card: cards[i - 1],
                    lastRating: lastRatings[cards[i - 1].id],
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
/// button for each side, and the card's last result (✓ or ✗) if it has one.
class _CardTile extends StatelessWidget {
  const _CardTile({
    required this.card,
    required this.lastRating,
    required this.dueLabel,
    required this.onPlay,
  });

  final VocabCard card;

  /// The FSRS rating number of the latest review (1 = again/wrong), or null
  /// if the card has never been graded.
  final int? lastRating;

  /// When the card is next due, e.g. "new", "due now", "in 3 days".
  final String dueLabel;
  final void Function(String relativePath) onPlay;

  @override
  Widget build(BuildContext context) {
    final prompt = card.promptText ?? p.basename(card.promptAudioPath);
    final answer = card.answerText ?? p.basename(card.answerAudioPath);
    final rating = lastRating;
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
              if (rating != null)
                rating == Rating.again.value
                    ? const Icon(Icons.close, color: Colors.red)
                    : const Icon(Icons.check, color: Colors.green),
              Text(dueLabel, style: Theme.of(context).textTheme.labelSmall),
            ],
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

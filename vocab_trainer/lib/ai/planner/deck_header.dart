// The planner's part of a deck's screen (for a deck it planned): the deck's
// topic and instructions, what writing it cost, how it's going, and Edit
// deck (word count and instructions) and Rewrite this deck. Rewriting keeps
// the words you've learned and replaces the rest.

import 'package:flutter/material.dart';

import 'course_writer.dart';
import 'estimates.dart';
import 'planner_store.dart';

/// What Edit deck came back with.
typedef _DeckEdit = ({int? words, String instructions, bool rewrite});

/// "Edit deck": the word count and Claude's instructions. It owns its text
/// controllers, so they last until it has finished closing.
class _EditDeckDialog extends StatefulWidget {
  const _EditDeckDialog({required this.deck});

  final CourseDeck deck;

  @override
  State<_EditDeckDialog> createState() => _EditDeckDialogState();
}

class _EditDeckDialogState extends State<_EditDeckDialog> {
  late final _count = TextEditingController(text: '${widget.deck.targetWords}');
  late final _instructions = TextEditingController(
    text: widget.deck.instructions,
  );

  @override
  void dispose() {
    _count.dispose();
    _instructions.dispose();
    super.dispose();
  }

  void _done({required bool rewrite}) => Navigator.of(context).pop<_DeckEdit>((
    words: int.tryParse(_count.text.trim()),
    instructions: _instructions.text.trim(),
    rewrite: rewrite,
  ));

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Edit deck'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _count,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'About how many words',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _instructions,
            minLines: 3,
            maxLines: 8,
            decoration: const InputDecoration(
              labelText: 'Instructions for Claude',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
    ),
    actionsOverflowDirection: VerticalDirection.down,
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: () => _done(rewrite: false),
        child: const Text('Save'),
      ),
      TextButton(
        onPressed: () => _done(rewrite: true),
        child: const Text('Save and rewrite'),
      ),
    ],
  );
}

class PlannerDeckHeader extends StatefulWidget {
  const PlannerDeckHeader({
    super.key,
    required this.planner,
    required this.writer,
    required this.deckId,
  });

  final PlannerStore planner;
  final CourseWriter writer;

  /// The real deck.
  final int deckId;

  @override
  State<PlannerDeckHeader> createState() => _PlannerDeckHeaderState();
}

class _PlannerDeckHeaderState extends State<PlannerDeckHeader> {
  CourseDeck? _deck;
  PlannedCourse? _course;

  @override
  void initState() {
    super.initState();
    widget.writer.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    widget.writer.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final deck = await widget.planner.deckFor(widget.deckId);
    final course = deck == null
        ? null
        : await widget.planner.course(deck.courseId);
    if (!mounted) return;
    setState(() {
      _deck = deck;
      _course = course;
    });
  }

  Future<void> _rewrite() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rewrite this deck?'),
        content: const Text(
          'Claude writes new words for it. Words you\'ve learned (answered, '
          'or marked "I know this") stay; the others are replaced, along '
          'with their audio.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Rewrite'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    await widget.writer.rewrite(_course!, _deck!);
  }

  Future<void> _edit() async {
    final deck = _deck!;
    final edit = await showDialog<_DeckEdit>(
      context: context,
      builder: (_) => _EditDeckDialog(deck: deck),
    );
    if (edit == null || !mounted) return;
    await widget.planner.updateDeck(
      deck.id,
      targetWords: (edit.words ?? deck.targetWords).clamp(1, 500),
      instructions: edit.instructions.isEmpty
          ? deck.instructions
          : edit.instructions,
    );
    await _load();
    if (edit.rewrite && _course != null && _deck != null) {
      await widget.writer.rewrite(_course!, _deck!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final deck = _deck;
    if (deck == null || _course == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final writer = widget.writer;
    final busy = writer.running;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(deck.topic, style: theme.textTheme.titleSmall),
          Text(
            [
              'About ${deck.targetWords} planned',
              if (deck.duplicatesRemoved > 0)
                '${deck.duplicatesRemoved} already in your collection, left '
                    'out',
              if (deck.model != null) 'writing it cost ${formatDollars(deck.cost)}',
            ].join(' · '),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          Text(deck.instructions),
          const SizedBox(height: 8),
          ...switch (deck.status) {
            DeckStatus.writing => [
              const LinearProgressIndicator(),
              const SizedBox(height: 4),
              const Text('Claude is writing this deck…'),
            ],
            DeckStatus.planned => [
              const Text('Waiting for Claude to write its words.'),
            ],
            DeckStatus.failed => [
              Text(
                'Couldn\'t write it: ${deck.error ?? 'unknown error'}',
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
            DeckStatus.remark => [
              const Text('Waiting for Claude to re-choose its words to practise.'),
            ],
            DeckStatus.written => const <Widget>[],
          },
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: busy ? null : _edit,
                  child: const Text('Edit deck'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton(
                  onPressed: busy || !writer.canWrite ? null : _rewrite,
                  child: Text(
                    deck.status == DeckStatus.failed
                        ? 'Try again'
                        : 'Rewrite this deck',
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// The "Course planner" tab (stage 1 of COURSE_PLANNER.md): a chat with
// Claude about your goal, then "Create overview". Once there's an overview it
// fills the screen and the chat drops into a panel at the bottom (tap its
// bar, or the chevron, to show or hide it). The overview shows the decks and
// an estimate of cost and time, with Keep chatting, Regenerate and Accept.
//
// The flow, per button:
//   Send             your message → saved → PlannerClient.chat (the whole
//                    conversation) → Claude's reply saved exactly as received
//   Create overview  the overview request → saved → PlannerClient.overview →
//                    reply saved, overview saved with the course
//   Accept           the course is marked accepted and its decks listed;
//                    then the course writer writes each deck's words (stage
//                    2), first to last, and the screen shows the course: a
//                    description bubble and the decks (tap one to see it)
//   Generate (all)   the decks' audio is made in the background (stage 3);
//                    Add to Home screen puts the course on Home
// If Claude can't answer, your message is taken back off the end of the
// chat and put back in the box, so nothing half-done is kept.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/deck_library.dart';
import '../../data/languages.dart';
import '../ai_keys.dart';
import '../claude_api.dart';
import 'course_audio.dart';
import 'course_deck_screen.dart';
import 'course_overview.dart';
import 'course_writer.dart';
import 'effort.dart';
import 'estimates.dart';
import 'planner_client.dart';
import 'planner_store.dart';

class PlannerScreen extends StatefulWidget {
  const PlannerScreen({
    super.key,
    required this.store,
    required this.client,
    required this.writer,
    required this.audio,
    required this.library,
    this.onHomeChanged,
  });

  final PlannerStore store;

  /// Null without a Claude key (the screen says so).
  final PlannerClient? client;

  /// Writes an accepted course's decks.
  final CourseWriter writer;

  /// Makes their audio.
  final CourseAudio audio;

  /// Tells Home it needs to reload (a course was added to it).
  final VoidCallback? onHomeChanged;

  /// For counting the words you already have in the course's language.
  final DeckLibrary library;

  @override
  State<PlannerScreen> createState() => _PlannerScreenState();
}

class _PlannerScreenState extends State<PlannerScreen> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();

  bool _loading = true;
  Course? _course;
  List<PlannerMessage> _messages = [];

  /// The effort level for a course not started yet.
  EffortLevel _effort = EffortLevel.balanced;

  /// Waiting for Claude.
  bool _busy = false;
  String? _error;

  /// Whether the chat panel under the overview is open.
  bool _chatOpen = false;

  /// Cards you already have in the course's language (for the estimate).
  int _knownWords = 0;

  /// An accepted course's decks, as the writer gets on with them.
  List<CourseDeck> _decks = [];

  CourseOverview? get _overview => _course?.overview;
  EffortLevel get _currentEffort => _course?.effort ?? _effort;
  bool get _hasReply => _messages.any((m) => m.role == 'assistant');
  bool get _accepted => _course?.status == CourseStatus.accepted;

  @override
  void initState() {
    super.initState();
    widget.writer.addListener(_loadDecks);
    widget.audio.addListener(_loadDecks);
    _load();
  }

  @override
  void dispose() {
    widget.writer.removeListener(_loadDecks);
    widget.audio.removeListener(_loadDecks);
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final course = await widget.store.latestCourse();
    final messages = course == null
        ? <PlannerMessage>[]
        : await widget.store.messages(course.id);
    final known = await _wordsIn(course?.overview);
    if (!mounted) return;
    setState(() {
      _course = course;
      _messages = messages;
      _knownWords = known;
      _loading = false;
    });
    await _loadDecks();
    // Carry on writing any decks left waiting when the app was closed.
    if (course != null && _accepted) unawaited(widget.writer.writeAll(course));
    // And any audio left waiting.
    unawaited(widget.audio.resume());
  }

  Future<void> _loadDecks() async {
    final course = _course;
    final decks = course == null || course.status != CourseStatus.accepted
        ? <CourseDeck>[]
        : await widget.store.courseDecks(course.id);
    if (mounted) setState(() => _decks = decks);
  }

  /// Cards already in the app in [overview]'s language.
  Future<int> _wordsIn(CourseOverview? overview) async {
    if (overview == null) return 0;
    final base = baseLanguage(overview.languageCode);
    final decks = await widget.library.store.decks();
    return decks
        .where((d) => baseLanguage(d.languageCode) == base)
        .fold<int>(0, (sum, d) => sum + d.cardCount);
  }

  /// Reloads the course after it changed in the store.
  Future<void> _reloadCourse() async {
    final course = await widget.store.latestCourse();
    final known = await _wordsIn(course?.overview);
    if (!mounted) return;
    setState(() {
      _course = course;
      _knownWords = known;
    });
  }

  Future<Course> _ensureCourse() async =>
      _course ??= await widget.store.startCourse(
        effort: _effort,
        systemPrompt: PlannerClient.systemPrompt(DateTime.now()),
      );

  Future<void> _send() async {
    final text = _input.text.trim();
    final client = widget.client;
    if (text.isEmpty || _busy || client == null) return;
    final course = await _ensureCourse();
    final mine = await widget.store.addMessage(
      courseId: course.id,
      role: 'user',
      kind: MessageKind.chat,
      content: text,
      text: text,
    );
    setState(() {
      _messages = [..._messages, mine];
      _input.clear();
      _busy = true;
      _error = null;
    });
    try {
      final reply = await client.chat(course: course, history: _messages);
      final theirs = await _save(reply, MessageKind.chat, reply.text);
      if (mounted) setState(() => _messages = [..._messages, theirs]);
    } on AiException catch (e) {
      await _takeBack(mine, putBack: text, error: e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// "Create overview" and "Regenerate". If you've chatted since the last
  /// overview, it asks for one that takes that into account; otherwise for
  /// a different version.
  Future<void> _createOverview() async {
    final client = widget.client;
    if (_busy || client == null) return;
    final course = await _ensureCourse();
    final lastOverview = _messages.lastIndexWhere(
      (m) => m.kind == MessageKind.overview,
    );
    final chattedSince = _messages
        .skip(lastOverview + 1)
        .any((m) => m.kind == MessageKind.chat);
    final fresh = lastOverview < 0 || chattedSince;
    final request = await widget.store.addMessage(
      courseId: course.id,
      role: 'user',
      kind: MessageKind.overviewRequest,
      content: fresh
          ? PlannerClient.overviewRequest
          : PlannerClient.differentOverviewRequest,
      text: fresh
          ? 'You asked for the course overview.'
          : 'You asked for a different version.',
    );
    setState(() {
      _messages = [..._messages, request];
      _busy = true;
      _error = null;
    });
    try {
      final (reply, overview) = await client.overview(
        course: course,
        history: _messages,
      );
      final theirs = await _save(
        reply,
        MessageKind.overview,
        'Claude wrote the overview: ${overview.title}',
      );
      await widget.store.saveOverview(course.id, overview);
      if (!mounted) return;
      setState(() {
        _messages = [..._messages, theirs];
        _chatOpen = false;
      });
      await _reloadCourse();
    } on AiException catch (e) {
      await _takeBack(request, error: e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Saves Claude's reply exactly as received.
  Future<PlannerMessage> _save(
    ClaudeReply reply,
    MessageKind kind,
    String text,
  ) => widget.store.addMessage(
    courseId: _course!.id,
    role: 'assistant',
    kind: kind,
    content: reply.content,
    text: text,
    model: ClaudeModel.byId(reply.model),
    usage: reply.usage,
  );

  /// Claude couldn't answer: take your turn back off the end of the chat
  /// (and your words back into the box), and say why.
  Future<void> _takeBack(
    PlannerMessage mine, {
    String? putBack,
    required String error,
  }) async {
    await widget.store.removeUnanswered(mine);
    if (!mounted) return;
    setState(() {
      _messages = [
        for (final m in _messages)
          if (m.id != mine.id) m,
      ];
      if (putBack != null) _input.text = putBack;
      _error = error;
    });
  }

  Future<void> _accept() async {
    await widget.store.accept(_course!.id, _course!.overview!);
    await _reloadCourse();
    await _loadDecks();
    if (!mounted) return;
    // Write every deck's words, first to last, in the background.
    unawaited(widget.writer.writeAll(_course!));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Course accepted. Claude is writing each deck\'s words now; tap a '
          'deck to see it.',
        ),
      ),
    );
  }

  /// Opens a deck; reloads when you come back (you may have dropped words
  /// or edited it).
  Future<void> _openDeck(CourseDeck deck) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CourseDeckScreen(
          store: widget.store,
          writer: widget.writer,
          audio: widget.audio,
          course: _course!,
          deckId: deck.id,
        ),
      ),
    );
    await _loadDecks();
  }

  /// "Generate all": asks first, with what it'll take.
  Future<void> _generateAll() async {
    final decks = [
      for (final d in _decks)
        if (d.canMakeAudio) d,
    ];
    if (decks.isEmpty) return;
    final cards = decks.fold<int>(0, (sum, d) => sum + d.wordCount);
    final (:minutes, :share) = audioEstimate(cards);
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Make the audio for every deck?'),
        content: Text(
          '${decks.length} deck${decks.length == 1 ? '' : 's'}, $cards '
          'cards: about $minutes minute${minutes == 1 ? '' : 's'} on '
          'Azure\'s free tier. Free (about ${(share * 100).ceil()}% of its '
          'monthly allowance).\n\n'
          'It carries on with the screen off (a notification shows while it '
          'works), and each deck appears in the course as it\'s finished. '
          'You can stop at any time.',
        ),
        actionsOverflowDirection: VerticalDirection.down,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Not now'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Make the audio'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    unawaited(widget.audio.generate(decks));
  }

  Future<void> _addToHome() async {
    await widget.store.putOnHome(_course!.id);
    await _reloadCourse();
    widget.onHomeChanged?.call();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Added to your Home screen. Its decks appear there as their audio '
          'is made.',
        ),
      ),
    );
  }

  void _keepChatting() {
    setState(() => _chatOpen = true);
    _inputFocus.requestFocus();
  }

  Future<void> _setEffort(EffortLevel effort) async {
    setState(() => _effort = effort);
    final course = _course;
    if (course == null) return;
    await widget.store.setEffort(course.id, effort);
    await _reloadCourse();
  }

  Future<void> _newCourse() async {
    if (_course != null) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Start a new course?'),
          content: const Text(
            'This course is kept, but the planner will show the new one.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Start a new course'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
    }
    setState(() {
      _course = null;
      _messages = [];
      _decks = [];
      _error = null;
      _knownWords = 0;
      _input.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final overview = _overview;
    return Scaffold(
      appBar: AppBar(
        title: Text(overview?.title ?? 'Course planner'),
        actions: [
          PopupMenuButton<EffortLevel>(
            icon: const Icon(Icons.speed),
            tooltip: 'Effort: ${_currentEffort.label}',
            onSelected: _setEffort,
            itemBuilder: (_) => [
              for (final effort in EffortLevel.values)
                CheckedPopupMenuItem(
                  value: effort,
                  checked: effort == _currentEffort,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(effort.label),
                    subtitle: Text(effort.description),
                  ),
                ),
            ],
          ),
          PopupMenuButton<void>(
            itemBuilder: (_) => [
              PopupMenuItem(
                onTap: _newCourse,
                child: const Text('Start a new course'),
              ),
            ],
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : overview == null
          ? _buildChat(context)
          : Column(
              children: [
                Expanded(
                  child: _accepted
                      ? _buildCourse(context, overview)
                      : _buildOverview(context, overview),
                ),
                _buildChatPanel(context),
              ],
            ),
    );
  }

  /// The chat panel under the overview: a bar that opens and closes it.
  Widget _buildChatPanel(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    return Material(
      elevation: 8,
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => setState(() => _chatOpen = !_chatOpen),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  const Icon(Icons.forum_outlined, size: 20),
                  const SizedBox(width: 8),
                  const Expanded(child: Text('Chat with Claude')),
                  Icon(_chatOpen ? Icons.expand_more : Icons.expand_less),
                ],
              ),
            ),
          ),
          if (_chatOpen)
            SizedBox(height: height * 0.45, child: _buildChat(context)),
        ],
      ),
    );
  }

  Widget _buildChat(BuildContext context) {
    final theme = Theme.of(context);
    final noKey = widget.client == null;
    return Column(
      children: [
        Expanded(
          child: _messages.isEmpty
              ? _buildIntro(context)
              // Newest at the bottom, scrolled there by default.
              : ListView(
                  reverse: true,
                  padding: const EdgeInsets.all(12),
                  children: [
                    for (final m in _messages.reversed)
                      _buildMessage(context, m),
                  ],
                ),
        ),
        if (_busy) ...[
          const LinearProgressIndicator(),
          Padding(
            padding: const EdgeInsets.all(4),
            child: Text(
              'Claude is thinking…',
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: Text(
              _error!,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (_overview == null && _hasReply)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.auto_awesome),
                label: const Text('Create overview'),
                onPressed: _busy || noKey ? null : _createOverview,
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  focusNode: _inputFocus,
                  enabled: !noKey,
                  minLines: 1,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    hintText: 'Your goal, timeframe and pace…',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              IconButton.filled(
                tooltip: 'Send',
                icon: const Icon(Icons.send),
                onPressed: _busy || noKey ? null : _send,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildIntro(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Plan a course with Claude', style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text(
          'Start by telling Claude:\n'
          '• what you want to learn, and why\n'
          '• by when\n'
          '• how much you can do, e.g. 10 new words a day, or 15 three '
          'times a week\n'
          '• if you already know some of the language, how much\n\n'
          'Chat for as long as you like. When you\'re happy, press Create '
          'overview to see the course: its decks, and what it would cost to '
          'make.',
        ),
        const SizedBox(height: 12),
        Text(
          'Effort: ${_currentEffort.label} (${_currentEffort.description}). '
          'Change it with the speed icon at the top.',
          style: theme.textTheme.bodySmall,
        ),
        if (widget.client == null) ...[
          const SizedBox(height: 12),
          Text(
            'Add your Claude key to ai_keys.json first (see NOTES.md, "AI: '
            'accounts and keys").',
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ],
      ],
    );
  }

  Widget _buildMessage(BuildContext context, PlannerMessage m) {
    final colors = Theme.of(context).colorScheme;
    // Overview requests and overviews show as a small note, not a bubble
    // (the overview itself is above the chat).
    if (m.kind != MessageKind.chat) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(
          m.text,
          textAlign: TextAlign.center,
          style: TextStyle(color: colors.outline, fontSize: 12),
        ),
      );
    }
    final mine = m.role == 'user';
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.85,
        ),
        decoration: BoxDecoration(
          color: mine
              ? colors.primaryContainer
              : colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(m.text),
      ),
    );
  }

  Widget _buildOverview(BuildContext context, CourseOverview overview) {
    final theme = Theme.of(context);
    final course = _course!;
    final estimate = CourseEstimate.of(
      overview: overview,
      effort: course.effort,
      planningSoFar: _messages.fold(0, (sum, m) => sum + m.cost),
      knownWords: _knownWords,
    );
    return ListView(
      // Its own key, so it doesn't inherit another list's scroll position.
      key: const ValueKey('overview'),
      padding: const EdgeInsets.all(16),
      children: [
        Text(overview.title, style: theme.textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(
          [
            overview.languageName,
            overview.timeframe,
            overview.pace,
          ].where((s) => s.isNotEmpty).join(' · '),
          style: theme.textTheme.bodyMedium,
        ),
        Text(
          'About ${overview.totalWords} words in all; the decks plan '
          '${overview.plannedWords}.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(overview.description),
          ),
        ),
        const SizedBox(height: 12),
        Text('Decks', style: theme.textTheme.titleMedium),
        for (final (i, deck) in overview.decks.indexed)
          _buildDeck(context, i, deck, estimate.decks[i]),
        const SizedBox(height: 12),
        _buildEstimate(context, estimate, course.effort),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy ? null : _accept,
          child: const Text('Accept'),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _busy || widget.client == null
                    ? null
                    : _createOverview,
                child: const Text('Regenerate'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextButton(
                onPressed: _keepChatting,
                child: const Text('Keep chatting'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// An accepted course: its description (tap to expand), how the writing
  /// and the audio are going, Generate all and Add to Home screen, and its
  /// decks (tap one to see its words).
  Widget _buildCourse(BuildContext context, CourseOverview overview) {
    final theme = Theme.of(context);
    final course = _course!;
    final writer = widget.writer;
    final audio = widget.audio;
    final done = _decks.where((d) => d.status.hasWords).length;
    final ready = _decks.where((d) => d.status == DeckStatus.ready).length;
    final words = _decks.fold<int>(0, (sum, d) => sum + d.wordCount);
    final cost = _decks.fold<double>(0, (sum, d) => sum + d.cost);
    final canGenerate = _decks.any((d) => d.canMakeAudio);
    return ListView(
      // Its own key, so it starts at the top (not where the overview was
      // scrolled to when you pressed Accept).
      key: const ValueKey('course'),
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: ExpansionTile(
            title: Text(overview.title),
            subtitle: Text(
              [
                overview.languageName,
                overview.timeframe,
                overview.pace,
              ].where((s) => s.isNotEmpty).join(' · '),
            ),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [Text(overview.description)],
          ),
        ),
        const SizedBox(height: 12),
        if (writer.running) ...[
          Text(
            'Claude is writing the words: $done of ${_decks.length} decks '
            'done',
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: _decks.isEmpty ? null : done / _decks.length,
          ),
        ] else
          Text(
            '$words words in ${_decks.length} decks · $ready with audio',
            style: theme.textTheme.titleSmall,
          ),
        Text(
          'Writing the words cost ${formatDollars(cost)}; the audio is free.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        if (audio.running)
          FilledButton.tonalIcon(
            icon: const Icon(Icons.stop),
            label: const Text('Stop generating'),
            onPressed: audio.stop,
          )
        else
          FilledButton.icon(
            icon: const Icon(Icons.graphic_eq),
            label: const Text('Generate all'),
            onPressed: canGenerate && audio.canMakeAudio && !writer.running
                ? _generateAll
                : null,
          ),
        if (!audio.canMakeAudio)
          Text(
            'Add your Azure key to ai_keys.json to make the audio.',
            style: TextStyle(color: theme.colorScheme.error),
          ),
        const SizedBox(height: 8),
        if (course.onHome)
          Row(
            children: [
              Icon(Icons.check_circle, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              const Expanded(child: Text('On your Home screen')),
            ],
          )
        else
          OutlinedButton.icon(
            icon: const Icon(Icons.home),
            label: const Text('Add to Home screen'),
            onPressed: _addToHome,
          ),
        const SizedBox(height: 8),
        for (final deck in _decks) _buildCourseDeck(context, deck),
      ],
    );
  }

  Widget _buildCourseDeck(BuildContext context, CourseDeck deck) {
    final theme = Theme.of(context);
    final audio = widget.audio;
    final words = '${deck.wordCount} word${deck.wordCount == 1 ? '' : 's'}';
    final making = deck.id == audio.currentDeckId;
    final status = switch (deck.status) {
      DeckStatus.planned => 'Waiting for its words',
      DeckStatus.writing => 'Writing…',
      DeckStatus.written => words,
      DeckStatus.failed => 'Couldn\'t write it',
      DeckStatus.audioQueued => '$words · waiting for audio',
      DeckStatus.makingAudio =>
        making
            ? '$words · making audio: ${audio.clipsMade} of ${audio.clipsTotal}'
            : '$words · making audio',
      DeckStatus.ready => '$words · ready',
      DeckStatus.audioFailed => '$words · audio failed',
    };
    final failed =
        deck.status == DeckStatus.failed ||
        deck.status == DeckStatus.audioFailed;
    final busy = switch (deck.status) {
      DeckStatus.writing || DeckStatus.makingAudio => true,
      _ => false,
    };
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        title: Text('${deck.position + 1}. ${deck.title}'),
        subtitle: Text(
          status,
          style: failed ? TextStyle(color: theme.colorScheme.error) : null,
        ),
        trailing: busy
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : switch (deck.status) {
                DeckStatus.failed => TextButton(
                  onPressed: widget.writer.running
                      ? null
                      : () => widget.writer.rewrite(_course!, deck),
                  child: const Text('Retry'),
                ),
                DeckStatus.written || DeckStatus.audioFailed => TextButton(
                  onPressed: audio.canMakeAudio && deck.canMakeAudio
                      ? () => audio.generate([deck])
                      : null,
                  child: Text(
                    deck.status == DeckStatus.written ? 'Generate' : 'Retry',
                  ),
                ),
                DeckStatus.ready => Icon(
                  Icons.check_circle,
                  color: theme.colorScheme.primary,
                ),
                _ => const Icon(Icons.chevron_right),
              },
        onTap: () => _openDeck(deck),
      ),
    );
  }

  Widget _buildDeck(
    BuildContext context,
    int index,
    PlannedDeck deck,
    DeckEstimate estimate,
  ) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${index + 1}. ${deck.title}',
              style: theme.textTheme.titleSmall,
            ),
            Text(
              '~${deck.targetWords} words · ${deck.mix}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            Text(deck.instructions),
          ],
        ),
      ),
    );
  }

  Widget _buildEstimate(
    BuildContext context,
    CourseEstimate estimate,
    EffortLevel effort,
  ) {
    final theme = Theme.of(context);
    final share = (estimate.audioShareOfFreeTier * 100).ceil();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Cost and time', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text('Planning so far: ${formatDollars(estimate.planningSoFar)}'),
            Text(
              'Writing every deck\'s words (${effort.label}): about '
              '${formatDollarRange(estimate.wordsLow, estimate.wordsHigh)}, '
              'a few seconds a deck',
            ),
            Text(
              'Audio: about ${estimate.audioMinutes} minutes to make on '
              'Azure\'s free tier, free (about $share% of its monthly '
              'allowance)',
            ),
            if (estimate.decks.length > 4)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Per deck'),
                children: [
                  for (final (i, deck) in _overview!.decks.indexed)
                    Row(
                      children: [
                        Expanded(child: Text(deck.title)),
                        Text(
                          formatDollarRange(
                            estimate.decks[i].low,
                            estimate.decks[i].high,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            const SizedBox(height: 4),
            Text(
              'Estimates. Claude is billed in US dollars.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

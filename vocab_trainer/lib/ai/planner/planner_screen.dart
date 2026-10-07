// The "Course planner" tab: a chat with Claude about your goal, then "Create
// overview". Once there's an overview it fills the screen and the chat drops
// into a panel at the bottom (tap its bar to show or hide it). The overview
// shows the course's description (for you) and brief (for Claude), both
// editable, its decks, and an estimate of cost and time, with Keep
// chatting, Regenerate and Accept.
//
// The title is a list of the courses in the planner: being planned,
// accepted but not on Home yet, or being edited ("Edit course" on Home).
//
// The flow, per button:
//   Send             your message → saved → PlannerClient.chat (the whole
//                    conversation) → Claude's reply saved exactly as received
//   Create overview  the overview request → saved → PlannerClient.overview →
//                    reply saved, overview saved with the course
//   Accept           a real course with a deck for each planned one; Claude
//                    writes their words in the background, and the screen
//                    shows the course like Home does (Generate, tap a deck)
//   Add to Home      the course goes on Home and leaves the planner
//   Editing          (from Home) the app's progress report is in the chat,
//                    sent with your next message; "Update overview" writes a
//                    revised plan; "Accept changes" applies it, and the
//                    course goes back to just Home
// If Claude can't answer, your message is taken back off the end of the
// chat and put back in the box, so nothing half-done is kept.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../add_ons/add_on.dart';
import '../../data/card_store.dart';
import '../../data/languages.dart';
import '../../ui/course_look.dart' show shortDate;
import '../../ui/text_dialog.dart';
import '../ai_keys.dart';
import '../claude_api.dart';
import 'course_overview.dart';
import 'course_writer.dart';
import 'effort.dart';
import 'estimates.dart';
import 'plan_actions.dart';
import 'planner_client.dart';
import 'planner_store.dart';

/// The ⓘ texts for the two halves of an overview.
const descriptionInfo =
    'A short summary of the course, for you: it shows on the course\'s '
    'screen. It stays on your phone; Claude doesn\'t use it.';
const briefInfo =
    'The instructions Claude follows when it writes each deck\'s words: your '
    'level, the variety of the language, how formal, what to include or '
    'avoid. It\'s sent to Anthropic (Claude\'s maker) each time a deck is '
    'written; nobody else sees it. You can change it until you accept the '
    'overview; after that, Edit course is how it changes.';

class PlannerScreen extends StatefulWidget {
  const PlannerScreen({
    super.key,
    required this.store,
    required this.client,
    required this.writer,
    required this.actions,
    required this.cards,
    required this.ui,
    required this.select,
  });

  final PlannerStore store;

  /// Null without a Claude key (the screen says so).
  final PlannerClient? client;

  /// Writes an accepted course's decks.
  final CourseWriter writer;
  final PlanActions actions;

  /// The core app's cards (for counting the words you already have) and
  /// settings table (for remembering which course was open).
  final CardStore cards;

  /// The core app's screens: a course's decks, a deck.
  final CoreUi ui;

  /// Set by "Edit course" on Home: the planner's course to show.
  final ValueNotifier<int?> select;

  @override
  State<PlannerScreen> createState() => _PlannerScreenState();
}

class _PlannerScreenState extends State<PlannerScreen> {
  static const _openKey = 'ai_planner_course';

  final _input = TextEditingController();
  final _inputFocus = FocusNode();

  bool _loading = true;

  /// The courses in the planner, with their titles, for the title's list.
  List<(PlannedCourse, String)> _list = [];

  /// The course shown, or null for a new one (not started yet).
  PlannedCourse? _course;
  String _title = 'New course';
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

  /// An accepted course's planned decks, as the writer gets on with them.
  List<CourseDeck> _decks = [];

  /// While editing: the real course's decks, and which you've started (to
  /// show what a revised plan keeps, rewrites and drops).
  Map<int, (String name, bool started)> _realDecks = {};

  PlanActions get _actions => widget.actions;
  EffortLevel get _currentEffort => _course?.effort ?? _effort;
  bool get _hasReply => _messages.any((m) => m.role == 'assistant');
  PlanStatus? get _status => _course?.status;

  @override
  void initState() {
    super.initState();
    widget.writer.addListener(_loadDecks);
    widget.select.addListener(_onSelect);
    _load(select: widget.select.value);
  }

  @override
  void dispose() {
    widget.writer.removeListener(_loadDecks);
    widget.select.removeListener(_onSelect);
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _onSelect() {
    final id = widget.select.value;
    if (id != null) _load(select: id);
  }

  /// Loads the planner's courses and opens one: [select] if given, else the
  /// one open last time, else the newest; or a new one if there are none.
  Future<void> _load({int? select}) async {
    final courses = await widget.store.plannerCourses();
    final list = [
      for (final c in courses) (c, await _actions.titleOf(c)),
    ];
    final last = int.tryParse(await widget.cards.getSetting(_openKey) ?? '');
    PlannedCourse? pick(int? id) =>
        list.where((e) => e.$1.id == id).firstOrNull?.$1;
    final course = pick(select) ?? pick(last) ?? list.firstOrNull?.$1;
    if (!mounted) return;
    setState(() => _list = list);
    await _open(course);
  }

  /// Shows [course] (null: a new one).
  Future<void> _open(PlannedCourse? course) async {
    final messages = course == null
        ? <PlannerMessage>[]
        : await widget.store.messages(course.id);
    final overview = course?.draft ?? course?.overview;
    final known = await _wordsIn(overview);
    final real = <int, (String, bool)>{};
    if (course?.status == PlanStatus.replanning && course?.courseId != null) {
      final courseId = course!.courseId!;
      final progress = await _actions.courses.deckProgress(
        courseId,
        DateTime.now(),
      );
      for (final deck in await _actions.courses.decks(courseId)) {
        real[deck.id] = (deck.name, progress[deck.id]?.started ?? false);
      }
    }
    final title = course == null
        ? 'New course'
        : await _actions.titleOf(course);
    if (course != null) {
      await widget.cards.setSetting(_openKey, '${course.id}');
    }
    if (!mounted) return;
    setState(() {
      _course = course;
      _title = title;
      _messages = messages;
      _knownWords = known;
      _realDecks = real;
      _error = null;
      _loading = false;
      _chatOpen = false;
    });
    await _loadDecks();
    // Carry on writing any decks left waiting when the app was closed.
    if (course != null && course.accepted) {
      unawaited(widget.writer.writeAll(course));
    }
  }

  Future<void> _loadDecks() async {
    final course = _course;
    final decks = course == null || !course.accepted
        ? <CourseDeck>[]
        : await widget.store.courseDecks(course.id);
    if (mounted) setState(() => _decks = decks);
  }

  /// Cards already in the app in [overview]'s language.
  Future<int> _wordsIn(CourseOverview? overview) async {
    if (overview == null) return 0;
    final base = baseLanguage(overview.languageCode);
    final decks = await widget.cards.decks();
    return decks
        .where((d) => baseLanguage(d.languageCode) == base)
        .fold<int>(0, (sum, d) => sum + d.cardCount);
  }

  /// Reloads the course shown after it changed in the store.
  Future<void> _reloadCourse() async {
    final id = _course?.id;
    if (id == null) return;
    final course = await widget.store.course(id);
    if (!mounted || course == null) return;
    final title = await _actions.titleOf(course);
    final known = await _wordsIn(course.draft ?? course.overview);
    if (!mounted) return;
    setState(() {
      _course = course;
      _title = title;
      _knownWords = known;
    });
  }

  Future<PlannedCourse> _ensureCourse() async {
    final existing = _course;
    if (existing != null) return existing;
    final course = await widget.store.startCourse(
      effort: _effort,
      systemPrompt: PlannerClient.systemPrompt(DateTime.now()),
    );
    await widget.cards.setSetting(_openKey, '${course.id}');
    _course = course;
    final list = await widget.store.plannerCourses();
    final titled = [for (final c in list) (c, await _actions.titleOf(c))];
    if (mounted) setState(() => _list = titled);
    return course;
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    final client = widget.client;
    if (text.isEmpty || _busy || client == null) return;
    final course = await _ensureCourse();
    final mine = await widget.store.addMessage(
      courseId: course.id,
      role: 'user',
      kind: MessageKind.chat,
      content: PlannerClient.chatContent(
        text,
        afterOverview: _messages.any((m) => m.kind == MessageKind.overview),
      ),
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
      // Claude sometimes answers a chat message with a whole new overview
      // (as data) instead of talking ("Agro Business", 2026-10-07). If so,
      // it's treated as the overview, rather than shown as raw data.
      final overview = _overviewIn(reply.text);
      if (overview != null) {
        final theirs = await _save(
          reply,
          MessageKind.overview,
          'Claude wrote the overview: ${overview.title}',
        );
        if (course.status == PlanStatus.replanning) {
          await widget.store.saveDraft(course.id, overview);
        } else if (!course.accepted) {
          await widget.store.saveOverview(course.id, overview);
        }
        if (!mounted) return;
        setState(() {
          _messages = [..._messages, theirs];
          _chatOpen = false;
        });
        await _reloadCourse();
        return;
      }
      final theirs = await _save(reply, MessageKind.chat, reply.text);
      if (mounted) setState(() => _messages = [..._messages, theirs]);
    } on AiException catch (e) {
      await _takeBack(mine, putBack: text, error: e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// "Create overview", "Update overview" (editing) and "Regenerate". If
  /// you've chatted since the last overview (or, editing, there's none
  /// yet), it asks for one that takes that into account; otherwise for a
  /// different version.
  Future<void> _createOverview() async {
    final client = widget.client;
    if (_busy || client == null) return;
    final course = await _ensureCourse();
    final editing = course.status == PlanStatus.replanning;
    final lastOverview = _messages.lastIndexWhere(
      (m) => m.kind == MessageKind.overview,
    );
    final lastReport = _messages.lastIndexWhere(
      (m) => m.kind == MessageKind.progress,
    );
    final chattedSince = _messages
        .skip(lastOverview + 1)
        .any((m) => m.kind == MessageKind.chat);
    final fresh = editing
        ? lastOverview < lastReport || chattedSince
        : lastOverview < 0 || chattedSince;
    final request = await widget.store.addMessage(
      courseId: course.id,
      role: 'user',
      kind: MessageKind.overviewRequest,
      content: switch ((editing, fresh)) {
        (true, true) => PlannerClient.revisedOverviewRequest,
        (true, false) => PlannerClient.differentRevisionRequest,
        (false, true) => PlannerClient.overviewRequest,
        (false, false) => PlannerClient.differentOverviewRequest,
      },
      text: fresh
          ? 'You asked for the ${editing ? 'revised ' : ''}course overview.'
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
        revision: editing,
      );
      final theirs = await _save(
        reply,
        MessageKind.overview,
        'Claude wrote the overview: ${overview.title}',
      );
      if (editing) {
        await widget.store.saveDraft(course.id, overview);
      } else {
        await widget.store.saveOverview(course.id, overview);
      }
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

  /// The overview in a chat reply that is one (data with decks), or null
  /// for an ordinary reply.
  static CourseOverview? _overviewIn(String text) {
    if (!text.trimLeft().startsWith('{')) return null;
    try {
      return CourseOverview.decode(text.trim());
    } on Object {
      return null;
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
  /// (and your words back into the box), and say why. (A progress report
  /// before it stays, to go with your next message.)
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
    final course = _course!;
    setState(() => _busy = true);
    try {
      if (course.status == PlanStatus.replanning) {
        await _actions.applyRevision(course, course.draft!);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Course updated. Claude is writing the new words; the course '
              'is on your Home screen.',
            ),
          ),
        );
        await _load();
      } else {
        await _actions.accept(course, course.overview!);
        await _reloadCourse();
        await _loadDecks();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Course accepted. Claude is writing each deck\'s words now; '
              'tap a deck to see it.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addToHome() async {
    final course = _course!;
    await _actions.addToHome(course);
    if (!mounted) return;
    // Get the first decks' audio going.
    await widget.ui.keepAhead(context, course.courseId!);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('"$_title" is on your Home screen now.')),
    );
    await _load();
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

  void _newCourse() {
    setState(() {
      _course = null;
      _title = 'New course';
      _messages = [];
      _decks = [];
      _realDecks = {};
      _error = null;
      _knownWords = 0;
      _chatOpen = false;
      _input.clear();
    });
  }

  Future<void> _editTitle() async {
    final course = _course;
    if (course == null) return;
    final title = await editText(context, title: 'Course title', initial: _title);
    if (title == null) return;
    if (course.courseId case final id?) {
      await _actions.courses.setTitle(id, title);
      _actions.onChanged?.call();
    } else {
      await widget.store.setTitle(course.id, title);
    }
    await _load(select: course.id);
  }

  Future<void> _editOverview({required bool brief}) async {
    final course = _course!;
    final editing = course.status == PlanStatus.replanning;
    final overview = editing ? course.draft! : course.overview!;
    final text = await editText(
      context,
      title: brief ? 'Claude\'s brief' : 'About this course',
      initial: brief ? overview.brief : overview.description,
      multiline: true,
    );
    if (text == null) return;
    final changed = brief
        ? overview.copyWith(brief: text)
        : overview.copyWith(description: text);
    if (editing) {
      await widget.store.saveDraft(course.id, changed);
    } else {
      await widget.store.saveOverview(course.id, changed);
    }
    await _reloadCourse();
  }

  /// "Edit description": the overview's while it's being planned (or the
  /// draft's while editing), the real course's once accepted.
  Future<void> _editDescription() async {
    final course = _course!;
    final courseId = course.courseId;
    if (course.draft != null || courseId == null) {
      return _editOverview(brief: false);
    }
    final real = await _actions.courses.course(courseId);
    if (real == null || !mounted) return;
    final text = await editText(
      context,
      title: 'About this course',
      initial: real.description,
      multiline: true,
      allowEmpty: true,
    );
    if (text == null) return;
    await _actions.courses.setDescription(courseId, text);
    _actions.onChanged?.call();
  }

  /// "Edit course" for an accepted course not on Home yet: the same as on
  /// Home, so the plan (or which words are to practise) can change first.
  Future<void> _startEditing() async {
    final course = _course!;
    await _actions.startEditing(course);
    await _load(select: course.id);
  }

  Future<void> _stopEditing() async {
    await _actions.stopEditing(_course!);
    await _load();
  }

  Future<void> _delete() async {
    final course = _course!;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "$_title"?'),
        content: Text(
          course.accepted
              ? 'Its chat and its decks (with any audio made) are deleted.'
              : 'Its chat and overview are deleted.',
        ),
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
    if (yes != true) return;
    await _actions.delete(course);
    await _load();
  }

  void _showBrief(String brief) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Claude\'s brief'),
      content: SingleChildScrollView(
        child: Text('$brief\n\n$briefInfo'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final course = _course;
    final status = _status;
    final overview = course?.overview;
    final draft = course?.draft;
    final Widget body;
    if (_loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (status == PlanStatus.accepted && course?.courseId != null) {
      body = widget.ui.courseView(
        key: ValueKey('planner course ${course!.courseId}'),
        courseId: course.courseId!,
        header: _buildAcceptedHeader(context, course),
      );
    } else if (status == PlanStatus.replanning && draft != null) {
      body = _withChatPanel(_buildOverview(context, draft, revision: true));
    } else if (status == PlanStatus.planning && overview != null) {
      body = _withChatPanel(_buildOverview(context, overview, revision: false));
    } else {
      body = _buildChat(context);
    }
    return Scaffold(
      appBar: AppBar(
        title: _CourseSwitcher(
          title: _title,
          courses: _list,
          current: course?.id,
          onOpen: (c) => _open(c),
          onNew: _newCourse,
        ),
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
                child: const Text('New course'),
              ),
              if (course != null)
                PopupMenuItem(
                  onTap: _editTitle,
                  child: const Text('Edit title'),
                ),
              if (course != null &&
                  (course.courseId != null || overview != null))
                PopupMenuItem(
                  onTap: _editDescription,
                  child: const Text('Edit description'),
                ),
              if (status == PlanStatus.accepted && course?.courseId != null)
                PopupMenuItem(
                  onTap: _startEditing,
                  child: const Text('Edit course (chat about changes)'),
                ),
              if (course != null && course.accepted && overview != null)
                PopupMenuItem(
                  onTap: () => _showBrief(overview.brief),
                  child: const Text('Claude\'s brief'),
                ),
              if (status == PlanStatus.replanning)
                PopupMenuItem(
                  onTap: _stopEditing,
                  child: const Text('Stop editing'),
                ),
              if (course != null && status != PlanStatus.replanning)
                PopupMenuItem(
                  onTap: _delete,
                  child: const Text('Delete course'),
                ),
            ],
          ),
        ],
      ),
      body: body,
    );
  }

  /// [top] filling the screen, with the chat in a panel at the bottom.
  Widget _withChatPanel(Widget top) => Column(
    children: [
      Expanded(child: top),
      _buildChatPanel(context),
    ],
  );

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
    final editing = _status == PlanStatus.replanning;
    final showOverviewButton = editing
        ? _course?.draft == null
        : _course?.overview == null && _hasReply;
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
        if (showOverviewButton)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.auto_awesome),
                label: Text(editing ? 'Update overview' : 'Create overview'),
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
                  decoration: InputDecoration(
                    hintText: editing
                        ? 'What\'s changed?'
                        : 'Your goal, timeframe and pace…',
                    border: const OutlineInputBorder(),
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
    if (m.kind == MessageKind.progress) {
      // Claude hasn't seen it until something follows it.
      final sent = m != _messages.last;
      return Card(
        margin: const EdgeInsets.symmetric(vertical: 6),
        child: ExpansionTile(
          leading: const Icon(Icons.insights),
          title: const Text('Your progress report'),
          subtitle: Text(
            sent
                ? 'Sent to Claude with your message'
                : 'Goes to Claude with your next message',
          ),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [Text(m.text)],
        ),
      );
    }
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

  /// One of the overview's two texts: its title with ⓘ and ✎, then the
  /// text.
  Widget _buildText(
    BuildContext context, {
    required String title,
    required String info,
    required String text,
    required VoidCallback onEdit,
  }) => Card(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title, style: Theme.of(context).textTheme.titleSmall),
              ),
              InfoButton(title: title, text: info),
              IconButton(
                tooltip: 'Edit',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.edit_outlined),
                onPressed: _busy ? null : onEdit,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(text),
          ),
        ],
      ),
    ),
  );

  Widget _buildOverview(
    BuildContext context,
    CourseOverview overview, {
    required bool revision,
  }) {
    final theme = Theme.of(context);
    final course = _course!;
    // While editing, only new and rewritten decks are written.
    final toWrite = revision
        ? [
            for (final d in overview.decks)
              if (d.isNew || d.rewrite) d,
          ]
        : overview.decks;
    final estimate = CourseEstimate.of(
      overview: overview.copyWith(decks: toWrite),
      effort: course.effort,
      planningSoFar: _messages.fold(0, (sum, m) => sum + m.cost),
      knownWords: _knownWords,
    );
    final kept = {for (final d in overview.decks) d.existingDeckId};
    final dropped = [
      for (final MapEntry(key: id, value: (name, started))
          in _realDecks.entries)
        if (!kept.contains(id)) (name, started),
    ];
    final end = overview.endDate;
    return ListView(
      // Its own key, so it doesn't inherit another list's scroll position.
      key: ValueKey(revision ? 'revision' : 'overview'),
      padding: const EdgeInsets.all(16),
      children: [
        if (revision)
          Text(
            'The revised plan',
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        Text(
          revision ? _title : (course.title ?? overview.title),
          style: theme.textTheme.headlineSmall,
        ),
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
          '${overview.plannedWords}.'
          '${end == null ? '' : ' Finish by ${shortDate(end)}.'}',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        _buildText(
          context,
          title: 'About this course',
          info: descriptionInfo,
          text: overview.description,
          onEdit: () => _editOverview(brief: false),
        ),
        _buildText(
          context,
          title: 'Claude\'s brief',
          info: briefInfo,
          text: overview.brief,
          onEdit: () => _editOverview(brief: true),
        ),
        const SizedBox(height: 12),
        Text('Decks', style: theme.textTheme.titleMedium),
        for (final (i, deck) in overview.decks.indexed)
          _buildDeck(
            context,
            i,
            deck,
            revision ? _change(deck) : null,
          ),
        for (final (name, started) in dropped)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              started
                  ? 'Kept at the end (you\'ve started it): $name'
                  : 'Dropped: $name',
              style: theme.textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 12),
        _buildEstimate(context, estimate, course.effort, toWrite),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy ? null : _accept,
          child: Text(revision ? 'Accept changes' : 'Accept'),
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

  /// While editing: what happens to a deck in the revised plan.
  String _change(PlannedDeck deck) {
    if (deck.isNew || !_realDecks.containsKey(deck.existingDeckId)) {
      return 'New deck';
    }
    if (!deck.rewrite) {
      return deck.remark ? 'Kept: words to practise re-chosen' : 'Kept as it is';
    }
    final (_, started) = _realDecks[deck.existingDeckId]!;
    return started
        ? 'Kept: new words for the ones you haven\'t learned'
        : 'Rewritten';
  }

  /// An accepted course still in the planner: how the writing is going,
  /// what it cost, and Add to Home screen. Its decks follow (the core
  /// app's course view).
  Widget _buildAcceptedHeader(BuildContext context, PlannedCourse course) {
    final theme = Theme.of(context);
    final writer = widget.writer;
    final done = _decks.where((d) => d.status == DeckStatus.written).length;
    final cost = _decks.fold<double>(0, (sum, d) => sum + d.cost);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
        ],
        Text(
          'Writing the words cost ${formatDollars(cost)}; the audio is free. '
          'Check the words (tap a deck): mark any you know, drop any you '
          'don\'t want. Then add the course to Home to start learning.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          icon: const Icon(Icons.home),
          label: const Text('Add to Home screen'),
          onPressed: _addToHome,
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _buildDeck(
    BuildContext context,
    int index,
    PlannedDeck deck,
    String? change,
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
            if (change != null)
              Text(
                change,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.primary,
                ),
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
    List<PlannedDeck> decks,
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
              decks.isEmpty
                  ? 'No decks to write.'
                  : 'Writing ${decks.length == 1 ? 'the deck\'s' : '${decks.length} decks\''} '
                        'words (${effort.label}): about '
                        '${formatDollarRange(estimate.wordsLow, estimate.wordsHigh)}, '
                        'a few seconds a deck',
            ),
            if (decks.isNotEmpty)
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
                  for (final (i, deck) in decks.indexed)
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

/// The title: the course shown, e.g. "Barcelona in 3 weeks ▾". Tapping it
/// lists the courses in the planner, and New course.
class _CourseSwitcher extends StatelessWidget {
  const _CourseSwitcher({
    required this.title,
    required this.courses,
    required this.current,
    required this.onOpen,
    required this.onNew,
  });

  final String title;
  final List<(PlannedCourse, String)> courses;
  final int? current;
  final ValueChanged<PlannedCourse> onOpen;
  final VoidCallback onNew;

  static String _state(PlannedCourse c) => switch (c.status) {
    PlanStatus.planning => c.overview == null ? 'chatting' : 'overview',
    PlanStatus.accepted => 'accepted, not on Home yet',
    PlanStatus.replanning => 'editing',
  };

  @override
  Widget build(BuildContext context) {
    // Values are course ids; New course is -1. (A menu item whose value is
    // null counts as no choice at all.)
    return PopupMenuButton<int>(
      tooltip: 'Choose a course',
      onSelected: (id) => id == -1
          ? onNew()
          : onOpen(courses.firstWhere((e) => e.$1.id == id).$1),
      itemBuilder: (_) => [
        for (final (course, name) in courses)
          CheckedPopupMenuItem(
            value: course.id,
            checked: course.id == current,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(name, overflow: TextOverflow.ellipsis),
              subtitle: Text(_state(course)),
            ),
          ),
        if (courses.isNotEmpty) const PopupMenuDivider(),
        const PopupMenuItem(
          value: -1,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.add),
            title: Text('New course'),
          ),
        ),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: Text(title, overflow: TextOverflow.ellipsis)),
          const Icon(Icons.arrow_drop_down),
        ],
      ),
    );
  }
}

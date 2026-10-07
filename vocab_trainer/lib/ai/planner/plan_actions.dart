// What happens to a planned course at each step, joining the planner's own
// records (planner_store.dart) to the real course in the core app:
//
//   Accept          a real course (not on Home yet) with an empty deck for
//                   each planned deck; then the writer fills them
//   Add to Home     the course goes on Home and leaves the planner
//   Edit course     the progress report goes into the chat, and the course
//                   comes back to the planner (still on Home)
//   Accept changes  the revised plan applied: decks kept, renamed, moved,
//                   rewritten (learned words stay), added or dropped; the new
//                   pace and end date, with progress counted afresh from today
//   Delete          a course still in the planner, real decks and all

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/course_store.dart';
import '../../data/deck_library.dart';
import '../../data/models.dart';
import 'course_overview.dart';
import 'course_writer.dart';
import 'planner_store.dart';
import 'progress_report.dart';

class PlanActions {
  PlanActions({
    required this.planner,
    required this.courses,
    required this.library,
    required this.writer,
    this.onChanged,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final PlannerStore planner;
  final CourseStore courses;
  final DeckLibrary library;
  final CourseWriter writer;

  /// Home and course screens need to reload.
  final VoidCallback? onChanged;
  final DateTime Function() _clock;

  /// The title to show: the real course's once accepted, else yours, else
  /// the overview's.
  Future<String> titleOf(PlannedCourse course) async {
    if (course.courseId case final id?) {
      final real = await courses.course(id);
      if (real != null) return real.title;
    }
    return course.title ?? course.overview?.title ?? 'New course';
  }

  /// "Accept": the real course and its decks (empty until written). Returns
  /// once they exist; the words are written in the background.
  Future<void> accept(PlannedCourse course, CourseOverview overview) async {
    final now = _clock();
    final courseId = await courses.create(
      title: course.title ?? overview.title,
      languageCode: overview.languageCode,
      description: overview.description,
      onHome: false,
      dailyGoal: overview.dailyGoal,
      endDate: overview.endDate,
      now: now,
    );
    final deckIds = <int>[];
    for (final (i, deck) in overview.decks.indexed) {
      final deckId = await library.createTextDeck(
        name: deck.title,
        languageCode: overview.languageCode,
        origin: CardOrigin.ai,
        cards: const [],
      );
      deckIds.add(deckId);
      await planner.addDeck(course.id, deck, deckId: deckId, position: i);
    }
    await courses.setDecks(courseId, deckIds);
    await planner.accept(course.id, overview, courseId);
    onChanged?.call();
    // The words are written in the background.
    final accepted = await planner.course(course.id);
    if (accepted != null) unawaited(writer.writeAll(accepted));
  }

  /// "Add to Home screen": progress starts today.
  Future<void> addToHome(PlannedCourse course) async {
    final id = course.courseId;
    if (id == null) return;
    await courses.putOnHome(id, _clock());
    onChanged?.call();
  }

  /// "Edit course": the progress report goes into the chat (sent with your
  /// next message), and the course is back in the planner.
  Future<void> startEditing(PlannedCourse course) async {
    if (course.status == PlanStatus.replanning) return;
    final real = course.courseId == null
        ? null
        : await courses.course(course.courseId!);
    final overview = course.overview;
    if (real == null || overview == null) return;
    final report = await ProgressReport.build(
      courses: courses,
      course: real,
      brief: overview.brief,
      now: _clock(),
    );
    await planner.addMessage(
      courseId: course.id,
      role: 'user',
      kind: MessageKind.progress,
      content: report.forClaude,
      text: report.forYou,
    );
    await planner.saveDraft(course.id, null);
    await planner.setStatus(course.id, PlanStatus.replanning);
    onChanged?.call();
  }

  /// "Stop editing": back to how it was. A progress report Claude never saw
  /// is taken back out of the chat.
  Future<void> stopEditing(PlannedCourse course) async {
    final messages = await planner.messages(course.id);
    final last = messages.lastOrNull;
    if (last != null && last.kind == MessageKind.progress) {
      await planner.removeUnanswered(last);
    }
    await planner.saveDraft(course.id, null);
    await planner.setStatus(course.id, PlanStatus.accepted);
    onChanged?.call();
  }

  /// "Accept changes" while editing: applies the revised plan.
  Future<void> applyRevision(
    PlannedCourse course,
    CourseOverview revised,
  ) async {
    final courseId = course.courseId;
    if (courseId == null) return;
    final now = _clock();
    final realDecks = {for (final d in await courses.decks(courseId)) d.id: d};
    final progress = await courses.deckProgress(courseId, now);
    final planned = {
      for (final d in await planner.courseDecks(course.id)) d.deckId: d,
    };

    final order = <int>[];
    for (final (i, deck) in revised.decks.indexed) {
      final existing = realDecks[deck.existingDeckId];
      if (existing != null && !order.contains(existing.id)) {
        final finished = progress[existing.id]?.finished ?? false;
        final rewrite = deck.rewrite && !finished;
        final remark = deck.remark && !rewrite && !finished;
        await library.store.renameDeck(existing.id, deck.title);
        final plan = planned[existing.id];
        if (plan != null) {
          await planner.replan(
            plan.id,
            deck,
            position: i,
            rewrite: rewrite,
            remark: remark,
          );
        } else {
          // A deck added to the course by hand: the planner takes it on.
          await planner.addDeck(course.id, deck, deckId: existing.id,
              position: i);
          if (!rewrite) {
            final added = await planner.deckFor(existing.id);
            if (added != null) {
              await planner.setDeckStatus(
                added.id,
                remark ? DeckStatus.remark : DeckStatus.written,
              );
            }
          }
        }
        order.add(existing.id);
      } else {
        final deckId = await library.createTextDeck(
          name: deck.title,
          languageCode: revised.languageCode,
          origin: CardOrigin.ai,
          cards: const [],
        );
        await planner.addDeck(course.id, deck, deckId: deckId, position: i);
        order.add(deckId);
      }
    }
    // Decks left out: dropped, unless you've started them (then they stay,
    // at the end).
    for (final deck in realDecks.values) {
      if (order.contains(deck.id)) continue;
      if (progress[deck.id]?.started ?? false) {
        order.add(deck.id);
      } else {
        if (planned[deck.id] case final plan?) {
          await planner.removeDeck(plan.id);
        }
        await library.deleteDeck(deck.id);
      }
    }
    await courses.setDecks(courseId, order);
    await courses.setDescription(courseId, revised.description);
    await courses.setPace(
      courseId,
      dailyGoal: revised.dailyGoal,
      endDate: revised.endDate,
      now: now,
    );
    await planner.accept(course.id, revised, courseId);
    onChanged?.call();
    // The words are written in the background.
    final accepted = await planner.course(course.id);
    if (accepted != null) unawaited(writer.writeAll(accepted));
  }

  /// Deletes a course still in the planner (and, if it was accepted, its
  /// real course and decks).
  Future<void> delete(PlannedCourse course) async {
    if (course.courseId case final id?) {
      for (final deck in await courses.decks(id)) {
        await library.deleteDeck(deck.id);
      }
      await courses.delete(id);
    }
    await planner.deleteCourse(course.id);
    onChanged?.call();
  }
}

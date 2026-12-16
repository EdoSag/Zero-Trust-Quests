import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:zt_suite_items/zt_suite_items.dart';

import '../model/days.dart';
import '../model/reward.dart';

/// Everything Quests knows of ZT Tasks right now, read with the suite's
/// task reader (zt_suite_items).
@immutable
class TasksSnapshot {
  const TasksSnapshot({
    this.tasks = const [],
    this.lists = const [],
    this.refreshOk,
  });

  /// Tasks that aren't archived. Those in ZT Tasks' trash are kept: a
  /// task done and then trashed keeps its XP.
  final List<SuiteTask> tasks;

  /// The account's own lists, default first. Shared lists live in their
  /// own shared spaces and aren't read.
  final List<SuiteTaskList> lists;

  /// How the last pull went: null while the first runs, then true or false
  /// (offline).
  final bool? refreshOk;

  static TasksSnapshot fromItems(
    Iterable<(String, Map<String, Object?>?)> items, {
    bool? refreshOk,
  }) {
    final tasks = <SuiteTask>[];
    final lists = <String, SuiteTaskList>{};
    for (final (id, json) in items) {
      // Archived tasks are not live in ZT Tasks, and don't count here.
      if (SuiteTask.fromItem(id, json) case final t? when !t.archived) {
        tasks.add(t);
      }
      if (SuiteTaskList.fromItem(id, json) case final l?) lists[id] = l;
    }
    final def =
        lists.remove(SuiteTaskList.defaultId) ??
        const SuiteTaskList(id: SuiteTaskList.defaultId, name: '');
    final others = lists.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return TasksSnapshot(
      tasks: tasks,
      lists: [def, ...others],
      refreshOk: refreshOk,
    );
  }
}

/// Which ZT Tasks lists count in Quests, each with the day it was linked:
/// tasks ticked off before then don't earn anything. Synced (item
/// [itemId]), so every phone of the account rewards the same tasks.
@immutable
class TasksLink {
  const TasksLink({this.lists = const {}});

  static const itemId = 'tasks-link';

  /// List id -> the day it was linked.
  final Map<String, String> lists;

  bool get isOn => lists.isNotEmpty;

  TasksLink withList(String listId, {required bool on, required String day}) =>
      TasksLink(
        lists: {
          for (final e in lists.entries)
            if (e.key != listId) e.key: e.value,
          if (on) listId: lists[listId] ?? day,
        },
      );

  Map<String, Object?> toJson() => {'lists': lists};

  static TasksLink fromJson(Map<String, Object?> j) => TasksLink(
    lists: {
      for (final e in ((j['lists'] as Map?) ?? const {}).entries)
        if (e.value is String) '${e.key}': e.value as String,
    },
  );
}

/// What to save after looking at ZT Tasks.
@immutable
class TaskRewardPlan {
  const TaskRewardPlan({
    this.save = const [],
    this.delete = const [],
    this.seen = const {},
  });

  final List<Reward> save;

  /// Rewards of tasks that were ticked back on.
  final List<String> delete;

  /// Each repeating task's due day now, to notice the next round.
  final Map<String, String> seen;

  bool get isEmpty => save.isEmpty && delete.isEmpty;
}

/// Turns tasks ticked off in the linked lists into rewards.
abstract final class TaskRewards {
  static int xpFor(String priority) => switch (priority) {
    'critical' => 12,
    'high' => 10,
    'low' => 5,
    _ => 8,
  };

  static int goldFor(int xp) => math.max(1, xp ~/ 4);

  /// A one-off task's reward id.
  static String idFor(String taskId) => 'task-$taskId';

  /// One round of a repeating task, due on [dueDay].
  static String roundIdFor(String taskId, String dueDay) =>
      'task-$taskId-$dueDay';

  /// Marks, in [plan]'s seen map, a one-off task this phone saw done.
  static const seenDone = 'done';

  /// [existing] are the task rewards saved so far; [seen] each repeating
  /// task's due day when last looked at on this phone, or [seenDone] for a
  /// one-off task this phone saw done.
  static TaskRewardPlan plan({
    required List<SuiteTask> tasks,
    required TasksLink link,
    required Set<String> existing,
    required Map<String, String> seen,
    required String today,
  }) {
    final save = <Reward>[];
    final delete = <String>[];
    final nextSeen = <String, String>{};
    void add(SuiteTask t, String id, String day) {
      if (existing.contains(id)) return;
      final xp = xpFor(t.priority);
      save.add(
        Reward(
          id: id,
          source: RewardSource.task,
          day: day,
          xp: xp,
          gold: goldFor(xp),
          title: t.title,
          ref: t.id,
        ),
      );
    }

    for (final t in tasks) {
      final since = link.lists[t.listId];
      bool counts(String day) =>
          since != null &&
          day.compareTo(since) >= 0 &&
          day.compareTo(today) <= 0;
      if (t.completed) {
        final done = t.completedAt == null ? null : dayKey(t.completedAt!);
        if (done == null || !counts(done)) continue;
        if (!t.repeats) nextSeen[t.id] = seenDone;
        // A repeating task whose repeats ended is ticked off like any task.
        add(
          t,
          t.repeats ? roundIdFor(t.id, t.dueDay ?? done) : idFor(t.id),
          done,
        );
        continue;
      }
      if (!t.repeats) {
        // Ticked back on: it wasn't done after all. Only when this phone
        // saw it done: a copy of ZT Tasks that hasn't caught up yet (the
        // reward came from another phone) isn't an undo.
        if (!t.deleted &&
            seen[t.id] == seenDone &&
            existing.contains(idFor(t.id))) {
          delete.add(idFor(t.id));
        }
        continue;
      }
      final due = t.dueDay;
      if (due == null || since == null || t.deleted) continue;
      nextSeen[t.id] = due;
      final before = seen[t.id];
      // Rolled on to a later date: the round due then (today or earlier)
      // was done. Seen today, so it counts from the day the list was
      // linked even if that round was overdue.
      if (before != null &&
          due.compareTo(before) > 0 &&
          before.compareTo(today) <= 0 &&
          today.compareTo(since) >= 0) {
        add(t, roundIdFor(t.id, before), today);
      }
    }
    return TaskRewardPlan(save: save, delete: delete, seen: nextSeen);
  }
}

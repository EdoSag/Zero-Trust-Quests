import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zero_trust_core/zero_trust_core.dart';

import '../data/quests_store.dart';
import '../model/days.dart';
import '../model/reward.dart';

/// ZT Privacy's score and how many things it points out on this phone,
/// never which ones. Read from ZT Privacy on this phone only.
@immutable
class PrivacySummary {
  const PrivacySummary({
    required this.score,
    required this.open,
    required this.checkedAt,
  });

  final int score;
  final int open;

  /// When ZT Privacy last worked the score out.
  final DateTime checkedAt;

  /// From ZT Privacy's key/value answer; null when it has no score yet.
  static PrivacySummary? fromValues(Map<Object?, Object?> values) {
    final score = int.tryParse('${values['score']}');
    final open = int.tryParse('${values['open']}');
    final at = int.tryParse('${values['checked_at']}');
    if (score == null || open == null || at == null) return null;
    if (score < 0 || score > 100 || open < 0) return null;
    return PrivacySummary(
      score: score,
      open: open,
      checkedAt: DateTime.fromMillisecondsSinceEpoch(at),
    );
  }
}

/// ZT Privacy's answer: no app (or one signed with another key), no score
/// yet, or the score.
sealed class PrivacyAnswer {
  const PrivacyAnswer();
}

final class NoPrivacyApp extends PrivacyAnswer {
  const NoPrivacyApp();
}

final class NoPrivacyScore extends PrivacyAnswer {
  const NoPrivacyScore();
}

final class PrivacyScore extends PrivacyAnswer {
  const PrivacyScore(this.summary);
  final PrivacySummary summary;
}

abstract interface class PrivacySource {
  Future<PrivacyAnswer> read();

  /// Opens ZT Privacy. False when it didn't open.
  Future<bool> open();
}

/// The Android side (`PrivacySummaryReader.kt`).
class ChannelPrivacySource implements PrivacySource {
  const ChannelPrivacySource();

  static const _channel = MethodChannel('zt_quests/privacy');

  @override
  Future<PrivacyAnswer> read() async {
    try {
      final values = await _channel.invokeMethod<Map<Object?, Object?>>('read');
      if (values == null) return const NoPrivacyApp();
      final summary = PrivacySummary.fromValues(values);
      return summary == null ? const NoPrivacyScore() : PrivacyScore(summary);
    } on MissingPluginException {
      return const NoPrivacyApp();
    } on PlatformException {
      return const NoPrivacyApp();
    }
  }

  @override
  Future<bool> open() async {
    try {
      return await _channel.invokeMethod<bool>('open') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

final privacySourceProvider = Provider<PrivacySource>(
  (ref) => const ChannelPrivacySource(),
);

/// ZT Privacy's answer, read again each day and when the app comes back
/// (see AppGate).
final privacyAnswerProvider = FutureProvider<PrivacyAnswer>((ref) {
  ref.watch(todayProvider);
  return ref.watch(privacySourceProvider).read();
});

/// The Monday a week starts on (`yyyy-MM-dd`), the same on every phone.
String weekOf(String day) => addDays(day, 1 - dayOf(day).weekday);

/// How many things ZT Privacy pointed out the first time this phone looked
/// this week: what "fix one" counts down from.
@immutable
class PrivacyWeek {
  const PrivacyWeek({required this.week, required this.open});

  final String week;
  final int open;

  Map<String, Object> toJson() => {'week': week, 'open': open};

  static PrivacyWeek? fromJson(Object? j) {
    if (j is! Map) return null;
    final week = j['week'];
    final open = j['open'];
    if (week is! String || open is! int) return null;
    return PrivacyWeek(week: week, open: open);
  }
}

/// Where the week's start is kept: on this phone only.
class PrivacyWeekStore {
  PrivacyWeekStore(this._prefs);
  final PreferencesStore _prefs;
  static const _key = 'quests.privacyWeek';

  Future<PrivacyWeek?> read() async {
    try {
      final raw = await _prefs.read(_key);
      if (raw == null || raw.isEmpty) return null;
      return PrivacyWeek.fromJson(jsonDecode(raw));
    } on Object {
      return null;
    }
  }

  Future<void> write(PrivacyWeek week) =>
      _prefs.write(_key, jsonEncode(week.toJson()));
}

final privacyWeekStoreProvider = Provider<PrivacyWeekStore>(
  (ref) => PrivacyWeekStore(ref.watch(ztPreferencesStoreProvider)),
);

/// Where this week's privacy quest stands.
@immutable
class PrivacyQuestState {
  const PrivacyQuestState({
    required this.week,
    required this.summary,
    required this.start,
    required this.done,
  });

  final String week;
  final PrivacySummary summary;

  /// How many were open the first time this phone looked this week.
  final int start;

  /// Fixed one (fewer open than at the week's start), or nothing open, in a
  /// check made this week.
  final bool done;
}

/// The weekly privacy quest: once a week, fix one thing ZT Privacy points
/// out, or, with nothing to fix, open ZT Privacy and keep it that way. Its
/// reward's id is made from the week, so two phones make the same one.
abstract final class PrivacyQuest {
  static const xp = 50;
  static const gold = 15;

  static String rewardId(String week) => 'privacy-$week';

  /// The state for [today], and the week's start to keep when it is new.
  static (PrivacyQuestState, PrivacyWeek) state(
    PrivacySummary summary,
    PrivacyWeek? kept,
    String today,
  ) {
    final week = weekOf(today);
    final start = kept != null && kept.week == week
        ? kept
        : PrivacyWeek(week: week, open: summary.open);
    final fresh = dayKey(summary.checkedAt).compareTo(week) >= 0;
    final done = fresh && (summary.open == 0 || summary.open < start.open);
    return (
      PrivacyQuestState(
        week: week,
        summary: summary,
        start: start.open,
        done: done,
      ),
      start,
    );
  }

  /// The reward to save for [state], or null: not done, or already earned.
  static Reward? reward(
    PrivacyQuestState state,
    Set<String> existing,
    String today,
  ) {
    final id = rewardId(state.week);
    if (!state.done || existing.contains(id)) return null;
    return Reward(
      id: id,
      source: RewardSource.privacy,
      day: today,
      xp: xp,
      gold: gold,
      ref: state.week,
    );
  }
}

/// This week's privacy quest, once ZT Privacy has a score. Keeps the week's
/// start on this phone the first time it looks in a week.
final privacyQuestProvider = FutureProvider<PrivacyQuestState?>((ref) async {
  final answer = await ref.watch(privacyAnswerProvider.future);
  if (answer is! PrivacyScore) return null;
  final today = ref.watch(todayProvider);
  final store = ref.watch(privacyWeekStoreProvider);
  final kept = await store.read();
  final (state, start) = PrivacyQuest.state(answer.summary, kept, today);
  if (kept?.week != start.week) {
    try {
      await store.write(start);
    } on Object {
      // Kept the next time.
    }
  }
  return state;
});

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zero_trust_core/zero_trust_core.dart';

import '../data/quests_store.dart';
import '../engine/engine.dart';
import '../engine/hero.dart';
import '../health/health_source.dart';
import '../health/health_sync.dart';
import '../l10n/l10n.dart';
import '../model/days.dart';
import '../model/quest.dart';
import '../model/reward.dart';
import '../notify/daily_reminder.dart';
import '../party/party_data.dart';
import '../party/party_invites.dart';
import '../party/party_pages.dart';
import '../privacy/privacy_quest.dart';
import '../tasks/linked_tasks.dart';
import '../tasks/tasks_bridge.dart';
import '../ui/common.dart';
import '../ui/home_page.dart';
import '../ui/quest_actions.dart';
import '../widgets/quests_widgets.dart';
import 'quests_config.dart';
import 'quests_settings.dart';

ReminderTexts _reminderTexts(AppL10n l) => ReminderTexts(
  channel: l.reminderChannel,
  title: l.reminderTitle,
  body: l.reminderBody,
);

/// The shared account gate ([ZtAccountGate]) around Quests.
///
/// With an account: sign in, unlock with the password or biometrics,
/// recovery key first. Without one ("Use without an account"): the hero
/// stays on this device under a key made on the device, and unlocks with
/// the phone's screen lock or the app passcode. Signing in later offers to
/// move it into the account.
class AppGate extends ConsumerWidget {
  const AppGate({super.key});

  /// Tasks ticked off in ZT Tasks earn XP here, so Quests also derives ZT
  /// Tasks' key while it holds the account key (read only, like ZT
  /// Calendar). A hero kept on this device only has no ZT Tasks to read.
  static Future<void> _beforeOpen(WidgetRef ref, UnlockResult result) async {
    final tasksKey = ref.read(tasksKeyProvider.notifier);
    if (result.local) {
      tasksKey.clear();
      return;
    }
    try {
      await tasksKey.deriveFrom(result.dek);
    } on Object {
      // Quests works without it; only the ZT Tasks link waits.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ZtAccountGate(
      // The links in account emails (the core's ZtEmailLinks, started by
      // ztRunApp): https://zerotrust.bz/auth/confirmed/ and
      // https://zerotrust.bz/auth/quests/, as before.
      emailRedirectTo: ZtEmailLinks.confirmed,
      passwordResetRedirectTo: ZtEmailLinks.passwordResetFor(
        questsAppConfig.appId,
      ),
      beforeOpen: (result) => _beforeOpen(ref, result),
      onSignedOut: () {
        // The reminder belongs to this account, not the next. Also stops
        // a reminder sync still running.
        ref.read(questsRemindersProvider).cancelAll().ignore();
        // So do the widgets' content and the ticks queued on them.
        ref.read(questsWidgetsProvider).signedOut().ignore();
      },
      home: (_) => const QuestsHome(),
    );
  }
}

/// Quests once unlocked: runs sync, makes today's quests (again at
/// midnight), fills steps from Health Connect when that is on, keeps the
/// daily reminder set, saves steps ticked on the home screen widgets and
/// keeps the widgets up to date.
class QuestsHome extends ConsumerStatefulWidget {
  const QuestsHome({super.key});

  @override
  ConsumerState<QuestsHome> createState() => _QuestsHomeState();
}

class _QuestsHomeState extends ConsumerState<QuestsHome>
    with WidgetsBindingObserver {
  Timer? _planSoon;
  Timer? _healthTimer;
  bool _readingHealth = false;
  String? _reminderShown;
  Timer? _widgetsSoon;
  String? _widgetsShown;
  bool _applyingTicks = false;
  Timer? _tasksSoon;
  bool _rewardingTasks = false;
  bool _rewardingPrivacy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _healthTimer = Timer.periodic(
      const Duration(minutes: 15),
      (_) => _fillHealth(),
    );
    PartyInvites.waiting.addListener(_takeInvites);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _plan();
      _fillHealth();
      _syncWidgets();
      _takeInvites();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _planSoon?.cancel();
    _healthTimer?.cancel();
    _widgetsSoon?.cancel();
    _tasksSoon?.cancel();
    PartyInvites.waiting.removeListener(_takeInvites);
    super.dispose();
  }

  /// Party invite links the app was opened with (also while it was locked).
  Future<void> _takeInvites() async {
    if (!mounted) return;
    for (final link in PartyInvites.take()) {
      if (!mounted) return;
      // Parties go through the account: not for a hero kept on this
      // device only.
      if (ref.read(ztLocalVaultOpenProvider)) {
        showSnack(context, ZtL10n.of(context).errNeedsAccount);
        continue;
      }
      await joinParty(context, initialLink: link);
    }
  }

  /// Turns tasks ticked off in the linked ZT Tasks lists into rewards.
  /// Debounced, so a burst of changes writes once.
  void _rewardTasks() {
    _tasksSoon?.cancel();
    _tasksSoon = Timer(const Duration(milliseconds: 500), () async {
      if (!mounted || _rewardingTasks) return;
      final link = ref.read(tasksLinkProvider).value;
      final snapshot = ref.read(tasksSnapshotProvider).value;
      final rewards = ref.read(rewardsProvider).value;
      if (link == null || !link.isOn || snapshot == null || rewards == null) {
        return;
      }
      _rewardingTasks = true;
      try {
        final seenStore = ref.read(tasksSeenStoreProvider);
        final plan = TaskRewards.plan(
          tasks: snapshot.tasks,
          link: link,
          existing: {
            for (final r in rewards)
              if (r.source == RewardSource.task) r.id,
          },
          seen: await seenStore.read(),
          today: ref.read(todayProvider),
        );
        final repo = ref.read(questsRepositoryProvider);
        for (final r in plan.save) {
          await repo.saveReward(r);
        }
        for (final id in plan.delete) {
          await repo.deleteReward(id);
        }
        await seenStore.write(plan.seen);
      } on Object {
        // Tried again on the next change.
      } finally {
        _rewardingTasks = false;
      }
    });
  }

  /// Saves the week's privacy quest reward once it is done, unless this or
  /// another phone already did (the same id either way).
  Future<void> _rewardPrivacy() async {
    final state = ref.read(privacyQuestProvider).value;
    final rewards = ref.read(rewardsProvider).value;
    if (state == null || rewards == null || _rewardingPrivacy) return;
    final reward = PrivacyQuest.reward(state, {
      for (final r in rewards) r.id,
    }, ref.read(todayProvider));
    if (reward == null) return;
    _rewardingPrivacy = true;
    try {
      await ref.read(questsRepositoryProvider).saveReward(reward);
    } on Object {
      // Tried again on the next change.
    } finally {
      _rewardingPrivacy = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(todayProvider.notifier).refresh();
      // ZT Privacy may have worked out a new score meanwhile.
      ref.invalidate(privacyAnswerProvider);
      _plan();
      _fillHealth();
      _syncWidgets();
    }
  }

  /// Makes the day's missing quests once goals and quests have loaded.
  void _plan() {
    _planSoon?.cancel();
    _planSoon = Timer(const Duration(milliseconds: 300), () async {
      if (!mounted) return;
      if (ref.read(goalsProvider).value == null ||
          ref.read(questsProvider).value == null) {
        return;
      }
      try {
        await ref
            .read(questsRepositoryProvider)
            .planDay(ref.read(todayProvider));
      } on Object {
        // Tried again on the next change or resume.
      }
    });
  }

  Future<void> _fillHealth() async {
    if (_readingHealth || !mounted) return;
    if (!ref.read(questsSettingsProvider).useHealth) return;
    final quests = ref.read(questsProvider).value;
    if (quests == null) return;
    _readingHealth = true;
    try {
      final source = ref.read(healthSourceProvider);
      final repo = ref.read(questsRepositoryProvider);
      for (final day in HealthFill.daysToRead(DateTime.now())) {
        final values = await source.read(dayOf(day));
        final current = await repo.allQuests();
        for (final q in HealthFill.apply(current, day, values)) {
          await repo.saveQuest(q);
        }
      }
    } on Object {
      // Health Connect is extra; logging by hand still works.
    } finally {
      _readingHealth = false;
    }
  }

  /// Sets the next week's reminders; skips today once its quests are done.
  Future<void> _syncReminder() async {
    final minutes = ref.read(questsSettingsProvider).reminderMinutes;
    final quests = ref.read(questsProvider).value ?? const <Quest>[];
    final goals = ref.read(goalsProvider).value ?? const [];
    final day = ref.read(todayProvider);
    final todays = [
      for (final g in goals)
        if (!g.archived)
          if (QuestEngine.currentDaily(g.id, quests, day) case final q?) q,
    ];
    final allDone =
        todays.isNotEmpty &&
        todays.every(
          (q) => q.declined != null || QuestEngine.completed(q, quests),
        );
    final l = currentL10n;
    final key = '$minutes|$allDone|$day|${l.localeName}';
    if (key == _reminderShown) return;
    _reminderShown = key;
    try {
      await DailyReminder.sync(
        ref.read(questsRemindersProvider),
        minutes,
        _reminderTexts(l),
        skipToday: allDone,
      );
    } on Object {
      _reminderShown = null;
    }
  }

  /// Saves the ticks made on the widgets, then shows the widgets the
  /// current state. Debounced, so a burst of changes writes once.
  void _syncWidgets() {
    _widgetsSoon?.cancel();
    _widgetsSoon = Timer(const Duration(milliseconds: 400), () async {
      if (!mounted) return;
      try {
        await _applyWidgetTicks();
        await _publishWidgets();
      } on Object {
        // The widgets are extra; the app itself still works.
      }
    });
  }

  /// Steps ticked on the widgets, saved as if ticked here (with the
  /// celebration when one finishes a quest), also after midnight. Each is
  /// marked saved only once it is; if saving fails the rest wait for the
  /// next try.
  Future<void> _applyWidgetTicks() async {
    if (_applyingTicks) return;
    if (ref.read(questsProvider).value == null) return;
    _applyingTicks = true;
    try {
      final widgets = ref.read(questsWidgetsProvider);
      final ticks = await widgets.pending();
      if (ticks.isEmpty) return;
      final repo = ref.read(questsRepositoryProvider);
      for (final tick in ticks) {
        // The stored quest, not the screen's copy: an earlier tick in this
        // batch may already have changed it.
        final quest = (await repo.allQuests())
            .where((q) => q.id == tick.questId)
            .firstOrNull;
        final updated = quest == null ? null : tick.applyTo(quest);
        if (updated != null) {
          if (!mounted) return;
          await saveProgress(context, ref, updated);
        }
        await widgets.acknowledge(tick);
      }
    } finally {
      _applyingTicks = false;
    }
  }

  Future<void> _publishWidgets() async {
    final goals = ref.read(goalsProvider).value;
    final quests = ref.read(questsProvider).value;
    final purchases = ref.read(purchasesProvider).value;
    if (goals == null || quests == null || purchases == null) return;
    final day = ref.read(todayProvider);
    final l = currentL10n;
    final content = QuestsWidgetContent.build(
      goals: goals,
      quests: quests,
      stats: HeroStats.compute(
        quests,
        purchases,
        day,
        rewards: ref.read(rewardsProvider).value ?? const <Reward>[],
      ),
      day: day,
      details: ref.read(questsSettingsProvider).widgetDetails,
      l: l,
    );
    // The widgets' texts are in the app's language: republish when it
    // changes.
    final key = '${jsonEncode(content)}|${l.localeName}';
    if (key == _widgetsShown) return;
    _widgetsShown = key;
    await ref
        .read(questsWidgetsProvider)
        .publish(content, QuestsWidgetContent.texts(l));
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(ztSyncControllerProvider);
    // Shares this account's damage with its parties.
    ref.watch(partyPublisherProvider);
    // Reads ZT Tasks only once a list is linked.
    if (ref.watch(tasksLinkProvider).value?.isOn == true) {
      ref.listen(tasksSnapshotProvider, (_, _) => _rewardTasks());
      ref.listen(rewardsProvider, (_, _) => _rewardTasks());
    }
    ref.listen(tasksLinkProvider, (_, _) => _rewardTasks());
    ref.listen(privacyQuestProvider, (_, _) => _rewardPrivacy());
    ref.listen(rewardsProvider, (_, _) => _rewardPrivacy());
    ref.listen(goalsProvider, (_, _) {
      _plan();
      _syncWidgets();
    });
    ref.listen(questsProvider, (_, _) {
      _plan();
      _syncReminder();
      _syncWidgets();
    });
    ref.listen(purchasesProvider, (_, _) => _syncWidgets());
    ref.listen(rewardsProvider, (_, _) => _syncWidgets());
    ref.listen(todayProvider, (_, _) {
      _plan();
      _syncReminder();
      _syncWidgets();
    });
    // The widget texts follow a language change; the debounce lets the new
    // language load first.
    ref.listen(ztLanguageProvider, (_, _) => _syncWidgets());
    ref.listen(questsSettingsProvider, (prev, next) {
      _syncReminder();
      _syncWidgets();
      if (next.useHealth && prev?.useHealth != true) _fillHealth();
    });
    return const HomePage();
  }
}

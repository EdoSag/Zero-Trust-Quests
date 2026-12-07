import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zero_trust_core/zero_trust_core.dart';
import 'package:zerotrust_quests/engine/achievements.dart';
import 'package:zerotrust_quests/engine/hero.dart';
import 'package:zerotrust_quests/model/goal.dart';
import 'package:zerotrust_quests/model/quest.dart';
import 'package:zerotrust_quests/model/reward.dart';
import 'package:zerotrust_quests/privacy/privacy_quest.dart';
import 'package:zerotrust_quests/privacy/privacy_today.dart';
import 'package:zerotrust_quests/ui/today_tab.dart';

import 'support/app.dart';

PrivacySummary summary(int open, DateTime at, {int score = 80}) =>
    PrivacySummary(score: score, open: open, checkedAt: at);

void main() {
  group('the week', () {
    test('starts on Monday, the same on every phone', () {
      expect(weekOf('2026-12-07'), '2026-12-07');
      expect(weekOf('2026-12-09'), '2026-12-07');
      expect(weekOf('2026-12-13'), '2026-12-07');
      expect(weekOf('2027-01-01'), '2026-12-28');
    });
  });

  group("ZT Privacy's answer", () {
    test('score, open count and when; nothing else is read', () {
      final s = PrivacySummary.fromValues({
        'score': '72',
        'open': '4',
        'checked_at': '${DateTime(2026, 12, 7, 9).millisecondsSinceEpoch}',
        'summary': '1',
      })!;
      expect(s.score, 72);
      expect(s.open, 4);
      expect(s.checkedAt, DateTime(2026, 12, 7, 9));
    });

    test('no score yet, or numbers that cannot be, give none', () {
      expect(PrivacySummary.fromValues({'summary': '1'}), isNull);
      expect(
        PrivacySummary.fromValues({
          'score': '120',
          'open': '1',
          'checked_at': '1',
        }),
        isNull,
      );
      expect(
        PrivacySummary.fromValues({
          'score': '50',
          'open': '-1',
          'checked_at': '1',
        }),
        isNull,
      );
    });
  });

  group('the weekly privacy quest', () {
    const tuesday = '2026-12-08';

    test(
      'the first look of the week sets the start; fixing one finishes it',
      () {
        final (first, start) = PrivacyQuest.state(
          summary(3, DateTime(2026, 12, 7, 20)),
          const PrivacyWeek(week: '2026-11-30', open: 5),
          tuesday,
        );
        expect(start.week, '2026-12-07');
        expect(start.open, 3);
        expect(first.done, isFalse);
        expect(PrivacyQuest.reward(first, {}, tuesday), isNull);

        final (later, kept) = PrivacyQuest.state(
          summary(2, DateTime(2026, 12, 8, 10)),
          start,
          tuesday,
        );
        expect(kept, same(start));
        expect(later.done, isTrue);
        final reward = PrivacyQuest.reward(later, {}, tuesday)!;
        expect(reward.id, 'privacy-2026-12-07');
        expect(reward.source, RewardSource.privacy);
        expect(reward.xp, PrivacyQuest.xp);
        expect(reward.gold, PrivacyQuest.gold);
        // Earned already, on this phone or another: not again.
        expect(
          PrivacyQuest.reward(later, {'privacy-2026-12-07'}, tuesday),
          isNull,
        );
      },
    );

    test('nothing to fix counts only when ZT Privacy checked this week', () {
      final (stale, _) = PrivacyQuest.state(
        summary(0, DateTime(2026, 12, 6, 23)),
        null,
        tuesday,
      );
      expect(stale.done, isFalse);
      final (fresh, _) = PrivacyQuest.state(
        summary(0, DateTime(2026, 12, 7, 0, 5)),
        null,
        tuesday,
      );
      expect(fresh.done, isTrue);
    });

    test('a lower count from before this week does not count', () {
      final (state, _) = PrivacyQuest.state(
        summary(1, DateTime(2026, 12, 5)),
        const PrivacyWeek(week: '2026-12-07', open: 3),
        tuesday,
      );
      expect(state.done, isFalse);
    });

    test('rewards count for the hero, and for two achievements', () {
      const rewards = [
        Reward(
          id: 'privacy-2026-11-30',
          source: RewardSource.privacy,
          day: '2026-12-01',
          xp: 50,
          gold: 15,
        ),
        Reward(
          id: 'privacy-2026-12-07',
          source: RewardSource.privacy,
          day: '2026-12-08',
          xp: 50,
          gold: 15,
        ),
      ];
      final stats = HeroStats.compute(
        const [],
        const [],
        tuesday,
        rewards: rewards,
      );
      expect(stats.privacyWeeks, 2);
      expect(stats.partyWins, 0);
      expect(stats.xp, 100);
      expect(stats.gold, 30);
      final progress = {
        for (final p in Achievements.of(stats)) p.achievement.id: p,
      };
      expect(progress['privacy1']!.unlocked, isTrue);
      expect(progress['privacy10']!.value, 2);
    });

    test('a reward from a newer kind is skipped by name, not misread', () {
      expect(Reward.fromJson('x', {'source': 'later', 'xp': 9}), isNull);
      expect(
        Reward.fromJson('privacy-2026-12-07', {
          'source': 'privacy',
          'day': '2026-12-08',
          'xp': 50,
        })!.source,
        RewardSource.privacy,
      );
    });
  });

  group('on the Today tab', () {
    // app()'s day is Tuesday 2026-11-17: its week starts on the 16th.
    final monday = DateTime(2026, 11, 16, 9);

    Future<void> pump(
      WidgetTester tester,
      PrivacySource privacy, {
      List<Reward> rewards = const [],
      Locale locale = ZtLanguages.english,
      Size size = const Size(412, 3000),
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        app(
          const Scaffold(body: TodayTab()),
          privacy: privacy,
          rewards: rewards,
          locale: locale,
          goals: const [
            Goal(
              id: 'g1',
              category: GoalCategory.fitness,
              createdDay: '2026-11-01',
            ),
          ],
          quests: const [
            Quest(
              id: 'daily-g1-2026-11-17-0',
              goalId: 'g1',
              kind: QuestKind.daily,
              day: '2026-11-17',
              steps: [QuestStep(activity: 'pushups', target: 20)],
              difficulty: 1,
              xp: 25,
              gold: 6,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('without ZT Privacy there is no card', (tester) async {
      await pump(tester, const FakePrivacySource());
      expect(find.byKey(const Key('privacy-quest')), findsNothing);
    });

    testWidgets('asks to fix one of the open things, and opens ZT Privacy', (
      tester,
    ) async {
      final opened = <void>[];
      await pump(
        tester,
        FakePrivacySource(PrivacyScore(summary(3, monday)), opened),
      );
      final card = find.byKey(const Key('privacy-quest'));
      expect(card, findsOneWidget);
      expect(find.text('Privacy quest of the week'), findsOneWidget);
      expect(
        find.textContaining('Fix one of the 3 things ZT Privacy points out'),
        findsOneWidget,
      );
      expect(find.textContaining('never which'), findsOneWidget);
      final rect = tester.getRect(card);
      // Under the day's quest.
      expect(
        rect.top,
        greaterThanOrEqualTo(
          tester
              .getRect(find.byKey(const ValueKey('daily-g1-2026-11-17-0')))
              .bottom,
        ),
      );
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(412));
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(opened, hasLength(1));
    });

    testWidgets('shows with no goals yet, under the first-goal prompt', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 900);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        app(
          const Scaffold(body: TodayTab()),
          privacy: FakePrivacySource(PrivacyScore(summary(2, monday))),
        ),
      );
      await tester.pumpAndSettle();
      final card = find.byKey(const Key('privacy-quest'));
      expect(card, findsOneWidget);
      final choose = find.text('Choose a goal');
      expect(choose, findsOneWidget);
      expect(
        tester.getRect(card).top,
        greaterThanOrEqualTo(tester.getRect(choose).bottom),
      );
    });

    testWidgets('no goals and no ZT Privacy: only the first-goal prompt', (
      tester,
    ) async {
      await tester.pumpWidget(
        app(
          const Scaffold(body: TodayTab()),
          privacy: const FakePrivacySource(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('privacy-quest')), findsNothing);
      expect(find.byType(ListView), findsNothing);
    });

    testWidgets('no score yet: open ZT Privacy once', (tester) async {
      await pump(tester, const FakePrivacySource(NoPrivacyScore()));
      expect(
        find.textContaining('Open ZT Privacy once to start'),
        findsOneWidget,
      );
    });

    testWidgets('done this week once the reward is there', (tester) async {
      await pump(
        tester,
        FakePrivacySource(PrivacyScore(summary(3, monday))),
        rewards: const [
          Reward(
            id: 'privacy-2026-11-16',
            source: RewardSource.privacy,
            day: '2026-11-16',
            xp: 50,
            gold: 15,
          ),
        ],
      );
      expect(find.text('Done this week: 50 XP'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsWidgets);
    });

    testWidgets('Hebrew on a small phone with big text fits', (tester) async {
      // The card on its own: the rest of the Today tab has its own tests.
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 1200);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        app(
          const Scaffold(
            body: SingleChildScrollView(child: PrivacyQuestCard()),
          ),
          privacy: FakePrivacySource(
            PrivacyScore(summary(0, DateTime(2026, 11, 10))),
          ),
          locale: ZtLanguages.hebrew,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('משימת הפרטיות של השבוע'), findsOneWidget);
      expect(
        find.textContaining('לפתוח את ZT Privacy השבוע בלי שום דבר לתקן'),
        findsOneWidget,
      );
      final rect = tester.getRect(find.byKey(const Key('privacy-quest')));
      expect(rect.right, lessThanOrEqualTo(320));
    });
  });
}

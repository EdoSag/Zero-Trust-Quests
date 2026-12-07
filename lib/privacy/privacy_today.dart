import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/quests_store.dart';
import '../l10n/l10n.dart';
import '../ui/common.dart';
import 'privacy_quest.dart';

/// Under today's quests: the week's privacy quest, when ZT Privacy is on
/// this phone. Tapping it opens ZT Privacy.
class PrivacyQuestCard extends ConsumerWidget {
  const PrivacyQuestCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final answer = ref.watch(privacyAnswerProvider).value;
    if (answer == null || answer is NoPrivacyApp) {
      return const SizedBox.shrink();
    }
    final l = context.l10n;
    final state = ref.watch(privacyQuestProvider).value;
    final week = weekOf(ref.watch(todayProvider));
    final earned = (ref.watch(rewardsProvider).value ?? const []).any(
      (r) => r.id == PrivacyQuest.rewardId(week),
    );
    final done = earned || (state?.done ?? false);
    final String line;
    if (done) {
      line = l.privacyQuestDone(PrivacyQuest.xp);
    } else if (state == null) {
      line = l.privacyQuestNoScore;
    } else if (state.summary.open > 0) {
      line = l.privacyQuestFix(state.summary.open);
    } else if (state.start == 0) {
      line = l.privacyQuestClear;
    } else {
      line = l.privacyQuestCheck;
    }
    return Card(
      key: const Key('privacy-quest'),
      child: ListTile(
        leading: const CircleAvatar(child: Icon(Icons.shield_outlined)),
        title: Text(l.privacyQuestTitle),
        subtitle: Text(
          done
              ? line
              : '$line\n${l.privacyQuestReward(PrivacyQuest.xp, PrivacyQuest.gold)}',
        ),
        isThreeLine: !done,
        trailing: done
            ? const Icon(Icons.check_circle, color: xpColor)
            : const Icon(Icons.open_in_new),
        onTap: done
            ? null
            : () async {
                final opened = await ref.read(privacySourceProvider).open();
                if (!opened && context.mounted) {
                  showSnack(context, l.privacyNotOpened);
                }
              },
      ),
    );
  }
}

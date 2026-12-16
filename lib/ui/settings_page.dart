import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zero_trust_core/zero_trust_core.dart';

import '../app/quests_settings.dart';
import '../health/health_source.dart';
import '../l10n/l10n.dart';
import '../notify/daily_reminder.dart';
import '../tasks/tasks_link_page.dart';
import 'common.dart';

/// The shared Zero-Trust settings screen, with Quests' own rows.
class QuestsSettingsPage extends ConsumerWidget {
  const QuestsSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final settings = ref.watch(questsSettingsProvider);
    final reminder = settings.reminderMinutes;
    return ZtSettingsPage(
      showSyncStatus: true,
      onSignedOut: () => Navigator.of(context).popUntil((r) => r.isFirst),
      privacyPolicyUrl: Uri.parse('https://zerotrust.bz/privacy'),
      termsUrl: Uri.parse('https://zerotrust.bz/terms'),
      supportUrl: Uri.parse('https://zerotrust.bz/support'),
      // Quests' own rows stay on the settings home under the app's name, as
      // before, and search finds them.
      groups: [
        ZtSettingsGroup(
          id: 'quests',
          icon: Icons.emoji_events_outlined,
          title: l.appTitle,
          inline: true,
          rows: [
            ZtSettingsRow.tile(
              SwitchListTile(
                secondary: const Icon(Icons.favorite_border),
                title: Text(l.useHealth),
                subtitle: Text(l.useHealthHint),
                value: settings.useHealth,
                onChanged: (on) async {
                  if (on) {
                    final source = ref.read(healthSourceProvider);
                    if (!await source.available()) {
                      if (context.mounted) {
                        showSnack(context, l.healthUnavailable);
                      }
                      return;
                    }
                    if (!await source.requestAccess()) {
                      if (context.mounted) showSnack(context, l.healthRefused);
                      return;
                    }
                  }
                  await ref
                      .read(questsSettingsProvider.notifier)
                      .setUseHealth(on);
                },
              ),
            ),
            ZtSettingsRow.tile(
              ListTile(
                leading: const Icon(Icons.notifications_outlined),
                title: Text(l.dailyReminder),
                subtitle: Text(
                  reminder == null
                      ? l.off
                      : MaterialLocalizations.of(context).formatTimeOfDay(
                          TimeOfDay(
                            hour: reminder ~/ 60,
                            minute: reminder % 60,
                          ),
                          alwaysUse24HourFormat:
                              MediaQuery.alwaysUse24HourFormatOf(context),
                        ),
                ),
                trailing: reminder == null
                    ? null
                    : IconButton(
                        tooltip: l.turnOff,
                        icon: const Icon(Icons.notifications_off_outlined),
                        onPressed: () => ref
                            .read(questsSettingsProvider.notifier)
                            .setReminder(null),
                      ),
                onTap: () async {
                  final picked = await showTimePicker(
                    context: context,
                    initialTime: TimeOfDay(
                      hour: (reminder ?? 480) ~/ 60,
                      minute: (reminder ?? 480) % 60,
                    ),
                  );
                  if (picked == null) return;
                  if (!await ref
                      .read(questsRemindersProvider)
                      .requestPermission()) {
                    if (context.mounted) {
                      showSnack(context, l.notificationsRefused);
                    }
                    return;
                  }
                  await ref
                      .read(questsSettingsProvider.notifier)
                      .setReminder(picked.hour * 60 + picked.minute);
                },
              ),
            ),
            // ZT Tasks is read through the account.
            if (!ref.watch(ztLocalVaultOpenProvider))
              ZtSettingsRow(
                title: l.tasksLinkTitle,
                subtitle: l.tasksLinkOff,
                child: const TasksLinkTile(),
              ),
            ZtSettingsRow.tile(
              SwitchListTile(
                secondary: const Icon(Icons.widgets_outlined),
                title: Text(l.widgetDetails),
                subtitle: Text(l.widgetDetailsBody),
                value: settings.widgetDetails,
                onChanged: (on) => ref
                    .read(questsSettingsProvider.notifier)
                    .setWidgetDetails(on),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

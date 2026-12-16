import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zt_reminders/zt_reminders.dart';

/// The reminder's texts, in the app's language.
class ReminderTexts {
  const ReminderTexts({
    required this.channel,
    required this.title,
    required this.body,
  });
  final String channel;
  final String title;
  final String body;
}

/// The phone's reminders (the suite's zt_reminders). Tests put one on
/// `ZtMemoryNotifications` in its place.
final questsRemindersProvider = Provider<ZtReminders>(
  (ref) => ZtReminders.forThisPlatform(),
);

/// "Your quests are waiting", once a day at the chosen time. The text never
/// names a goal or a quest, so nothing private shows on the lock screen.
///
/// The channel id and the notification ids are the ones Quests always
/// used, so the person's channel settings stay and nothing shows twice.
abstract final class DailyReminder {
  /// The notification channel's id. Never changes.
  static const channelId = 'daily_quests';

  /// Dated reminders use [firstId] + the day (0 is today), up to
  /// [maxDays] days.
  static const firstId = 100;
  static const maxDays = 14;

  /// The reminder that repeats every day.
  static const repeatId = firstId + maxDays;

  static ZtReminderChannel channel(String name) => ZtReminderChannel(
    id: channelId,
    name: name,
    importance: Importance.defaultImportance,
    priority: Priority.defaultPriority,
  );

  /// The reminders to keep on the phone for a reminder at [minutes] after
  /// midnight (local time), none when [minutes] is null.
  ///
  /// It repeats every day, at that time on the phone's clock, so it keeps
  /// coming when the app stays closed. When [skipToday] (today's quests
  /// are done) and today's time is still to come, it skips today: the next
  /// [maxDays] - 1 days get a reminder each instead, and the daily one is
  /// set again the next time the app looks.
  static List<ZtReminder> wanted(
    int? minutes,
    ReminderTexts texts, {
    bool skipToday = false,
    required DateTime now,
  }) {
    if (minutes == null) return const [];
    final hour = minutes ~/ 60;
    final minute = minutes % 60;
    final ch = channel(texts.channel);
    final todayAt = DateTime(now.year, now.month, now.day, hour, minute);
    if (skipToday && todayAt.isAfter(now)) {
      return [
        for (var i = 1; i < maxDays; i++)
          ZtReminder.at(
            id: firstId + i,
            at: DateTime(now.year, now.month, now.day + i, hour, minute),
            title: texts.title,
            body: texts.body,
            channel: ch,
          ),
      ];
    }
    return [
      ZtReminder.repeating(
        id: repeatId,
        repeat: ZtRepeat.daily(hour, minute),
        title: texts.title,
        body: texts.body,
        channel: ch,
      ),
    ];
  }

  /// Makes the phone's reminders match [wanted]: also cancels Quests'
  /// earlier ones that are no longer wanted.
  static Future<void> sync(
    ZtReminders reminders,
    int? minutes,
    ReminderTexts texts, {
    bool skipToday = false,
    DateTime? now,
  }) async {
    if (minutes != null) {
      // Named in the app's language (Android's notification settings).
      await reminders.createChannels([channel(texts.channel)]);
    }
    await reminders.sync(
      wanted(minutes, texts, skipToday: skipToday, now: now ?? DateTime.now()),
    );
  }
}

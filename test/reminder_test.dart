import 'package:flutter_test/flutter_test.dart';
import 'package:zerotrust_quests/notify/daily_reminder.dart';
import 'package:zt_reminders/zt_reminders.dart';

const texts = ReminderTexts(
  channel: 'Daily quests',
  title: 'Your quests are ready',
  body: 'Open ZT Quests to see today’s quests.',
);

void main() {
  final morning = DateTime(2026, 11, 17, 7);
  final evening = DateTime(2026, 11, 17, 21);

  test('the same channel and ids as before', () {
    expect(DailyReminder.channelId, 'daily_quests');
    expect(DailyReminder.firstId, 100);
    expect(DailyReminder.repeatId, 114);
  });

  test('every day at the chosen time, on the phone clock', () {
    final wanted = DailyReminder.wanted(8 * 60 + 30, texts, now: morning);
    final daily = wanted.single;
    expect(daily.id, DailyReminder.repeatId);
    expect(daily.repeat, const ZtRepeat.daily(8, 30));
    expect(daily.title, texts.title);
    expect(daily.body, texts.body);
    expect(daily.channel.id, 'daily_quests');
    expect(daily.channel.name, 'Daily quests');
  });

  test("today's quests done: no reminder today, one on each next day", () {
    final wanted = DailyReminder.wanted(
      8 * 60 + 30,
      texts,
      skipToday: true,
      now: morning,
    );
    expect(wanted.map((r) => r.id), [for (var i = 101; i < 114; i++) i]);
    expect(wanted.first.at, DateTime(2026, 11, 18, 8, 30));
    expect(wanted.last.at, DateTime(2026, 11, 30, 8, 30));
    expect(wanted.every((r) => r.repeat == null), isTrue);
  });

  test("done after today's time: the daily one, from tomorrow", () {
    final wanted = DailyReminder.wanted(
      8 * 60 + 30,
      texts,
      skipToday: true,
      now: evening,
    );
    expect(wanted.single.id, DailyReminder.repeatId);
  });

  test('off: nothing', () {
    expect(DailyReminder.wanted(null, texts, now: morning), isEmpty);
  });

  test('sync replaces what was set and cancels when turned off', () async {
    final phone = ZtMemoryNotifications();
    final reminders = ZtReminders(
      platform: phone,
      deviceZone: () async => 'UTC',
    );
    await DailyReminder.sync(reminders, 8 * 60, texts, skipToday: true);
    expect(phone.channels.keys, ['daily_quests']);
    expect(phone.scheduled, isNotEmpty);
    await DailyReminder.sync(reminders, 8 * 60, texts);
    expect(phone.scheduled.keys, [DailyReminder.repeatId]);
    await DailyReminder.sync(reminders, null, texts);
    expect(phone.scheduled, isEmpty);
  });
}

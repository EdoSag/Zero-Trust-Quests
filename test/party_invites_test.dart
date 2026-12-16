import 'package:flutter_test/flutter_test.dart';
import 'package:zero_trust_core/zero_trust_core.dart';
import 'package:zerotrust_quests/party/party_invites.dart';

void main() {
  setUp(PartyInvites.debugReset);

  test('party invites wait until the unlocked app takes them', () {
    final link = Uri.parse('https://zerotrust.bz/join/quests#zt1.quests.abc');
    expect(PartyInvites.handle(link), isTrue);
    // The link that started the app, and the stream: it waits once.
    expect(PartyInvites.handle(link), isTrue);
    expect(PartyInvites.waiting.value, [link.toString()]);
    expect(PartyInvites.take(), [link.toString()]);
    expect(PartyInvites.waiting.value, isEmpty);
  });

  test('other links are left to the next handler', () {
    for (final link in [
      'https://zerotrust.bz/join/tasks#zt1.tasks.abc',
      'https://zerotrust.bz/auth/quests/#token_hash=x&type=signup',
      'https://example.com/join/quests#zt1.quests.abc',
      'http://zerotrust.bz/join/quests#zt1.quests.abc',
    ]) {
      expect(PartyInvites.handle(Uri.parse(link)), isFalse, reason: link);
    }
    expect(PartyInvites.waiting.value, isEmpty);
  });

  test("the core's link listener hands invites over; reset links stay "
      "the core's", () async {
    await ZtEmailLinks.debugReset();
    final verified = <String>[];
    await ZtEmailLinks.listen(
      handlers: const [PartyInvites.handle],
      source: _Links(),
      verifyRecovery: (token) async => verified.add(token),
      onWeb: false,
    );
    await ZtEmailLinks.handle('https://zerotrust.bz/join/quests#zt1.quests.x');
    await ZtEmailLinks.handle(
      'https://zerotrust.bz/auth/quests/#token_hash=abc&type=recovery',
    );
    expect(PartyInvites.waiting.value, [
      'https://zerotrust.bz/join/quests#zt1.quests.x',
    ]);
    expect(verified, ['abc']);
    expect(
      ZtEmailLinks.passwordResetFor('quests'),
      'https://zerotrust.bz/auth/quests/',
    );
    await ZtEmailLinks.debugReset();
  });
}

class _Links implements ZtLinkSource {
  @override
  Future<String?> initialLink() async => null;

  @override
  Stream<String> get links => const Stream.empty();
}

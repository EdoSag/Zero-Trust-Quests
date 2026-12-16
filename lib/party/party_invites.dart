import 'package:flutter/foundation.dart';

/// Party invites (https://zerotrust.bz/join/quests#zt1.quests.…) the app
/// was opened with. The core's listener (`ZtEmailLinks`, started by
/// `ztRunApp`) hands every link that isn't from an account email to
/// [handle]; invites wait here while signed out or locked, and the
/// unlocked app takes them ([take]) and opens the join page.
abstract final class PartyInvites {
  /// The invites waiting to be opened.
  static final waiting = ValueNotifier<List<String>>(const []);

  static final _seen = <String>{};

  /// Takes the waiting invites.
  static List<String> take() {
    final list = waiting.value;
    if (list.isNotEmpty) waiting.value = const [];
    return list;
  }

  /// A link handler for `ZtEmailLinks`: true when [link] is a Quests party
  /// invite, which then waits here. The same link can arrive twice (the
  /// link that started the app, and the stream); it waits once.
  static bool handle(Uri link) {
    if (link.scheme != 'https' ||
        link.host != 'zerotrust.bz' ||
        !link.path.startsWith('/join/quests')) {
      return false;
    }
    final text = link.toString();
    if (_seen.add(text)) waiting.value = [...waiting.value, text];
    return true;
  }

  /// Forgets every invite, for tests.
  @visibleForTesting
  static void debugReset() {
    _seen.clear();
    waiting.value = const [];
  }
}

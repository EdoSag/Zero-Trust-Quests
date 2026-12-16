import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:zero_trust_core/zero_trust_core.dart';

import 'app/app_gate.dart';
import 'app/quests_config.dart';
import 'l10n/l10n.dart';
import 'party/party_data.dart';
import 'party/party_invites.dart';

/// The core's start (ztRunApp): the language picked in Settings, the
/// account server, then the links that open the app before the first
/// screen: those in account emails (ZtEmailLinks) and party invites
/// ([PartyInvites]).
Future<void> main() => ztRunApp(
  config: questsAppConfig,
  beforeStart: () => dotenv.load(fileName: '.env'),
  server: () => ZtServer.fromEnv(dotenv.env),
  linkHandlers: const [PartyInvites.handle],
  overrides: [
    // Parties: only owners set the hunt; each member's numbers only they
    // can write.
    ztSpacePolicyProvider.overrideWithValue(questsSpacePolicy),
  ],
  app: const ZeroTrustQuestsApp(),
);

class ZeroTrustQuestsApp extends StatelessWidget {
  const ZeroTrustQuestsApp({super.key, this.home = const AppGate()});

  final Widget home;

  @override
  Widget build(BuildContext context) => ZtAppFrame(
    // On-device task switcher label; the store name is Zero-Trust Quests.
    title: 'ZT Quests',
    localizationsDelegates: const [AppL10n.delegate],
    home: home,
  );
}

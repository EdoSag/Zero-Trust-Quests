import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zero_trust_core/zero_trust_core.dart';
import 'package:zt_suite_items/zt_suite_items.dart';

import 'linked_tasks.dart';

/// ZT Tasks' app id: its key's HKDF label and `vault_items.app` value.
const tasksAppId = 'tasks';
const tasksAndroidPackage = 'dev.sagron.zerotrusttasks';

/// Quests' own app id, the first half of its copy's file name
/// (`quests_tasks`).
const questsAppId = 'quests';

/// ZT Tasks' key for the unlocked account, derived from the account key at
/// unlock (see AppGate), the way ZT Calendar reads tasks. Zeroed when the
/// vault locks. Quests only reads with it, never writes.
final tasksKeyProvider =
    NotifierProvider<ZtSiblingKeys, Map<String, Uint8List>>(
      () => ZtSiblingKeys({tasksAppId}),
    );

/// Quests' own encrypted copy of ZT Tasks' items (`quests_tasks`), opened
/// with ZT Tasks' key and kept up to date from the account, read only.
/// Separate from ZT Tasks' own file; deleting it loses nothing.
final tasksMirrorProvider = FutureProvider<ZtSiblingMirror>(
  (ref) => openSiblingMirror(
    ref,
    reader: questsAppId,
    appId: tasksAppId,
    key: ref.watch(tasksKeyProvider)[tasksAppId],
  ),
);

/// ZT Tasks' tasks and lists, kept up to date. Tests replace it.
final tasksSnapshotProvider = StreamProvider<TasksSnapshot>((ref) async* {
  final mirror = await ref.watch(tasksMirrorProvider.future);
  yield* mirror.watch().map(
    (items) => TasksSnapshot.fromItems([
      for (final i in items) (i.itemId, i.json),
    ], refreshOk: mirror.lastRefreshOk),
  );
});

/// Each repeating task's due day when Quests last looked, on this phone
/// only (a phone that missed a round leaves it to the one that saw it;
/// both make the same reward id).
final tasksSeenStoreProvider = Provider<TasksSeenStore>(
  (ref) => TasksSeenStore(ref.watch(ztPreferencesStoreProvider)),
);

class TasksSeenStore {
  TasksSeenStore(this._prefs);
  final PreferencesStore _prefs;
  static const _key = 'quests.tasksSeen';

  Future<Map<String, String>> read() async {
    try {
      final raw = await _prefs.read(_key);
      if (raw == null || raw.isEmpty) return {};
      final map = jsonDecode(raw);
      if (map is! Map) return {};
      return {
        for (final e in map.entries)
          if (e.value is String) '${e.key}': e.value as String,
      };
    } on Object {
      return {};
    }
  }

  Future<void> write(Map<String, String> seen) =>
      _prefs.write(_key, jsonEncode(seen));
}

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/cloud/sync_snapshot.dart';
import 'package:mission_book/application/cloud/snapshot_sync_ports.dart';
import 'package:mission_book/application/cloud/sync_preferences.dart';
import 'package:mission_book/data/cloud/sync_snapshot_storage_memory.dart';

void main() {
  final now = DateTime.utc(2026, 12, 21, 8);
  final items = <String, String>{};
  WebSnapshotSyncFileStorage storageForTest({bool full = false}) =>
      WebSnapshotSyncFileStorage(
        clock: () => now,
        readItem: (key) => items[key],
        writeItem: (key, value) {
          if (full) throw StateError('quota');
          items[key] = value;
        },
        removeItem: items.remove,
      );
  StoredDomainBaseline baseline(SyncScopeCategory domain, int version) =>
      StoredDomainBaseline(
        domain: domain,
        version: version,
        snapshot: SyncSnapshot(
          schemaVersion: 21,
          schemaFingerprint: 'a' * 64,
          domain: domain.name,
          deviceId: 'web-device',
          createdAt: now,
          tables: const {},
          attachments: const [],
        ),
      );
  setUp(items.clear);
  test('首次统计包含持久化基线，损坏或错域不影响后续域', () async {
    final storage = storageForTest();
    for (final domain in SyncScopeCategory.values.take(3)) {
      await storage.saveDomainBaseline(baseline(domain, 1));
    }
    items[items.keys.first] = 'damaged';
    items[items.keys.elementAt(1)] = items.values.last;
    final reloaded = storageForTest();
    expect((await reloaded.diskUsage()).historyCount, 1);
    expect((await reloaded.readDomainBaselines()).keys, [
      SyncScopeCategory.records,
    ]);
    await reloaded.clearHistory();
    expect(items, isEmpty);
  });

  test('超过配额仅保留内存新版本，重载不再复用旧基线', () async {
    const domain = SyncScopeCategory.goals;
    await storageForTest().saveDomainBaseline(baseline(domain, 1));
    final storage = storageForTest(full: true);
    await storage.saveDomainBaseline(baseline(domain, 2));
    expect((await storage.readDomainBaselines())[domain]?.version, 2);
    expect(await storageForTest().readDomainBaselines(), isEmpty);
  });
  test('Web 同步前快照可列出、读取、保留最近 5 份并保留附件键', () async {
    final storage = storageForTest();
    final snapshot = SyncSnapshot(
      schemaVersion: 21,
      schemaFingerprint: 'a' * 64,
      deviceId: 'web-device',
      createdAt: now,
      tables: const {
        'app_settings': [
          {'key': 'k', 'value': 'v', 'updated_at': 1},
        ],
      },
      attachments: const [
        SnapshotAttachment(
          key: 'attachments/owner/file.png',
          bytes: 3,
          sha256:
              'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
        ),
      ],
    );
    final names = <String>[];
    for (var index = 0; index < 6; index++) {
      names.add(await storage.savePreSyncSnapshot(snapshot));
    }
    expect(names.toSet(), hasLength(6));
    final infos = await storage.listPreSyncSnapshots();
    expect(infos, hasLength(5));
    expect(infos.map((info) => info.name), isNot(contains(names.first)));
    expect(infos.first.savedAt, now);
    final restored = await storage.readPreSyncSnapshot(names.last);
    expect(restored.deviceId, 'web-device');
    expect(restored.tables['app_settings']!.single['value'], 'v');
    expect(await storage.preSyncAttachmentKeys(), {
      'attachments/owner/file.png',
    });
    await expectLater(
      storage.readPreSyncSnapshot('../base.json.gz'),
      throwsA(isA<FormatException>()),
    );
  });
}

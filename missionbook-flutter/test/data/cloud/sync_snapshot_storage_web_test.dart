import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/cloud/sync_snapshot.dart';
import 'package:mission_book/data/cloud/sync_snapshot_storage_web.dart';

void main() {
  test('Web 同步前快照可列出、读取、保留最近 5 份并保留附件键', () async {
    final now = DateTime.utc(2026, 12, 21, 8);
    final storage = WebSnapshotSyncFileStorage(clock: () => now);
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
          sha256: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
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
    expect(
      await storage.preSyncAttachmentKeys(),
      {'attachments/owner/file.png'},
    );
    await expectLater(
      storage.readPreSyncSnapshot('../base.json.gz'),
      throwsA(isA<FormatException>()),
    );
  });
}

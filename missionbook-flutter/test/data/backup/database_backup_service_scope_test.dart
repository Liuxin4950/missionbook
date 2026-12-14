import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/backup/backup_manifest.dart';
import 'package:mission_book/data/backup/database_backup_service.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/local/database_schema_helpers.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';

import '../../support/service_fixtures.dart';

typedef _Export = ({
  Archive zip,
  Map<String, Object?> manifest,
  Map<String, Object?> tables,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late DriftSessionStore store;

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    store = DriftSessionStore(db, clock: () => DateTime.utc(2026, 12, 8, 12));
  });
  tearDown(() => db.close());

  Future<void> seed(
    String id,
    String title,
    DateTime updatedAt, {
    String? folder,
  }) async {
    final handle = await store.create(id);
    await handle.append('session_created', {'id': id, 'title': title});
    await handle.close();
    // create/append 会写入当前时钟；范围筛选需要可区分的时间。
    await db.customStatement(
      'UPDATE assistant_sessions SET created_at = ?, updated_at = ? WHERE id = ?',
      [updatedAt.millisecondsSinceEpoch, updatedAt.millisecondsSinceEpoch, id],
    );
    if (folder != null) await store.moveConversationToFolder(id, folder);
  }

  Future<_Export> export(
    BackupScope scope, {
    Future<Uint8List> Function(String key)? readAttachment,
  }) async {
    final bytes = await DatabaseBackupService(
      database: db,
      readAttachment: readAttachment ?? (_) async => Uint8List(0),
    ).createScoped(scope);
    final zip = ZipDecoder().decodeBytes(bytes, verify: true);
    final manifest =
        (jsonDecode(
                  utf8.decode(
                    zip.findFile('manifest.json')!.content as List<int>,
                  ),
                )
                as Map)
            .cast<String, Object?>();
    final database =
        (jsonDecode(
                  utf8.decode(
                    zip.findFile('database.json')!.content as List<int>,
                  ),
                )
                as Map)
            .cast<String, Object?>();
    return (
      zip: zip,
      manifest: manifest,
      tables: (database['tables'] as Map).cast<String, Object?>(),
    );
  }

  List<Map<String, Object?>> tableRows(
    Map<String, Object?> tables,
    String name,
  ) => (tables[name] as List).cast<Map<String, Object?>>();

  List<String> sectionNames(Map<String, Object?> manifest) => [
    for (final section
        in (manifest['sections'] as List).cast<Map<String, Object?>>())
      section['name'] as String,
  ];

  Future<void> seedInbox(String id) => db.customStatement(
    'INSERT INTO $proactiveInboxTableName '
    '(id,kind,mission_id,goal_id,analysis_version,dedupe_key,status,question,'
    'quick_replies_json,draft_plan_json,error,attempts,available_at,'
    'created_at,updated_at,expires_at,consumed_at) '
    'VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
    [
      id,
      'review',
      'mission',
      null,
      1,
      'dedupe-$id',
      'pending',
      null,
      null,
      null,
      null,
      0,
      0,
      1,
      1,
      null,
      null,
    ],
  );

  test('导出跳过本机待办队列，队列内容变化不影响结构指纹', () async {
    await seed('a', '会话 A', DateTime.utc(2026, 12, 8, 10));
    await seedInbox('first');
    final before = await export(const BackupScope());
    expect(before.tables.containsKey(proactiveInboxTableName), isFalse);

    await seedInbox('second');
    final after = await export(const BackupScope());
    expect(after.tables.containsKey(proactiveInboxTableName), isFalse);
    expect(
      after.manifest['schemaFingerprint'],
      before.manifest['schemaFingerprint'],
    );
  });

  test('全部范围导出所有会话，并列出业务与助手分区', () async {
    await seed('a', '会话 A', DateTime.utc(2026, 12, 8, 10));
    await seed('b', '会话 B', DateTime.utc(2026, 12, 8, 14));

    final exported = await export(const BackupScope());
    final sessions = tableRows(exported.tables, 'assistant_sessions');
    final records = tableRows(exported.tables, 'assistant_session_records');

    expect(sessions.map((row) => row['id']), unorderedEquals(['a', 'b']));
    expect(records, hasLength(2));
    expect(exported.manifest['formatVersion'], BackupManifestV3.formatVersion);
    expect(
      sectionNames(exported.manifest),
      containsAll(['business', 'assistant', 'assistantReadable']),
    );
    final conversations =
        jsonDecode(
              utf8.decode(
                exported.zip.findFile('assistant-conversations.json')!.content
                    as List<int>,
              ),
            )
            as Map;
    expect((conversations['conversations'] as List), hasLength(2));
  });

  test('指定会话只导出选中会话及其记录，并裁掉其他文件夹键', () async {
    await seed('a', '会话 A', DateTime.utc(2026, 12, 8, 10), folder: '工作');
    await seed('b', '会话 B', DateTime.utc(2026, 12, 8, 14), folder: '学习');

    final exported = await export(
      const BackupScope(
        assistant: AssistantScope(
          mode: AssistantScopeMode.sessions,
          sessionIds: {'a'},
        ),
      ),
    );

    expect(
      tableRows(exported.tables, 'assistant_sessions').map((row) => row['id']),
      ['a'],
    );
    expect(
      tableRows(exported.tables, 'assistant_session_records'),
      hasLength(1),
    );
    final settingKeys = tableRows(
      exported.tables,
      'app_settings',
    ).map((row) => row['key']).toSet();
    expect(settingKeys, contains('assistant.sessionFolder.a'));
    expect(settingKeys, isNot(contains('assistant.sessionFolder.b')));
  });

  test('时段范围按 updatedAt 闭区间过滤', () async {
    await seed('a', '会话 A', DateTime.utc(2026, 12, 8, 10));
    await seed('b', '会话 B', DateTime.utc(2026, 12, 8, 14));

    final exported = await export(
      BackupScope(
        assistant: AssistantScope(
          mode: AssistantScopeMode.range,
          from: DateTime.utc(2026, 12, 8, 12),
          to: DateTime.utc(2026, 12, 8, 14),
        ),
      ),
    );

    expect(
      tableRows(exported.tables, 'assistant_sessions').map((row) => row['id']),
      ['b'],
    );
  });

  test('文件夹范围包含未分组会话的空串选择', () async {
    await seed('a', '会话 A', DateTime.utc(2026, 12, 8, 9), folder: '工作');
    await seed('b', '会话 B', DateTime.utc(2026, 12, 8, 10), folder: '学习');
    await seed('c', '会话 C', DateTime.utc(2026, 12, 8, 11));

    final exported = await export(
      const BackupScope(
        assistant: AssistantScope(
          mode: AssistantScopeMode.folders,
          folders: {'学习', ''},
        ),
      ),
    );

    expect(
      tableRows(exported.tables, 'assistant_sessions').map((row) => row['id']),
      unorderedEquals(['b', 'c']),
    );
  });

  test('关闭可读日志时不生成条目且分区列表不含 assistantReadable', () async {
    await seed('a', '会话 A', DateTime.utc(2026, 12, 8, 10));

    final exported = await export(
      const BackupScope(assistant: AssistantScope(includeReadableLog: false)),
    );

    expect(exported.zip.findFile('assistant-conversations.json'), isNull);
    expect(
      sectionNames(exported.manifest),
      isNot(contains('assistantReadable')),
    );
    expect(
      sectionNames(exported.manifest),
      containsAll(['business', 'assistant']),
    );
    final readme = utf8.decode(
      exported.zip.findFile('README.txt')!.content as List<int>,
    );
    expect(readme, contains('本次包含'));
    expect(readme, contains('本次不包含'));
    expect(readme, contains('本次未勾选，不生成该条目'));
  });

  test('关闭会话附件仍保留业务材料原件和对应清单', () async {
    final missions = MissionService(DriftMissionRepository(db));
    try {
      await createMissionForTest(
        missions,
        title: '附件任务',
        scheduledDate: '2026-12-08',
        timeZone: 'Asia/Shanghai',
        plannedDurationMinutes: 10,
      );
      final mission = (await db.select(db.missions).get()).single;
      final key = 'attachments/${mission.id}/proof.png';
      await db.customStatement(
        'INSERT INTO evidence_records (id,mission_id,submission_id,type,source,attachment_storage_key,attachment_file_name,submitted_at) VALUES (?,?,?,?,?,?,?,?)',
        [
          'image',
          mission.id,
          'batch',
          'IMAGE',
          'FILE_SYSTEM',
          key,
          '证明.png',
          1,
        ],
      );

      var reads = 0;
      final withAttachments = await export(
        const BackupScope(),
        readAttachment: (_) async {
          reads++;
          return Uint8List.fromList([1, 2, 3]);
        },
      );
      expect(reads, 1);
      expect(withAttachments.zip.findFile(key), isNotNull);
      expect((withAttachments.manifest['attachments'] as List), hasLength(1));

      reads = 0;
      final bare = await export(
        const BackupScope(assistant: AssistantScope(includeAttachments: false)),
        readAttachment: (_) async {
          reads++;
          return Uint8List.fromList([1, 2, 3]);
        },
      );
      expect(reads, 1);
      expect(bare.zip.findFile(key)!.content, [1, 2, 3]);
      expect(
        bare.manifest['attachments'],
        withAttachments.manifest['attachments'],
      );
    } finally {
      await missions.dispose();
    }
  });
}

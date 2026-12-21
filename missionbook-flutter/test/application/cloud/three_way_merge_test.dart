import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/cloud/sync_catalog.dart';
import 'package:mission_book/application/cloud/sync_snapshot.dart';
import 'package:mission_book/application/cloud/three_way_merge.dart';
import 'package:mission_book/data/cloud/sync_aggregate_catalog.dart';

void main() {
  SyncDataset dataset(Map<String, List<Map<String, Object?>>> rows) =>
      SyncDataset.fromRows(syncAggregateCatalog, rows);

  Map<String, Object?> mission(
    String id, {
    String title = '任务',
    String? description,
    int updatedAt = 1,
  }) => {
    'id': id,
    'title': title,
    'description': description,
    'location': null,
    'updated_at': updatedAt,
  };

  Map<String, Object?> plan(String missionId) => {
    'id': 'plan-$missionId',
    'mission_id': missionId,
    'objective': '目标',
    'steps': '[]',
    'updated_at': 1,
  };

  Map<String, Object?> schedule(String missionId) => {
    'id': 'schedule-$missionId',
    'mission_id': missionId,
    'revision_number': 1,
    'scheduled_date': '2026-12-21',
    'time_zone': 'Asia/Shanghai',
    'time_policy': 'FIXED',
    'planned_duration_minutes': 30,
    'changed_at': 1,
  };

  Map<String, Object?> event(
    String id,
    String missionId,
    int sequence,
    String type, {
    String? result,
    int occurredAt = 100,
  }) => {
    'id': id,
    'mission_id': missionId,
    'sequence': sequence,
    'type': type,
    'occurred_at': occurredAt,
    'schedule_revision_id': type == 'START' ? 'schedule-$missionId' : null,
    'granted_duration_minutes': null,
    'reason': null,
    'user_reported_result': result,
    'submit_optional_evidence': null,
    'is_retrospective': 0,
  };

  Map<String, Object?> sessionRow(
    String id, {
    String title = '会话',
    int updatedAt = 10,
  }) => {
    'id': id,
    'title': title,
    'created_at': 1,
    'updated_at': updatedAt,
    'mission_id': null,
    'node_id': null,
    'goal_id': null,
    'writer_token': null,
    'writer_lease_until': null,
  };

  Map<String, Object?> record(String sessionId, int sequence, String text) => {
    'session_id': sessionId,
    'sequence': sequence,
    'timestamp': 100 + sequence,
    'type': 'message_added',
    'data': jsonEncode({'text': text}),
    'version': 1,
    'ignorable': 0,
  };

  Map<String, Object?> analysis(
    String id,
    String target, {
    required int createdAt,
    String content = '{}',
  }) => {
    'id': id,
    'scope': 'mission',
    'target_id': target,
    'source_version': 1,
    'content': content,
    'sources_json': '[]',
    'coverage': 1,
    'created_at': createdAt,
    'closing': 0,
  };

  Map<String, Object?> receipt(
    String id, {
    String kind = 'planMissions',
    int createdAt = 1,
  }) => {
    'id': id,
    'kind': kind,
    'fingerprint': 'fp',
    'entity_id': 'entity',
    'result_json': '{}',
    'created_at': createdAt,
  };

  Map<String, Object?> setting(String key, String value, {int updatedAt = 1}) =>
      {'key': key, 'value': value, 'updated_at': updatedAt};

  test('首次同步基线为空：行并集，同编号不同内容逐字段冲突', () {
    final merged = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: dataset({}),
      local: dataset({
        'missions': [
          mission('a', title: '相同'),
          mission('b', title: '仅本机'),
          mission('x', title: '本机标题'),
        ],
      }),
      remote: dataset({
        'missions': [
          mission('a', title: '相同'),
          mission('c', title: '仅云端'),
          mission('x', title: '云端标题'),
        ],
      }),
    );
    expect(merged.conflicts, hasLength(1));
    final conflict = merged.conflicts.single;
    expect(conflict.aggregateId, contains('"x"'));
    expect(conflict.fieldConflicts.single.column, 'title');
    expect(conflict.fieldConflicts.single.localValue, '本机标题');
    expect(conflict.fieldConflicts.single.remoteValue, '云端标题');
    final mergedRoot = merged.merged.tables['missions']!;
    expect(mergedRoot.keys, hasLength(4));
    final resolvedRemote = merged.resolve({
      conflict.fieldConflicts.single.choiceKey: SyncChoiceSide.remote,
    });
    expect(resolvedRemote.hasConflicts, isFalse);
    final resolvedRows = resolvedRemote.merged.tables['missions']!;
    expect(
      resolvedRows[jsonEncode(['x'])]!['title'],
      '云端标题',
    );
  });

  test('字段合并与 updated_at 取较大值：两端改不同字段无冲突', () {
    final result = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: dataset({
        'missions': [
          mission('m', title: '原标题', description: '原说明', updatedAt: 1),
        ],
      }),
      local: dataset({
        'missions': [
          mission('m', title: '新标题', description: '原说明', updatedAt: 5),
        ],
      }),
      remote: dataset({
        'missions': [
          mission('m', title: '原标题', description: '新说明', updatedAt: 9),
        ],
      }),
    );
    expect(result.hasConflicts, isFalse);
    final row = result.merged.tables['missions']![jsonEncode(['m'])]!;
    expect(row['title'], '新标题');
    expect(row['description'], '新说明');
    expect(row['updated_at'], 9);

    // 只有维护字段不同不产生冲突，取较大值。
    final maintenance = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: dataset({
        'missions': [mission('m', title: '原标题', updatedAt: 1)],
      }),
      local: dataset({
        'missions': [mission('m', title: '原标题', updatedAt: 5)],
      }),
      remote: dataset({
        'missions': [mission('m', title: '原标题', updatedAt: 8)],
      }),
    );
    expect(maintenance.hasConflicts, isFalse);
    expect(
      maintenance.merged.tables['missions']![jsonEncode(['m'])]!['updated_at'],
      8,
    );
  });

  test('字段冲突逐字段选择，选择后 updated_at 仍取两端较大值', () {
    final result = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: dataset({
        'missions': [
          mission('m', title: '原', description: '原', updatedAt: 1),
        ],
      }),
      local: dataset({
        'missions': [mission('m', title: '本机', description: '本机改', updatedAt: 5)],
      }),
      remote: dataset({
        'missions': [mission('m', title: '云端', description: '原', updatedAt: 4)],
      }),
    );
    expect(result.conflicts, hasLength(1));
    final conflict = result.conflicts.single;
    expect(conflict.fieldConflicts, hasLength(1));
    final field = conflict.fieldConflicts.single;
    expect(field.column, 'title');
    final resolved = result.resolve({field.choiceKey: SyncChoiceSide.remote});
    expect(resolved.hasConflicts, isFalse);
    final row = resolved.merged.tables['missions']![jsonEncode(['m'])]!;
    expect(row['title'], '云端');
    expect(row['description'], '本机改');
    expect(row['updated_at'], 5);
  });

  test('删改冲突整体选择；一端删除另一端未改直接删除；两端删除也删除', () {
    final result = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: dataset({
        'missions': [mission('m', title: '原', updatedAt: 1)],
      }),
      local: dataset({}),
      remote: dataset({
        'missions': [mission('m', title: '云端改', updatedAt: 2)],
      }),
    );
    expect(result.hasConflicts, isTrue);
    final conflict = result.conflicts.single;
    expect(conflict.wholeRequired, isTrue);
    expect(conflict.wholeReason, 'deletionModification');
    // 未选择前占位保留本机（空）；不静默删除。
    expect(result.merged.tables['missions'], isEmpty);

    final keepRemote = result.resolve({
      wholeChoiceKey(conflict.aggregateId): SyncChoiceSide.remote,
    });
    expect(keepRemote.hasConflicts, isFalse);
    expect(
      keepRemote.merged.tables['missions']![jsonEncode(['m'])]!['title'],
      '云端改',
    );
    final keepLocal = result.resolve({
      wholeChoiceKey(conflict.aggregateId): SyncChoiceSide.local,
    });
    expect(keepLocal.hasConflicts, isFalse);
    expect(keepLocal.merged.tables['missions'], isEmpty);

    // 一端删除，另一端等于基线 → 删除生效。
    final deleted = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: dataset({
        'missions': [mission('m', title: '原')],
      }),
      local: dataset({}),
      remote: dataset({
        'missions': [mission('m', title: '原')],
      }),
    );
    expect(deleted.hasConflicts, isFalse);
    expect(deleted.merged.tables['missions'], isEmpty);

    // 两端都删除。
    final bothDeleted = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: dataset({
        'missions': [mission('m', title: '原')],
      }),
      local: dataset({}),
      remote: dataset({}),
    );
    expect(bothDeleted.hasConflicts, isFalse);
    expect(bothDeleted.merged.tables['missions'], isEmpty);
  });

  test('两端新增不同主键的行都加入；一端修改一端未改采用修改端', () {
    final added = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: dataset({}),
      local: dataset({
        'records': [
          {'id': 'r1', 'type': 'TEXT', 'source': 'USER', 'content': '甲'},
        ],
      }),
      remote: dataset({
        'records': [
          {'id': 'r2', 'type': 'TEXT', 'source': 'USER', 'content': '乙'},
        ],
      }),
    );
    expect(added.hasConflicts, isFalse);
    expect(added.merged.tables['records']!.keys, hasLength(2));
    expect(added.addedCount, 2);

    final modified = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: dataset({
        'records': [
          {'id': 'r1', 'type': 'TEXT', 'source': 'USER', 'content': '原'},
        ],
      }),
      local: dataset({
        'records': [
          {'id': 'r1', 'type': 'TEXT', 'source': 'USER', 'content': '改'},
        ],
      }),
      remote: dataset({
        'records': [
          {'id': 'r1', 'type': 'TEXT', 'source': 'USER', 'content': '原'},
        ],
      }),
    );
    expect(modified.hasConflicts, isFalse);
    expect(modified.updatedCount, 1);
    expect(
      modified.merged.tables['records']![jsonEncode(['r1'])]!['content'],
      '改',
    );
  });

  test('会话前缀增量：只有一端续聊直接补齐较长一端', () {
    final result = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: dataset({
        'assistant_sessions': [sessionRow('s')],
        'assistant_session_records': [
          record('s', 0, '你好'),
          record('s', 1, '在吗'),
        ],
      }),
      local: dataset({
        'assistant_sessions': [sessionRow('s')],
        'assistant_session_records': [
          record('s', 0, '你好'),
          record('s', 1, '在吗'),
        ],
      }),
      remote: dataset({
        'assistant_sessions': [sessionRow('s', updatedAt: 20)],
        'assistant_session_records': [
          record('s', 0, '你好'),
          record('s', 1, '在吗'),
          record('s', 2, '继续聊'),
        ],
      }),
    );
    expect(result.hasConflicts, isFalse);
    final records = result.merged.tables['assistant_session_records']!.values
        .toList()
      ..sort((a, b) => (a['sequence'] as int).compareTo(b['sequence'] as int));
    expect(records.map((row) => row['sequence']), [0, 1, 2]);
    expect(records.last['data'], contains('继续聊'));
    // 没有产生另存会话。
    expect(
      result.merged.tables['assistant_sessions']!.keys,
      [jsonEncode(['s'])],
    );
  });

  test('两端同时续聊同一会话：自动另存（另一设备）且两端结果一致', () {
    final base = dataset({
      'assistant_sessions': [sessionRow('s', updatedAt: 10)],
      'assistant_session_records': [
        record('s', 0, '你好'),
        record('s', 1, '在吗'),
      ],
    });
    final local = dataset({
      'assistant_sessions': [sessionRow('s', updatedAt: 20)],
      'assistant_session_records': [
        record('s', 0, '你好'),
        record('s', 1, '在吗'),
        record('s', 2, '手机续聊'),
      ],
    });
    final remote = dataset({
      'assistant_sessions': [sessionRow('s', updatedAt: 30)],
      'assistant_session_records': [
        record('s', 0, '你好'),
        record('s', 1, '在吗'),
        record('s', 2, '平板续聊'),
      ],
    });
    final first = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: base,
      local: local,
      remote: remote,
    );
    final second = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: base,
      local: remote,
      remote: local,
    );
    expect(first.hasConflicts, isFalse);
    expect(second.hasConflicts, isFalse);

    List<Map<String, Object?>> recordsOf(
      SyncDataset data,
      String sessionId,
    ) {
      final rows = data.tables['assistant_session_records']!.values
          .where((row) => row['session_id'] == sessionId)
          .toList()
        ..sort((a, b) => (a['sequence'] as int).compareTo(b['sequence'] as int));
      return rows;
    }

    // 原会话保留最近更新的云端续聊。
    final originalRecords = recordsOf(first.merged, 's');
    expect(originalRecords.map((row) => row['sequence']), [0, 1, 2]);
    expect(originalRecords.last['data'], contains('平板续聊'));

    // 另一端另存为新编号，带共同前缀与自己的分叉消息。
    final sessions = first.merged.tables['assistant_sessions']!;
    expect(sessions.keys, hasLength(2));
    final forkKey = sessions.keys.firstWhere((key) => key != jsonEncode(['s']));
    final fork = sessions[forkKey]!;
    expect(fork['title'], '会话（另一设备）');
    final forkId = fork['id'] as String;
    final forkRecords = recordsOf(first.merged, forkId);
    expect(forkRecords.map((row) => row['sequence']), [0, 1, 2]);
    expect(forkRecords.first['data'], contains('你好'));
    expect(forkRecords.last['data'], contains('手机续聊'));

    // 两端分别合并得到同一个新会话编号与内容。
    final secondForkKey = second.merged.tables['assistant_sessions']!.keys
        .firstWhere((key) => key != jsonEncode(['s']));
    expect(secondForkKey, forkKey);
    expect(
      recordsOf(second.merged, forkId).map((row) => row['data']),
      forkRecords.map((row) => row['data']),
    );
  });

  test('远端已包含自动另存的会话时再次合并只保留一个聚合', () {
    final base = dataset({
      'assistant_sessions': [sessionRow('s', updatedAt: 10)],
      'assistant_session_records': [
        record('s', 0, '你好'),
        record('s', 1, '在吗'),
      ],
    });
    final tablet = dataset({
      'assistant_sessions': [sessionRow('s', updatedAt: 20)],
      'assistant_session_records': [
        record('s', 0, '你好'),
        record('s', 1, '在吗'),
        record('s', 2, '平板续聊'),
      ],
    });
    final phone = dataset({
      'assistant_sessions': [sessionRow('s', updatedAt: 30)],
      'assistant_session_records': [
        record('s', 0, '你好'),
        record('s', 1, '在吗'),
        record('s', 2, '手机续聊'),
      ],
    });
    final phoneUploaded = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: base,
      local: phone,
      remote: tablet,
    );
    expect(phoneUploaded.hasConflicts, isFalse);
    final forkKey = phoneUploaded.merged.tables['assistant_sessions']!.keys
        .firstWhere((key) => key != jsonEncode(['s']));

    // 平板拉取手机已上传的版本：原会话分叉结果与远端已有的另存会话一致。
    final remoteWithFork = dataset(phoneUploaded.merged.toRows());
    final sync = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: base,
      local: tablet,
      remote: remoteWithFork,
    );
    expect(sync.hasConflicts, isFalse);
    final forkOutcomes = sync.aggregates.where(
      (outcome) => outcome.aggregateId.endsWith(forkKey),
    );
    expect(forkOutcomes, hasLength(1));
    expect(forkOutcomes.single.synthetic, isFalse);
    expect(sync.merged.tables['assistant_sessions']!.keys, hasLength(2));
    final forkRows = sync.merged.tables['assistant_session_records']!.values
        .where((row) => row['session_id'] == jsonDecode(forkKey)[0])
        .toList()
      ..sort((a, b) => (a['sequence'] as int).compareTo(b['sequence'] as int));
    expect(forkRows.last['data'], contains('平板续聊'));

    // 已在手机上传版本上再走一次 apply 校验：聚合不应重复。
    final second = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: base,
      local: tablet,
      remote: remoteWithFork,
    );
    expect(second.aggregates.where((o) => o.aggregateId == forkOutcomes.single.aggregateId), hasLength(1));
  });

  test('执行记录前缀增量直接补齐；两端都追加导致序号冲突时该任务整体冲突', () {
    final baseRows = {
      'missions': [mission('m', title: '跑步')],
      'execution_plans': [plan('m')],
      'mission_schedule_revisions': [schedule('m')],
      'execution_events': [event('start', 'm', 1, 'START')],
    };
    final extended = dataset({
      ...baseRows,
      'execution_events': [
        event('start', 'm', 1, 'START'),
        event('end', 'm', 2, 'END', result: 'COMPLETED', occurredAt: 200),
      ],
    });
    final unchanged = dataset({
      'missions': [mission('m', title: '跑步', updatedAt: 2)],
      'execution_plans': [plan('m')],
      'mission_schedule_revisions': [schedule('m')],
      'execution_events': [event('start', 'm', 1, 'START')],
    });
    final prefix = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: dataset(baseRows),
      local: extended,
      remote: unchanged,
    );
    expect(prefix.hasConflicts, isFalse);
    final events = prefix.merged.tables['execution_events']!.values.toList()
      ..sort((a, b) => (a['sequence'] as int).compareTo(b['sequence'] as int));
    expect(events.map((row) => row['type']), ['START', 'END']);

    // 两端各自追加了序号 2 的不同事件 → 结构校验不通过，整任务冲突。
    final localConflict = dataset({
      ...baseRows,
      'execution_events': [
        event('start', 'm', 1, 'START'),
        event('local-end', 'm', 2, 'END', result: 'COMPLETED'),
      ],
    });
    final remoteConflict = dataset({
      ...baseRows,
      'execution_events': [
        event('start', 'm', 1, 'START'),
        event('remote-pause', 'm', 2, 'PAUSE'),
      ],
    });
    final conflict = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: dataset(baseRows),
      local: localConflict,
      remote: remoteConflict,
    );
    expect(conflict.hasConflicts, isTrue);
    final item = conflict.conflicts.single;
    expect(item.wholeRequired, isTrue);
    expect(item.wholeReason, 'mergeInvalid');
    final localChosen = conflict.resolve({
      wholeChoiceKey(item.aggregateId): SyncChoiceSide.local,
    });
    expect(localChosen.hasConflicts, isFalse);
    expect(
      localChosen.merged.tables['execution_events']!.values
          .map((row) => row['id'])
          .toSet(),
      {'start', 'local-end'},
    );
  });

  test('分析结果不询问，取 created_at 较新的一份', () {
    final result = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: dataset({}),
      local: dataset({
        'analysis_versions': [
          analysis('a1', 'm', createdAt: 100, content: '旧'),
        ],
      }),
      remote: dataset({
        'analysis_versions': [
          analysis('a2', 'm', createdAt: 200, content: '新'),
        ],
      }),
    );
    expect(result.hasConflicts, isFalse);
    final rows = result.merged.tables['analysis_versions']!.values.toList();
    expect(rows.single['id'], 'a2');
    expect(rows.single['content'], '新');
  });

  test('操作回执按 id 取并集', () {
    final result = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: dataset({}),
      local: dataset({
        'operation_receipts': [receipt('r1')],
      }),
      remote: dataset({
        'operation_receipts': [receipt('r2')],
      }),
    );
    expect(result.hasConflicts, isFalse);
    expect(result.merged.tables['operation_receipts']!.keys, hasLength(2));
    expect(
      result.merged.tables['operation_receipts']!.keys.toSet(),
      {jsonEncode(['r1']), jsonEncode(['r2'])},
    );
  });

  test('业务设置逐键合并，值冲突逐字段选，updated_at 取较大值', () {
    final result = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: dataset({
        'app_settings': [setting('memory.extraction.enabled', '1', updatedAt: 1)],
      }),
      local: dataset({
        'app_settings': [setting('memory.extraction.enabled', '0', updatedAt: 5)],
      }),
      remote: dataset({
        'app_settings': [setting('memory.extraction.enabled', '2', updatedAt: 3)],
      }),
    );
    expect(result.conflicts, hasLength(1));
    final field = result.conflicts.single.fieldConflicts.single;
    expect(field.column, 'value');
    final chosen = result.resolve({field.choiceKey: SyncChoiceSide.remote});
    final row = chosen.merged.tables['app_settings']![
        jsonEncode(['memory.extraction.enabled'])]!;
    expect(row['value'], '2');
    expect(row['updated_at'], 5);

    // 会话文件夹键随会话聚合按普通字段合并。
    final folder = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: dataset({}),
      local: dataset({
        'assistant_sessions': [sessionRow('s')],
        'app_settings': [
          setting('${sessionFolderSettingPrefix}s', '工作', updatedAt: 1),
        ],
      }),
      remote: dataset({
        'assistant_sessions': [sessionRow('s')],
      }),
    );
    expect(folder.hasConflicts, isFalse);
    expect(
      folder.merged.tables['app_settings']![
          jsonEncode(['${sessionFolderSettingPrefix}s'])]!['value'],
      '工作',
    );
  });
}

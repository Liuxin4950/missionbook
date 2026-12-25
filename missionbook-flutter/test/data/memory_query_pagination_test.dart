import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_memory_repository.dart';
import 'package:mission_book/domain/entities/record_entities.dart';

class _CountingMemory extends DriftMemoryRepository {
  _CountingMemory(super.db, {super.clock});
  final rankedRows = <int>[];
  final sourceQueries = <String>[];
  int revisionScans = 0;

  @override
  Future<List<Map<String, Object?>>> rows(
    String sql, [
    List<Object?> args = const [],
  ]) async {
    final result = await super.rows(sql, args);
    if (sql.startsWith('SELECT ranked.*')) rankedRows.add(result.length);
    if (sql.contains('FROM assistant_session_records')) sourceQueries.add(sql);
    if (sql.contains('FROM memory_versions WHERE change_kind=')) {
      revisionScans++;
    }
    return result;
  }
}

void main() {
  late AppDatabase db;
  late DateTime now;
  late _CountingMemory repository;

  setUp(() {
    now = DateTime.utc(2030, 1, 1, 8);
    db = AppDatabase(executor: NativeDatabase.memory());
    repository = _CountingMemory(db, clock: () => now);
  });

  tearDown(() => db.close());

  Map<String, Object?> entry(
    String id, {
    String? content,
    int importance = 50,
    String layer = 'semantic',
    int? expiresAt,
    String? sourceRef,
  }) => {
    'id': id,
    'content': content ?? '事实 $id',
    'topic': '主题 $id',
    'layer': layer,
    'certainty': 'stated',
    'importance': importance,
    'sourceKind': 'user',
    'expiresAt': ?expiresAt,
    'sourceRef': ?sourceRef,
  };

  test('无界分页只返回当前页，总数、排序和 nextOffset 与全量读取一致', () async {
    for (var i = 0; i < 25; i++) {
      await repository.saveMemory(entry('m$i', importance: i + 1));
    }
    final all = await repository.queryMemory(
      limit: 300,
      includeSourceText: false,
    );
    final expectedIds = [
      for (final item in all['items'] as List)
        (item as Map<String, Object?>)['id'] as String,
    ];
    expect(all['total'], 25);
    expect(expectedIds, hasLength(25));

    final first = await repository.queryMemory(
      limit: 20,
      includeSourceText: false,
    );
    expect(first['total'], 25);
    expect(first['nextOffset'], 20);
    expect(first['truncated'], isTrue);
    final firstIds = [
      for (final item in first['items'] as List)
        (item as Map<String, Object?>)['id'] as String,
    ];
    expect(firstIds, expectedIds.take(20));
    expect(repository.rankedRows.last, 20);

    final second = await repository.queryMemory(
      limit: 20,
      offset: 20,
      includeSourceText: false,
    );
    expect(second['total'], 25);
    expect(second['nextOffset'], isNull);
    expect(second['truncated'], isFalse);
    final secondIds = [
      for (final item in second['items'] as List)
        (item as Map<String, Object?>)['id'] as String,
    ];
    expect(secondIds, expectedIds.skip(20));
    expect(repository.rankedRows.last, 5);
  });

  test('来源原话按会话一次批量读取并在多条记忆间复用', () async {
    final at = now.millisecondsSinceEpoch;
    await db
        .into(db.assistantSessions)
        .insert(
          AssistantSessionsCompanion.insert(
            id: 'session',
            title: '来源会话',
            createdAt: at,
            updatedAt: at,
          ),
        );
    await db.batch((batch) {
      batch.insertAll(db.assistantSessionRecords, [
        for (var sequence = 1; sequence <= 3; sequence++)
          AssistantSessionRecordsCompanion.insert(
            sessionId: 'session',
            sequence: sequence,
            timestamp: at,
            type: 'message_added',
            data: jsonEncode({
              'message': {
                'role': 'user',
                'content': [
                  {
                    'type': 'text',
                    'text': sequence == 3
                        ? '第三句原话 MissionBook 文本附件 附件正文'
                        : '第$sequence句原话',
                  },
                ],
              },
            }),
          ),
      ]);
    });
    await repository.saveMemory(
      entry('one', importance: 90, sourceRef: 'conversation:session:1'),
    );
    await repository.saveMemory(
      entry('two', importance: 80, sourceRef: 'conversation:session:2'),
    );
    await repository.saveMemory(
      entry('three', importance: 70, sourceRef: 'conversation:session:3'),
    );
    repository.sourceQueries.clear();
    final page = await repository.queryMemory(limit: 20);
    expect(repository.sourceQueries, hasLength(1));
    final byId = {
      for (final item in page['items'] as List)
        (item as Map<String, Object?>)['id']: item,
    };
    expect(byId['one']!['sourceText'], '第1句原话');
    expect(byId['two']!['sourceText'], '第2句原话');
    expect(byId['three']!['sourceText'], '第三句原话 ');
  });

  test('selectMemory 保持幂等结果并校验同一编号的不同请求', () async {
    await repository.saveMemory(entry('a', importance: 80));
    await repository.saveMemory(entry('b', importance: 60));
    final first = await repository.selectMemory(
      sessionId: 'session',
      selectionId: 'selection',
    );
    expect((first['items'] as List).map((item) => (item as Map)['id']), [
      'a',
      'b',
    ]);
    expect(
      await repository.selectMemory(
        sessionId: 'session',
        selectionId: 'selection',
      ),
      first,
    );
    await repository.saveMemory(entry('c', importance: 100));
    expect(
      await repository.selectMemory(
        sessionId: 'session',
        selectionId: 'selection',
      ),
      first,
      reason: '已写入回执的清单不能因后续新增重新生成',
    );
    await expectLater(
      repository.selectMemory(
        sessionId: 'session',
        selectionId: 'selection',
        search: '不同请求',
      ),
      throwsA(isA<EvidenceConflict>()),
    );
    expect(
      await repository.selectionItemVersion(
        sessionId: 'session',
        selectionId: 'selection',
        itemId: '1',
      ),
      containsPair('id', 'a'),
    );
  });

  test('contextRevision 缓存按数据库 stamp 和最早到期时间失效', () async {
    await repository.saveMemory(
      entry(
        'expires',
        expiresAt: now.add(const Duration(seconds: 2)).millisecondsSinceEpoch,
      ),
    );
    final initial = await repository.contextRevision();
    expect(repository.revisionScans, 1);
    expect(await repository.contextRevision(), initial);
    expect(repository.revisionScans, 1);
    now = now.add(const Duration(milliseconds: 100));
    expect(await repository.contextRevision(), initial);
    expect(repository.revisionScans, 1);

    now = now.add(const Duration(seconds: 2));
    final expired = await repository.contextRevision();
    expect(expired, isNot(initial));
    expect(repository.revisionScans, 2);

    now = now.subtract(const Duration(seconds: 3));
    expect(await repository.contextRevision(), initial);
    expect(repository.revisionScans, 3);

    await repository.saveMemory(entry('new'));
    expect(await repository.contextRevision(), initial);
    expect(repository.revisionScans, 4);
  });
}

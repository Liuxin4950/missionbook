import 'dart:io';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/local/app_database.dart';

void main() {
  late AppDatabase database;
  late DriftSessionStore store;

  setUp(() {
    database = AppDatabase(executor: NativeDatabase.memory());
    store = DriftSessionStore(database);
  });

  tearDown(() async {
    await database.close();
  });

  test('会话日志按序保存，关闭后重开并分页读取', () async {
    final handle = await store.create('session-a');
    await handle.append('session_created', {
      'id': 'session-a',
      'title': '今天安排',
    });
    await handle.append('message_added', {'value': 1});
    await handle.append('message_added', {'value': 2});
    expect(handle.recordCount, 3);
    await handle.close();

    final reopened = await store.open('session-a');
    expect(reopened.recordCount, 3);
    final page = await reopened.readRecords(start: 1, limit: 1);
    expect(page, hasLength(1));
    expect(page.single.sequence, 1);
    expect(page.single.data['value'], 1);
    expect(await store.listSessionIds(), ['session-a']);
    expect((await store.listConversations()).single.title, '今天安排');
    await reopened.close();

    final empty = await store.create('empty');
    await empty.close();
    final reopenedEmpty = await store.open('empty');
    expect(reopenedEmpty.recordCount, 0);
    await reopenedEmpty.close();
  });

  test('同名目录复用，移出和删除会话清理对应设置', () async {
    for (final id in ['one', 'two']) {
      final handle = await store.create(id);
      await handle.close();
      await store.moveConversationToFolder(id, ' 目录 ');
    }
    expect(
      (await store.listConversations()).map((item) => item.folderName),
      everyElement('目录'),
    );
    await store.moveConversationToFolder('one', null);
    await store.saveRecentBrief('two', 'v', '缓存');
    await store.delete('two');
    expect((await store.listConversations()).single.folderName, isNull);
    expect(await database.select(database.appSettings).get(), isEmpty);
    await expectLater(
      store.moveConversationToFolder('two', '目录'),
      throwsStateError,
    );
  });

  test('关闭 SQLite 文件后重开，读取会话最后移动到的目录', () async {
    final directory = await Directory.systemTemp.createTemp('session-folders-');
    addTearDown(() async {
      await database.close();
      await directory.delete(recursive: true);
    });
    final file = File('${directory.path}/sessions.sqlite');
    await database.close();
    database = AppDatabase(executor: NativeDatabase(file));
    store = DriftSessionStore(database);
    final handle = await store.create('reopen');
    await handle.close();
    await store.moveConversationToFolder('reopen', '原目录');
    await store.moveConversationToFolder('reopen', '新目录');
    await database.close();
    database = AppDatabase(executor: NativeDatabase(file));
    final item = (await DriftSessionStore(database).listConversations()).single;
    expect(item.id, 'reopen');
    expect(item.folderName, '新目录');
  });

  test('初始记录原子导入且序号必须连续', () async {
    final records = [
      SessionRecord(
        sequence: 0,
        timestamp: DateTime.utc(2026, 10, 29),
        type: 'session_created',
        data: const {'id': 'imported', 'title': '导入会话'},
      ),
      SessionRecord(
        sequence: 1,
        timestamp: DateTime.utc(2026, 10, 29, 0, 1),
        type: 'message_added',
        data: const {'value': true},
      ),
    ];
    final handle = await store.create('imported', initialRecords: records);
    expect(handle.recordCount, 2);
    expect((await handle.readRecords()).last.data['value'], isTrue);
    await handle.close();

    await expectLater(
      store.create(
        'broken',
        initialRecords: [
          SessionRecord(
            sequence: 2,
            timestamp: DateTime.utc(2026),
            type: 'session_created',
            data: const {},
          ),
        ],
      ),
      throwsFormatException,
    );
  });

  test('写租约阻止第二写入者，关闭后释放', () async {
    final first = await store.create('shared');
    await expectLater(store.open('shared'), throwsStateError);
    await first.close();
    final second = await store.open('shared');
    await second.close();
  });

  test('后台超过租期后原持有者可直接继续写入并续租', () async {
    var now = DateTime.utc(2026, 11, 3, 12);
    final leasedStore = DriftSessionStore(
      database,
      clock: () => now,
      writerLease: const Duration(seconds: 3),
    );
    final handle = await leasedStore.create('background');
    await handle.append('message_added', {'value': 1});
    now = now.add(const Duration(minutes: 10));
    await handle.append('message_added', {'value': 2});
    expect((await handle.readRecords()).map((r) => r.sequence), [0, 1]);
    await expectLater(leasedStore.open('background'), throwsStateError);
    await handle.close();
  });

  test('过期租约可接管，旧写入者不能继续追加', () async {
    var now = DateTime.utc(2026, 10, 29, 12);
    final leasedStore = DriftSessionStore(
      database,
      clock: () => now,
      writerLease: const Duration(seconds: 3),
    );
    final first = await leasedStore.create('lease');
    now = now.add(const Duration(seconds: 4));
    final second = await leasedStore.open('lease');
    await expectLater(
      first.append('message_added', const {}),
      throwsStateError,
    );
    await second.close();
    await first.close();
  });

  test('单实例宿主重启时回收上一进程未过期租约，且不破坏运行期并发保护', () async {
    var now = DateTime.utc(2026, 11, 3, 12);
    // 上一进程产生会话后崩溃（未 close，未释放租约）。
    final crashed = DriftSessionStore(
      database,
      clock: () => now,
      writerLease: const Duration(seconds: 30),
    );
    final leaked = await crashed.create('crash');
    // 5 秒后租约仍未过期：未开启单实例启动回收的 store（如 Web 多标签页）仍必须拒绝。
    now = now.add(const Duration(seconds: 5));
    final anotherWindow = DriftSessionStore(
      database,
      clock: () => now,
      writerLease: const Duration(seconds: 30),
    );
    await expectLater(anotherWindow.open('crash'), throwsStateError);

    // 单实例原生宿主重启后开启 reclaimStaleOnStart，首次写入前回收遗留租约。
    final restarted = DriftSessionStore(
      database,
      clock: () => now,
      writerLease: const Duration(seconds: 30),
      reclaimStaleOnStart: true,
    );
    final reopened = await restarted.open('crash');
    expect(reopened.recordCount, 0);
    // 启动回收只执行一次：运行期已持有的租约仍阻止第二写入者与删除。
    await expectLater(restarted.open('crash'), throwsStateError);
    await expectLater(restarted.delete('crash'), throwsStateError);
    // 显式再次调用 reclaimStaleWriterLeases 也不会误清本实例正在使用的活跃句柄。
    await restarted.reclaimStaleWriterLeases();
    await reopened.append('message_added', {'value': 1});
    expect(reopened.recordCount, 1);
    await expectLater(
      leaked.append('message_added', {'value': 2}),
      throwsStateError,
    );
    await reopened.close();
    await leaked.close();
  });

  test('单实例宿主重启后并发创建与打开共用一次回收，不互相清除租约', () async {
    var now = DateTime.utc(2026, 11, 3, 12);
    final crashed = DriftSessionStore(
      database,
      clock: () => now,
      writerLease: const Duration(seconds: 30),
    );
    final leaked = await crashed.create('existing');
    now = now.add(const Duration(seconds: 2));
    final restarted = DriftSessionStore(
      database,
      clock: () => now,
      writerLease: const Duration(seconds: 30),
      reclaimStaleOnStart: true,
    );
    final handles = await Future.wait([
      restarted.open('existing'),
      restarted.create('fresh'),
    ]);
    await handles[0].append('message_added', {'from': 'existing'});
    await handles[1].append('message_added', {'from': 'fresh'});
    await handles[0].close();
    await handles[1].close();
    await leaked.close();
  });

  test('并发追加由事务分配序号，两条都成功且序号连续', () async {
    final handle = await store.create('concurrent');
    final results = await Future.wait([
      handle.append('message_added', {'value': 1}),
      handle.append('message_added', {'value': 2}),
    ]);
    expect(results.map((record) => record.sequence), unorderedEquals([0, 1]));
    expect(handle.recordCount, 2);
    final records = await handle.readRecords();
    expect(records.map((record) => record.sequence), [0, 1]);
    expect(records.map((record) => record.data['value']), unorderedEquals([1, 2]));
    await handle.close();
  });

  test('追加不依赖缓存计数，其他写入者落库后仍使用当前最大序号', () async {
    final handle = await store.create('stale-cache');
    // 模拟另一写入者已提交 sequence 0，而本句柄缓存仍停留在 0。
    await database
        .into(database.assistantSessionRecords)
        .insert(
          AssistantSessionRecordsCompanion.insert(
            sessionId: 'stale-cache',
            sequence: 0,
            timestamp: DateTime.utc(2026, 11, 3).millisecondsSinceEpoch,
            type: 'message_added',
            data: '{"value":0}',
          ),
        );
    final record = await handle.append('message_added', {'value': 1});
    expect(record.sequence, 1);
    expect(handle.recordCount, 2);
    expect(
      (await handle.readRecords()).map((record) => record.sequence),
      [0, 1],
    );
    await handle.close();
  });

  test('关联引用可重建，活跃会话不能删除', () async {
    final handle = await store.create('referenced');
    await store.attachReference('referenced', missionId: 'mission-1');
    expect((await store.listConversations()).single.missionId, 'mission-1');
    await expectLater(store.delete('referenced'), throwsStateError);
    await handle.close();
    await store.delete('referenced');
    expect(await store.listSessionIds(), isEmpty);
  });
}

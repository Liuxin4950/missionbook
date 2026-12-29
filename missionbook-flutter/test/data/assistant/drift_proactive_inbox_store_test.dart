import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/data/assistant/drift_proactive_inbox_store.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';
import 'package:mission_book/domain/rules/interaction_rules.dart';

void main() {
  late AppDatabase database;
  late ProactiveInboxStore store;

  const now = 1000;
  const hour = 60 * 60 * 1000;

  setUp(() async {
    database = AppDatabase(executor: NativeDatabase.memory());
    // 队列领取前会核验任务存在性，状态流转用例需真实的关联任务。
    await database
        .into(database.missions)
        .insert(
          MissionsCompanion.insert(
            id: 'mission-1',
            title: '待复盘的任务',
            createdAt: now,
            updatedAt: now,
          ),
        );
    store = DriftProactiveInboxStore(database);
  });

  tearDown(() async {
    await database.close();
  });

  ProactiveInboxDraft draft(
    String id, {
    String dedupe = 'dedupe',
    String missionId = 'mission-1',
    String? goalId,
    ProactiveInboxKind kind = ProactiveInboxKind.review,
    int? expiresAt,
    String question = '要继续吗？',
    String? quickRepliesJson = '["继续","稍后"]',
    String? draftPlanJson = '{"steps":[]}',
  }) => ProactiveInboxDraft(
    id: id,
    kind: kind,
    missionId: missionId,
    goalId: goalId,
    analysisVersion: 1,
    dedupeKey: dedupe,
    question: question,
    quickRepliesJson: quickRepliesJson,
    draftPlanJson: draftPlanJson,
    expiresAt: expiresAt,
  );

  test('同一去重键维护重放不覆盖内容或续期', () async {
    await store.upsert(draft('a'), now: now);
    final created = (await store.findById('a'))!;
    expect(created.status, ProactiveInboxStatus.pending);
    expect(created.attempts, 0);
    expect(created.availableAt, 0);
    expect(created.createdAt, now);
    expect(created.updatedAt, now);
    expect(created.expiresAt, now + 72 * hour);
    expect(created.quickReplies, ['继续', '稍后']);

    await store.upsert(draft('b', question: '换一个问题'), now: now + 10);
    final refreshed = (await store.findByDedupeKey('dedupe'))!;
    expect(refreshed.id, 'a', reason: '同 dedupe 不能产生第二行');
    expect(refreshed.question, '要继续吗？');
    expect(refreshed.updatedAt, now);
    expect(refreshed.createdAt, now);
    expect(refreshed.expiresAt, now + 72 * hour);
    expect(await store.list(), hasLength(1));
  });

  test('claimNext 取最早可用行并转为 generating', () async {
    await store.upsert(draft('a', dedupe: 'a'), now: now);
    await store.upsert(draft('b', dedupe: 'b'), now: now + 1);
    final claimed = (await store.claimNext(now: now + 2))!;
    expect(claimed.id, 'a');
    expect(claimed.status, ProactiveInboxStatus.generating);
    expect(claimed.attempts, 1);
    expect((await store.claimNext(now: now + 2))!.id, 'b');
    expect(await store.claimNext(now: now + 2), isNull);
  });

  test('ready 之后 upsert 不复活也不覆盖内容', () async {
    await store.upsert(draft('a'), now: now);
    await store.claimNext(now: now);
    await store.completeGeneration(
      'a',
      question: '生成结果',
      quickRepliesJson: '["完成"]',
      now: now + 1,
    );
    await store.upsert(draft('b', question: '过期草稿'), now: now + 2);
    final item = (await store.findById('a'))!;
    expect(item.status, ProactiveInboxStatus.ready);
    expect(item.question, '生成结果');
    expect(item.quickReplies, ['完成']);
    expect(item.updatedAt, now + 1);
    expect(await store.findById('b'), isNull);
  });

  test('状态机单向：generating -> ready -> seen -> consumed', () async {
    await store.upsert(draft('a'), now: now);
    await store.claimNext(now: now);
    await store.completeGeneration(
      'a',
      question: '结果',
      quickRepliesJson: '[]',
      draftPlanJson: '{"title":"x"}',
      now: now + 1,
    );
    expect((await store.findById('a'))!.status, ProactiveInboxStatus.ready);

    await store.markSeen('a', now: now + 2);
    expect((await store.findById('a'))!.status, ProactiveInboxStatus.seen);
    await store.markSeen('a', now: now + 3);
    expect((await store.findById('a'))!.updatedAt, now + 2, reason: '同态幂等');

    await store.consume('a', now: now + 4);
    expect((await store.findById('a'))!.status, ProactiveInboxStatus.consumed);
    await store.consume('a', now: now + 5);
    expect((await store.findById('a'))!.updatedAt, now + 4);

    await expectLater(
      store.dismiss('a', now: now + 6),
      throwsA(isA<ProactiveInboxInvalidTransition>()),
    );
    await expectLater(
      store.markSeen('a', now: now + 6),
      throwsA(isA<ProactiveInboxInvalidTransition>()),
    );
  });

  test('generating 不能直接 seen 或 dismiss，只能完成或失败', () async {
    await store.upsert(draft('a'), now: now);
    await store.claimNext(now: now);
    await expectLater(
      store.markSeen('a', now: now + 1),
      throwsA(isA<ProactiveInboxInvalidTransition>()),
    );
    await expectLater(
      store.dismiss('a', now: now + 1),
      throwsA(isA<ProactiveInboxInvalidTransition>()),
    );
    await store.failGeneration(
      'a',
      error: '超时',
      availableAt: now + 60,
      now: now + 2,
    );
    final failed = (await store.findById('a'))!;
    expect(failed.status, ProactiveInboxStatus.failed);
    expect(failed.error, '超时');
    expect(failed.availableAt, now + 60);
    expect(failed.attempts, 1);

    await store.retryFailed('a', now: now + 3);
    expect((await store.findById('a'))!.status, ProactiveInboxStatus.pending);
    expect((await store.findById('a'))!.error, isNull);
  });

  test('按当前交互版本原子忽略，过期版本不能关闭新版请求', () async {
    await store.upsert(draft('versioned'), now: now);
    await store.claimNext(now: now);
    await store.completeGeneration(
      'versioned',
      question: '是否继续？',
      quickRepliesJson: '["今天处理"]',
      draftPlanJson: null,
      now: now + 1,
    );
    final current = (await store.findById('versioned'))!;
    final version = proactiveInteractionRequest(current).version;

    expect(
      await store.dismissIfCurrent(current.id, 'old-version', now: now + 2),
      isFalse,
    );
    expect(
      (await store.findById(current.id))!.status,
      ProactiveInboxStatus.ready,
    );
    expect(
      await store.dismissIfCurrent(current.id, version, now: now + 3),
      isTrue,
    );
    expect(
      (await store.findById(current.id))!.status,
      ProactiveInboxStatus.dismissed,
    );
    expect(
      await store.dismissIfCurrent(current.id, version, now: now + 4),
      isFalse,
    );
  });

  test('failed 重试回到 pending 且保留 attempts', () async {
    await store.upsert(draft('a'), now: now);
    await store.claimNext(now: now);
    await store.failGeneration(
      'a',
      error: '网络错误',
      availableAt: 0,
      now: now + 1,
    );
    await store.retryFailed('a', now: now + 2);
    final retried = (await store.findById('a'))!;
    expect(retried.status, ProactiveInboxStatus.pending);
    expect(retried.error, isNull);
    expect(retried.availableAt, now + 2);
    expect(retried.attempts, 1);
  });

  test('缺失记录抛 StateError，upsert 不抛', () async {
    await expectLater(
      store.markSeen('missing', now: now),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      store.consume('missing', now: now),
      throwsA(isA<StateError>()),
    );
    await store.upsert(draft('a'), now: now);
  });

  test('到期与按任务/目标清理只影响非终态行', () async {
    await store.upsert(
      draft('a', dedupe: 'a', expiresAt: now + 10),
      now: now,
    );
    await store.upsert(
      draft('b', dedupe: 'b', expiresAt: now + hour),
      now: now,
    );
    final expired = await store.expireDue(now: now + 20);
    expect(expired, 1);
    expect((await store.findById('a'))!.status, ProactiveInboxStatus.expired);
    expect((await store.findById('b'))!.status, ProactiveInboxStatus.pending);
    expect(await store.expireDue(now: now + 20), 0, reason: '终态不动');

    await store.upsert(
      draft('c', dedupe: 'c', missionId: 'mission-2', goalId: 'goal-1'),
      now: now,
    );
    await store.upsert(
      draft('d', dedupe: 'd', missionId: 'mission-3', goalId: 'goal-2'),
      now: now,
    );
    await store.claimNext(now: now);
    expect(await store.expireForMission('mission-2', now: now + 1), 1);
    expect((await store.findById('c'))!.status, ProactiveInboxStatus.expired);
    expect((await store.findById('d'))!.status, ProactiveInboxStatus.pending);
    expect(await store.expireForGoal('goal-2', now: now + 2), 1);
    expect((await store.findById('d'))!.status, ProactiveInboxStatus.expired);
  });

  test('reset 清空队列', () async {
    await store.upsert(draft('a'), now: now);
    await store.reset();
    expect(await store.list(), isEmpty);
  });

  test('非法草稿抛 ArgumentError', () async {
    final cases = <ProactiveInboxDraft>[
      draft(''),
      draft('a', dedupe: ' '),
      draft('a', question: 'x' * 501),
      draft('a', quickRepliesJson: 'not-json'),
      draft('a', quickRepliesJson: '["a","b","c","d"]'),
      draft('a', quickRepliesJson: '[1]'),
      draft('a', quickRepliesJson: '["${'x' * 81}"]'),
      draft('a', draftPlanJson: '[]'),
      draft('a', draftPlanJson: '{"a":"${'x' * 17000}"}'),
    ];
    for (final invalid in cases) {
      await expectLater(
        store.upsert(invalid, now: now),
        throwsA(isA<ArgumentError>()),
      );
    }
  });

  test('list 按状态过滤，空集合返回空', () async {
    await store.upsert(draft('a', dedupe: 'a'), now: now);
    await store.upsert(draft('b', dedupe: 'b'), now: now + 1);
    await store.claimNext(now: now + 2);
    expect(
      (await store.list(
        statuses: {ProactiveInboxStatus.pending},
      )).map((item) => item.id),
      ['b'],
    );
    expect(await store.list(statuses: const {}), isEmpty);
    expect(await store.list(), hasLength(2));
  });

  test('每次成功写后发出 changes 通知', () async {
    final received = <void>[];
    final subscription = store.changes.listen(received.add);
    addTearDown(subscription.cancel);

    await store.upsert(draft('a'), now: now);
    await store.claimNext(now: now);
    await store.completeGeneration(
      'a',
      question: '要继续吗？',
      quickRepliesJson: '["继续"]',
      now: now + 1,
    );
    await store.markSeen('a', now: now + 2);
    await store.consume('a', now: now + 3);
    await store.expireForMission('mission-1', now: now + 4);

    await Future<void>.delayed(Duration.zero);
    expect(received, hasLength(5));
  });

  test('recoverGenerating 只把 generating 恢复为 pending', () async {
    await store.upsert(draft('a', dedupe: 'a'), now: now);
    await store.upsert(draft('b', dedupe: 'b'), now: now);
    await store.claimNext(now: now);
    await store.claimNext(now: now);

    final affected = await store.recoverGenerating(now: now + 5);
    expect(affected, 2);
    final a = (await store.findById('a'))!;
    expect(a.status, ProactiveInboxStatus.pending);
    expect(a.availableAt, 0);
    expect(a.updatedAt, now + 5);
    expect(a.error, isNull);
    expect(a.attempts, 1, reason: '恢复不重置尝试次数');
  });

  test('releaseGenerating 只在 generating 时生效且保留 attempts', () async {
    await store.upsert(draft('a'), now: now);
    expect(await store.releaseGenerating('a', now: now), 0);
    await store.claimNext(now: now);
    expect(await store.releaseGenerating('a', now: now + 1), 1);
    final item = (await store.findById('a'))!;
    expect(item.status, ProactiveInboxStatus.pending);
    expect(item.attempts, 1);
    expect(item.availableAt, 0);
    expect(await store.releaseGenerating('missing', now: now), 0);
  });

  test('publishReady 直出 ready、同去重键不覆盖且不复活终态', () async {
    final signal = draft('a', dedupe: 'k', kind: ProactiveInboxKind.recover);
    await store.publishReady(
      signal,
      question: '先补交材料吗？',
      quickRepliesJson: '["补交","忽略"]',
      now: now,
    );
    final created = (await store.findById('a'))!;
    expect(created.status, ProactiveInboxStatus.ready);
    expect(created.question, '先补交材料吗？');
    expect(created.draftPlanJson, isNull);
    expect(created.availableAt, 0);

    await store.publishReady(
      draft('b', dedupe: 'k', kind: ProactiveInboxKind.recover),
      question: '换个问题',
      quickRepliesJson: '["继续"]',
      now: now + 5,
    );
    final refreshed = (await store.findByDedupeKey('k'))!;
    expect(refreshed.id, 'a');
    expect(refreshed.question, '先补交材料吗？');
    expect(refreshed.updatedAt, now);
    expect(await store.list(), hasLength(1));

    await store.consume('a', now: now + 6);
    await store.publishReady(
      signal,
      question: '复活？',
      quickRepliesJson: '["继续"]',
      now: now + 7,
    );
    expect((await store.findById('a'))!.status, ProactiveInboxStatus.consumed);
  });

  test('排期阶段过时后可使已生成的旧卡片失效', () async {
    final signal = draft('a', dedupe: 'k', kind: ProactiveInboxKind.recover);
    await store.publishReady(
      signal,
      question: '今晚还安排得上吗？',
      quickRepliesJson: '["继续","改期"]',
      now: now,
    );

    await store.expireById('a', now: now + 1);

    expect((await store.findById('a'))!.status, ProactiveInboxStatus.expired);
  });

  test('claimNext 先 recover 再 review 再 plan', () async {
    await store.upsert(
      draft('plan', dedupe: 'plan', kind: ProactiveInboxKind.plan),
      now: now,
    );
    await store.upsert(
      draft('review', dedupe: 'review', kind: ProactiveInboxKind.review),
      now: now + 1,
    );
    await store.upsert(
      draft('recover', dedupe: 'recover', kind: ProactiveInboxKind.recover),
      now: now + 2,
    );
    expect((await store.claimNext(now: now + 3))!.id, 'recover');
    expect((await store.claimNext(now: now + 3))!.id, 'review');
    expect((await store.claimNext(now: now + 3))!.id, 'plan');
  });

  test('close 幂等，关闭后 changes 完成', () async {
    await store.close();
    await store.close();
    await expectLater(store.changes, emitsDone);
  });
}

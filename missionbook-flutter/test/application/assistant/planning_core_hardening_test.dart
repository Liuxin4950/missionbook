import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_file_ingestion.dart';
import 'package:mission_book/application/assistant/assistant_media.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/assistant/pending_request_service.dart';
import 'package:mission_book/application/assistant/planning_library.dart';
import 'package:mission_book/application/assistant/planning_queue.dart';
import 'package:mission_book/application/assistant/planning_schedule.dart';
import 'package:mission_book/application/assistant/proactive_orchestrator.dart';
import 'package:mission_book/application/assistant/proactive_planner.dart';
import 'package:mission_book/application/platform/file_source.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/domain/entities/pending_request.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';

import '../../support/service_fixtures.dart';

class _SpillLibrary implements PlanningLibrary {
  final importedNames = <String>[];

  @override
  Future<Map<String, Object?>> importSource(PickedFileSource source) async {
    importedNames.add(source.name);
    return {
      'fileId': '00000000-0000-4000-8000-000000000001',
      'name': source.name,
      'version': 'v1',
      'position': 0,
      'kind': 'text',
      'bytes': source.length,
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingPendingStore implements PendingRequestStore {
  int replaceCalls = 0;
  int maxConcurrent = 0;
  int _active = 0;
  List<PendingRequestSnapshot> stored = const [];
  Completer<void>? gate;

  @override
  Future<List<PendingRequestSnapshot>> loadAll() async => stored;

  @override
  Future<void> replaceAll(Iterable<PendingRequestSnapshot> snapshots) async {
    replaceCalls++;
    _active++;
    if (_active > maxConcurrent) maxConcurrent = _active;
    try {
      if (gate != null) await gate!.future;
      stored = List<PendingRequestSnapshot>.of(snapshots);
    } finally {
      _active--;
    }
  }

  @override
  Future<void> close() async {}
}

class _LiveAdapter implements PendingRequestAdapter {
  _LiveAdapter(this.requests);
  List<PendingRequest> requests;

  @override
  String get adapterId => 'live';

  @override
  Listenable? get listenable => null;

  @override
  List<PendingRequest> read() => requests;

  @override
  Future<PendingRequestActionResult> act(
    PendingRequest request,
    PendingRequestAction action, {
    Map<String, Object?>? input,
  }) async => const PendingRequestActionResult(
    PendingRequestActionResultStatus.submitted,
  );
}

class _CountingInboxStore implements ProactiveInboxStore {
  int claimCalls = 0;
  final firstClaim = Completer<void>();
  final secondClaim = Completer<void>();
  Completer<void>? pauseClaim;

  @override
  Future<ProactiveInboxItem?> claimNext({
    required int now,
    bool reviewsOnly = false,
  }) async {
    claimCalls++;
    if (claimCalls == 1) firstClaim.complete();
    if (claimCalls == 2) secondClaim.complete();
    await pauseClaim?.future;
    return null;
  }

  @override
  Future<int> expireDue({required int now}) async => 0;

  @override
  Future<int> recoverGenerating({required int now}) async => 0;

  @override
  Future<List<ProactiveInboxItem>> list({
    Set<ProactiveInboxStatus>? statuses,
    int limit = 50,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopPlanner implements ProactivePlanner {
  @override
  Future<ProactiveGenerationResult> generate(
    ProactiveInboxItem item, {
    bool silent = false,
  }) async => const ProactiveGenerationResult.noAction();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('AssistantFileIngestion 累计文本超过 maxTextCharacters 时自动溢入资料库', () async {
    final library = _SpillLibrary();
    final content = Uint8List.fromList(utf8.encode('a' * 100));
    final result = await AssistantFileIngestion.ingestSourcesForPlanning(
      sources: [
        (
          name: 'overflow.txt',
          length: content.length,
          openRead: () => Stream.value(content),
        ),
      ],
      library: library,
      supportsImages: true,
      remainingSlots: 5,
      existingTextCharacters: AssistantAttachment.maxTextCharacters - 50,
    );

    expect(library.importedNames, ['overflow.txt']);
    expect(result.storedLibraryNames, ['overflow.txt']);
    expect(result.attachments, hasLength(1));
    expect(
      parseLibraryReference(result.attachments.single)?['name'],
      'overflow.txt',
    );
  });

  test('PlanningMessageQueue popNextSteering 仅弹队首且 migrateSession 转移草稿队列', () {
    final queue = PlanningMessageQueue();
    queue.enqueue(
      sessionKey: 'draft:1',
      text: 'after-turn',
      timing: PlanningQueueTiming.afterTurn,
    );
    queue.addSteering(sessionKey: 'draft:1', text: 'steer-1');
    queue.addSteering(sessionKey: 'draft:1', text: 'steer-2');
    queue.migrateSession('draft:1', 'session-abc');

    expect(queue.hasPendingFor('draft:1'), isFalse);
    expect(queue.hasPendingFor('session-abc'), isTrue);

    expect(queue.popNextSteering('session-abc')?.text, 'steer-1');
    expect(queue.popNextSteering('session-abc')?.text, 'steer-2');
    expect(queue.popNextSteering('session-abc'), isNull);
    expect(queue.queuedFor('session-abc').single.text, 'after-turn');
  });

  test('PlanningScheduleService 单次定时启停保留 oneShotAt 且投递期间防重入', () async {
    var now = DateTime(2026, 6, 15, 10, 0);
    final store = MemoryPlanningScheduleStore();
    final targetAt = DateTime(2026, 6, 15, 12, 0);
    final deliverGate = Completer<void>();
    var deliverCount = 0;

    final service = PlanningScheduleService(
      store: store,
      clock: () => now,
      onDeliver: (_) async {
        deliverCount++;
        await deliverGate.future;
      },
    );
    await service.start();

    final created = await service.create(
      sessionId: 's1',
      title: '单次提醒',
      prompt: '检查进度',
      kind: PlanningScheduleKind.at,
      oneShotAt: targetAt,
    );
    await service.setEnabled(created.id, false);
    await service.setEnabled(created.id, true);
    final reenabled = service.tasks.single;
    expect(reenabled.oneShotAt, targetAt.toUtc());
    expect(reenabled.nextRunAt, targetAt.toUtc());

    now = targetAt.add(const Duration(minutes: 1));
    final firstRun = service.runNow(created.id);
    await Future<void>.delayed(Duration.zero);
    await expectLater(service.runNow(created.id), throwsStateError);
    expect(deliverCount, 1);

    deliverGate.complete();
    await firstRun;
    service.dispose();
  });

  test('PendingRequestService 稳定 createdAt、指纹去重跳过写库并串行化持久化', () async {
    var tick = 1000;
    final store = _RecordingPendingStore();
    final adapter = _LiveAdapter([
      PendingRequest(
        header: const PendingRequestHeader(
          id: 'req-1',
          version: 'v1',
          kind: PendingRequestKind.question,
          source: PendingRequestSource.chat,
          status: PendingRequestStatus.pending,
          summary: '问题一',
          createdAt: 0,
          actions: [
            PendingRequestActionSpec(
              action: PendingRequestAction.answer,
              label: '回答',
            ),
          ],
        ),
        content: const RecoveryPendingContent(failureCode: 'q', message: 'q'),
      ),
    ]);

    final service = PendingRequestService(
      store: store,
      clock: () => DateTime.fromMillisecondsSinceEpoch(tick++),
    )..attach(adapter);
    await service.start();
    final createdAt1 = service.find('req-1')!.header.createdAt;
    expect(createdAt1, greaterThan(0));
    expect(store.replaceCalls, 1);

    // 无实质变化时 refresh 不应重复调用 replaceAll。
    await service.refresh();
    expect(service.find('req-1')!.header.createdAt, createdAt1);
    expect(store.replaceCalls, 1);

    // 并发变更时持久化必须单飞串行执行。
    store.gate = Completer<void>();
    adapter.requests = [
      PendingRequest(
        header: const PendingRequestHeader(
          id: 'req-1',
          version: 'v2',
          kind: PendingRequestKind.question,
          source: PendingRequestSource.chat,
          status: PendingRequestStatus.pending,
          summary: '问题二',
          createdAt: 0,
          actions: [],
        ),
        content: const RecoveryPendingContent(failureCode: 'q', message: 'q'),
      ),
    ];
    final f1 = service.refresh();
    final f2 = service.refresh();
    store.gate!.complete();
    await Future.wait([f1, f2]);
    expect(store.maxConcurrent, 1);
    service.dispose();
  });

  test('ProactiveOrchestrator 空闲时不再每 2 秒空轮询 claimNext', () async {
    final db = AppDatabase(executor: NativeDatabase.memory());
    final missions = MissionService(DriftMissionRepository(db));
    final goals = goalServiceForTest(DriftGoalRepository(db));
    final inbox = _CountingInboxStore();
    final orchestrator = ProactiveOrchestrator(
      missions: missions,
      goals: goals,
      store: inbox,
      planner: _NoopPlanner(),
      mainBusy: () => false,
      consumeInterval: const Duration(milliseconds: 50),
      maintenanceInterval: const Duration(minutes: 10),
    );
    await orchestrator.start();
    await inbox.firstClaim.future;
    await Future<void>.delayed(const Duration(milliseconds: 220));
    expect(inbox.claimCalls, 1);

    // 领取中的两个新信号只触发一次补查，避免丢失刚发布的评价。
    final gate = inbox.pauseClaim = Completer<void>();
    final draining = orchestrator.kick();
    await inbox.secondClaim.future.timeout(const Duration(seconds: 2));
    await orchestrator.kick();
    await orchestrator.kick();
    gate.complete();
    await draining;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(inbox.claimCalls, 3);
    await orchestrator.dispose();
    await db.close();
  });
}

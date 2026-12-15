import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_supervision.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/assistant_workspace_bridge.dart';
import 'package:mission_book/data/assistant/drift_proactive_inbox_store.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';
import 'package:mission_book/domain/rules/interaction_rules.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  late MemoryAssistantSettingsStore settings;
  late AssistantController assistant;
  late AssistantSupervision supervision;
  late DriftProactiveInboxStore inbox;
  AssistantWorkspaceBridge? bridge;
  final now = DateTime.utc(2026, 10, 29, 1);

  setUp(() async {
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(database, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(database));
    inbox = DriftProactiveInboxStore(database);
    settings = MemoryAssistantSettingsStore();
    assistant = AssistantController(
      sessionStore: DriftSessionStore(database),
      settingsStore: settings,
      missions: missions,
      goals: goals,
      unifiedReader: DriftUnifiedReader(database),
      proactiveInboxStore: inbox,
      clock: () => now,
    );
    await assistant.initialize();
    supervision = AssistantSupervision(assistant, missions, now: () => now);
  });

  tearDown(() async {
    bridge?.detach();
    bridge = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AssistantWorkspaceBridge.channel, null);
    supervision.close();
    await assistant.close();
    await inbox.close();
    await missions.dispose();
    await goals.dispose();
    await database.close();
  });

  Future<Object?> dispatch(String method, Map<String, Object?> args) async {
    final message = const StandardMethodCodec().encodeMethodCall(
      MethodCall(method, {'generation': bridge!.generation, ...args}),
    );
    ByteData? reply;
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          AssistantWorkspaceBridge.channel.name,
          message,
          (data) => reply = data,
        );
    return reply == null
        ? null
        : const StandardMethodCodec().decodeEnvelope(reply!);
  }

  Future<MissionDetail> runningMission() async {
    final request = missions.prepareCreation(
      title: '整理材料',
      scheduledDate: '2026-10-29',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    await missions.createPrepared(request);
    var detail = (await missions.findDetail(missionId: request.mission.id))!;
    await missions.execute(
      missions.prepareExecution(detail: detail, type: ExecutionEventType.start),
    );
    detail = (await missions.findDetail(missionId: request.mission.id))!;
    return detail;
  }

  Future<ProactiveInboxItem> readyItem(String missionId) async {
    final draft = ProactiveInboxDraft(
      id: 'recover-$missionId',
      kind: ProactiveInboxKind.recover,
      missionId: missionId,
      goalId: null,
      analysisVersion: 1,
      dedupeKey: 'recover-$missionId',
      question: '这项任务还要继续吗？',
      quickRepliesJson: jsonEncode(['继续今天处理', '改到明天']),
    );
    await inbox.publishReady(
      draft,
      question: draft.question!,
      quickRepliesJson: draft.quickRepliesJson!,
      now: now.millisecondsSinceEpoch,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return (await inbox.findById(draft.id))!;
  }

  test('我卡住了：打开任务引用会话并发出求助消息', () async {
    // 未配置模型凭据时发送会被拒绝，测试只验证会话切到任务引用并返回快照。
    settings.credentials.clear();
    final detail = await runningMission();
    bridge = AssistantWorkspaceBridge(assistant, supervision: supervision)
      ..install();

    final snapshot =
        await dispatch('helpStuck', {'missionId': detail.mission.id}) as Map;

    expect(assistant.reference?.type, AssistantReferenceType.mission);
    expect(assistant.reference?.id, detail.mission.id);
    expect(snapshot['key'], isNotNull);
  });

  test('回到任务与 5 分钟后再提醒只关闭提示，不改变会话', () async {
    await runningMission();
    bridge = AssistantWorkspaceBridge(assistant, supervision: supervision)
      ..install();
    final sessionId = assistant.currentSessionId;

    expect(await dispatch('returnToTask', const {}), isNull);
    expect(await dispatch('dismissNotice', const {'later': true}), isNull);

    expect(assistant.currentSessionId, sessionId);
    expect(assistant.reference, isNull);
  });

  test('悬浮通知投影包含当前交互身份、版本和稳定选项 ID', () async {
    final detail = await runningMission();
    final item = await readyItem(detail.mission.id);
    final request = proactiveInteractionRequest(item);
    final notice = Completer<Map<Object?, Object?>>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AssistantWorkspaceBridge.channel, (
          call,
        ) async {
          if (call.method == 'proactiveNotice' && call.arguments is Map) {
            final arguments = Map<Object?, Object?>.from(
              call.arguments! as Map,
            );
            if (arguments['inboxId'] == item.id && !notice.isCompleted) {
              notice.complete(arguments);
            }
          }
          return null;
        });
    bridge = AssistantWorkspaceBridge(assistant, supervision: supervision)
      ..install();

    final payload = await notice.future.timeout(const Duration(seconds: 2));

    expect(payload['requestId'], request.id);
    expect(payload['requestVersion'], request.version);
    expect(
      (payload['options'] as List).map((option) => (option as Map)['id']),
      ['opt-1', 'opt-2', 'dismiss'],
    );
  });

  test('悬浮入口用旧版本或非候选选项回答时拒绝且保留待办', () async {
    final detail = await runningMission();
    final item = await readyItem(detail.mission.id);
    final request = proactiveInteractionRequest(item);
    bridge = AssistantWorkspaceBridge(assistant, supervision: supervision)
      ..install();

    await expectLater(
      dispatch('answerProactive', {
        'requestId': request.id,
        'requestVersion': 'stale-version',
        'optionId': 'opt-1',
      }),
      throwsA(isA<PlatformException>()),
    );
    await expectLater(
      dispatch('answerProactive', {
        'requestId': request.id,
        'requestVersion': request.version,
        'optionId': 'not-an-option',
      }),
      throwsA(isA<PlatformException>()),
    );

    expect((await inbox.findById(item.id))!.status, ProactiveInboxStatus.ready);
  });

  test('悬浮入口可按当前请求版本忽略待办', () async {
    final detail = await runningMission();
    final item = await readyItem(detail.mission.id);
    final request = proactiveInteractionRequest(item);
    bridge = AssistantWorkspaceBridge(assistant, supervision: supervision)
      ..install();

    await dispatch('answerProactive', {
      'requestId': request.id,
      'requestVersion': request.version,
      'optionId': 'dismiss',
    });

    expect(
      (await inbox.findById(item.id))!.status,
      ProactiveInboxStatus.dismissed,
    );
  });
}

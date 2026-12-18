import 'dart:async';
import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_supervision.dart';
import 'package:mission_book/application/assistant/pending_request_service.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/notifications/proactive_notifications.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/entities/pending_request.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

final class _MemoryPreferences implements ProactivePreferencesStore {
  ProactivePreferences _value = const ProactivePreferences();
  final _changes = StreamController<void>.broadcast();

  @override
  ProactivePreferences get value => _value;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<void> load() async {}

  @override
  Future<void> save(ProactivePreferences value) async {
    value.validate();
    _value = value;
    _changes.add(null);
  }

  Future<void> dispose() => _changes.close();
}

class _RecordingAssistant extends AssistantController {
  _RecordingAssistant({
    required super.unifiedReader,
    required super.sessionStore,
    required super.settingsStore,
    required super.missions,
    required super.goals,
    required super.clock,
    super.planningTimeZone,
  });

  int modelCalls = 0;
  String? response;
  Object? failure;
  Completer<void>? gate;

  @override
  Future<String> assessSupervision({
    required String title,
    required String app,
    required int seconds,
    required CancellationToken cancellation,
  }) async {
    modelCalls++;
    await gate?.future;
    if (failure case final error?) throw error;
    return response ?? '{"decision":"ask","question":"需要我帮你回到任务吗？"}';
  }
}

void main() {
  late AppDatabase db;
  late MissionService missions;
  late GoalService goals;
  late DateTime now;
  late _MemoryPreferences preferences;
  late Map<String, Object?> saved;
  _RecordingAssistant? controller;
  AssistantSupervision? supervision;

  setUp(() {
    now = DateTime.utc(2026, 10, 29, 12);
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(db, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(db));
    preferences = _MemoryPreferences();
    saved = {};
    controller = null;
    supervision = null;
  });

  tearDown(() async {
    supervision?.dispose();
    await controller?.close();
    await preferences.dispose();
    await goals.dispose();
    await missions.dispose();
    await db.close();
  });

  Future<_RecordingAssistant> buildAssistant() async {
    final assistant = _RecordingAssistant(
      unifiedReader: DriftUnifiedReader(db),
      sessionStore: DriftSessionStore(db),
      settingsStore: MemoryAssistantSettingsStore(),
      missions: missions,
      goals: goals,
      clock: () => now,
      planningTimeZone: 'Asia/Shanghai',
    );
    controller = assistant;
    await assistant.initialize();
    supervision = AssistantSupervision(
      assistant,
      missions,
      preferences: preferences,
      loadState: () async => Map<String, Object?>.of(saved),
      saveState: (state) async {
        saved = Map<String, Object?>.of(state);
      },
      executionStart: (_) async => null,
      now: () => now,
    );
    return assistant;
  }

  Future<MissionDetail> runningMission({
    required String title,
    int plannedDurationMinutes = 30,
  }) async {
    final request = missions.prepareCreation(
      title: title,
      scheduledDate: '2026-10-29',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: plannedDurationMinutes,
    );
    await missions.createPrepared(request);
    var detail = (await missions.findDetail(missionId: request.mission.id))!;
    await missions.execute(
      missions.prepareExecution(detail: detail, type: ExecutionEventType.start),
    );
    detail = (await missions.findDetail(missionId: request.mission.id))!;
    return detail;
  }

  Future<void> observe({String appKey = 'com.bilibili', int seconds = 300}) =>
      supervision!.observe((
        id: appKey,
        appKey: appKey,
        label: '哔哩哔哩',
        seconds: seconds,
      ), isCurrent: () async => true);

  test('执行中的任务使用非免提醒应用时生成结构化提醒，不直接写会话', () async {
    await runningMission(title: '写周报');
    final assistant = await buildAssistant();
    now = now.add(const Duration(seconds: 120));

    await observe();

    final request = supervision!.read().single;
    expect(request.header.source, PendingRequestSource.supervision);
    expect(request.header.kind, PendingRequestKind.proactive);
    expect(request.header.summary, contains('写周报'));
    expect(request.header.summary, contains('哔哩哔哩'));
    expect(
      request.header.actions.map((spec) => spec.label),
      containsAll(['与任务有关', '遇到困难', '补充情况', '稍后提醒', '始终免提醒']),
    );
    expect(assistant.transcript, isEmpty);
    expect(controller!.modelCalls, 0);
  });

  test('任务未执行、暂停或仅运行不足阈值时均保持安静', () async {
    final created = missions.prepareCreation(
      title: '未开始任务',
      scheduledDate: '2026-10-29',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    await missions.createPrepared(created);
    await buildAssistant();
    now = now.add(const Duration(seconds: 200));
    await observe();
    expect(supervision!.read(), isEmpty);

    final running = await runningMission(title: '写周报');
    now = now.add(const Duration(seconds: 10));
    await observe();
    expect(supervision!.read(), isEmpty, reason: '实际执行时间不足 90 秒');
    expect(controller!.modelCalls, 0);

    now = now.add(const Duration(seconds: 120));
    await missions.execute(
      missions.prepareExecution(
        detail: running,
        type: ExecutionEventType.pause,
      ),
    );
    await observe();
    expect(supervision!.read(), isEmpty);
  });

  test('白名单应用不提醒，仍保留作本地配置', () async {
    await runningMission(title: '写周报');
    await buildAssistant();
    await preferences.save(
      preferences.value.copyWith(exemptApps: {'com.bilibili': '哔哩哔哩'}),
    );
    now = now.add(const Duration(seconds: 120));
    await observe();
    expect(supervision!.read(), isEmpty);
  });

  test('与任务有关后本次执行不再提醒同一应用，稍后提醒 5 分钟后可再次判断', () async {
    await runningMission(title: '写周报');
    await buildAssistant();
    now = now.add(const Duration(seconds: 120));
    await observe();
    final first = supervision!.read().single;

    final related = await supervision!.act(
      first,
      PendingRequestAction.answer,
      input: const {'optionId': 'related'},
    );
    expect(related.status, PendingRequestActionResultStatus.handled);
    expect(supervision!.read(), isEmpty);

    now = now.add(const Duration(minutes: 15));
    await observe();
    expect(supervision!.read(), isEmpty);

    // 同一任务的另一款应用不受影响。
    await observe(appKey: 'com.tencent.mm');
    final second = supervision!.read().single;
    final later = await supervision!.act(
      second,
      PendingRequestAction.answer,
      input: const {'optionId': 'later'},
    );
    expect(later.status, PendingRequestActionResultStatus.handled);
    now = now.add(const Duration(minutes: 2));
    await observe(appKey: 'com.tencent.mm');
    expect(supervision!.read(), isEmpty);
    // 超过 5 分钟延迟且首条提醒已滑出每小时窗口后允许再次判断。
    now = now.add(const Duration(minutes: 50));
    await observe(appKey: 'com.tencent.mm');
    expect(supervision!.read(), hasLength(1));
  });

  test('始终免提醒写入本机偏好并立即生效', () async {
    await runningMission(title: '写周报');
    await buildAssistant();
    now = now.add(const Duration(seconds: 120));
    await observe();
    final request = supervision!.read().single;
    await supervision!.act(
      request,
      PendingRequestAction.answer,
      input: const {'optionId': 'exempt'},
    );
    expect(preferences.value.exemptApps['com.bilibili'], '哔哩哔哩');
    now = now.add(const Duration(minutes: 30));
    await observe();
    expect(supervision!.read(), isEmpty);
  });

  test('授权智能监督时继承角色并只接受受限决策；未授权不调用模型', () async {
    await runningMission(title: '写周报');
    final assistant = await buildAssistant();
    now = now.add(const Duration(seconds: 120));
    await observe();
    expect(assistant.modelCalls, 0);
    await supervision!.act(
      supervision!.read().single,
      PendingRequestAction.answer,
      input: const {'optionId': 'exempt'},
    );

    await preferences.save(
      preferences.value.copyWith(
        supervisionModelEnabled: true,
        exemptApps: const {},
      ),
    );
    now = now.add(const Duration(minutes: 30));
    assistant.response = '{"decision":"ask","question":"你正在使用哔哩哔哩，是在找学习资料吗？"}';
    await observe(appKey: 'com.tencent.mm');
    expect(assistant.modelCalls, 1);
    expect(supervision!.read().single.header.summary, '你正在使用哔哩哔哩，是在找学习资料吗？');

    // 模型返回未知决策或超时都回退为本地问句。
    await supervision!.act(
      supervision!.read().single,
      PendingRequestAction.answer,
      input: const {'optionId': 'related'},
    );
    now = now.add(const Duration(minutes: 30));
    assistant.response = '{"decision":"change_task","question":"已帮你切换任务"}';
    await observe(appKey: 'com.zhihu');
    final fallback = supervision!.read().single;
    expect(fallback.header.summary, contains('写周报'));
    expect(fallback.header.summary, isNot(contains('已帮你切换任务')));
    expect(
      jsonDecode(jsonEncode(fallback.header.actions.first.toJson())),
      isA<Map<String, Object?>>(),
    );
  });

  test('模型超时或静默决策时正确回退或保持安静', () async {
    await runningMission(title: '写周报');
    final assistant = await buildAssistant();
    await preferences.save(
      preferences.value.copyWith(supervisionModelEnabled: true),
    );
    now = now.add(const Duration(seconds: 120));
    assistant.failure = TimeoutException('模型超时');
    await observe(appKey: 'com.tencent.mm');
    expect(assistant.modelCalls, 1);
    expect(supervision!.read().single.header.summary, contains('写周报'));

    await supervision!.act(
      supervision!.read().single,
      PendingRequestAction.answer,
      input: const {'optionId': 'related'},
    );
    now = now.add(const Duration(minutes: 30));
    assistant.failure = null;
    assistant.response = '{"decision":"silence"}';
    await observe(appKey: 'com.zhihu');
    expect(assistant.modelCalls, 2);
    expect(supervision!.read(), isEmpty);
  });

  test('进程重启后沿用监督记录，不重复提醒同一次执行中的同一应用', () async {
    await runningMission(title: '写周报');
    await buildAssistant();
    now = now.add(const Duration(seconds: 120));
    await observe();
    expect(supervision!.read(), hasLength(1));

    supervision!.dispose();
    supervision = null;
    await controller!.close();
    controller = null;
    await buildAssistant();
    await observe();
    expect(supervision!.read(), isEmpty);
  });
}

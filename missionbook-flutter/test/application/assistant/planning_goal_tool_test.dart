import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart'
    show AssistantPlanningStrategy;
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/memory/assistant_knowledge_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_assistant_knowledge_repository.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/calendar_date.dart';
import 'package:mission_book/domain/entities/assistant_knowledge.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  late MemoryAssistantSettingsStore settings;
  AssistantController? controller;

  setUp(() {
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(DriftMissionRepository(database));
    goals = goalServiceForTest(DriftGoalRepository(database));
    settings = MemoryAssistantSettingsStore();
  });

  tearDown(() async {
    await controller?.close();
    controller = null;
    await missions.dispose();
    await goals.dispose();
    await database.close();
  });

  AssistantController makeController(
    AgentModel model, {
    PlanningScheduleService? planningSchedules,
    AssistantKnowledgeService? knowledge,
  }) {
    final result = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: DriftSessionStore(database),
      settingsStore: settings,
      missions: missions,
      goals: goals,
      knowledge: knowledge,
      planningSchedules: planningSchedules,
      modelOverrides: {'deepseek-chat': model, 'deepseek': model},
      clock: () => DateTime.utc(2026, 12, 21),
    );
    controller = result;
    return result;
  }

  Future<void> waitFor(bool Function() condition) async {
    for (var attempt = 0; attempt < 200; attempt++) {
      if (condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    throw StateError('等待持续目标状态超时');
  }

  test('今天先做什么从当前身份和日程出发，用户委托后才启动计时', () async {
    settings.permissionMode = AssistantPermissionMode.full;
    final creation = missions.prepareCreation(
      title: '独立完成第一道证明题',
      scheduledDate: '2026-12-21',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 25,
    );
    await missions.createPrepared(creation);
    final id = creation.mission.id;
    final model = ScriptedModel([
      (_) => toolResponse('steps', 'skill', {'method': 'get', 'name': 'tasks'}),
      (_) => toolResponse('today', 'mission', {
        'method': 'get',
        'scope': 'schedule',
        'date': '2026-12-21',
      }),
      (_) => textResponse('先做第一道证明题，留 25 分钟独立写出证明。'),
      (_) => toolResponse('start', 'mission', {
        'method': 'post',
        'scope': 'execution',
        'missionId': id,
        'type': 'START',
      }),
      (_) => textResponse('已开始计时'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.send('你好，我今天先做什么？');
    final first = model.requests.first;
    expect(first.systemPrompt, assistant.systemPromptFor(assistant.persona));
    expect(first.systemPrompt, startsWith('你是 MissionBook 内的助手，助手名称为 "书祺"'));
    expect(first.systemPrompt, contains('目标督促伙伴'));
    expect(first.systemPrompt, contains('第一个未完成步骤'));
    expect(first.systemPrompt, isNot(contains('planningSchedule')));
    expect(first.systemPrompt, isNot(contains('memory(method=')));
    final skill = first.tools.singleWhere((t) => t.name == 'skill');
    expect(skill.description, contains('今天先做什么'));
    expect(skill.description, contains('接着上次做'));
    final results = assistant.transcript
        .whereType<ToolResultMessage>()
        .toList();
    expect(results.first.text, contains('type="START"'));
    expect(results.last.isError, isFalse);
    expect(results.last.text, contains('独立完成第一道证明题'));
    expect((await missions.findDetail(missionId: id))!.events, isEmpty);
    await assistant.send('开始刚才那项');
    expect(
      assistant.transcript.whereType<ToolResultMessage>().last.isError,
      isFalse,
    );
    expect((await missions.findDetail(missionId: id))!.phase.name, 'running');
  });

  test('头像不覆盖自定义角色，单独问候不带工具，实质请求恢复工具', () async {
    settings.persona = const AssistantPersona(
      name: '小舟',
      userAddress: '林同学',
      avatar: AssistantAvatar.gemini,
      customRole: '陪我读历史，先听我说，不要催进度。',
    );
    final model = ScriptedModel([
      (_) => textResponse('你好呀'),
      (_) => textResponse('我们接着读。'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.send('你好');
    expect(model.requests.single.tools, isEmpty);
    await assistant.send('接着上次做');
    final request = model.requests.last;
    expect(request.tools.map((t) => t.name), contains('planningGoal'));
    expect(request.systemPrompt, contains('小舟'));
    expect(request.systemPrompt, contains('林同学'));
    expect(request.systemPrompt, contains('先听我说，不要催进度'));
    expect(request.systemPrompt, isNot(contains('目标督促伙伴')));
    expect(request.systemPrompt, isNot(contains('Gemini')));
    expect(
      request.messages.whereType<ContextMessage>().map((m) => m.text).join(),
      contains('近期聊天摘要未开启'),
    );
  });

  test('planningGoal update 经授权准备后保留 method 并成功写入步骤', () async {
    final model = ScriptedModel([
      (_) => toolResponse('goal-update', 'planningGoal', {
        'method': 'update',
        'steps': [
          {'id': 's1', 'title': '写大纲与设定', 'status': 'done'},
          {'id': 's2', 'title': '写第 1 章', 'status': 'inProgress'},
        ],
      }),
      (_) => textResponse('已同步步骤'),
      (_) => textResponse('继续推进'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.createPlanningGoal(
      objective: '写一本小说',
      maxGoalRounds: 1,
      startImmediately: false,
      steps: const [
        PlanningGoalStep(id: 's1', title: '写大纲与设定'),
        PlanningGoalStep(id: 's2', title: '写第 1 章'),
      ],
    );

    await assistant.send('开始执行');
    await waitFor(
      () => assistant.activePlanningGoal?.phase == PlanningGoalPhase.blocked,
    );

    final goal = assistant.activePlanningGoal!;
    expect(goal.steps.map((step) => step.status), [
      PlanningGoalStepStatus.done,
      PlanningGoalStepStatus.inProgress,
    ]);
    final result = assistant.transcript.whereType<ToolResultMessage>().single;
    expect(result.isError, isFalse);
    expect(result.errorCode, isNull);
    expect(
      assistant.operations.single.status,
      AssistantOperationStatus.succeeded,
    );
  });

  test('planningGoal update 在标准权限确认后保留 method 并成功写入', () async {
    settings.permissionMode = AssistantPermissionMode.standard;
    final model = ScriptedModel([
      (_) => toolResponse('goal-update-confirm', 'planningGoal', {
        'method': 'update',
        'steps': [
          {'id': 's1', 'title': '写大纲与设定', 'status': 'done'},
        ],
      }),
      (_) => textResponse('已同步步骤'),
      (_) => textResponse('继续推进'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.createPlanningGoal(
      objective: '写一本小说',
      maxGoalRounds: 1,
      startImmediately: false,
      steps: const [PlanningGoalStep(id: 's1', title: '写大纲与设定')],
    );

    final sending = assistant.send('开始执行');
    await waitFor(
      () => assistant.operations.any(
        (op) =>
            op.callId == 'goal-update-confirm' &&
            op.status == AssistantOperationStatus.waitingConfirmation,
      ),
    );
    expect(assistant.operations.single.isWrite, isTrue);
    expect(assistant.confirmProposal('goal-update-confirm'), isNull);
    await sending;
    await waitFor(
      () => assistant.activePlanningGoal?.phase == PlanningGoalPhase.blocked,
    );

    expect(
      assistant.activePlanningGoal!.steps.single.status,
      PlanningGoalStepStatus.done,
    );
    final result = assistant.transcript.whereType<ToolResultMessage>().single;
    expect(result.isError, isFalse);
    expect(result.errorCode, isNull);
  });

  test('planningGoal verify 经授权准备后保留 method 与 scope 并通过验收', () async {
    final model = ScriptedModel([
      (_) => toolResponse('goal-verify', 'planningGoal', {
        'method': 'post',
        'scope': 'verify',
        'evidenceSummary': '已读取《大纲与设定.md》并核对章节和字数，全部步骤完成。',
      }),
      (_) => textResponse('验收已提交'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.createPlanningGoal(
      objective: '完成交付',
      maxGoalRounds: 1,
      startImmediately: false,
    );

    await assistant.send('提交验收');

    expect(assistant.activePlanningGoal?.phase, PlanningGoalPhase.complete);
    expect(assistant.activePlanningGoalArmed, isFalse);
    final result = assistant.transcript.whereType<ToolResultMessage>().single;
    expect(result.isError, isFalse);
    expect(result.errorCode, isNull);
    expect(result.text, contains('"verified":true'));
  });

  test('planningSchedule 写入经授权准备后保留 method 并创建定时任务', () async {
    settings.permissionMode = AssistantPermissionMode.full;
    final schedules = PlanningScheduleService(
      store: MemoryPlanningScheduleStore(),
      onDeliver: (_) async {},
      clock: () => DateTime.utc(2026, 12, 21),
    );
    await schedules.start();
    addTearDown(schedules.dispose);
    final model = ScriptedModel([
      (_) => toolResponse('schedule-create', 'planningSchedule', {
        'method': 'post',
        'title': '每日写作提醒',
        'prompt': '继续写小说',
        'kind': 'daily',
        'hour': 20,
      }),
      (_) => textResponse('已创建定时任务'),
    ]);
    final assistant = makeController(model, planningSchedules: schedules);
    await assistant.initialize();

    await assistant.send('创建每日提醒');

    expect(schedules.tasks, hasLength(1));
    expect(schedules.tasks.single.title, '每日写作提醒');
    final result = assistant.transcript.whereType<ToolResultMessage>().single;
    expect(result.isError, isFalse);
    expect(result.errorCode, isNull);
  });

  test('首轮能发现定时指南，读取、创建、改期、暂停和删除使用同一条记录', () async {
    settings.permissionMode = AssistantPermissionMode.full;
    final repo = DriftAssistantKnowledgeRepository(database);
    addTearDown(repo.close);
    final schedules = PlanningScheduleService(
      store: MemoryPlanningScheduleStore(),
      onDeliver: (_) async {},
      clock: () => DateTime(2026, 12, 21, 10),
    );
    addTearDown(schedules.dispose);
    final model = ScriptedModel([
      (_) => toolResponse('guide', 'skill', {
        'method': 'get',
        'name': 'planning-schedule',
      }),
      (_) => toolResponse('new', 'planningSchedule', {
        'method': 'post',
        'title': '工作日复盘',
        'prompt': '检查今日任务进度',
        'kind': 'weekly',
        'hour': 20,
        'weekdays': [1, 2, 3, 4, 5],
      }),
      (_) => textResponse('创建完成'),
      (_) => toolResponse('list', 'planningSchedule', {'method': 'get'}),
      (_) => toolResponse('edit', 'planningSchedule', {
        'method': 'update',
        'taskId': schedules.tasks.single.id,
        'title': '晨间复盘',
        'kind': 'daily',
        'hour': 8,
        'minute': 30,
      }),
      (_) => textResponse('已调整'),
      (_) => toolResponse('pause', 'planningSchedule', {
        'method': 'update',
        'taskId': schedules.tasks.single.id,
        'enabled': false,
      }),
      (_) => textResponse('已停用'),
      (_) => toolResponse('remove', 'planningSchedule', {
        'method': 'delete',
        'taskId': schedules.tasks.single.id,
      }),
      (_) => textResponse('已移除'),
    ]);
    final assistant = makeController(
      model,
      planningSchedules: schedules,
      knowledge: AssistantKnowledgeService(repo),
    );
    await assistant.initialize();
    await assistant.send('每个工作日晚上八点提醒我复盘');
    final first = model.requests.first;
    expect(first.systemPrompt, contains('planningSchedule'));
    expect(first.systemPrompt, contains('跨会话'));
    expect(
      first.tools.singleWhere((t) => t.name == 'skill').description,
      contains('planning-schedule'),
    );
    final context = first.messages
        .whereType<ContextMessage>()
        .map((m) => m.text)
        .join();
    final times = RegExp(r'(?:宿主当前时间：|设备本地时间 )([^。]+)').allMatches(context);
    expect(times, hasLength(2));
    for (final time in times) {
      expect(parseZonedInstant(time[1]!, 'runAt'), DateTime.utc(2026, 12, 21));
    }
    final results = assistant.transcript
        .whereType<ToolResultMessage>()
        .toList();
    expect(results.first.text, contains('intervalMinutes'));
    final task = schedules.tasks.single;
    expect(task.sessionId, assistant.currentSessionId);
    expect(task.nextRunAt, DateTime(2026, 12, 21, 20).toUtc());
    final receipt = jsonDecode(results.last.text)['task'];
    expect(receipt['taskId'], task.id);
    expect(
      parseZonedInstant(receipt['nextRunLocal'] as String, 'runAt'),
      task.nextRunAt,
    );
    await assistant.send('改到每天早上八点半');
    final edited = schedules.tasks.single;
    expect(edited.id, task.id);
    expect(edited.weekdays, isEmpty);
    expect(edited.prompt, task.prompt);
    expect(edited.title, '晨间复盘');
    expect(edited.enabled, isTrue);
    expect(edited.nextRunAt, DateTime(2026, 12, 22, 8, 30).toUtc());
    await assistant.send('暂停该提醒');
    expect(schedules.tasks.single.enabled, isFalse);
    expect(schedules.tasks.single.nextRunAt, isNull);
    await assistant.send('删除它');
    expect(schedules.tasks, isEmpty);
  });

  test('定时任务授权等待期间，设置页修改过的内容不能被旧提案删除', () async {
    final schedules = PlanningScheduleService(
      store: MemoryPlanningScheduleStore(),
      onDeliver: (_) async {},
    );
    addTearDown(schedules.dispose);
    final task = await schedules.create(
      sessionId: 'default',
      title: '晚间复盘',
      prompt: '提醒复盘',
      kind: PlanningScheduleKind.daily,
      hour: 20,
    );
    final model = ScriptedModel([
      (_) => toolResponse('delete-task', 'planningSchedule', {
        'method': 'delete',
        'taskId': task.id,
      }),
      (_) => textResponse('请重新核对'),
    ]);
    final assistant = makeController(model, planningSchedules: schedules);
    await assistant.initialize();
    final sending = assistant.send('删除晚间复盘');
    await waitFor(
      () => assistant.operations.any(
        (o) => o.status == AssistantOperationStatus.waitingConfirmation,
      ),
    );
    expect(assistant.operations.single.targetTitle, contains('晚间复盘'));
    await schedules.update(taskId: task.id, title: '每日检查');
    expect(assistant.confirmProposal('delete-task'), isNull);
    await sending;
    expect(
      assistant.transcript.whereType<ToolResultMessage>().last.isError,
      isTrue,
    );
    expect(schedules.tasks.single.title, '每日检查');
  });

  test('无时区、错误日期和过去的定时均明确拒绝，不能报保存成功', () async {
    settings.permissionMode = AssistantPermissionMode.full;
    final schedules = PlanningScheduleService(
      store: MemoryPlanningScheduleStore(),
      onDeliver: (_) async {},
      clock: () => DateTime.utc(2026, 12, 21),
    );
    addTearDown(schedules.dispose);
    final model = ScriptedModel([
      for (final at in [
        '2030-02-01T12:30',
        '2030-02-31T12:30:00Z',
        '2020-01-01T12:00:00Z',
      ])
        (_) => toolResponse('bad-$at', 'planningSchedule', {
          'method': 'post',
          'title': '错误时刻',
          'prompt': '提醒',
          'kind': 'at',
          'runAt': at,
        }),
      (_) => textResponse('没有创建'),
    ]);
    final assistant = makeController(model, planningSchedules: schedules);
    await assistant.initialize();
    await assistant.send('设置一个提醒');
    expect(schedules.tasks, isEmpty);
    expect(
      assistant.transcript.whereType<ToolResultMessage>().map(
        (m) => m.errorCode,
      ),
      ['invalid_input', 'invalid_input', 'invalid_input'],
    );
  });

  test('半小时后跟进能查日程，到期指令不能作为批量排期的用户原话', () async {
    settings.permissionMode = AssistantPermissionMode.full;
    var now = DateTime.utc(2026, 12, 21);
    late AssistantController assistant;
    final schedules = PlanningScheduleService(
      store: MemoryPlanningScheduleStore(),
      clock: () => now,
      onDeliver: (task) => assistant.deliverScheduledTask(task),
    );
    addTearDown(schedules.dispose);
    const instruction = '检查今日任务并建议下一步';
    final model = ScriptedModel([
      (_) => toolResponse('after', 'planningSchedule', {
        'method': 'post',
        'title': '进度检查',
        'prompt': instruction,
        'kind': 'after',
        'intervalMinutes': 30,
      }),
      (_) => textResponse('已安排。'),
      (_) => toolResponse('check', 'mission', {
        'method': 'get',
        'scope': 'schedule',
        'date': '2026-12-21',
      }),
      (_) => toolResponse('unbound', 'mission', {
        'method': 'post',
        'scope': 'plan',
        'title': '自动保存',
        'intent': 'EXECUTE',
        'executionBasis': instruction,
        'items': [
          {
            'itemId': 'new',
            'kind': 'CREATE',
            'title': '补练习题',
            'scheduledDate': '2026-12-21',
            'plannedMinutes': 20,
          },
        ],
      }),
      (_) => textResponse('已检查日程，未新增任务。'),
    ]);
    assistant = makeController(model, planningSchedules: schedules);
    await assistant.initialize();
    await assistant.send('半小时后帮我看看进度');
    now = now.add(const Duration(minutes: 29));
    await schedules.checkDueTasks();
    expect(model.requests, hasLength(2));
    now = now.add(const Duration(minutes: 1));
    await schedules.checkDueTasks();
    expect(
      model.requests[2].messages.whereType<UserMessage>().last.text,
      contains(instruction),
    );
    final results = assistant.transcript
        .whereType<ToolResultMessage>()
        .toList();
    expect(results[1].isError, isFalse);
    expect(results[2].errorCode, 'invalid_execution_basis');
    expect(await database.select(database.missions).get(), isEmpty);
    expect(schedules.tasks.single.enabled, isFalse);
    expect(schedules.tasks.single.history, hasLength(1));
  });

  test('到点时不抢走其他会话，切回后投递且不递归建任务', () async {
    settings.permissionMode = AssistantPermissionMode.full;
    var now = DateTime(2026, 12, 21, 9);
    late AssistantController assistant;
    final schedules = PlanningScheduleService(
      store: MemoryPlanningScheduleStore(),
      clock: () => now,
      onDeliver: (task) => assistant.deliverScheduledTask(task),
    );
    addTearDown(schedules.dispose);
    final model = ScriptedModel([
      (_) => textResponse('第一会话'),
      (_) => textResponse('第二会话'),
      (_) => toolResponse('recursive', 'planningSchedule', {
        'method': 'post',
        'title': '再次提醒',
        'kind': 'after',
        'intervalMinutes': 1,
        'prompt': '起身',
      }),
      (_) => textResponse('现在该休息了'),
    ]);
    assistant = makeController(model, planningSchedules: schedules);
    await assistant.initialize();
    await assistant.send('打开第一会话');
    final target = assistant.currentSessionId!;
    await schedules.create(
      sessionId: target,
      title: '休息',
      prompt: '请起身',
      kind: PlanningScheduleKind.after,
      intervalMinutes: 10,
    );
    await assistant.startNewSession();
    await assistant.send('打开第二会话');
    now = now.add(const Duration(minutes: 11));
    await schedules.checkDueTasks();
    expect(schedules.tasks.single.history.single.succeeded, isTrue);
    expect(assistant.currentSessionId, isNot(target));
    expect(model.requests, hasLength(2));
    await assistant.openConversation(target);
    await waitFor(() => model.requests.length >= 4 && !assistant.isBusy);
    expect(
      model.requests[2].messages.whereType<UserMessage>().last.text,
      contains('请起身'),
    );
    expect(
      assistant.transcript.whereType<ToolResultMessage>().last.isError,
      isTrue,
    );
    expect(schedules.tasks.single.enabled, isFalse);
    await schedules.checkDueTasks();
    expect(model.requests, hasLength(4));
  });

  test('AI 主动调用 planningGoal(start/update/verify) 无需 /goal 且不触发自动续轮', () async {
    final model = ScriptedModel([
      (_) => toolResponse('plan-start', 'planningGoal', {
        'method': 'post',
        'scope': 'start',
        'objective': '完成复杂任务拆解',
        'steps': [
          {'id': 's1', 'title': '收集信息', 'status': 'inProgress'},
          {'id': 's2', 'title': '输出总结', 'status': 'pending'},
        ],
      }),
      (_) => toolResponse('plan-update', 'planningGoal', {
        'method': 'update',
        'steps': [
          {'id': 's1', 'title': '收集信息', 'status': 'done'},
          {'id': 's2', 'title': '输出总结', 'status': 'done'},
        ],
      }),
      (_) => toolResponse('plan-verify', 'planningGoal', {
        'method': 'post',
        'scope': 'verify',
        'evidenceSummary': '已完成两步核对并汇总最终答复内容。',
      }),
      (_) => textResponse('全部步骤完成'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();

    await assistant.send('帮我完成这个复杂任务');
    await Future<void>.delayed(const Duration(milliseconds: 25));

    final goal = assistant.activePlanningGoal!;
    expect(goal.autoContinue, isFalse);
    expect(goal.phase, PlanningGoalPhase.complete);
    expect(assistant.activePlanningGoalArmed, isFalse);
    expect(goal.steps.map((s) => s.status), [
      PlanningGoalStepStatus.done,
      PlanningGoalStepStatus.done,
    ]);
    expect(model.requests, hasLength(4));
  });

  test('无计划时直接调用 planningGoal(update) 自动建立轻量计划且不自动续轮', () async {
    final model = ScriptedModel([
      (_) => toolResponse('plan-auto', 'planningGoal', {
        'method': 'update',
        'steps': [
          {'id': 's1', 'title': '第一步', 'status': 'inProgress'},
        ],
      }),
      (_) => textResponse('已建立计划'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();

    await assistant.send('整理计划');
    await Future<void>.delayed(const Duration(milliseconds: 25));

    final goal = assistant.activePlanningGoal!;
    expect(goal.autoContinue, isFalse);
    expect(goal.objective, '第一步');
    expect(goal.phase, PlanningGoalPhase.active);
    expect(assistant.activePlanningGoalArmed, isFalse);
    expect(model.requests, hasLength(2));
  });

  test(
    '自建计划 start -> block -> 用户回复注入受阻上下文 -> update 恢复 -> verify 完成闭环',
    () async {
      final model = ScriptedModel([
        (_) => toolResponse('p-start', 'planningGoal', {
          'method': 'post',
          'scope': 'start',
          'objective': '整理季度计划',
          'steps': [
            {'id': 's1', 'title': '收集目标', 'status': 'inProgress'},
            {'id': 's2', 'title': '确认优先级', 'status': 'pending'},
          ],
        }),
        (_) => toolResponse('p-block', 'planningGoal', {
          'method': 'post',
          'scope': 'block',
          'message': '请确认优先保留哪两个方向',
        }),
        (_) => textResponse('请告诉我优先级'),
        (_) => toolResponse('p-update', 'planningGoal', {
          'method': 'update',
          'steps': [
            {'id': 's1', 'title': '收集目标', 'status': 'done'},
            {'id': 's2', 'title': '确认优先级', 'status': 'done'},
          ],
        }),
        (_) => toolResponse('p-verify', 'planningGoal', {
          'method': 'post',
          'scope': 'verify',
          'evidenceSummary': '已按用户确认的方向完成全部整理与核对。',
        }),
        (_) => textResponse('已完成'),
      ]);
      final assistant = makeController(model);
      await assistant.initialize();

      await assistant.send('帮我整理季度计划');
      expect(assistant.activePlanningGoal?.phase, PlanningGoalPhase.blocked);
      expect(assistant.activePlanningGoal?.autoContinue, isFalse);
      expect(
        assistant.activePlanningGoal?.blockedReason?.message,
        '请确认优先保留哪两个方向',
      );

      await assistant.send('先保留数学和英语');
      final injectedContext = model.requests[3].messages
          .whereType<ContextMessage>()
          .where((m) => m.source == 'mission_book_goal')
          .single
          .text;
      expect(injectedContext, contains('请确认优先保留哪两个方向'));

      final goal = assistant.activePlanningGoal!;
      expect(goal.phase, PlanningGoalPhase.complete);
      expect(goal.blockedReason, isNull);
      expect(assistant.activePlanningGoalArmed, isFalse);
    },
  );

  test('纯新增笔记不触发旧正文与写回执失效；遗忘该笔记后才清理', () async {
    settings.permissionMode = AssistantPermissionMode.full;
    final knowledgeRepo = DriftAssistantKnowledgeRepository(database);
    final knowledge = AssistantKnowledgeService(knowledgeRepo);
    addTearDown(knowledgeRepo.close);

    final model = ScriptedModel([
      (_) => toolResponse('m-write', 'memory', {
        'method': 'post',
        'scope': 'personal',
        'title': '晨间偏好',
        'content': '青松42偏好早上复习',
        'origin': 'user_stated',
        'basis': '青松42偏好早上复习',
      }),
      (_) => textResponse('已记住青松42偏好早上复习'),
      (_) => textResponse('第二轮继续聊天'),
      (_) => textResponse('第三轮已清理旧偏好'),
    ]);
    final assistant = makeController(model, knowledge: knowledge);
    await assistant.initialize();

    await assistant.send('青松42偏好早上复习');
    await assistant.send('接着聊点别的');

    // 纯新增：第二轮请求仍保留上一轮写回执与助手正文
    final turn2Req = model.requests.last.messages;
    final writeReceipt = turn2Req.whereType<ToolResultMessage>().singleWhere(
      (m) => m.toolCallId == 'm-write',
    );
    expect(jsonDecode(writeReceipt.text)['status'], 'created');
    expect(
      turn2Req.whereType<AssistantMessage>().map((m) => m.text).join(),
      contains('青松42偏好早上复习'),
    );

    final savedNote = await knowledge.findNote(
      scopeKind: KnowledgeScopeKind.personal,
      title: '晨间偏好',
    );
    await knowledge.forgetNote(
      id: savedNote!.id,
      expectedRevision: savedNote.revision,
      actor: KnowledgeActor.userStated,
    );

    await assistant.send('现在还记得吗');
    final turn3Req = model.requests.last.messages;
    final joined = turn3Req.map((m) => m.text).join('\n');
    expect(
      turn3Req
          .whereType<ToolResultMessage>()
          .singleWhere((m) => m.toolCallId == 'm-write')
          .text,
      contains('"status":"write_archived"'),
    );
    expect(
      turn3Req.whereType<AssistantMessage>().map((m) => m.text).join(),
      isNot(contains('青松42偏好早上复习')),
    );
    expect(
      turn3Req.whereType<ContextMessage>().map((m) => m.text).join(),
      isNot(contains('青松42偏好早上复习')),
    );
    // 原始用户消息保留不变
    expect(joined, contains('青松42偏好早上复习'));
  });

  test('AI 新建计划不能替换暂停的用户持续目标或其验收条件', () async {
    settings.permissionMode = AssistantPermissionMode.full;
    final model = ScriptedModel([
      (_) => toolResponse('start', 'planningGoal', {
        'method': 'post',
        'scope': 'start',
        'objective': '另一个计划',
        'criteria': ['改掉标准'],
      }),
      (_) => toolResponse('update', 'planningGoal', {
        'method': 'update',
        'steps': [
          {'title': '替换步骤', 'status': 'done'},
        ],
      }),
      (_) => textResponse('已保留'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.createPlanningGoal(
      objective: '用户目标',
      startImmediately: false,
      criteria: const [
        PlanningGoalCriterion(id: 'c', description: '必须核验文件', minLines: 20),
      ],
    );
    await assistant.pausePlanningGoal();
    await assistant.send('看一下');
    final goal = assistant.activePlanningGoal!;
    expect(goal.objective, '用户目标');
    expect(goal.criteria.single.minLines, 20);
    expect(goal.steps, isEmpty);
    expect(goal.phase, PlanningGoalPhase.paused);
    final replies = assistant.transcript
        .whereType<ToolResultMessage>()
        .toList();
    expect(jsonDecode(replies.first.text)['started'], isFalse);
    expect(replies.last.errorCode, 'goal_inactive');
  });

  test('完全权限同轮新增后遗忘，不弹审批，下一轮不回流正文或工具参数', () async {
    settings.permissionMode = AssistantPermissionMode.full;
    settings.planningStrategy = AssistantPlanningStrategy.autonomous;
    final repo = DriftAssistantKnowledgeRepository(database);
    addTearDown(repo.close);
    final model = ScriptedModel([
      (_) => toolResponse('create-note', 'memory', {
        'method': 'post',
        'scope': 'personal',
        'title': '临时笔记',
        'content': '松柏42',
        'origin': 'ai_observed',
      }),
      (_) => toolResponse('forget-note', 'memory', {
        'method': 'delete',
        'scope': 'personal',
        'title': '临时笔记',
      }),
      (_) => textResponse('已清除松柏42'),
      (_) => textResponse('继续'),
    ]);
    final assistant = makeController(
      model,
      knowledge: AssistantKnowledgeService(repo),
    );
    await assistant.initialize();
    await assistant.send('创建临时笔记再忘记它').timeout(const Duration(seconds: 5));
    final replies = assistant.transcript
        .whereType<ToolResultMessage>()
        .toList();
    expect(jsonDecode(replies.first.text)['status'], 'created');
    expect(jsonDecode(replies.last.text)['status'], 'forgotten');
    await assistant.send('继续');
    final previous = model.requests.last.messages.whereType<AssistantMessage>();
    expect(previous.map((m) => m.text).join(), isNot(contains('松柏42')));
    expect(previous.expand((m) => m.toolCalls).first.input, isEmpty);
  });

  test('排期需读取最新版技能，采纳回执逐条给出实际 applicationId', () async {
    settings.permissionMode = AssistantPermissionMode.full;
    final repo = DriftAssistantKnowledgeRepository(database);
    addTearDown(repo.close);
    final plan = {
      'method': 'post',
      'scope': 'plan',
      'title': '应用方法',
      'intent': 'EXECUTE',
      'executionBasis': '请安排复习',
      'items': [
        for (final id in ['a', 'b'])
          {
            'itemId': id,
            'kind': 'CREATE',
            'title': '复习$id',
            'scheduledDate': '2026-12-22',
            'plannedMinutes': 10,
            'timePolicy': 'FLEXIBLE',
          },
      ],
      'appliedSkill': {
        'name': '复习技能',
        'itemIds': ['a', 'b'],
      },
    };
    final model = ScriptedModel([
      (_) => toolResponse('new-skill', 'skill', {
        'method': 'post',
        'name': '复习技能',
        'description': '先复习',
        'content': '先整理资料再复习',
      }),
      (_) => toolResponse('unread', 'mission', plan),
      (_) => toolResponse('load', 'skill', {'method': 'get', 'name': '复习技能'}),
      (_) => toolResponse('apply', 'mission', plan),
      (_) => textResponse('完成'),
    ]);
    final assistant = makeController(
      model,
      knowledge: AssistantKnowledgeService(repo),
    );
    await assistant.initialize();
    await assistant.send('请安排复习');
    final replies = assistant.transcript
        .whereType<ToolResultMessage>()
        .toList();
    expect(
      replies[1].errorCode,
      'skill_read_required',
      reason: replies.map((m) => m.text).join(),
    );
    final saved = jsonDecode(replies.last.text) as Map;
    expect(saved['skillApplications'], hasLength(2), reason: replies.last.text);
    final apps = await repo.listSkillApplications();
    expect(apps, hasLength(2));
    for (final row in saved['skillApplications'] as List) {
      expect(
        row['applicationId'],
        apps.singleWhere((a) => a.missionId == row['missionId']).id,
      );
    }
  });
}

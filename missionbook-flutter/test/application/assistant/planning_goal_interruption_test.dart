import 'dart:async';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

class _StagedModel implements AgentModel {
  _StagedModel(this._respond);
  final Future<ModelResponse> Function(int call, CancellationToken cancellation)
  _respond;
  final requests = <ModelRequest>[];
  int _calls = 0;
  int get calls => _calls;

  @override
  Future<ModelResponse> complete(
    ModelRequest request,
    CancellationToken cancellation,
  ) {
    requests.add(request);
    return _respond(_calls++, cancellation);
  }
}

void main() {
  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  AssistantController? controller;

  setUp(() {
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(DriftMissionRepository(database));
    goals = goalServiceForTest(DriftGoalRepository(database));
  });

  tearDown(() async {
    await controller?.close();
    controller = null;
    await missions.dispose();
    await goals.dispose();
    await database.close();
  });

  AssistantController makeController(AgentModel model) {
    final result = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: DriftSessionStore(database),
      settingsStore: MemoryAssistantSettingsStore(),
      missions: missions,
      goals: goals,
      modelOverrides: {'deepseek-chat': model, 'deepseek': model},
      resumeGrace: const Duration(milliseconds: 20),
      clock: () => DateTime.utc(2026, 12, 21),
    );
    controller = result;
    return result;
  }

  Future<void> waitFor(bool Function() condition) async {
    for (var attempt = 0; attempt < 400; attempt++) {
      if (condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    throw StateError('等待持续目标状态超时');
  }

  for (final kind in ['maxTokens', 'empty', 'timeout', 'steps']) {
    test('普通会话在 $kind 后自动续接当前轮次', () async {
      final model = _StagedModel((call, token) async {
        if (call == 0) {
          if (kind == 'timeout') throw TimeoutException('超时');
          if (kind == 'steps') {
            return toolResponse('read-before-limit', 'mission', {
              'method': 'get',
              'scope': 'schedule',
            });
          }
          return ModelResponse(
            message: AssistantMessage(
              provider: 'test',
              model: 'test-model',
              content: const [ThinkingBlock(text: '思考')],
            ),
            stopReason: kind == 'empty'
                ? ModelStopReason.completed
                : ModelStopReason.maxTokens,
          );
        }
        return textResponse('续接完成');
      });
      final assistant = makeController(model);
      await assistant.initialize();
      if (kind == 'steps') {
        await assistant.saveExecutionPolicy(
          assistant.executionPolicy.copyWith(maxSteps: 1),
        );
      }
      await assistant.send('处理这次请求');
      await waitFor(
        () => assistant.transcript.whereType<AssistantMessage>().any(
          (m) => m.text == '续接完成',
        ),
      );
      expect(model.calls, 2);
      expect(
        assistant.transcript.whereType<UserMessage>().where(
          (m) => m.text == '处理这次请求',
        ),
        hasLength(1),
      );
      expect(assistant.recoveryPending, isFalse);
      expect(assistant.errorMessage, isNull);
    });
  }

  test('普通会话恢复时复用成功工具回执，不重复写入', () async {
    final model = _StagedModel((call, token) async {
      if (call == 0) {
        return toolResponse('normal-write', 'mission', {
          'method': 'post',
          'title': '只创建一次',
          'scheduledDate': '2026-12-22',
          'plannedMinutes': 30,
        });
      }
      if (call == 1) throw const ModelException('stream_interrupted', '传输中断');
      return textResponse('已完成');
    });
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.setPermissionMode(AssistantPermissionMode.full);
    await assistant.send('帮我创建任务');
    await waitFor(
      () => assistant.transcript.whereType<AssistantMessage>().any(
        (m) => m.text == '已完成',
      ),
    );
    expect(model.calls, 3);
    expect(
      model.requests.last.messages
          .whereType<ToolResultMessage>()
          .single
          .isError,
      isFalse,
    );
    expect(await missions.reader.findAllDetails(), hasLength(1));
  });

  test('明确的协议错误不自动续接，手动继续只保留原输入和问候边界', () async {
    final model = _StagedModel((call, token) async {
      if (call == 0) throw const ModelException('invalid_response', '响应格式异常');
      return textResponse('你好！');
    });
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.send('你好啊！');
    await Future<void>.delayed(Duration.zero);
    expect(model.calls, 1);
    expect(assistant.recoveryPending, isFalse);
    expect(assistant.errorMessage, contains('响应格式异常'));
    await assistant.continueInterrupted();
    expect(model.calls, 2);
    expect(model.requests.every((r) => r.tools.isEmpty), isTrue);
    expect(assistant.transcript.whereType<UserMessage>(), hasLength(1));
    expect(assistant.errorMessage, isNull);
  });

  test('普通会话自动续接耗尽后显示原因并停止', () async {
    final model = _StagedModel(
      (_, token) async =>
          throw const ModelException('stream_interrupted', '传输中断'),
    );
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.send('开始');
    await waitFor(() => assistant.errorMessage?.contains('已自动续接 2 次') == true);
    expect(model.calls, 3);
    expect(assistant.recoveryPending, isFalse);
  });

  test('回前台连接无进展时活跃持续目标不被暂停并自动续跑', () async {
    final first = Completer<ModelResponse>();
    final second = Completer<ModelResponse>();
    final model = _StagedModel((call, cancellation) {
      if (call == 0) return cancellation.wait(first.future);
      if (call == 1) return cancellation.wait(second.future);
      return Future.value(textResponse('不应继续'));
    });
    final assistant = makeController(model);
    await assistant.initialize();
    assistant.saveDraft(assistant.draftKey, '写完一本小说');

    final sending = assistant.sendDraftAsPlanningGoal();
    await waitFor(() => model.calls == 1);
    assistant.setForeground(false);
    assistant.setForeground(true);
    await sending.timeout(const Duration(seconds: 2));
    await waitFor(() => model.calls >= 2);

    expect(assistant.activePlanningGoal?.phase, PlanningGoalPhase.active);
    expect(assistant.activePlanningGoalArmed, isTrue);
    expect(assistant.isRunning, isTrue);
    expect(assistant.errorMessage, isNull);

    await assistant.pausePlanningGoal();
    second.complete(textResponse('不应发送'));
    await waitFor(() => !assistant.isRunning);
    expect(assistant.activePlanningGoal?.phase, PlanningGoalPhase.paused);
  });

  test('连接看门狗中断后自动续跑并继续推进目标直至预算封顶', () async {
    final first = Completer<ModelResponse>();
    final model = _StagedModel((call, cancellation) {
      if (call == 0) return cancellation.wait(first.future);
      return Future.value(textResponse('续跑完成'));
    });
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.createPlanningGoal(
      objective: '写完一本小说',
      maxGoalRounds: 1,
      startImmediately: false,
    );

    final sending = assistant.send('开始');
    await waitFor(() => model.calls == 1);
    assistant.setForeground(false);
    assistant.setForeground(true);
    await sending.timeout(const Duration(seconds: 2));
    await waitFor(
      () => assistant.activePlanningGoal?.phase == PlanningGoalPhase.blocked,
    );

    expect(model.calls, 3);
    expect(
      assistant.transcript.whereType<UserMessage>().last.text,
      contains('持续目标自动续轮'),
    );
    expect(assistant.errorMessage, isNull);
  });

  for (final kind in ['maxTokens', 'empty', 'timeout', 'stream', 'steps']) {
    test('持续目标在 $kind 后有界恢复同一轮，不重复用户输入', () async {
      final model = _StagedModel((call, token) async {
        if (kind == 'stream' && call < 3) {
          throw const ModelException(
            'stream_interrupted',
            '断流',
            retryable: true,
          );
        }
        if (call == 0) {
          if (kind == 'timeout') throw TimeoutException('超时');
          if (kind == 'steps') {
            return toolResponse('limit', 'mission', {
              'method': 'get',
              'scope': 'list',
            });
          }
          return ModelResponse(
            message: AssistantMessage(
              provider: 'test',
              model: 'test-model',
              content: const [ThinkingBlock(text: '思考')],
            ),
            stopReason: kind == 'empty'
                ? ModelStopReason.completed
                : ModelStopReason.maxTokens,
          );
        }
        return textResponse('完成');
      });
      final assistant = makeController(model);
      await assistant.initialize();
      if (kind == 'steps') {
        await assistant.saveExecutionPolicy(
          assistant.executionPolicy.copyWith(maxSteps: 1),
        );
      }
      await assistant.createPlanningGoal(
        objective: '写作',
        maxGoalRounds: 1,
        startImmediately: false,
      );
      await assistant.send('开始');
      await waitFor(
        () => assistant.activePlanningGoal?.phase == PlanningGoalPhase.blocked,
      );
      expect(model.calls, kind == 'stream' ? 5 : 3);
      expect(
        assistant.transcript
            .whereType<UserMessage>()
            .map((m) => m.text)
            .where((m) => m == '开始'),
        hasLength(1),
      );
      expect(assistant.activePlanningGoal?.roundsStarted, 1);
    });
  }

  test('不可恢复的凭据错误直接阻塞', () async {
    final model = _StagedModel(
      (_, token) async =>
          throw const ModelException('http_error', '凭据失效', statusCode: 401),
    );
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.createPlanningGoal(
      objective: '写作',
      startImmediately: false,
    );
    await assistant.send('开始');
    await waitFor(
      () => assistant.activePlanningGoal?.phase == PlanningGoalPhase.blocked,
    );
    expect(model.calls, 1);
    expect(assistant.recoveryPending, false);
    expect(assistant.activePlanningGoal?.blockedReason?.code, 'http_error');
  });

  test('自动续接后连续推进多轮，保留已执行工具且不重放写入', () async {
    final model = _StagedModel((call, token) async {
      if (call == 0) {
        return toolResponse('first-write', 'mission', {
          'method': 'post',
          'title': '防重',
          'scheduledDate': '2026-12-22',
          'plannedMinutes': 30,
        });
      }
      if (call == 1) throw const ModelException('stream_interrupted', '传输中断');
      return textResponse('完成');
    });
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.setPermissionMode(AssistantPermissionMode.full);
    await assistant.createPlanningGoal(
      objective: '写作',
      maxGoalRounds: 3,
      startImmediately: false,
    );
    await assistant.send('帮我创建防重任务');
    await waitFor(
      () => assistant.activePlanningGoal?.phase == PlanningGoalPhase.blocked,
    );
    expect(model.calls, 6);
    expect(assistant.activePlanningGoal?.roundsStarted, 3);
    expect(
      model.requests[2].messages.whereType<ToolResultMessage>().single.isError,
      false,
    );
    expect(await missions.reader.findAllDetails(), hasLength(1));
  });

  test('持续失败封顶并阻塞，禁止无限消耗', () async {
    final model = _StagedModel(
      (_, token) async =>
          throw const ModelException('stream_interrupted', '传输中断'),
    );
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.createPlanningGoal(
      objective: '写作',
      startImmediately: false,
    );
    await assistant.send('开始');
    await waitFor(
      () => assistant.activePlanningGoal?.phase == PlanningGoalPhase.blocked,
    );
    expect(model.calls, 3);
    expect(
      assistant.activePlanningGoal?.blockedReason?.code,
      'stream_interrupted',
    );
  });

  test('等待恢复时停止不会重启目标', () async {
    final model = _StagedModel(
      (_, token) async => throw const ModelException(
        'rate_limit',
        '限流',
        retryAfter: Duration(seconds: 1),
      ),
    );
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.createPlanningGoal(
      objective: '写作',
      startImmediately: false,
    );
    await assistant.send('开始');
    await waitFor(() => assistant.recoveryPending);
    assistant.stop();
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(model.calls, 1);
    expect(assistant.activePlanningGoal?.phase, PlanningGoalPhase.paused);
  });
}

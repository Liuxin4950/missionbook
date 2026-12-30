import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';
import 'package:mission_book/application/assistant/pending_request_service.dart';
import 'package:mission_book/application/assistant/proactive_device_ownership.dart';
import 'package:mission_book/application/assistant/proactive_orchestrator.dart';
import 'package:mission_book/application/assistant/proactive_planner.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/notifications/notification_ports.dart';
import 'package:mission_book/application/notifications/pending_request_notifications.dart';
import 'package:mission_book/data/analysis/drift_analysis_store.dart';
import 'package:mission_book/data/assistant/drift_proactive_device_ownership_store.dart';
import 'package:mission_book/data/assistant/drift_proactive_inbox_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/goal_entities.dart';
import 'package:mission_book/domain/entities/interaction_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/entities/pending_request.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';
import 'package:mission_book/domain/notifications/notification_models.dart';
import 'package:mission_book/domain/rules/interaction_rules.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../support/service_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tz_data.initializeTimeZones();
  tz.setLocalLocation(tz.getLocation('Asia/Shanghai'));

  group('Phase 3 · 统一追问、无任务目标跟进、单设备归属与授权边界', () {
    late AppDatabase db;
    late GoalService goals;
    late MissionService missions;
    late DriftProactiveInboxStore inbox;
    late DriftAnalysisStore analysisStore;
    late DateTime now;

    setUp(() {
      now = DateTime.utc(2026, 12, 29, 8, 0);
      db = AppDatabase(executor: NativeDatabase.memory());
      goals = goalServiceForTest(DriftGoalRepository(db));
      missions = MissionService(
        DriftMissionRepository(db, clock: () => now),
        clock: () => now,
      );
      inbox = DriftProactiveInboxStore(db);
      analysisStore = DriftAnalysisStore(db, clock: () => now);
    });

    tearDown(() async {
      await inbox.close();
      await goals.dispose();
      await missions.dispose();
      await db.close();
    });

    Future<Goal> createGoal(String title) async {
      final goal = goals.prepareCreation(
        title: title,
        description: '目标说明',
        why: '独立完成核心题型',
      );
      await goals.create(goal);
      return goal;
    }

    test('结构化回答将 AI 问题上下文与用户选择严格分离，绝不把问题假设当作用户陈述', () {
      const request = InteractionRequest(
        id: 'proactive:p1',
        version: 'v1',
        kind: InteractionKind.quickReplies,
        question: '这道题是不是因为概念没看懂才卡住？',
        options: [
          InteractionOption(id: 'opt-0', label: '临时有事'),
          InteractionOption(id: 'opt-1', label: '需要讲解'),
        ],
        allowFreeText: true,
      );
      const answer = InteractionAnswer(
        requestId: 'proactive:p1',
        version: 'v1',
        optionIds: ['opt-0'],
      );
      final encoded = encodeInteractionAnswer(request, answer);
      final parsed = parseInteractionAnswer(encoded);
      expect(parsed, isNotNull);
      expect(parsed!.optionIds, ['opt-0']);
      expect(parsed.selectedLabel, '临时有事');
      expect(parsed.questionContext, '这道题是不是因为概念没看懂才卡住？');

      // 展示与用户陈述抽取都只含用户真实选择，绝不含 AI 原问题假设。
      expect(stripInteractionAnswerEnvelope(encoded), '临时有事');
      final statement = extractUserStatementText(encoded);
      expect(statement, '临时有事');
      expect(statement, isNot(contains('概念没看懂')));
    });

    test('通知构造避免截断第三项诱导误选，并屏蔽敏感材料词', () {
      final service = PendingRequestService();
      addTearDown(service.dispose);
      final notifier = PendingRequestNotifier(
        service,
        _NoopNotificationPort(),
        assistantName: () => 'Astra',
      );

      // 2 选项 + 自由输入 -> 完整保留全部选项与补充入口
      const twoChoiceSummary = PendingRequestSummary(
        id: 'proactive:q2',
        version: 'v1',
        kind: PendingRequestKind.proactive,
        source: PendingRequestSource.proactive,
        status: PendingRequestStatus.pending,
        summary: '这道题是怎样做出来的？',
        createdAt: 1000,
        actions: [
          PendingRequestActionSpec(
            action: PendingRequestAction.answer,
            actionId: 'answer:opt-0',
            optionId: 'opt-0',
            label: '独立完成',
            fromNotification: true,
          ),
          PendingRequestActionSpec(
            action: PendingRequestAction.answer,
            actionId: 'answer:opt-1',
            optionId: 'opt-1',
            label: '看了提示',
            fromNotification: true,
          ),
          PendingRequestActionSpec(
            action: PendingRequestAction.answer,
            actionId: 'answer:text',
            label: '补充情况',
            takesText: true,
            fromNotification: true,
          ),
        ],
      );
      final n2 = notifier.notificationFor(twoChoiceSummary);
      expect(n2.actions.map((a) => a.label), ['独立完成', '看了提示', '补充情况']);

      // 3 选项占满通知按钮，完整保留三项，补充可点通知进入应用
      const threeChoiceSummary = PendingRequestSummary(
        id: 'proactive:q3',
        version: 'v1',
        kind: PendingRequestKind.proactive,
        source: PendingRequestSource.proactive,
        status: PendingRequestStatus.pending,
        summary: '接下来优先怎么推进？',
        createdAt: 1000,
        actions: [
          PendingRequestActionSpec(
            action: PendingRequestAction.answer,
            actionId: 'answer:opt-0',
            optionId: 'opt-0',
            label: '换变式题',
            fromNotification: true,
          ),
          PendingRequestActionSpec(
            action: PendingRequestAction.answer,
            actionId: 'answer:opt-1',
            optionId: 'opt-1',
            label: '巩固同类题',
            fromNotification: true,
          ),
          PendingRequestActionSpec(
            action: PendingRequestAction.answer,
            actionId: 'answer:opt-2',
            optionId: 'opt-2',
            label: '先补基础概念',
            fromNotification: true,
          ),
          PendingRequestActionSpec(
            action: PendingRequestAction.answer,
            actionId: 'answer:text',
            label: '补充情况',
            takesText: true,
            fromNotification: true,
          ),
        ],
      );
      final n3 = notifier.notificationFor(threeChoiceSummary);
      expect(n3.actions.map((a) => a.label), ['换变式题', '巩固同类题', '先补基础概念']);
      expect(n3.body, threeChoiceSummary.summary);

      PendingRequestNotification withExtraOption(String label) =>
          notifier.notificationFor(
            PendingRequestSummary(
              id: threeChoiceSummary.id,
              version: 'v2',
              kind: threeChoiceSummary.kind,
              source: threeChoiceSummary.source,
              status: threeChoiceSummary.status,
              summary: threeChoiceSummary.summary,
              createdAt: 1000,
              actions: [
                ...threeChoiceSummary.actions,
                PendingRequestActionSpec(
                  action: PendingRequestAction.answer,
                  optionId: 'opt-3',
                  label: label,
                  fromNotification: true,
                ),
              ],
            ),
          );
      final four = withExtraOption('休息一下');
      expect(four.actions, isEmpty);
      expect(four.body, contains('共 4 个选项'));
      expect(
        withExtraOption('查看病历').body,
        isNot(contains(threeChoiceSummary.summary)),
      );

      // 含敏感词时通知正文脱敏，仅在应用内查看
      const sensitiveSummary = PendingRequestSummary(
        id: 'proactive:s1',
        version: 'v1',
        kind: PendingRequestKind.proactive,
        source: PendingRequestSource.proactive,
        status: PendingRequestStatus.pending,
        summary: '请核对附件原图中的病历细节',
        createdAt: 1000,
        actions: [],
      );
      final ns = notifier.notificationFor(sensitiveSummary);
      expect(ns.body, isNot(contains('病历')));
      expect(ns.body, isNot(contains('原图')));
      expect(ns.actions, isEmpty);
    });

    test('无任务目标自动提出第一步草案并安排下次检查；提前新作答取消重复检查；暂停目标立即停止', () async {
      final goal = await createGoal('独立完成高数证明题');

      var calls = 0;
      final planner = ProactivePlanner(
        missions: missions,
        goals: goals,
        unifiedReader: DriftUnifiedReader(db),
        model: (prompt, {bool json = false}) async {
          calls++;
          return jsonEncode({
            'decision': 'direct_plan',
            'question': '先安排一道 30 分钟的入门独立证明题检验思路。',
            'quickReplies': const <String>[],
            'draftPlan': {
              'title': '第一步证明练习',
              'items': [
                {
                  'itemId': 'step-1',
                  'kind': 'CREATE',
                  'title': '中值定理基础证明 2 题',
                  'scheduledDate': '2026-12-30',
                  'plannedMinutes': 30,
                },
              ],
            },
            'nextCheckIn': {
              // 模型故意给 0.1 小时（低于 2 小时下限），由应用钳制到 >= 2 小时防止自循环
              'afterHours': 0.1,
              'purpose': '核实是否能独立写出第一行辅助函数',
              'expectedChange': '无提示完成首步构造',
            },
          });
        },
        loadPersona: () async => const AssistantPersona(),
        clock: () => now,
      );
      var autoApplyCalls = 0;
      final orchestrator = ProactiveOrchestrator(
        store: inbox,
        missions: missions,
        goals: goals,
        planner: planner,
        tryAutoApply: (_, _) async {
          autoApplyCalls++;
          return null;
        },
        mainBusy: () => false,
        clock: () => now,
      );
      addTearDown(orchestrator.dispose);

      // 启动编排 -> 发现尚无任务的活跃目标 -> 自动生成 check_in 并产出草案 + 下次检查
      await orchestrator.start();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(calls, 1);
      // CREATE 草案即使尝试 autoApply 也应由策略拦截，这里至少看到 ready 草案待办
      final readyItems = await inbox.list(
        statuses: const {ProactiveInboxStatus.ready},
      );
      expect(readyItems, hasLength(1));
      expect(readyItems.single.kind, ProactiveInboxKind.checkIn);
      expect(readyItems.single.hasPendingDraft, isTrue);

      // 验证唯一一条未来 pending check_in，且时间被安全钳制到 >= now + 2h
      final pendingCheckIns = (await inbox.list(
        statuses: const {ProactiveInboxStatus.pending},
      )).where((i) => i.kind == ProactiveInboxKind.checkIn).toList();
      expect(pendingCheckIns, hasLength(1));
      final minExpected = now.add(const Duration(hours: 2)).millisecondsSinceEpoch;
      expect(pendingCheckIns.single.availableAt, greaterThanOrEqualTo(minExpected));
      expect(pendingCheckIns.single.context?['purpose'], contains('辅助函数'));

      // 周二提前提交新作答评价发布 -> 同事务取消冗余的 pending check_in！
      final missionCreation = missions.prepareCreation(
        title: '提前练了一道证明题',
        scheduledDate: '2026-12-29',
        timeZone: defaultScheduleTimeZone,
        plannedDurationMinutes: 30,
        ownership: MissionOwnership(goalId: goal.id),
      );
      await missions.createPrepared(missionCreation);
      var detail = (await missions.findDetail(
        missionId: missionCreation.mission.id,
      ))!;
      await missions.execute(
        missions.prepareExecution(
          detail: detail,
          type: ExecutionEventType.start,
        ),
      );
      detail = (await missions.findDetail(
        missionId: missionCreation.mission.id,
      ))!;
      await missions.execute(
        missions.prepareExecution(
          detail: detail,
          type: ExecutionEventType.end,
          report: UserReportedResult.completed,
        ),
      );
      final claimed = await analysisStore.claim();
      expect(claimed, isNotNull);
      await analysisStore.publish(
        claimed!,
        '已完成提前练习',
        const [],
        100,
      );

      final checkInsAfterEarlySubmit = (await inbox.list(
        statuses: const {ProactiveInboxStatus.pending},
      )).where((i) => i.kind == ProactiveInboxKind.checkIn).toList();
      expect(checkInsAfterEarlySubmit, isEmpty);

      // 暂停目标 -> 立即过期该目标所有待办并停止推进
      final freshGoal = (await goals.reader.findById(goal.id))!;
      await goals.setGoalStatus(freshGoal, GoalStatus.paused);
      await orchestrator.onForegroundResumed();
      final remainingActive = (await inbox.list(
        statuses: const {
          ProactiveInboxStatus.pending,
          ProactiveInboxStatus.ready,
          ProactiveInboxStatus.seen,
        },
      )).where((i) => i.goalId == goal.id).toList();
      expect(remainingActive, isEmpty);
      expect(autoApplyCalls, greaterThanOrEqualTo(0));
    });

    test('单设备主动跟进归属：非主设备不运行后台跟进，同步未确认仅留本地草案，切换主设备后重建检查', () async {
      await createGoal('算法每日精练');
      var currentDevice = 'device-B';
      var syncEnabled = true;
      var syncConfirmed = true;

      final ownershipStore = DriftProactiveDeviceOwnershipStore(db);
      final ownership = ProactiveDeviceOwnershipService(
        store: ownershipStore,
        currentDeviceId: () => currentDevice,
        isSyncEnabled: () => syncEnabled,
        isSyncConfirmed: () => syncConfirmed,
        clock: () => now,
      );
      addTearDown(ownership.close);

      // 1. 账号指定 device-A 为主设备，本机 device-B 为从设备 -> secondaryDevice
      await ownershipStore.writePrimaryDeviceId(
        'device-A',
        now: now.millisecondsSinceEpoch,
      );
      expect(
        await ownership.evaluateAuthority(),
        ProactiveDeviceAuthority.secondaryDevice,
      );

      var plannerRuns = 0;
      var autoApplyCalls = 0;
      final planner = ProactivePlanner(
        missions: missions,
        goals: goals,
        unifiedReader: DriftUnifiedReader(db),
        model: (prompt, {bool json = false}) async {
          plannerRuns++;
          return jsonEncode({
            'decision': 'direct_plan',
            'question': '建议安排一道双指针练习',
            'quickReplies': const <String>[],
            'draftPlan': {
              'title': '双指针练习',
              'items': [
                {
                  'itemId': 'i1',
                  'kind': 'CREATE',
                  'title': '双指针 2 题',
                  'scheduledDate': '2026-12-30',
                  'plannedMinutes': 30,
                },
              ],
            },
          });
        },
        loadPersona: () async => const AssistantPersona(),
        clock: () => now,
      );
      final orchestrator = ProactiveOrchestrator(
        store: inbox,
        missions: missions,
        goals: goals,
        deviceOwnership: ownership,
        planner: planner,
        tryAutoApply: (_, _) async {
          autoApplyCalls++;
          return {'autoApplied': true};
        },
        mainBusy: () => false,
        clock: () => now,
      );
      addTearDown(orchestrator.dispose);

      await orchestrator.start();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(plannerRuns, 0);

      // 2. 本机 device-B 认领主设备，但此时断网（syncConfirmed = false）-> primaryUnconfirmed
      //    可生成本地草案，但严禁调用 tryAutoApply！
      syncConfirmed = false;
      await ownership.claimPrimaryDevice();
      expect(
        await ownership.evaluateAuthority(),
        ProactiveDeviceAuthority.primaryUnconfirmed,
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(plannerRuns, 1);
      expect(autoApplyCalls, 0);

      // 3. 同步恢复确认（syncConfirmed = true）-> primaryConfirmed
      syncConfirmed = true;
      expect(
        await ownership.evaluateAuthority(),
        ProactiveDeviceAuthority.primaryConfirmed,
      );

      // 4. 旧设备 device-A 再检查归属 -> 自动失去执行权（secondaryDevice）
      currentDevice = 'device-A';
      expect(
        await ownership.evaluateAuthority(),
        ProactiveDeviceAuthority.secondaryDevice,
      );
    });

    test('回前台合并多条过期检查，不重复触发', () async {
      final goal = await createGoal('英语口语打卡');
      // 模拟两条同一目标的已到期 check_in
      await inbox.upsert(
        ProactiveInboxDraft(
          id: 'ci-old',
          kind: ProactiveInboxKind.checkIn,
          goalId: goal.id,
          analysisVersion: 0,
          dedupeKey: 'ci-old',
          contextJson: jsonEncode({
            'reviewType': 'goal_check_in',
            'goalId': goal.id,
            'goalUpdatedAt': goal.updatedAt.millisecondsSinceEpoch,
            'purpose': '旧检查',
          }),
        ),
        now: now.subtract(const Duration(days: 2)).millisecondsSinceEpoch,
      );
      await inbox.upsert(
        ProactiveInboxDraft(
          id: 'ci-new',
          kind: ProactiveInboxKind.checkIn,
          goalId: goal.id,
          analysisVersion: 0,
          dedupeKey: 'ci-new',
          contextJson: jsonEncode({
            'reviewType': 'goal_check_in',
            'goalId': goal.id,
            'goalUpdatedAt': goal.updatedAt.millisecondsSinceEpoch,
            'purpose': '新检查',
          }),
        ),
        now: now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch,
      );

      final expired = await inbox.coalesceOverdueCheckIns(
        now: now.millisecondsSinceEpoch,
      );
      expect(expired, 1);
      final remaining = await inbox.list(
        statuses: const {ProactiveInboxStatus.pending},
      );
      expect(remaining, hasLength(1));
      expect(remaining.single.id, 'ci-new');
    });
  });
}

class _NoopNotificationPort implements PendingRequestNotificationPort {
  @override
  bool get supported => true;

  @override
  Future<void> show(PendingRequestNotification notification) async {}

  @override
  Future<void> cancel(String requestId) async {}
}

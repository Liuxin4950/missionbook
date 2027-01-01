import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';
import 'package:mission_book/application/assistant/assistant_tool_factory.dart';
import 'package:mission_book/application/assistant/proactive_orchestrator.dart';
import 'package:mission_book/application/assistant/proactive_planner.dart';
import 'package:mission_book/application/assistant/user_planning_profile.dart';
import 'package:mission_book/application/attachments/attachment_coordinator.dart';
import 'package:mission_book/application/attachments/attachment_file_service.dart';
import 'package:mission_book/application/backup/backup_models.dart';
import 'package:mission_book/application/cloud/sync_snapshot.dart';
import 'package:mission_book/application/cloud/three_way_merge.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/memory/assistant_knowledge_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_proactive_inbox_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/backup/database_backup_restorer.dart';
import 'package:mission_book/data/backup/database_backup_service.dart';
import 'package:mission_book/data/cloud/sync_aggregate_catalog.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_assistant_knowledge_repository.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/assistant_knowledge.dart';
import 'package:mission_book/domain/entities/goal_entities.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../support/service_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tz_data.initializeTimeZones();
  tz.setLocalLocation(tz.getLocation('Asia/Shanghai'));

  group('Phase 2 · Markdown 笔记、独立技能、同步合并与选择性备份', () {
    late AppDatabase db;
    late DriftAssistantKnowledgeRepository repo;
    late AssistantKnowledgeService knowledge;
    late GoalService goals;
    late MissionService missions;
    late DateTime now;

    setUp(() {
      now = DateTime.utc(2026, 12, 29, 8, 0);
      db = AppDatabase(executor: NativeDatabase.memory());
      repo = DriftAssistantKnowledgeRepository(db, clock: () => now);
      knowledge = AssistantKnowledgeService(repo, clock: () => now);
      goals = goalServiceForTest(DriftGoalRepository(db));
      missions = MissionService(
        DriftMissionRepository(db, clock: () => now),
        clock: () => now,
      );
    });

    tearDown(() async {
      await repo.close();
      await goals.dispose();
      await missions.dispose();
      await db.close();
    });

    Future<Goal> createGoal(String title) async {
      final goal = goals.prepareCreation(
        title: title,
        description: 'desc',
        why: 'why',
      );
      await goals.create(goal);
      return goal;
    }

    test('周日复盘改为周五后新会话与后台均只用周五，临时例外与目标笔记不跨目标扩散，AI 观察不覆盖用户声明', () async {
      final goalMath = await createGoal('独立解高数题');
      final goalEnglish = await createGoal('英语阅读');

      // 初始个人偏好：周日复盘
      final v1 = await knowledge.writeNote(
        scopeKind: KnowledgeScopeKind.personal,
        title: '复盘时间',
        contentMd: '每周日晚上复盘本周计划。',
        origin: NoteOrigin.userStated,
        actor: KnowledgeActor.userStated,
        operationId: 'op-note-1',
      );
      expect(v1.status, 'created');
      expect(v1.note!.revision, 1);

      // 核查通用回执不含正文、标题或敏感词
      final receiptRow = await db
          .customSelect(
            "SELECT result_json FROM operation_receipts WHERE id = 'op-note-1'",
          )
          .getSingle();
      final receipt = jsonDecode(receiptRow.read<String>('result_json')) as Map;
      expect(receipt.keys.toSet(), {'id', 'revision', 'status'});
      expect(receiptRow.read<String>('result_json'), isNot(contains('周日')));
      expect(receiptRow.read<String>('result_json'), isNot(contains('复盘时间')));

      // 用户明确更正：改为每周五
      final v2 = await knowledge.writeNote(
        scopeKind: KnowledgeScopeKind.personal,
        title: '复盘时间',
        contentMd: '每周五晚上复盘本周计划。',
        origin: NoteOrigin.userStated,
        actor: KnowledgeActor.userStated,
        expectedRevision: 1,
      );
      expect(v2.status, 'updated');
      expect(v2.note!.revision, 2);

      // AI 观察尝试覆盖用户明确声明 -> 必须拒绝
      await expectLater(
        knowledge.writeNote(
          scopeKind: KnowledgeScopeKind.personal,
          title: '复盘时间',
          contentMd: '改为周三复盘',
          origin: NoteOrigin.aiObserved,
          actor: KnowledgeActor.aiAuto,
        ),
        throwsA(isA<KnowledgeConflictException>()),
      );

      // 写入高数目标笔记与已过期的临时例外
      await knowledge.writeNote(
        scopeKind: KnowledgeScopeKind.goal,
        goalId: goalMath.id,
        title: '关键难点',
        contentMd: '拆题时容易漏掉隐含条件，先列已知量。',
        origin: NoteOrigin.aiObserved,
        actor: KnowledgeActor.aiAuto,
      );
      await knowledge.writeNote(
        scopeKind: KnowledgeScopeKind.personal,
        title: '本周临时安排',
        contentMd: '本周三加班，复盘推迟一天。',
        origin: NoteOrigin.userStated,
        actor: KnowledgeActor.userStated,
        expiresAt: now.subtract(const Duration(minutes: 1)),
      );

      // 高数目标上下文：只有周五 + 高数难点，不含周日和已过期例外
      final mathCtx = await knowledge.assembleContext(goalId: goalMath.id);
      expect(mathCtx.text, contains('每周五晚上复盘'));
      expect(mathCtx.text, isNot(contains('每周日')));
      expect(mathCtx.text, contains('漏掉隐含条件'));
      expect(mathCtx.text, isNot(contains('本周三加班')));

      // 英语目标上下文：只有周五，绝对看不到高数目标笔记
      final engCtx = await knowledge.assembleContext(goalId: goalEnglish.id);
      expect(engCtx.text, contains('每周五晚上复盘'));
      expect(engCtx.text, isNot(contains('漏掉隐含条件')));

      // 并发修改校验：过期的 expectedRevision 抛冲突
      await expectLater(
        knowledge.writeNote(
          scopeKind: KnowledgeScopeKind.personal,
          title: '复盘时间',
          contentMd: '过时覆盖',
          origin: NoteOrigin.userStated,
          actor: KnowledgeActor.userStated,
          expectedRevision: 1,
        ),
        throwsA(isA<KnowledgeConflictException>()),
      );
    });

    test('独立技能全生命周期：试用、修订、回退、停用禁改名复活、用户技能仅收建议、保留内置只读', () async {
      final goal = await createGoal('独立解高数题');

      // 1. 内置技能名禁止覆盖
      await expectLater(
        knowledge.saveSkill(
          name: 'memory',
          description: '试图覆盖内置',
          contentMd: 'bad',
          scopeKind: KnowledgeScopeKind.personal,
          actor: KnowledgeActor.aiAuto,
        ),
        throwsArgumentError,
      );

      // 2. AI 创建试用技能
      final created = await knowledge.saveSkill(
        name: '渐退提示练习',
        description: '从独立列第一行开始逐步减少提示',
        contentMd: '1. 先写出已知条件和第一行式子。\n2. 卡壳超 5 分钟再看一级提示。',
        scopeKind: KnowledgeScopeKind.goal,
        goalId: goal.id,
        actor: KnowledgeActor.aiAuto,
        expectedOutcome: '下次无提示完成独立列式',
        evidenceRefs: const ['mission:m1'],
      );
      expect(created.status, 'created');
      expect(created.skill!.status, SkillStatus.trial);
      expect(created.skill!.ownership, SkillOwnership.ai);

      // 3. 记录实际采用并支持 AI 自主修订与调整状态（保留上一版 v1 供回退）
      final app = await knowledge.recordSkillApplication(
        skillId: created.skill!.id,
        skillRevision: created.skill!.revision,
        goalId: goal.id,
        expectedOutcome: '独立列式',
      );
      expect(app.outcomeStatus, SkillOutcomeStatus.pending);

      final revised = await knowledge.saveSkill(
        id: created.skill!.id,
        name: '渐退提示练习',
        description: '先列已知量再写第一行，卡壳先自查条件',
        contentMd: '1. 先列出全部已知量。\n2. 独立写出首步方程。\n3. 仍卡壳再看最小提示。',
        scopeKind: KnowledgeScopeKind.goal,
        goalId: goal.id,
        actor: KnowledgeActor.aiAuto,
        status: SkillStatus.active,
        expectedRevision: 1,
      );
      expect(revised.skill!.revision, 2);
      expect(revised.skill!.status, SkillStatus.active);
      expect(revised.skill!.previousVersion?.revision, 1);

      // 4. 回退到上一版 v1
      final rolled = await knowledge.rollbackSkill(id: created.skill!.id);
      expect(rolled.status, 'rolled_back');
      expect(rolled.skill!.revision, 3);
      expect(rolled.skill!.contentMd, contains('卡壳超 5 分钟'));

      // 5. 停用后退出自动选择，且 AI 既不能同名更新也不能换名粘贴同正文复活
      final disabled = await knowledge.updateSkillStatus(
        id: created.skill!.id,
        status: SkillStatus.disabled,
        actor: KnowledgeActor.userManual,
      );
      expect(disabled.skill!.status, SkillStatus.disabled);
      final ctxAfterDisable = await knowledge.assembleContext(
        goalId: goal.id,
        includeSkillBodies: true,
      );
      expect(ctxAfterDisable.text, isNot(contains('渐退提示练习')));

      await expectLater(
        knowledge.saveSkill(
          name: '渐退提示练习新版',
          description: '尝试换名复活',
          contentMd: rolled.skill!.contentMd,
          scopeKind: KnowledgeScopeKind.goal,
          goalId: goal.id,
          actor: KnowledgeActor.aiAuto,
        ),
        throwsA(isA<KnowledgeConflictException>()),
      );

      // 6. 用户手写技能：AI 修改只存建议不直接覆盖，用户采纳才生效
      final userSkill = await knowledge.saveSkill(
        name: '考前错题清零法',
        description: '考前三天重做高频错题',
        contentMd: '每天只重做 5 道核心错题并口述思路。',
        scopeKind: KnowledgeScopeKind.personal,
        actor: KnowledgeActor.userManual,
      );
      expect(userSkill.skill!.ownership, SkillOwnership.user);
      expect(userSkill.skill!.status, SkillStatus.active);

      final suggested = await knowledge.saveSkill(
        id: userSkill.skill!.id,
        name: '考前错题清零法',
        description: '考前三天重做高频错题',
        contentMd: '每天重做 3 道核心错题并在 48 小时后复测。',
        scopeKind: KnowledgeScopeKind.personal,
        actor: KnowledgeActor.aiAuto,
        reason: '5 道题在 30 分钟内常超时',
      );
      expect(suggested.status, 'suggested');
      expect(suggested.skill!.contentMd, contains('5 道核心错题'));
      expect(suggested.skill!.pendingSuggestion?.contentMd, contains('3 道核心错题'));

      final accepted = await knowledge.resolveSkillSuggestion(
        id: userSkill.skill!.id,
        accept: true,
      );
      expect(accepted.status, 'updated');
      expect(accepted.skill!.contentMd, contains('3 道核心错题'));
      expect(accepted.skill!.pendingSuggestion, isNull);
    });

    test('遗忘笔记清除正文、留无正文墓碑防 AI 写回，并级联失效派生试用技能与待办；关闭开关即时生效', () async {
      final goal = await createGoal('英语听力');
      final note = await knowledge.writeNote(
        scopeKind: KnowledgeScopeKind.goal,
        goalId: goal.id,
        title: '听力速度偏好',
        contentMd: '平时用 1.5 倍速练习精听。',
        origin: NoteOrigin.aiObserved,
        actor: KnowledgeActor.aiAuto,
      );
      final derivedSkill = await knowledge.saveSkill(
        name: '倍速精听法',
        description: '基于听力偏好生成的试用方法',
        contentMd: '先 1.5 倍速盲听再逐句核对。',
        scopeKind: KnowledgeScopeKind.goal,
        goalId: goal.id,
        actor: KnowledgeActor.aiAuto,
        evidenceRefs: ['note:${note.note!.id}'],
      );
      expect(derivedSkill.skill!.status, SkillStatus.trial);

      // 忘记笔记
      final forgotten = await knowledge.forgetNote(
        id: note.note!.id,
        actor: KnowledgeActor.userManual,
      );
      expect(forgotten.status, 'forgotten');
      expect(forgotten.note, isNull);

      // 数据库行正文与标题已彻底清空
      final raw = await db
          .customSelect(
            'SELECT title, content_md, forgotten FROM assistant_notes WHERE id = ?',
            variables: [Variable.withString(note.note!.id)],
          )
          .getSingle();
      expect(raw.read<String>('title'), isEmpty);
      expect(raw.read<String>('content_md'), isEmpty);
      expect(raw.read<int>('forgotten'), 1);

      // 派生试用技能已级联停用
      final skillAfter = await knowledge.findSkillById(derivedSkill.skill!.id);
      expect(skillAfter!.status, SkillStatus.disabled);

      // AI 不能用同标题把已忘笔记自动写回
      await expectLater(
        knowledge.writeNote(
          scopeKind: KnowledgeScopeKind.goal,
          goalId: goal.id,
          title: '听力速度偏好',
          contentMd: '旧来源尝试写回',
          origin: NoteOrigin.aiObserved,
          actor: KnowledgeActor.aiAuto,
        ),
        throwsA(isA<KnowledgeConflictException>()),
      );

      // 关闭允许模型读取 -> 上下文完全为空
      await knowledge.writeNote(
        scopeKind: KnowledgeScopeKind.personal,
        title: '作息',
        contentMd: '23 点后不安排新任务。',
        origin: NoteOrigin.userManual,
        actor: KnowledgeActor.userManual,
      );
      await knowledge.saveMemoryContextEnabled(false);
      final hiddenCtx = await knowledge.assembleContext(
        goalId: goal.id,
        includeSkillBodies: true,
      );
      expect(hiddenCtx.isEmpty, isTrue);
      expect(hiddenCtx.injected, isEmpty);
      await knowledge.saveMemoryContextEnabled(true);

      // 关闭自动学习 -> 后台自动写入被拦截，用户手工写入仍允许
      await knowledge.saveAutoLearningEnabled(false);
      await expectLater(
        knowledge.writeNote(
          scopeKind: KnowledgeScopeKind.personal,
          title: '观察项',
          contentMd: '自动学习关闭时不应写入',
          origin: NoteOrigin.aiObserved,
          actor: KnowledgeActor.aiAuto,
        ),
        throwsA(isA<KnowledgeConflictException>()),
      );
      final manual = await knowledge.writeNote(
        scopeKind: KnowledgeScopeKind.personal,
        title: '手工偏好',
        contentMd: '关闭自动学习仍可手工维护。',
        origin: NoteOrigin.userManual,
        actor: KnowledgeActor.userManual,
      );
      expect(manual.status, 'created');
    });

    test('关闭记忆和学习后，主动检查不发送私人笔记且可按真实版本保存下次跟进', () async {
      final goal = await createGoal('完成第一篇读书笔记');
      await knowledge.writeNote(
        scopeKind: KnowledgeScopeKind.personal,
        title: '私人作息',
        contentMd: '习惯凌晨看书',
        origin: NoteOrigin.userManual,
        actor: KnowledgeActor.userManual,
      );
      await knowledge.saveMemoryContextEnabled(false);
      await knowledge.saveAutoLearningEnabled(false);
      final inbox = DriftProactiveInboxStore(db);
      addTearDown(inbox.close);
      final profile = UserPlanningProfileBuilder(
        missions: missions,
        knowledge: knowledge,
        clock: () => now,
      );
      final prompts = <String>[];
      final planner = ProactivePlanner(
        missions: missions,
        goals: goals,
        unifiedReader: DriftUnifiedReader(db),
        model: (prompt, {bool json = false}) async {
          prompts.add(prompt);
          return jsonEncode({
            'decision': 'none',
            'nextCheckIn': {
              'afterHours': 24,
              'purpose': '查看第一篇读书笔记是否有提纲',
              'expectedChange': '列出三个要点',
            },
          });
        },
        planningProfile:
            (
              goalId,
              topic, {
              int? targetPlannedMinutes,
              bool includeGoalTelemetry = true,
              Set<String> requestedSkillNames = const {},
            }) => profile.build(goalId: goalId, topic: topic),
        clock: () => now,
      );
      var busy = true;
      final orchestrator = ProactiveOrchestrator(
        store: inbox,
        missions: missions,
        goals: goals,
        knowledge: knowledge,
        planner: planner,
        mainBusy: () => busy,
        clock: () => now,
      );
      addTearDown(orchestrator.dispose);
      await orchestrator.start();
      busy = false;
      await orchestrator.kick();
      final pending = await inbox.list(
        statuses: const {ProactiveInboxStatus.pending},
      );
      expect(prompts, hasLength(1));
      expect(prompts.single, contains('已关闭记忆读取'));
      expect(prompts.single, contains('自动学习已关闭'));
      expect(prompts.single, isNot(contains('习惯凌晨看书')));
      expect(prompts.single, isNot(contains('noteUpdates')));
      expect(prompts.single, isNot(contains('requestSkills')));
      expect(prompts.single, contains('nextCheckIn'));
      expect(pending.single.goalId, goal.id);
      expect(pending.single.context?['purpose'], '查看第一篇读书笔记是否有提纲');
      expect(
        pending.single.availableAt,
        now.add(const Duration(days: 1)).millisecondsSinceEpoch,
      );
      final snapshot = await knowledge.assembleContext(goalId: goal.id);
      await knowledge.saveMemoryContextEnabled(true);
      expect(
        await repo.commitLearningDecision(snapshot.revision, () async => true),
        isFalse,
      );
    });

    test('后台主动规划支持单轮 requestSkills 补读、安静时可学习', () async {
      final goal = await createGoal('独立解微分方程');
      for (final i in [1, 2, 3]) {
        await knowledge.saveSkill(
          name: '常规预热方法$i',
          description: '预热技能 $i',
          contentMd: '常规步骤 $i',
          scopeKind: KnowledgeScopeKind.goal,
          goalId: goal.id,
          actor: KnowledgeActor.userManual,
        );
      }
      await knowledge.saveSkill(
        name: '分步列式法',
        description: '卡壳时先拆分已知与待求关系',
        contentMd: '步骤：1. 列已知条件 2. 写出首步平衡方程 3. 检查边界条件。',
        scopeKind: KnowledgeScopeKind.personal,
        actor: KnowledgeActor.userManual,
      );
      final inbox = DriftProactiveInboxStore(db);
      addTearDown(inbox.close);
      await inbox.upsert(
        ProactiveInboxDraft(
          id: 'goal-checkin-1',
          kind: ProactiveInboxKind.checkIn,
          goalId: goal.id,
          analysisVersion: 0,
          dedupeKey: 'goal-checkin:${goal.id}:test',
          contextJson: jsonEncode({
            'goalUpdatedAt': goal.updatedAt.millisecondsSinceEpoch,
          }),
        ),
        now: now.millisecondsSinceEpoch,
      );

      final prompts = <String>[];
      var callIndex = 0;
      final profileBuilder = UserPlanningProfileBuilder(
        missions: missions,
        knowledge: knowledge,
        clock: () => now,
      );
      final planner = ProactivePlanner(
        missions: missions,
        goals: goals,
        unifiedReader: DriftUnifiedReader(db),
        model: (prompt, {bool json = false}) async {
          prompts.add(prompt);
          callIndex++;
          if (callIndex == 1) {
            return jsonEncode({
              'decision': 'request_skills',
              'requestSkills': ['分步列式法'],
            });
          }
          return jsonEncode({
            'decision': 'none',
            'question': '',
            'quickReplies': const <String>[],
            'noteUpdates': [
              {
                'scope': 'goal',
                'title': '核心瓶颈',
                'content': '建立微分方程前容易忽略边界条件。',
              },
            ],
            'skillUpdates': [
              {
                'name': '边界条件预检',
                'description': '列式前先标注初值与边界条件',
                'content': '1. 标出所有初值 2. 验证量纲一致',
                'scope': 'goal',
                'expectedOutcome': '减少漏条件错误',
              },
            ],
          });
        },
        loadPersona: () async => const AssistantPersona(),
        planningProfile: (
          goalId,
          topic, {
          int? targetPlannedMinutes,
          bool includeGoalTelemetry = true,
          Set<String> requestedSkillNames = const {},
        }) => profileBuilder.build(
          goalId: goalId,
          topic: topic,
          targetPlannedMinutes: targetPlannedMinutes,
          includeGoalTelemetry: includeGoalTelemetry,
          includeSkillBodies: true,
          requestedSkillNames: requestedSkillNames,
        ),
        clock: () => now,
      );
      final orchestrator = ProactiveOrchestrator(
        store: inbox,
        missions: missions,
        goals: goals,
        knowledge: knowledge,
        planner: planner,
        mainBusy: () => false,
        clock: () => now,
      );
      addTearDown(orchestrator.dispose);

      await orchestrator.start();
      await orchestrator.kick();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(prompts, hasLength(2));
      expect(prompts[1], contains('步骤：1. 列已知条件'));

      final savedNote = await knowledge.findNote(
        scopeKind: KnowledgeScopeKind.goal,
        goalId: goal.id,
        title: '核心瓶颈',
      );
      expect(savedNote?.contentMd, contains('忽略边界条件'));
      final savedSkill = await knowledge.findSkillByName('边界条件预检');
      expect(savedSkill?.status, SkillStatus.trial);
    });

    test('三路合并遵循用户更正优先、遗忘优先于过期 AI 写入、双端人工修改保留冲突', () {
      SyncDataset ds(String table, Map<String, Object?> row) => SyncDataset({
        table: {row['id']! as String: row},
      });

      final baseNote = {
        'id': 'n1',
        'scope_kind': 'personal',
        'goal_id': null,
        'title': '复盘时间',
        'normalized_title': '复盘时间',
        'content_md': '周日复盘',
        'origin': 'ai_observed',
        'revision': 1,
        'source_refs_json': '[]',
        'expires_at': null,
        'forgotten': 0,
        'forgotten_at': null,
        'created_at': 100,
        'updated_at': 100,
      };

      // 1. 用户明确更正优先于对端 AI 观察
      final localUserFix = {
        ...baseNote,
        'content_md': '每周五复盘',
        'origin': 'user_stated',
        'revision': 2,
        'updated_at': 200,
      };
      final remoteAiObs = {
        ...baseNote,
        'content_md': '周六复盘',
        'origin': 'ai_observed',
        'revision': 2,
        'updated_at': 250,
      };
      final res1 = threeWayMerge(
        catalog: syncAggregateCatalog,
        base: ds('assistant_notes', baseNote),
        local: ds('assistant_notes', localUserFix),
        remote: ds('assistant_notes', remoteAiObs),
      );
      expect(res1.conflicts, isEmpty);
      expect(
        res1.mergedTables['assistant_notes']!.values.single['content_md'],
        '每周五复盘',
      );

      // 2. 遗忘优先于对端 AI 写入
      final localForgot = {
        ...baseNote,
        'title': '',
        'content_md': '',
        'forgotten': 1,
        'forgotten_at': 200,
        'revision': 2,
        'updated_at': 200,
      };
      final res2 = threeWayMerge(
        catalog: syncAggregateCatalog,
        base: ds('assistant_notes', baseNote),
        local: ds('assistant_notes', localForgot),
        remote: ds('assistant_notes', remoteAiObs),
      );
      expect(res2.conflicts, isEmpty);
      expect(
        res2.mergedTables['assistant_notes']!.values.single['forgotten'],
        1,
      );

      // 3. 双端人工修改同一条笔记 -> 保留冲突供用户处理
      final localManual = {
        ...baseNote,
        'content_md': '周五上午',
        'origin': 'user_manual',
        'revision': 2,
        'updated_at': 200,
      };
      final remoteManual = {
        ...baseNote,
        'content_md': '周五晚上',
        'origin': 'user_manual',
        'revision': 2,
        'updated_at': 210,
      };
      final res3 = threeWayMerge(
        catalog: syncAggregateCatalog,
        base: ds('assistant_notes', baseNote),
        local: ds('assistant_notes', localManual),
        remote: ds('assistant_notes', remoteManual),
      );
      expect(res3.conflicts, hasLength(1));
    });

    test('选择性备份排除笔记与技能时无旁路泄漏；角色设置与开发桥接不暴露私人目录', () async {
      await knowledge.writeNote(
        scopeKind: KnowledgeScopeKind.personal,
        title: '私密偏好',
        contentMd: '不应出现在排除记忆的备份里。',
        origin: NoteOrigin.userManual,
        actor: KnowledgeActor.userManual,
      );
      await knowledge.saveSkill(
        name: '私人方法',
        description: '私人方法描述',
        contentMd: '私人方法正文',
        scopeKind: KnowledgeScopeKind.personal,
        actor: KnowledgeActor.userManual,
      );
      await knowledge.saveAutoLearningEnabled(false);

      // 角色设置 JSON 不再包含 skillsMarkdown
      final personaJson = const AssistantPersona().toJson();
      expect(personaJson.containsKey('skillsMarkdown'), isFalse);

      // 开发桥接 exposePrivateKnowledge=false 不暴露 memory 工具，也不暴露个人技能
      final factory = AssistantToolFactory(
        unifiedReader: DriftUnifiedReader(db),
        missions: missions,
        goals: goals,
        knowledge: knowledge,
      );
      final devTools = factory.bind(
        builtinSkills: SkillCatalog(const []),
        exposePrivateKnowledge: false,
        resolveCall: (_) => throw UnimplementedError(),
        userStatement: () => '',
        userMessageId: () => null,
        analyze: (_, {bool json = false, String? imageKey, String? mime}) async =>
            '',
      );
      final devToolNames =
          devTools.tools.map((t) => t.definition.name).toSet();
      expect(devToolNames, isNot(contains('memory')));

      // 导出不含 memory 分区的备份，再恢复到全新内存库
      final exporter = DatabaseBackupService(
        database: db,
        readAttachment: (_) async => Uint8List(0),
      );
      final bytes = await exporter.createScoped(
        const BackupScope(includeMemory: false),
      );
      final restoredDb = AppDatabase(executor: NativeDatabase.memory());
      addTearDown(restoredDb.close);
      final restoredMissions = DriftMissionRepository(restoredDb);
      final restorer = DatabaseBackupRestorer(
        database: restoredDb,
        files: _MemoryFiles(),
        attachments: AttachmentCoordinator(
          referencedKeys: restoredMissions.referencedAttachmentKeys,
        ),
      );
      final preview = await restorer.prepareRestore(bytes);
      expect(preview.replaceable, isNot(contains(BackupSection.memory)));
      await restorer.restore(preview, {BackupSection.business});

      final restoredRepo = DriftAssistantKnowledgeRepository(restoredDb);
      addTearDown(restoredRepo.close);
      expect(await restoredRepo.listNotes(), isEmpty);
      expect(await restoredRepo.listSkills(), isEmpty);
      // 关闭自动学习的设置随 memory 一起排除，恢复库回到默认开启状态
      expect(await restoredRepo.isAutoLearningEnabled(), isTrue);
    });

    test('通用会话传 goalId 可访问目标笔记与技能；不存在的 applicationId 返回 not_found', () async {
      final goal = await createGoal('数学冲刺');
      final factory = AssistantToolFactory(
        unifiedReader: DriftUnifiedReader(db),
        missions: missions,
        goals: goals,
        knowledge: knowledge,
      );
      final bound = factory.bind(
        builtinSkills: SkillCatalog(const []),
        defaultGoalId: () => null,
        resolveCall: (_) => throw UnimplementedError(),
        userStatement: () => '数学目标容易漏条件',
        userMessageId: () => 'u1',
        analyze: (_, {bool json = false, String? imageKey, String? mime}) async =>
            '',
      );
      final memoryTool = bound.tools.singleWhere((t) => t.definition.name == 'memory');
      final skillTool = bound.tools.singleWhere((t) => t.definition.name == 'skill');
      ToolContext nextCtx(String id) => ToolContext(
        callId: id,
        sessionId: 's1',
        cancellation: CancellationToken(),
      );

      final written = await memoryTool.execute({
        'method': 'post',
        'scope': 'goal',
        'goalId': goal.id,
        'title': '易错点',
        'content': '漏看定义域',
        'origin': 'user_stated',
        'basis': '数学目标容易漏条件',
      }, nextCtx('c-note-write'));
      expect(jsonDecode(written.text)['status'], 'created');

      final fetched = await memoryTool.execute({
        'method': 'get',
        'scope': 'goal',
        'goalId': goal.id,
        'title': '易错点',
      }, nextCtx('c-note-get'));
      expect(jsonDecode(fetched.text)['found'], isTrue);

      // 复用同一 callId 写入不同资源类型时必须报 operation_conflict 而非误返回笔记回执
      await expectLater(
        skillTool.execute({
          'method': 'post',
          'scope': 'goal',
          'goalId': goal.id,
          'name': '冲突检查技能',
          'description': 'desc',
          'content': 'body',
        }, nextCtx('c-note-write')),
        throwsA(
          isA<ToolRejected>().having(
            (e) => e.code,
            'code',
            'operation_conflict',
          ),
        ),
      );

      await expectLater(
        skillTool.execute({
          'method': 'update',
          'scope': 'outcome',
          'goalId': goal.id,
          'applicationId': 'missing-app-id',
          'outcomeStatus': 'effective',
          'note': '测试依据',
        }, nextCtx('c-outcome-missing')),
        throwsA(
          isA<ToolRejected>().having((e) => e.code, 'code', 'not_found'),
        ),
      );

      // 通用会话下目标级 skill 的创建 -> 读取 -> 评估归因 -> 删除完整闭环
      final createdSkill = await skillTool.execute({
        'method': 'post',
        'scope': 'goal',
        'goalId': goal.id,
        'name': '数学定义域检查法',
        'description': '列式前先圈出定义域',
        'content': '1. 先圈限制条件\n2. 再做等价变换',
      }, nextCtx('c-skill-create'));
      final skillId = (jsonDecode(createdSkill.text) as Map)['id'] as String;
      final loadedSkill = await skillTool.execute({
        'method': 'get',
        'name': '数学定义域检查法',
        'goalId': goal.id,
      }, nextCtx('c-skill-get'));
      expect(jsonDecode(loadedSkill.text)['name'], '数学定义域检查法');

      final app = await knowledge.recordSkillApplication(
        skillId: skillId,
        skillRevision: 1,
        goalId: goal.id,
      );
      await expectLater(
        skillTool.execute({
          'method': 'update',
          'scope': 'outcome',
          'goalId': goal.id,
          'applicationId': app.id,
          'outcomeStatus': 'effective',
          'note': '尚未结束任务',
        }, nextCtx('c-skill-outcome')),
        throwsA(
          isA<ToolRejected>().having((e) => e.code, 'code', 'attempt_required'),
        ),
      );

      final deletedSkill = await skillTool.execute({
        'method': 'delete',
        'name': '数学定义域检查法',
        'mode': 'disable',
        'goalId': goal.id,
      }, nextCtx('c-skill-delete'));
      expect(jsonDecode(deletedSkill.text)['status'], 'disabled');

      // 校验 contextSnapshot() 指纹能区分新增与修改/删除
      final snapBefore = await knowledge.repository.contextSnapshot();
      final extra = await knowledge.writeNote(
        scopeKind: KnowledgeScopeKind.personal,
        title: '新增偏好',
        contentMd: '晨间复习',
        origin: NoteOrigin.userStated,
        actor: KnowledgeActor.userStated,
      );
      final snapAfterAdd = await knowledge.repository.contextSnapshot();
      for (final entry in snapBefore.fingerprints.entries) {
        expect(snapAfterAdd.fingerprints[entry.key], entry.value);
      }
      expect(snapAfterAdd.fingerprints.containsKey('n:${extra.noteId}'), isTrue);
      await knowledge.forgetNote(
        id: extra.noteId,
        expectedRevision: extra.revision,
        actor: KnowledgeActor.userStated,
      );
      final snapAfterForget = await knowledge.repository.contextSnapshot();
      expect(
        snapAfterForget.fingerprints['n:${extra.noteId}'],
        isNot(snapAfterAdd.fingerprints['n:${extra.noteId}']),
      );
    });
  });
}

class _MemoryFiles implements AttachmentStore {
  final _files = <String, Uint8List>{};

  @override
  Future<void> writeNew(String storageKey, Uint8List bytes) async {
    _files[storageKey] = bytes;
  }

  @override
  Future<Uint8List> read(String storageKey) async =>
      _files[storageKey] ?? Uint8List(0);

  @override
  Future<void> delete(String storageKey) async {
    _files.remove(storageKey);
  }

  @override
  Future<Set<String>> listKeys() async => _files.keys.toSet();
}

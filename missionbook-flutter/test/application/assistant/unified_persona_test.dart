import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';
import 'package:mission_book/application/assistant/assistant_tool_router.dart';
import 'package:mission_book/application/assistant/proactive_planner.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';
import 'package:timezone/data/latest.dart' as tz;

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

void main() {
  setUpAll(tz.initializeTimeZones);

  test('自定义角色定位覆盖预设职责、支持 SKILLS.md 与历史回滚', () async {
    final store = MemoryAssistantSettingsStore();
    const xiaoZhou = AssistantPersona(
      name: '小舟',
      userAddress: '同学',
      customRole: '你是小舟，做我的读书搭档，先听我说，不主动催进度。',
      skillsMarkdown: '# 读书流程\n先讨论章节感想，明确要求后再排期。',
    );
    await store.savePersona(xiaoZhou, source: 'assistant');
    final prompt = buildAssistantSystemPrompt(store.persona);
    expect(prompt, contains('小舟'));
    expect(prompt, contains('做我的读书搭档，先听我说，不主动催进度。'));
    expect(prompt, isNot(contains('督促伙伴')));
    expect(prompt, contains('skill(method="get", name="personal")'));

    final history = await store.readPersonaHistory();
    expect(history, hasLength(1));
    expect(history.first.source, 'assistant');
    expect(history.first.persona.name, '书祺');

    // 回滚后恢复原设定且记录 rollback 来源
    await store.savePersona(history.first.persona, source: 'rollback');
    expect(store.persona.name, '书祺');
    final updatedHistory = await store.readPersonaHistory();
    expect(updatedHistory.first.source, 'rollback');
  });

  test('旧版 customMode + roleMarkdown JSON 自动迁移为 customRole', () {
    final migrated = AssistantPersona.fromJson({
      'name': '旧助手',
      'customMode': true,
      'roleMarkdown': '# 身份\n你是专注写作的编辑助手。',
      'skillsMarkdown': '# 写作流程\n先列提纲。',
    });
    expect(migrated.customRole, '# 身份\n你是专注写作的编辑助手。');
    expect(migrated.roleLabel, '自定义定位');
    expect(migrated.activeRole, contains('你是专注写作的编辑助手。'));
    expect(migrated.skillsMarkdown, '# 写作流程\n先列提纲。');
    final json = migrated.toJson();
    expect(json.containsKey('customMode'), isFalse);
    expect(json.containsKey('roleMarkdown'), isFalse);
    expect(json['customRole'], '# 身份\n你是专注写作的编辑助手。');
  });

  test('persona 工具路由兼容旧参数名并映射到 rolePrompt / replyStylePrompt', () {
    final updated = resolveToolCall('persona', {
      'method': 'update',
      'roleMarkdown': '新角色正文',
      'customReplyStyle': '简短直接',
      'skillsMarkdown': '# 流程\n先检查目标。',
    });
    expect(updated.legacyName, 'updateAssistantPersona');
    expect(updated.input['rolePrompt'], '新角色正文');
    expect(updated.input['replyStylePrompt'], '简短直接');
    expect(updated.input['skillsMarkdown'], '# 流程\n先检查目标。');

    final legacyRole = resolveToolCall('persona', {
      'method': 'update',
      'customRole': '旧字段定位',
    });
    expect(legacyRole.input['rolePrompt'], '旧字段定位');
  });

  test('ProactivePlanner 异步加载人格并尊重静默决策，不强行覆盖催促', () async {
    final now = DateTime.utc(2026, 10, 25, 2);
    final db = AppDatabase(executor: NativeDatabase.memory());
    final missions = MissionService(
      DriftMissionRepository(db, clock: () => now),
      clock: () => now,
    );
    final goals = goalServiceForTest(DriftGoalRepository(db));
    final reader = DriftUnifiedReader(db);
    addTearDown(() async {
      await missions.dispose();
      await db.close();
    });

    final creation = missions.prepareCreation(
      title: '阅读第一章',
      scheduledDate: '2026-10-25',
      timeZone: 'Asia/Shanghai',
      timePolicy: TimePolicy.flexible,
      plannedDurationMinutes: 30,
    );
    await missions.createPrepared(creation);

    final seenPrompts = <String>[];
    final planner = ProactivePlanner(
      missions: missions,
      goals: goals,
      unifiedReader: reader,
      clock: () => now,
      loadPersona: () async => const AssistantPersona(
        name: '小舟',
        customRole: '做我的读书搭档，先听我说，不主动催进度。',
      ),
      model: (prompt, {bool json = false}) async {
        seenPrompts.add(prompt);
        return '{"decision":"none","question":"","quickReplies":[]}';
      },
    );
    final item = ProactiveInboxItem(
      id: 'item-1',
      kind: ProactiveInboxKind.recover,
      missionId: creation.mission.id,
      goalId: null,
      analysisVersion: 0,
      dedupeKey: 'k1',
      status: ProactiveInboxStatus.generating,
      question: null,
      quickRepliesJson: null,
      draftPlanJson: null,
      error: null,
      attempts: 1,
      availableAt: 0,
      createdAt: now.millisecondsSinceEpoch,
      updatedAt: now.millisecondsSinceEpoch,
      expiresAt: null,
      consumedAt: null,
    );
    final result = await planner.generate(item);
    expect(result.isNoAction, isTrue);
    expect(seenPrompts.single, contains('先检查角色正文是否明确承担此类主动跟进'));
  });
}

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';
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

  test('自定义 ROLE.md 覆盖预设职责、支持 SKILLS.md 与历史回滚', () async {
    final store = MemoryAssistantSettingsStore();
    const xiaoZhou = AssistantPersona(
      name: '小舟',
      userAddress: '同学',
      customMode: true,
      roleMarkdown: '你是小舟，做我的读书搭档，先听我说，不主动催进度。',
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
        customMode: true,
        roleMarkdown: '做我的读书搭档，先听我说，不主动催进度。',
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

import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/context_tools.dart';
import 'package:mission_book/application/assistant/planning_skills.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/application/memory/assistant_knowledge_service.dart';
import 'package:mission_book/data/repositories/drift_assistant_knowledge_repository.dart';
import 'package:mission_book/domain/entities/assistant_knowledge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late MissionService missions;
  late DriftAssistantKnowledgeRepository repository;
  late AssistantKnowledgeService knowledge;
  late List<AgentTool> tools;
  const original = '我习惯早上跑步。\n每次先热身。';
  const write = {
    'method': 'post',
    'scope': 'personal',
    'title': '跑步时间',
    'content': '早上跑步',
    'origin': 'user_stated',
    'basis': '我习惯早上跑步',
  };
  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(DriftMissionRepository(db));
    repository = DriftAssistantKnowledgeRepository(db);
    knowledge = AssistantKnowledgeService(repository);
    tools = contextTools(
      missions: missions,
      knowledge: knowledge,
      builtinSkills: planningSkills(
        hasContextTools: true,
        hasScheduleTool: true,
      ),
      analyze: (prompt, {imageKey, mime, json = true}) async => '',
      userStatement: () => original,
    );
  });
  tearDown(() async {
    await missions.dispose();
    await repository.close();
    await db.close();
  });
  AgentTool tool(String name) =>
      tools.singleWhere((t) => t.definition.name == name);
  Future<Map<String, dynamic>> invoke(
    String call,
    Map<String, Object?> input, {
    String name = 'memory',
  }) async {
    final result = await tool(name).execute(
      input,
      ToolContext(
        callId: call,
        sessionId: 'session',
        cancellation: CancellationToken(),
      ),
    );
    return jsonDecode(result.text) as Map<String, dynamic>;
  }

  Matcher rejected(String code) =>
      throwsA(isA<ToolRejected>().having((e) => e.code, 'code', code));

  test('任务上下文子处理器已挂载供统一 mission 工具复用', () {
    final extras = missionContextHandlers(
      missions: missions,
      userStatement: () => original,
    );
    expect(
      extras.keys,
      containsAll([
        'reportExecution',
        'correctExecutionTime',
        'startMakeup',
        'getOperation',
      ]),
    );
  });

  for (final basis in <String?>[
    null,
    '',
    '   ',
    '之前说过的原话',
    '我习惯早上跑步。每次先热身。',
    '我习惯晚上跑步',
  ]) {
    test('拒绝非本轮原话 ${basis ?? "缺失"}，不写入用户声明', () async {
      final input = <String, Object?>{...write}..remove('basis');
      if (basis != null) input['basis'] = basis;
      await expectLater(
        invoke('invalid', input),
        rejected('note_basis_invalid'),
      );
      expect(await knowledge.listNotes(), isEmpty);
    });
  }
  test('明确声明保留会话来源，重复执行同一命令不产生新版本', () async {
    final created = await invoke('save', write);
    expect(created['status'], 'created');
    expect(await invoke('save', write), created);
    final note = (await knowledge.listNotes()).single;
    expect(note.origin, NoteOrigin.userStated);
    expect(note.sourceRefs, contains('session:session'));
    expect(note.revision, 1);
    expect(jsonEncode(created), isNot(contains(note.contentMd)));
    final get = await invoke('get', {'method': 'get', 'title': note.title});
    expect(get['note'].toString(), contains(note.contentMd));
  });
  test('AI 观察不能覆盖用户声明', () async {
    await invoke('save', write);
    await expectLater(
      invoke('infer', {...write, 'origin': 'ai_observed', 'content': '晚上跑步'}),
      rejected('authority_protected'),
    );
    expect((await knowledge.listNotes()).single.contentMd, write['content']);
  });
  test('自动学习关闭时拒绝观察，明确原话依然可写', () async {
    await knowledge.saveAutoLearningEnabled(false);
    await expectLater(
      invoke('infer', {...write, 'origin': 'ai_observed'}),
      rejected('learning_disabled'),
    );
    expect((await invoke('save', write))['status'], 'created');
  });
  test('不允许跨目标或省略必需的目标', () async {
    await expectLater(
      invoke('goal', {...write, 'scope': 'goal'}),
      rejected('goal_required'),
    );
    await expectLater(
      resolveKnowledgeGoal({'scope': 'goal', 'goalId': 'b'}, 'a', null),
      rejected('goal_mismatch'),
    );
  });
  test('没有授权快照时不能直接忘记笔记', () async {
    await invoke('save', write);
    await expectLater(
      invoke('forget', {'method': 'delete', 'title': write['title']}),
      rejected('confirmation_required'),
    );
    expect(await knowledge.listNotes(), hasLength(1));
  });
  test('正文预算不足时优先展开本轮点名的笔记，不突破用户声明的优先级', () async {
    for (final title in ['跑步时间', '阅读时间', '写作时间']) {
      await knowledge.writeNote(
        scopeKind: KnowledgeScopeKind.personal,
        title: title,
        contentMd: '上周的记录' * 30,
        origin: NoteOrigin.userManual,
        actor: KnowledgeActor.userManual,
      );
    }
    final last = (await knowledge.listNotes()).last;
    final assembled = await knowledge.assembleContext(
      topic: '按照我的${last.title}来安排今天',
      tokenBudget: 260,
    );
    expect(assembled.injected.single['title'], last.title);
    expect(assembled.unreadNotes, hasLength(2));
  });
  test('关闭私人记忆访问后仍可直接读取内置定时指南', () async {
    await invoke('save', write);
    await knowledge.saveMemoryContextEnabled(false);
    final result = await invoke('get', {'method': 'get', 'fullContent': true});
    expect(result['enabled'], false);
    expect(result.toString(), isNot(contains('早上跑步')));
    expect(tool('skill').definition.description, contains('planning-schedule'));
    final guide = await invoke('guide', {
      'method': 'get',
      'name': 'planning-schedule',
    }, name: 'skill');
    expect(guide.toString(), contains('intervalMinutes'));
    expect(guide.toString(), contains('weekdays'));
  });
}

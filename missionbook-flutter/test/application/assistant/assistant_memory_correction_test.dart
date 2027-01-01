import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/memory/assistant_knowledge_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_assistant_knowledge_repository.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/assistant_knowledge.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

void main() {
  late AppDatabase db;
  late MissionService missions;
  late GoalService goals;
  late DriftAssistantKnowledgeRepository repository;
  late AssistantKnowledgeService knowledge;
  late AssistantController assistant;
  late ScriptedModel model;
  const title = '锻炼偏好';
  const updated = '以后改到早上跑步';
  const correction = <String, Object?>{
    'method': 'update',
    'title': title,
    'scope': 'personal',
    'content': updated,
    'basis': updated,
    'origin': 'user_stated',
    'expectedRevision': 1,
  };

  Future<void> manual(String text) async {
    await knowledge.writeNote(
      scopeKind: KnowledgeScopeKind.personal,
      title: title,
      contentMd: text,
      origin: NoteOrigin.userManual,
      actor: KnowledgeActor.userManual,
    );
  }

  setUp(() async {
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(DriftMissionRepository(db));
    goals = goalServiceForTest(DriftGoalRepository(db));
    repository = DriftAssistantKnowledgeRepository(db);
    knowledge = AssistantKnowledgeService(repository);
    await manual('晚间跑步');
  });
  tearDown(() async {
    await assistant.close();
    await repository.close();
    await missions.dispose();
    await goals.dispose();
    await db.close();
  });

  Future<void> open(List<ModelResponse Function(ModelRequest)> replies) async {
    model = ScriptedModel(replies);
    assistant = AssistantController(
      sessionStore: DriftSessionStore(db),
      unifiedReader: DriftUnifiedReader(db),
      missions: missions,
      goals: goals,
      knowledge: knowledge,
      settingsStore: MemoryAssistantSettingsStore()
        ..permissionMode = AssistantPermissionMode.full,
      modelOverrides: {'deepseek-chat': model, 'deepseek': model},
    );
    await assistant.initialize();
  }

  ToolResultMessage lastResult() =>
      assistant.transcript.whereType<ToolResultMessage>().last;
  String lastContext() => model.requests.last.messages
      .whereType<ContextMessage>()
      .map((m) => m.text)
      .join('\n');

  test('跨轮读取和更正后，新会话首轮自动使用最新版本', () async {
    await open([
      (_) => toolResponse('read', 'memory', {'method': 'get', 'title': title}),
      (_) => textResponse('查到了'),
      (_) => toolResponse('edit', 'memory', correction),
      (_) => textResponse('已更新'),
      (_) => textResponse('了解'),
    ]);
    await assistant.send('我习惯什么时候跑步');
    expect(lastResult().text, contains('晚间跑步'));
    await assistant.send(updated);
    expect(lastResult().isError, isFalse);
    final note = (await knowledge.listNotes()).single;
    expect(note.revision, 2);
    expect(note.origin, NoteOrigin.userStated);
    expect(note.contentMd, updated);
    await assistant.startNewSession();
    await assistant.send('接着安排吧');
    expect(lastContext(), contains(updated));
    expect(lastContext(), isNot(contains('晚间跑步')));
  });

  test('读取后被其他入口修改时拒绝旧版本，保留手动更改', () async {
    await open([
      (_) => textResponse('了解'),
      (_) => toolResponse('edit', 'memory', correction),
      (_) => textResponse('请核对'),
    ]);
    await assistant.send('此前的偏好');
    await manual('午间跑步');
    await assistant.send(updated);
    expect(lastResult().errorCode, 'revision_conflict');
    expect((await knowledge.listNotes()).single.contentMd, '午间跑步');
  });

  test('不能以历史用户消息冒充本轮明确更正', () async {
    await open([
      (_) => textResponse('收到'),
      (_) => toolResponse('edit', 'memory', correction),
      (_) => textResponse('没有改动'),
    ]);
    await assistant.send(updated);
    await assistant.send('我们刚才说了什么');
    expect(lastResult().errorCode, 'note_basis_invalid');
    expect((await knowledge.listNotes()).single.revision, 1);
  });

  test('版本更新不能隐式新建不存在的笔记', () async {
    await open([
      (_) => toolResponse('edit', 'memory', {...correction, 'title': '其他时间'}),
      (_) => textResponse('没有改动'),
    ]);
    await assistant.send(updated);
    expect(lastResult().errorCode, 'revision_conflict');
    expect(await knowledge.listNotes(), hasLength(1));
  });

  test('目标标题不一致时拒绝遗忘，按当前标题清除后不再注入', () async {
    await open([
      (_) => toolResponse('wrong', 'memory', {
        'method': 'delete',
        'title': '其他偏好',
      }),
      (_) => textResponse('没有改动'),
      (_) => toolResponse('forget', 'memory', {
        'method': 'delete',
        'scope': 'personal',
        'title': title,
      }),
      (_) => textResponse('处理完成'),
      (_) => textResponse('没有新的偏好'),
    ]);
    await assistant.send('忘掉其他偏好');
    expect(lastResult().isError, isTrue);
    expect(await knowledge.listNotes(), hasLength(1));
    await assistant.send('忘记锻炼偏好');
    expect(lastResult().isError, isFalse);
    expect(await knowledge.listNotes(), isEmpty);
    await assistant.send('接着聊');
    expect(lastContext(), isNot(contains('晚间跑步')));
    expect(assistant.lastMemoryInjection, isEmpty);
  });
}

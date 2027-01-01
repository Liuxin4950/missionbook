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
import 'package:mission_book/application/memory/assistant_knowledge_service.dart';
import 'package:mission_book/data/repositories/drift_assistant_knowledge_repository.dart';
import 'package:mission_book/domain/entities/assistant_knowledge.dart';
import 'package:mission_book/domain/repositories/assistant_knowledge_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

class _PausedMemoryStore extends DriftSessionStore {
  _PausedMemoryStore(super.database);
  final entered = Completer<void>();
  final release = Completer<void>();
  bool fail = false;

  @override
  Future<SessionHandle> create(
    String id, {
    List<SessionRecord> initialRecords = const [],
  }) async => _PausedMemoryHandle(
    await super.create(id, initialRecords: initialRecords),
    this,
  );
}

class _PausedMemoryHandle implements SessionHandle {
  _PausedMemoryHandle(this.inner, this.store);
  final SessionHandle inner;
  final _PausedMemoryStore store;
  @override
  String get id => inner.id;
  @override
  int get recordCount => inner.recordCount;
  @override
  bool get readOnly => inner.readOnly;
  @override
  Future<List<SessionRecord>> readRecords({int start = 0, int? limit}) =>
      inner.readRecords(start: start, limit: limit);
  @override
  Future<void> close() => inner.close();
  @override
  Future<SessionRecord> append(String type, Map<String, Object?> data) async {
    if (type == 'context_message_replaced' &&
        data['source'] == 'mission_book_memory') {
      store.entered.complete();
      await store.release.future;
      if (store.fail) throw StateError('模拟记忆上下文写入失败');
    }
    return inner.append(type, data);
  }
}

class _Knowledge extends DriftAssistantKnowledgeRepository {
  _Knowledge(super.db);
  bool unreadable = false;

  @override
  Future<KnowledgeContextSnapshot> contextSnapshot() {
    if (unreadable) throw StateError('模拟笔记读取失败');
    return super.contextSnapshot();
  }
}

void main() {
  late AppDatabase db;
  late MissionService missions;
  late GoalService goals;
  late _PausedMemoryStore store;
  late _Knowledge repository;
  late AssistantKnowledgeService knowledge;
  late String noteId;
  late ScriptedModel model;
  late AssistantController controller;
  setUp(() async {
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(DriftMissionRepository(db));
    goals = goalServiceForTest(DriftGoalRepository(db));
    store = _PausedMemoryStore(db);
    repository = _Knowledge(db);
    knowledge = AssistantKnowledgeService(repository);
    noteId = (await knowledge.writeNote(
      scopeKind: KnowledgeScopeKind.personal,
      title: '学习时间',
      contentMd: '喜欢上午学习',
      origin: NoteOrigin.userManual,
      actor: KnowledgeActor.userManual,
    )).noteId;
    model = ScriptedModel([(_) => textResponse('已回答')]);
    controller = AssistantController(
      sessionStore: store,
      settingsStore: MemoryAssistantSettingsStore(),
      missions: missions,
      goals: goals,
      knowledge: knowledge,
      unifiedReader: DriftUnifiedReader(db),
      modelOverrides: {'deepseek-chat': model, 'deepseek': model},
    );
    await controller.initialize();
  });
  tearDown(() async {
    if (!store.release.isCompleted) store.release.complete();
    await controller.close();
    await repository.close();
    await missions.dispose();
    await goals.dispose();
    await db.close();
  });

  test('replaceContext失败不显示已注入，也不调用模型', () async {
    store.fail = true;
    final send = controller.send('开始讨论');
    await store.entered.future;
    expect(controller.lastMemoryInjection, isEmpty);
    store.release.complete();
    expect(await send, isNull);
    await controller.close();
    expect(model.requests, isEmpty);
    expect(controller.lastMemoryInjection, isEmpty);
  });

  test('replaceContext期间取消，成功写入后仍不记录注入', () async {
    final send = controller.send('开始讨论');
    await store.entered.future;
    controller.stop();
    store.release.complete();
    expect(await send, isNull);
    await controller.close();
    expect(model.requests, isEmpty);
    expect(controller.lastMemoryInjection, isEmpty);
  });

  String requestContext() => model.requests.single.messages
      .whereType<ContextMessage>()
      .map((m) => m.text)
      .join('\n');

  test('首轮先完成持久化再注入笔记、记忆及学习开关', () async {
    await knowledge.saveAutoLearningEnabled(false);
    final send = controller.send('开始讨论');
    await store.entered.future;
    expect(controller.lastMemoryInjection, isEmpty);
    expect(model.requests, isEmpty);
    store.release.complete();
    expect(await send, isNotNull);
    expect(controller.lastMemoryInjection.single['id'], noteId);
    expect(requestContext(), contains('喜欢上午学习'));
    expect(requestContext(), contains('记忆读取已开启'));
    expect(requestContext(), contains('自动学习已关闭'));
    expect(requestContext(), isNot(contains('planningSchedule')));
  });

  test('关闭读取不注入笔记，明确告知开关状态', () async {
    await knowledge.saveMemoryContextEnabled(false);
    store.release.complete();
    await controller.send('还记得我吗');
    expect(controller.lastMemoryInjection, isEmpty);
    expect(requestContext(), contains('已关闭记忆读取'));
    expect(requestContext(), isNot(contains('喜欢上午学习')));
  });

  test('笔记读取失败时保留告警并允许本轮对话', () async {
    repository.unreadable = true;
    store.release.complete();
    await controller.send('还记得我吗');
    expect(controller.memoryWarning, isNotNull);
    expect(requestContext(), contains('读取失败'));
    expect(requestContext(), isNot(contains('喜欢上午学习')));
    expect(controller.lastMemoryInjection, isEmpty);
  });

  test('没有笔记仍能知道记忆功能开启', () async {
    await knowledge.forgetNote(id: noteId, actor: KnowledgeActor.userManual);
    store.release.complete();
    await controller.send('我的情况');
    expect(requestContext(), contains('没有展开的笔记'));
    expect(controller.memoryWarning, isNull);
  });
}

import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:mission_book/application/assistant/assistant_media.dart';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:mission_book/domain/entities/interaction_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/rules/interaction_rules.dart';
import 'package:mission_book/domain/repositories/repositories.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_memory_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

class PausedSettingsStore extends MemoryAssistantSettingsStore {
  Completer<void>? loadGate;

  @override
  Future<AssistantSettings> load() async {
    await loadGate?.future;
    return super.load();
  }
}

class CommittedThenFailSettingsStore extends MemoryAssistantSettingsStore {
  @override
  Future<void> saveCatalog(ProviderCatalog value) async {
    await super.saveCatalog(value);
    throw StateError('模拟目录已落盘但平台返回异常');
  }
}

class TwoPhaseModel implements AgentModel {
  int calls = 0;
  final gate = Completer<ModelResponse>();

  @override
  Future<ModelResponse> complete(
    ModelRequest request,
    CancellationToken cancellation,
  ) {
    calls++;
    if (calls == 1) return Future.value(textResponse('第一轮完成'));
    return gate.future;
  }
}

class BackgroundModel implements AgentModel {
  final first = Completer<ModelResponse>();
  int calls = 0;
  @override
  Future<ModelResponse> complete(
    ModelRequest request,
    CancellationToken cancellation,
  ) {
    calls++;
    return calls == 1 ? first.future : Future.value(textResponse('继续完成了本轮'));
  }
}

/// 记忆读取可切换失败：仅包裹真实仓储的查询入口，其余行为保持生产实现。
class SwitchableMemoryRepository extends DriftMemoryRepository {
  SwitchableMemoryRepository(super.db, {super.clock});
  bool failing = false;

  @override
  Future<Map<String, Object?>> queryMemory({
    String? goalId,
    String? search,
    int offset = 0,
    int limit = 20,
    bool includeSourceText = true,
    bool includeExpired = false,
    String? layer,
    String? certainty,
    int? candidateLimit,
  }) {
    if (failing) throw StateError('记忆读取失败');
    return super.queryMemory(
      goalId: goalId,
      search: search,
      offset: offset,
      limit: limit,
      includeSourceText: includeSourceText,
      includeExpired: includeExpired,
      layer: layer,
      certainty: certainty,
      candidateLimit: candidateLimit,
    );
  }
}

class PausedDeleteStore extends DriftSessionStore {
  PausedDeleteStore(super.database);
  final entered = Completer<void>();
  final release = Completer<void>();
  @override
  Future<void> delete(String id) async {
    entered.complete();
    await release.future;
    await super.delete(id);
  }
}

/// 模拟会话列表刷新失败/尚未包含当前会话：只从返回列表里隐藏指定会话。
class HidingConversationListStore extends DriftSessionStore {
  HidingConversationListStore(super.database);
  String? hiddenId;

  @override
  Future<List<AssistantConversationSummary>> listConversations() async {
    final rows = await super.listConversations();
    return hiddenId == null
        ? rows
        : rows.where((row) => row.id != hiddenId).toList();
  }
}

void main() {
  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  late MemoryAssistantSettingsStore settings;
  AssistantController? controller;
  final now = DateTime.utc(2026, 10, 29, 4);

  setUp(() {
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(database),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(database));
    settings = MemoryAssistantSettingsStore();
  });

  tearDown(() async {
    await controller?.close();
    await missions.dispose();
    await goals.dispose();
    await database.close();
  });

  AssistantController makeController(
    AgentModel model, {
    Duration resumeGrace = const Duration(seconds: 20),
    DriftSessionStore? sessionStore,
    MemoryRepository? memory,
    Map<String, AgentModel> modelOverrides = const {},
  }) {
    final result = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: sessionStore ?? DriftSessionStore(database),
      settingsStore: settings,
      missions: missions,
      goals: goals,
      memory: memory,
      modelOverrides: {
        'deepseek-chat': model,
        'deepseek': model,
        ...modelOverrides,
      },
      resumeGrace: resumeGrace,
      clock: () => now,
    );
    controller = result;
    return result;
  }

  test('新调用编号不会重复写入，重开续跑保留已提交结果，新消息可再执行', () async {
    settings.permissionMode = AssistantPermissionMode.full;
    const input = {
      'method': 'post',
      'title': '防循环测试任务',
      'scheduledDate': '2026-10-29',
      'plannedMinutes': 30,
    };
    final assistant = makeController(
      ScriptedModel([
        (_) => toolResponse('first-write', 'mission', input),
        (_) => toolResponse('duplicate-write', 'mission', input),
      ]),
    );
    await assistant.initialize();
    final first = await assistant.send('创建一次任务');
    expect(first?.failure?.code, ToolProgressPolicy.pauseCode);
    expect(assistant.canContinueInterrupted, isTrue);
    expect(await missions.reader.findAllDetails(), hasLength(1));
    final sessionId = assistant.currentSessionId!;
    await assistant.close();

    final reopened = makeController(
      ScriptedModel([
        (_) => toolResponse('duplicate-after-reopen', 'mission', input),
        (_) => textResponse('已保留第一次写入'),
        (_) => toolResponse('new-turn-write', 'mission', input),
        (_) => textResponse('按新指令再次创建'),
      ]),
    );
    await reopened.initialize();
    await reopened.openConversation(sessionId);
    expect(reopened.errorMessage, ToolProgressPolicy.pauseMessage);
    await reopened.continueInterrupted();
    expect(reopened.errorMessage, ToolProgressPolicy.pauseMessage);
    expect(await missions.reader.findAllDetails(), hasLength(1));
    await reopened.continueInterrupted();
    expect(reopened.errorMessage, isNull);

    final second = await reopened.send('再创建一个同名任务');
    expect(second?.answer, '按新指令再次创建');
    expect(await missions.reader.findAllDetails(), hasLength(2));
  });

  Future<void> createMission(String title) => createMissionForTest(
    missions,
    title: title,
    scheduledDate: '2026-10-29',
    timeZone: 'Asia/Shanghai',
    plannedDurationMinutes: 30,
  );

  Future<void> waitFor(bool Function() condition) async {
    for (var attempt = 0; attempt < 200; attempt++) {
      if (condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    throw StateError('等待助手状态超时');
  }

  TestWidgetsFlutterBinding.ensureInitialized();
  test('规划 loop 发现技能后按需读取，正文只进入对应工具结果', () async {
    final model = ScriptedModel([
      (request) {
        expect(request.tools.map((t) => t.name), contains('skill'));
        expect(request.systemPrompt, isNot(contains('SKIP 或 UPDATE')));
        return toolResponse('skills-1', 'skill', {'method': 'get'});
      },
      (request) {
        expect(request.messages.last.text, contains('planning'));
        expect(request.messages.last.text, isNot(contains('SKIP 或 UPDATE')));
        return toolResponse('skills-2', 'skill', {
          'method': 'get',
          'name': 'planning',
        });
      },
      (request) {
        expect(request.messages.last.text, contains('SKIP 或 UPDATE'));
        return textResponse('已读取');
      },
    ]);
    final ai = makeController(model);
    await ai.initialize();
    await ai.send('查看排期技能');
    expect(model.requests, hasLength(3));
    expect(ai.transcript.last.text, '已读取');
  });

  test('规划会话切换模型和思考档位不改变开发模式读取的共享默认', () async {
    final planning = makeController(ScriptedModel([(_) => textResponse('回答')]));
    await planning.initialize();
    await planning.setDefaultModels(main: 'deepseek-chat');
    await planning.send('创建规划会话');
    // 开发模式读取的是整份目录里的共享选择；会话内切换不能改写它。
    final before = jsonEncode(planning.providerCatalog.selection.toJson());
    await planning.selectSessionModel('deepseek');
    await planning.setReasoningEffort(ReasoningEffort.high);
    final after = planning.providerCatalog.selection;
    expect(planning.modelProfileId, 'deepseek');
    expect(planning.reasoningEffort, ReasoningEffort.high);
    expect(after.defaultProfileId, 'deepseek-chat');
    expect(jsonEncode(after.toJson()), before);
  });

  test('记忆每轮只注入最新一份，读取失败不阻断发送', () async {
    final memory = SwitchableMemoryRepository(database, clock: () => now);
    await memory.saveMemory({
      'id': 'memory',
      'content': '喜欢上午学习',
      'layer': 'identity',
      'certainty': 'stated',
      'topic': '学习时间',
      'sourceKind': 'user',
    });
    final model = ScriptedModel([
      (_) => textResponse('第一答'),
      (_) => textResponse('第二答'),
      (_) => textResponse('第三答'),
      (_) => textResponse('第四答'),
    ]);
    final ai = makeController(model, memory: memory);
    await ai.initialize();
    List<ContextMessage> blocks(ModelRequest request) => request.messages
        .whereType<ContextMessage>()
        .where((message) => message.source == 'mission_book_memory')
        .toList();
    await ai.send('第一问');
    expect(blocks(model.requests.last), hasLength(1));
    expect(blocks(model.requests.last).single.text, contains('喜欢上午学习'));
    await ai.send('第二问');
    expect(blocks(model.requests.last), hasLength(1));
    memory.failing = true;
    await ai.send('第三问');
    expect(ai.errorMessage, isNull);
    expect(blocks(model.requests.last), isEmpty);
    expect(model.requests, hasLength(3));
    expect(ai.memoryWarning, isNotNull);
    memory.failing = false;
    await ai.send('恢复后的问题');
    expect(ai.memoryWarning, isNull);
    expect(blocks(model.requests.last), hasLength(1));
  });

  test('新会话请求最多三个摘要，失败单独跳过，关闭后不再注入', () async {
    settings.recentConversationSummaries = false;
    settings.catalog = settings.catalog.copyWith(
      selection: const ModelSelection(
        defaultProfileId: 'deepseek-chat',
        summaryProfileId: 'deepseek',
      ),
    );
    final main = ScriptedModel([
      for (var i = 0; i < 6; i++) (_) => textResponse('回答 $i'),
    ]);
    final summary = ScriptedModel([
      (_) => textResponse('保留 A'),
      (_) => throw const ModelException('test_failure', '摘要失败'),
      (_) => textResponse('保留 B'),
    ]);
    var tick = 0;
    final ai = makeController(
      main,
      sessionStore: DriftSessionStore(
        database,
        clock: () => now.add(Duration(milliseconds: tick++)),
      ),
      modelOverrides: {'deepseek': summary},
    );
    await ai.initialize();
    for (var i = 0; i < 4; i++) {
      await ai.startNewSession();
      final content = [TextBlock(text: '议题编号 $i')];
      if (i == 3) {
        content.add(
          TextBlock(text: '${AssistantAttachment.textPrefix}不要进入摘要的文件正文'),
        );
      }
      await ai.sendMessage(UserMessage.withContent(content: content));
    }
    await ai.setRecentConversationSummaries(true);
    await ai.startNewSession();
    expect((await ai.send('你好'))?.answer, '回答 4');
    expect(main.requests.last.tools, isEmpty);
    expect(summary.requests, hasLength(3));
    final joined = summary.requests
        .expand((r) => r.messages)
        .map((m) => m.text)
        .join();
    expect(
      joined,
      allOf(contains('议题编号 1'), contains('议题编号 2'), contains('议题编号 3')),
    );
    expect(joined, isNot(anyOf(contains('议题编号 0'), contains('文件正文'))));
    Iterable<ContextMessage> briefs() => main.requests.last.messages
        .whereType<ContextMessage>()
        .where((m) => m.source.startsWith('mission_book_recent:'));
    expect(briefs(), hasLength(2));
    await ai.setRecentConversationSummaries(false);
    expect((await ai.send('继续'))?.answer, '回答 5');
    expect(briefs(), isEmpty);
    expect(summary.requests, hasLength(3));
  });

  test('目录草稿独立，分支继承移动后的目录，重开与普通入口保持归属', () async {
    final model = ScriptedModel([
      for (var i = 0; i < 3; i++) (_) => textResponse('回答'),
    ]);
    final ai = makeController(model);
    await ai.initialize();
    await ai.send('普通全局');
    final global = ai.currentSessionId!;
    await createMission('入口任务');
    final missionId =
        (await missions.reader.findAllDetails()).single.mission.id;
    await ai.openMissionReference(missionId);
    await ai.send('普通任务');
    final ordinary = ai.currentSessionId!;
    await ai.startNewSession(clearReference: false, folderName: ' 工作 ');
    final draft = ai.draftKey;
    ai.draft = '任务草稿';
    await ai.startNewSession(clearReference: false, folderName: '个人');
    expect(ai.draft, isEmpty);
    await ai.startNewSession(folderName: '工作');
    expect(ai.draft, isEmpty);
    expect(ai.conversations, hasLength(2));
    await ai.openMissionReference(missionId);
    expect(ai.currentSessionId, ordinary);
    await ai.startNewSession(clearReference: false, folderName: '工作');
    expect(ai.draftKey, draft);
    expect(ai.draft, '任务草稿');
    await ai.send('任务归档');
    final original = ai.currentSessionId!;
    await ai.moveConversationToFolder(original, ' 项目 ');
    expect(ai.currentSessionId, original);
    expect(ai.currentFolderName, '项目');
    await ai.branchFromMessage(ai.transcript.last.id);
    final branch = ai.currentSessionId!;
    expect(
      ai.conversations
          .where((item) => item.folderName == '项目')
          .map((item) => item.id),
      unorderedEquals([original, branch]),
    );
    await ai.close();
    final reopened = makeController(model);
    await reopened.initialize();
    await reopened.openConversation(branch);
    expect(reopened.currentFolderName, '项目');
    expect(reopened.reference?.id, missionId);
    await reopened.openMissionReference(missionId);
    expect(reopened.currentSessionId, ordinary);
    await reopened.moveConversationToFolder(branch, null);
    expect(
      reopened.conversations
          .singleWhere((item) => item.id == branch)
          .folderName,
      isNull,
    );
    await reopened.openConversation(original);
    await reopened.openGlobalConversation();
    expect(reopened.currentSessionId, global);
    expect(reopened.currentFolderName, isNull);
  });

  test('模型只接续同目录同引用摘要，移动来源或接收会话后清除旧摘要', () async {
    settings.catalog = settings.catalog.copyWith(
      selection: const ModelSelection(
        defaultProfileId: 'deepseek-chat',
        summaryProfileId: 'deepseek',
      ),
    );
    final main = ScriptedModel([
      for (var i = 0; i < 7; i++) (_) => textResponse('主回答'),
    ]);
    final summary = ScriptedModel([
      (_) => textResponse('摘要一'),
      (_) => textResponse('摘要二'),
    ]);
    final ai = makeController(main, modelOverrides: {'deepseek': summary});
    await ai.initialize();
    await createMission('同目录其他引用');
    await ai.openMissionReference(
      (await missions.reader.findAllDetails()).single.mission.id,
    );
    await ai.startNewSession(folderName: '项目', clearReference: false);
    await ai.send('同目录的任务内容');
    await ai.startNewSession();
    await ai.send('未分组内容');
    await ai.startNewSession(folderName: '项目');
    await ai.send('项目来源一');
    final first = ai.currentSessionId!;
    await ai.startNewSession(folderName: '项目');
    await ai.send('项目来源二');
    final second = ai.currentSessionId!;
    await ai.setRecentConversationSummaries(true);
    await ai.startNewSession(folderName: '项目');
    expect((await ai.send('接续'))?.answer, '主回答');
    Set<String> injected() => main.requests.last.messages
        .whereType<ContextMessage>()
        .map((m) => m.source)
        .where((s) => s.startsWith('mission_book_recent:'))
        .toSet();
    expect(summary.requests, hasLength(2));
    expect(injected(), {
      'mission_book_recent:$first',
      'mission_book_recent:$second',
    });
    await ai.moveConversationToFolder(first, '其他');
    expect((await ai.send('继续'))?.answer, '主回答');
    expect(injected(), {'mission_book_recent:$second'});
    await ai.moveConversationToFolder(ai.currentSessionId!, null);
    expect((await ai.send('再继续'))?.answer, '主回答');
    expect(injected(), isEmpty);
    expect(summary.requests, hasLength(2));
  });

  test('任务会话首轮直接收到有界步骤，不继承全局聊天', () async {
    await createMissionForTest(
      missions,
      title: '练习接口',
      scheduledDate: '2026-10-29',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
      steps: ['先安装 requests', '再发送 GET'],
    );
    final id = (await missions.reader.findAllDetails()).single.mission.id;
    final model = ScriptedModel([
      (_) => textResponse('全局'),
      (_) => textResponse('先安装 requests'),
    ]);
    final ai = makeController(model);
    await ai.initialize();
    await ai.send('全局聊天');
    await ai.openMissionReference(id);
    expect((await ai.send('我看不懂'))?.answer, '先安装 requests');
    final request = model.requests.last;
    expect(
      request.messages
          .whereType<ContextMessage>()
          .singleWhere((m) => m.source == 'mission_book_referenced_plan')
          .text,
      contains('先安装 requests'),
    );
    expect(
      request.messages.whereType<ContextMessage>().any(
        (m) => m.source.startsWith('mission_book_recent:'),
      ),
      false,
    );
    expect(model.requests, hasLength(2));
  });

  test('删除模型保护活动选择，保留历史快照，摘要选择回到默认', () async {
    final ai = makeController(ScriptedModel([(_) => textResponse('历史回答')]));
    await ai.initialize();
    await ai.setDefaultModels(main: 'deepseek');
    await ai.send('保留这段历史');
    final id = ai.currentSessionId!;
    final provider = ai.providerCatalog.providerOf('deepseek-anthropic');
    Future<ProviderSaveReceipt> remove() => ai.saveProvider(
      provider: provider,
      models: const [],
      baseline: ai.providerCatalog,
    );
    await expectLater(remove(), throwsStateError);
    await ai.setDefaultModels(main: 'deepseek-chat', summary: 'deepseek');
    await expectLater(remove(), throwsStateError);
    await ai.startNewSession();
    await remove();
    expect(ai.providerCatalog.modelOfProfile('deepseek'), isNull);
    expect(ai.providerCatalog.selection.summaryProfileId, isNull);
    await ai.openConversation(id);
    expect(ai.transcript.whereType<AssistantMessage>().single.text, '历史回答');
    expect(ai.modelProfileId, 'deepseek');
    expect(await ai.send('继续'), isNull);
    await ai.selectSessionModel('deepseek-chat');
    expect(ai.modelProfileId, 'deepseek-chat');
  });

  test('删除整项服务，最后一个也可删除，保留历史及尚共用的 Key', () async {
    final model = ScriptedModel([(_) => textResponse('历史回答')]);
    final ai = makeController(model);
    await ai.initialize();
    await ai.setDefaultModels(main: 'deepseek-chat', summary: 'deepseek-chat');
    await ai.send('创建历史');
    final id = ai.currentSessionId;

    await ai.deleteProvider('deepseek-api');
    expect(ai.defaultProfileId, isNull);
    expect(ai.providerCatalog.selection.summaryProfileId, isNull);
    expect(ai.providerCatalog.modelOfProfile('deepseek-chat'), isNull);
    expect(
      await settings.resolveCredential('DEEPSEEK_API_KEY'),
      'test-credential',
    );
    expect(ai.currentSessionId, id);
    expect(ai.transcript.whereType<AssistantMessage>().single.text, '历史回答');
    expect(await ai.send('不能继续调用已删除的服务'), isNull);

    await ai.deleteProvider('deepseek-anthropic');
    expect(ai.providerCatalog.providers, isEmpty);
    expect(ai.currentSessionId, id);
    expect(await settings.resolveCredential('DEEPSEEK_API_KEY'), isNull);
    await ai.startNewSession();
    expect(ai.hasCredential, isFalse);
    expect(ai.modelDisplayName, '未选择模型');
    expect(await ai.send('尚未选择模型'), isNull);
    expect(model.requests, hasLength(1));
  });

  test('删除整项服务保存失败不清凭据', () async {
    final ai = makeController(ScriptedModel([]));
    await ai.initialize();
    await ai.deleteProvider('deepseek-anthropic');
    settings.failNextCatalogSave = true;
    await expectLater(ai.deleteProvider('deepseek-api'), throwsStateError);
    expect(
      ai.providerCatalog.providerOf('deepseek-api').providerId,
      'deepseek-api',
    );
    expect(
      await settings.resolveCredential('DEEPSEEK_API_KEY'),
      'test-credential',
    );
  });

  test('直接采用记忆的旧回答在遗忘后不回流，原始对话仍可查看', () async {
    final memory = DriftMemoryRepository(database);
    await memory.saveMemory({
      'id': 'private',
      'content': '我的验收标记是赤杉6814',
      'topic': '验收标记',
      'layer': 'semantic',
      'certainty': 'stated',
      'sourceKind': 'user',
    });
    final model = ScriptedModel([
      (_) => textResponse('你的标记是赤杉6814'),
      (_) => textResponse('不知道'),
    ]);
    final ai = makeController(model, memory: memory);
    await ai.initialize();
    await ai.send('我的验收标记是什么');
    await memory.forgetMemory('private');
    await ai.send('现在还知道我的标记吗');
    expect(
      model.requests.last.messages.map((m) => m.text).join(),
      isNot(contains('赤杉6814')),
    );
    expect(ai.transcript.map((m) => m.text).join(), contains('赤杉6814'));
    expect(ai.errorMessage, isNull);
  });

  test('并发打开同一会话和切换全局入口不会重复持有运行时会话', () async {
    final ai = makeController(ScriptedModel([(_) => textResponse('已回答')]));
    await ai.initialize();
    await ai.send('建立全局历史');
    final global = ai.currentSessionId!;
    await ai.startNewSession();
    await Future.wait([
      ai.openConversation(global),
      ai.openConversation(global),
    ]);
    expect(ai.currentSessionId, global);
    expect(ai.transcript.whereType<UserMessage>().length, 1);
    expect(ai.isBusy, false);
    await ai.startNewSession();
    await Future.wait([
      ai.openConversation(global),
      ai.openGlobalConversation(),
    ]);
    expect(ai.currentSessionId, global);
  });

  test('外部截图通知当前聊天并在达到数量上限时保留原草稿', () async {
    final ai = makeController(ScriptedModel([]));
    await ai.initialize();
    final image = AssistantAttachment.fromBytes(
      'screen.png',
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
      ),
    );
    var changes = 0;
    ai.draftChanges.addListener(() => changes++);
    for (var i = 0; i < AssistantAttachment.maxCount; i++) {
      ai.addAttachments([image]);
      // 每张外部截图都进入当前草稿，不会被后来的截图挤掉。
      expect(ai.attachmentsFor(ai.draftKey), hasLength(i + 1));
    }
    expect(() => ai.addAttachments([image]), throwsFormatException);
    expect(ai.attachmentsFor(ai.draftKey).length, AssistantAttachment.maxCount);
    await Future<void>.delayed(Duration.zero);
    expect(changes, greaterThan(0));
    expect(ai.currentSessionId, isNull);
  });

  test('后台超过写租约仍可发送，回前台不需要重启应用', () async {
    var leaseClock = now;
    final model = ScriptedModel([
      (_) => textResponse('正常回答'),
      (_) => textResponse('正常回答'),
    ]);
    final assistant = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: DriftSessionStore(database, clock: () => leaseClock),
      settingsStore: settings,
      missions: missions,
      goals: goals,
      modelOverrides: {'deepseek-chat': model, 'deepseek': model},
      clock: () => now,
    );
    controller = assistant;
    await assistant.initialize();
    await assistant.saveProvider(
      provider: assistant.providerCatalog.providerOf('deepseek-api'),
      models: assistant.providerCatalog.modelsOfProvider('deepseek-api'),
      baseline: assistant.providerCatalog,
      credential: 'test-key',
    );
    await assistant.send('第一条');
    final sessionId = assistant.currentSessionId;
    assistant.setForeground(false);
    leaseClock = leaseClock.add(const Duration(minutes: 10));
    assistant.setForeground(true);
    await assistant.send('回到前台继续');
    expect(assistant.currentSessionId, sessionId);
    expect(assistant.errorMessage, isNull);
    expect(assistant.transcript.whereType<UserMessage>().length, 2);
  });

  test('切后台不主动停止健康请求，回前台正常收到结果并可继续发送', () async {
    final model = BackgroundModel();
    final ai = makeController(model);
    await ai.initialize();
    final sending = ai.send('继续处理');
    await waitFor(() => model.calls == 1);
    ai.setForeground(false);
    expect(ai.isRunning, isTrue);
    model.first.complete(textResponse('后台请求完成'));
    await sending;
    ai.setForeground(true);
    expect(ai.isBusy, isFalse);
    await ai.send('下一条');
    expect(model.calls, 2);
  });

  test('回前台连接无进展时结束旧等待，继续同一轮不重复用户消息', () async {
    final model = BackgroundModel();
    final ai = makeController(
      model,
      resumeGrace: const Duration(milliseconds: 20),
    );
    await ai.initialize();
    final sending = ai.send('处理这项请求');
    await waitFor(() => model.calls == 1);
    ai.setForeground(false);
    ai.setForeground(true);
    await sending.timeout(const Duration(seconds: 2));
    expect(ai.isBusy, isFalse);
    expect(ai.canContinueInterrupted, isTrue);
    await ai.continueInterrupted();
    expect(ai.transcript.whereType<UserMessage>(), hasLength(1));
    expect(ai.transcript.whereType<AssistantMessage>().last.text, '继续完成了本轮');
    expect(ai.isBusy, isFalse);
  });

  test('输出预算截断展示提示并支持继续本轮', () async {
    final model = ScriptedModel([
      (_) => ModelResponse(
        message: AssistantMessage(
          provider: 'test',
          model: 'scripted',
          content: const [ThinkingBlock(text: '长时间思考')],
        ),
        stopReason: ModelStopReason.maxTokens,
      ),
      (_) => textResponse('继续完成'),
    ]);
    final ai = makeController(model);
    await ai.initialize();

    final first = await ai.send('制定复习计划');
    expect(first?.reason, AgentStopReason.maxTokens);
    expect(ai.errorMessage, contains('单次回复预算'));
    expect(ai.canContinueInterrupted, isTrue);

    await ai.continueInterrupted();
    expect(ai.errorMessage, isNull);
    expect(ai.canContinueInterrupted, isFalse);
    expect(ai.transcript.whereType<UserMessage>(), hasLength(1));
    expect(ai.transcript.whereType<AssistantMessage>().last.text, '继续完成');
  });

  test('交互选项只发送一次类型化回答，保留草稿并在重开会话后恢复', () async {
    const interaction = '''```missionbook-interaction
{"kind":"single_choice","question":"先处理哪一项？","options":[{"label":"只安排见面会"},{"label":"建立简历目标"}]}
```''';
    final model = ScriptedModel([
      (_) => textResponse('我建议先明确你要推进的部分。\n$interaction'),
      (_) => textResponse('好的，我先只安排见面会。'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.send('帮我安排相关计划');
    final message = assistant.transcript.whereType<AssistantMessage>().single;
    final view = assistant.interactionsFor(message).single;
    expect(view.state, InteractionState.open);
    expect(view.request.options.map((option) => option.label), [
      '只安排见面会',
      '建立简历目标',
    ]);
    expect(assistant.displayTextFor(message), '我建议先明确你要推进的部分。');

    assistant.draft = '用户尚未发送的草稿';
    final result = await assistant.submitInteractionOption(
      view.request,
      optionIds: const ['opt-1'],
    );

    expect(result.status, InteractionResultStatus.answered);
    expect(assistant.draft, '用户尚未发送的草稿');
    expect(assistant.transcript.whereType<UserMessage>(), hasLength(2));
    final answer = assistant.transcript.whereType<UserMessage>().last;
    expect(parseInteractionAnswer(answer.text)?.optionIds, ['opt-1']);
    expect(
      assistant.transcript.whereType<AssistantMessage>().last.text,
      '好的，我先只安排见面会。',
    );
    expect(
      assistant.interactionsFor(message).single.state,
      InteractionState.answered,
    );
    expect(model.requests, hasLength(2));

    final sessionId = assistant.currentSessionId!;
    await assistant.close();
    final restored = makeController(ScriptedModel([]));
    await restored.initialize();
    await restored.openConversation(sessionId);
    final restoredMessage = restored.transcript
        .whereType<AssistantMessage>()
        .first;
    final restoredView = restored.interactionsFor(restoredMessage).single;
    expect(restoredView.state, InteractionState.answered);
    expect(restoredView.answer?.optionIds, ['opt-1']);
  });

  test('角色与风格实际进入模型请求，修改后已有会话与重开会话都生效', () async {
    final model = ScriptedModel([
      (_) => textResponse('你好'),
      (_) => textResponse('继续'),
      (_) => textResponse('已恢复'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.send('你好');
    final first = assistant.currentSessionId!;
    final permission = assistant.permissionMode;
    await assistant.savePersona(
      const AssistantPersona(
        name: '小书',
        userAddress: '小刘',
        role: AssistantRole.coach,
        replyStyle: AssistantReplyStyle.explanatory,
        avatar: AssistantAvatar.book,
      ),
    );
    await assistant.send('讲讲事务');
    expect(model.requests.last.systemPrompt, contains('小书'));
    expect(model.requests.last.systemPrompt, contains('用户希望被称为 "小刘"'));
    expect(
      model.requests.last.systemPrompt,
      contains(AssistantRole.coach.instruction),
    );
    expect(
      model.requests.last.systemPrompt,
      contains(AssistantReplyStyle.explanatory.instruction),
    );
    expect(assistant.permissionMode, permission);
    await assistant.startNewSession();
    await assistant.openConversation(first);
    await assistant.send('继续');
    expect(model.requests.last.systemPrompt, contains('小书'));
    expect(model.requests.last.systemPrompt, contains('不能改变工具权限'));
    expect(model.requests.last.systemPrompt, contains('小刘'));
  });

  test('自定义角色和回答风格进入当前及重开会话的模型请求', () async {
    final model = ScriptedModel([
      (_) => textResponse('收到'),
      (_) => textResponse('继续'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    const persona = AssistantPersona(
      customRole: '协助我修改小说，先保留原意再提出修改。',
      customReplyStyle: '每次先列两个要点，再给一个具体例子。',
    );
    await assistant.savePersona(persona);
    await assistant.send('开始');
    final id = assistant.currentSessionId!;
    expect(model.requests.last.systemPrompt, contains(persona.customRole));
    expect(
      model.requests.last.systemPrompt,
      contains(persona.customReplyStyle),
    );
    await assistant.startNewSession();
    await assistant.openConversation(id);
    await assistant.send('继续');
    expect(model.requests.last.systemPrompt, contains(persona.customRole));
    expect(model.requests.last.systemPrompt, contains('不能改变工具权限'));
  });

  test('语音消息独立提交，不消费文字草稿或附件', () async {
    final assistant = makeController(
      ScriptedModel([
        (_) => textResponse('会话已建立'),
        (_) => textResponse('收到语音'),
      ]),
    );
    await assistant.initialize();
    await assistant.send('建立会话');
    final key = assistant.draftKey;
    assistant.saveDraft(key, '未发送的文字');
    assistant.saveAttachments(key, [
      AssistantAttachment.fromBytes(
        'draft.txt',
        Uint8List.fromList(utf8.encode('未发送的附件')),
      ),
    ]);

    await assistant.sendVoiceMessage('  语音内容  ');

    expect(assistant.draftFor(key), '未发送的文字');
    expect(assistant.attachmentsFor(key), hasLength(1));
    final user = assistant.transcript.whereType<UserMessage>().last;
    expect(user.text, '语音内容');
    expect(user.text, isNot(contains('未发送的附件')));
  });

  test('运行中的语音消息遵守排队设置并保留草稿', () async {
    final model = BackgroundModel();
    final assistant = makeController(model);
    await assistant.initialize();
    final sending = assistant.send('正在处理');
    while (model.calls == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final key = assistant.draftKey;
    assistant.saveDraft(key, '保留草稿');
    await assistant.sendVoiceMessage('插入的语音');
    expect(assistant.queuedMessages.single.text, '插入的语音');
    expect(assistant.draftFor(key), '保留草稿');
    model.first.complete(textResponse('第一轮完成'));
    await sending;
  });

  test('运行中的语音消息遵守引导设置', () async {
    final model = BackgroundModel();
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.savePlanningMessageMode(PlanningMessageMode.steer);
    final sending = assistant.send('正在处理');
    while (model.calls == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final key = assistant.draftKey;
    assistant.saveDraft(key, '保留草稿');
    String? forwarded;
    assistant.onForwardSteering = (_, text) => forwarded = text;
    await assistant.sendVoiceMessage('语音引导');
    expect(forwarded, '语音引导');
    expect(assistant.draftFor(key), '保留草稿');
    model.first.complete(textResponse('第一轮完成'));
    await sending;
  });

  test('删除会话回收草稿；打开另一会话不沿用旧错误和迟到保存', () async {
    final model = ScriptedModel([
      (_) => throw StateError('模拟模型失败'),
      (_) => textResponse('第二个会话'),
      (_) => throw StateError('第二次模型失败'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.send('失败输入');
    final failedId = assistant.currentSessionId!;
    expect(assistant.errorMessage, isNotNull);
    assistant.saveDraft(failedId, '失败会话草稿');
    assistant.saveAttachments(failedId, [
      AssistantAttachment.fromBytes(
        'draft.txt',
        Uint8List.fromList(utf8.encode('失败会话附件')),
      ),
    ]);

    await assistant.startNewSession();
    await assistant.send('第二个会话');
    final secondId = assistant.currentSessionId!;
    expect(secondId, isNot(failedId));
    assistant.saveDraft(secondId, '当前会话草稿');
    final failedAgain = await assistant.send('再次失败');
    expect(failedAgain?.failure, isNotNull);
    expect(assistant.errorMessage, isNotNull);

    await assistant.openConversation(failedId);
    expect(assistant.errorMessage, isNull);
    await assistant.deleteConversation(failedId);
    expect(assistant.currentSessionId, secondId);
    expect(assistant.draftFor(failedId), isEmpty);
    expect(assistant.attachmentsFor(failedId), isEmpty);

    assistant.saveDraft(failedId, '旧页面延迟保存的草稿');
    assistant.saveAttachments(failedId, [
      AssistantAttachment.fromBytes(
        'late.txt',
        Uint8List.fromList(utf8.encode('旧页面延迟保存的附件')),
      ),
    ]);
    expect(assistant.draftFor(failedId), isEmpty);
    expect(assistant.attachmentsFor(failedId), isEmpty);
    expect(assistant.draftFor(secondId), '当前会话草稿');
  });

  test('真实日期查询经工具返回，快捷查询不依赖模型', () async {
    await createMission('阅读第一章');
    final model = ScriptedModel([
      (_) => toolResponse('call-query', 'mission', const {
        'method': 'get',
        'scope': 'schedule',
        'date': '2026-10-29',
      }),
      (_) => textResponse('今天有阅读第一章。'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    final result = await assistant.send('今天有什么任务');

    expect(result?.answer, '今天有阅读第一章。');
    final toolResult = assistant.transcript
        .whereType<ToolResultMessage>()
        .single;
    expect(toolResult.text, contains('阅读第一章'));
    expect(
      assistant.operations.single.status,
      AssistantOperationStatus.succeeded,
    );

    settings.credential = null;
    await assistant.loadLocalSchedule();
    expect(assistant.localSchedule?.single.mission.title, '阅读第一章');
  });

  test('工具准备阶段的业务拒绝保留分类编号，不冒充权限不足', () async {
    final assistant = makeController(
      ScriptedModel([
        (_) => toolResponse('missing-goal', 'goal', const {
          'method': 'update',
          'goalId': 'gone',
          'title': '新名称',
        }),
        (_) => textResponse('目标不存在，需要重新查询'),
      ]),
    );
    await assistant.initialize();
    await assistant.send('把已删除的目标改名');
    final toolResult = assistant.transcript
        .whereType<ToolResultMessage>()
        .single;
    expect(toolResult.errorCode, 'not_found');
    expect(toolResult.text, contains('gone'));
  });

  test('默认档读取等待授权，宽松档自动查询且仍拦住写入', () async {
    settings.permissionMode = AssistantPermissionMode.standard;
    final assistant = makeController(
      ScriptedModel([
        (_) => toolResponse('strict-read', 'mission', {
          'method': 'get',
          'scope': 'schedule',
        }),
        (_) => textResponse('查询结束'),
        (_) => toolResponse('relaxed-read', 'mission', {
          'method': 'get',
          'scope': 'schedule',
        }),
        (_) => toolResponse('relaxed-write', 'mission', {
          'method': 'post',
          'title': '应取消',
          'scheduledDate': '2026-10-30',
          'plannedMinutes': 20,
        }),
        (_) => textResponse('已取消'),
      ]),
    );
    await assistant.initialize();
    final first = assistant.send('读取今天');
    await waitFor(
      () => assistant.operations.any(
        (op) => op.status == AssistantOperationStatus.waitingConfirmation,
      ),
    );
    expect(assistant.operations.single.isWrite, isFalse);
    expect(assistant.transcript.whereType<ToolResultMessage>(), isEmpty);
    expect(assistant.confirmProposal('strict-read'), isNull);
    await first;
    await assistant.setPermissionMode(AssistantPermissionMode.relaxed);
    final second = assistant.send('读取后创建');
    await waitFor(
      () => assistant.operations.any(
        (op) =>
            op.callId == 'relaxed-write' &&
            op.status == AssistantOperationStatus.waitingConfirmation,
      ),
    );
    expect(
      assistant.operations
          .firstWhere((op) => op.callId == 'relaxed-read')
          .status,
      AssistantOperationStatus.succeeded,
    );
    assistant.cancelProposal('relaxed-write');
    await second;
    expect(await missions.reader.findAllDetails(), isEmpty);
  });

  test('图片和文本附件实际送入模型并在重开会话后完整恢复', () async {
    final image = AssistantAttachment.fromBytes(
      'small.png',
      await File('assets/illustrations/day-plan.png').readAsBytes(),
    );
    final file = AssistantAttachment.fromBytes(
      'plan.md',
      Uint8List.fromList(utf8.encode('明天复习布局')),
    );
    final model = ScriptedModel([(_) => textResponse('已读附件')]);
    final assistant = makeController(model);
    await assistant.initialize();
    final message = UserMessage.withContent(content: [image.block, file.block]);
    await assistant.sendMessage(message);
    final received = model.requests.single.messages
        .whereType<UserMessage>()
        .single;
    expect(
      received.content.whereType<ImageBlock>().single.url,
      (image.block as ImageBlock).url,
    );
    expect(AssistantAttachment.textFile(received.content.last)?.text, '明天复习布局');
    await assistant.close();
    final restored = makeController(ScriptedModel([]));
    await restored.initialize();
    final saved = restored.transcript.whereType<UserMessage>().single;
    expect(saved.id, message.id);
    expect((saved.content.first as ImageBlock).label, 'small.png');
    expect(AssistantAttachment.textFile(saved.content.last)?.name, 'plan.md');
  });

  test('创建提案可编辑并确认，固定请求只产生一个任务', () async {
    final model = ScriptedModel([
      (_) => toolResponse('call-create', 'mission', const {
        'method': 'post',
        'title': '原始标题',
        'scheduledDate': '2026-10-30',
        'plannedMinutes': 25,
      }),
      (_) => textResponse('已按卡片内容创建。'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    final sending = assistant.send('创建复习任务');
    await waitFor(
      () => assistant.operations.any(
        (item) => item.status == AssistantOperationStatus.waitingConfirmation,
      ),
    );
    final operation = assistant.operations.single;

    expect(
      assistant.updateProposal(operation.callId, const {
        'method': 'post',
        'title': '确认后的标题',
        'scheduledDate': '2026-10-30',
        'plannedMinutes': 25,
      }),
      isNull,
    );
    expect(assistant.confirmProposal(operation.callId), isNull);
    await sending;

    final saved = await missions.reader.findAllDetails();
    expect(saved, hasLength(1));
    expect(saved.single.mission.title, '确认后的标题');
    expect(assistant.operations.single.input['title'], '确认后的标题');
    final sessionId = assistant.currentSessionId!;
    await assistant.close();
    final restored = makeController(ScriptedModel([]));
    await restored.initialize();
    expect(restored.currentSessionId, sessionId);
    expect(restored.operations.single.input['title'], '确认后的标题');
    expect(restored.confirmProposal(operation.callId), isNotNull);
    expect((await missions.reader.findAllDetails()), hasLength(1));
  });

  test('取消提案没有业务写入', () async {
    final model = ScriptedModel([
      (_) => toolResponse('call-create', 'mission', const {
        'method': 'post',
        'title': '不保存',
        'scheduledDate': '2026-10-30',
        'plannedMinutes': 25,
      }),
      (_) => textResponse('已取消，没有创建任务。'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    final sending = assistant.send('创建一个任务');
    await waitFor(() => assistant.operations.isNotEmpty);
    assistant.cancelProposal(assistant.operations.single.callId);
    await sending;

    expect(await missions.reader.findAllDetails(), isEmpty);
    expect(
      assistant.operations.single.status,
      AssistantOperationStatus.cancelled,
    );
  });

  test('完整权限直接执行已提供写入工具', () async {
    settings.permissionMode = AssistantPermissionMode.full;
    final model = ScriptedModel([
      (_) => toolResponse('call-create', 'mission', const {
        'method': 'post',
        'title': '自动创建',
        'scheduledDate': '2026-10-30',
        'plannedMinutes': 25,
      }),
      (_) => textResponse('已创建。'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    final result = await assistant.send('创建任务');

    expect(result?.answer, '已创建。');
    expect(
      assistant.operations.single.status,
      AssistantOperationStatus.succeeded,
    );
    expect(
      (await missions.reader.findAllDetails()).single.mission.title,
      '自动创建',
    );
  });

  test('确认期间外部改期使旧提案冲突，不覆盖新事实', () async {
    await createMission('旧任务');
    final original = (await missions.reader.findAllDetails()).single;
    final model = ScriptedModel([
      (_) => toolResponse('call-edit', 'mission', {
        'method': 'update',
        'scope': 'schedule',
        'missionId': original.mission.id,
        'scheduledDate': '2026-11-01',
      }),
      (_) => textResponse('旧提案没有覆盖最新安排。'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    final sending = assistant.send('改到明天');
    await waitFor(() => assistant.operations.isNotEmpty);
    final operation = assistant.operations.single;

    await missions.edit(
      original: original,
      input: MissionEditInput(
        title: original.mission.title,
        objective: original.executionPlan.objective,
        scheduledDate: '2026-11-02',
        plannedDurationMinutes: 30,
        timePolicy: original.schedule.timePolicy,
      ),
    );
    expect(assistant.confirmProposal(operation.callId), isNull);
    await sending;

    final current = (await missions.reader.findAllDetails()).single;
    expect(current.schedule.scheduledDate, '2026-11-02');
    expect(assistant.operations.single.status, AssistantOperationStatus.failed);
    expect(assistant.operations.single.error, 'edit_rejected');
  });

  test('停止待确认提案不会创建任务', () async {
    final model = ScriptedModel([
      (_) => toolResponse('call-create', 'mission', const {
        'method': 'post',
        'title': '停止前不保存',
        'scheduledDate': '2026-10-30',
        'plannedMinutes': 25,
      }),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    final sending = assistant.send('创建任务');
    await waitFor(() => assistant.operations.isNotEmpty);
    assistant.stop();
    await sending;
    expect(await missions.reader.findAllDetails(), isEmpty);
  });

  test('会话关闭后由 Drift 记录恢复', () async {
    final firstModel = ScriptedModel([
      (_) => toolResponse('call-query', 'mission', const {
        'method': 'get',
        'scope': 'schedule',
        'date': '2026-10-29',
      }),
      (_) => textResponse('查询完成'),
    ]);
    final first = makeController(firstModel);
    await first.initialize();
    await first.send('查今天');
    final sessionId = first.currentSessionId;
    await first.close();
    controller = null;

    final second = makeController(ScriptedModel([]));
    await second.initialize();
    expect(second.currentSessionId, sessionId);
    expect(second.transcript.whereType<UserMessage>().single.text, '查今天');
    expect(second.operations.single.status, AssistantOperationStatus.succeeded);
  });
  test('非法日历日期零写入且不会阻塞为未知结果', () async {
    settings.permissionMode = AssistantPermissionMode.full;
    final assistant = makeController(
      ScriptedModel([
        (_) => toolResponse('invalid-date', 'mission', {
          'method': 'post',
          'title': '非法任务',
          'scheduledDate': '2026-02-30',
          'plannedMinutes': 20,
        }),
        (_) => textResponse('日期无效，没有保存。'),
      ]),
    );
    await assistant.initialize();
    await assistant.send('创建任务');
    expect(await missions.reader.findAllDetails(), isEmpty);
    expect(assistant.needsOutcomeResolution, isFalse);
    expect(assistant.operations.single.status, AssistantOperationStatus.failed);
  });

  test('纽约任务改期仍按原时区解释15点', () async {
    settings.permissionMode = AssistantPermissionMode.full;
    await createMissionForTest(
      missions,
      title: '纽约任务',
      scheduledDate: '2026-10-29',
      timeZone: 'America/New_York',
      plannedDurationMinutes: 20,
      timePolicy: TimePolicy.fixed,
      fixedStartAt: tz.TZDateTime(
        tz.getLocation('America/New_York'),
        2026,
        10,
        29,
        15,
      ).toUtc(),
    );
    final mission = (await missions.reader.findAllDetails()).single;
    final assistant = makeController(
      ScriptedModel([
        (_) => toolResponse('ny-reschedule', 'mission', {
          'method': 'update',
          'scope': 'schedule',
          'missionId': mission.mission.id,
          'scheduledDate': '2026-10-30',
          'fixedStartLocal': '15:00',
        }),
        (_) => textResponse('已调整。'),
      ]),
    );
    await assistant.initialize();
    await assistant.send('挪到明天下午3点');
    final saved = await missions.findDetail(missionId: mission.mission.id);
    final local = tz.TZDateTime.from(
      saved!.schedule.fixedStartAt!,
      tz.getLocation('America/New_York'),
    );
    expect(local.hour, 15);
    expect(local.day, 30);
  });

  test('节点原位会话、编辑回执和跨重开引用一致', () async {
    final goal = goals.prepareCreation(title: '学习Flutter');
    await goals.create(goal);
    final node = goals.prepareNodeCreation(goalId: goal.id, title: '布局基础');
    await goals.createNode(node);
    final assistant = makeController(
      ScriptedModel([
        (_) => toolResponse('rename-node', 'goal', {
          'method': 'update',
          'scope': 'node',
          'nodeId': node.id,
          'title': '响应式布局',
        }),
        (_) => textResponse('已修改节点。'),
      ]),
    );
    await assistant.initialize();
    await assistant.openNodeReference(node.id);
    expect(assistant.currentSessionId, isNull);
    final sending = assistant.send('把这个节点改名为响应式布局');
    await waitFor(() => assistant.operations.isNotEmpty);
    expect((await goals.reader.findNodeById(node.id))!.title, '布局基础');
    expect(
      assistant.updateProposal('rename-node', {
        'nodeId': 'another-node',
        'title': '错误',
      }),
      isNotNull,
    );
    assistant.confirmProposal('rename-node');
    await sending;
    expect((await goals.reader.findNodeById(node.id))!.title, '响应式布局');
    final sessionId = assistant.currentSessionId;
    final receipt = await missions.reader.findOperationReceipt(
      '$sessionId:rename-node',
    );
    expect(receipt?.kind, 'updateGoalNode');
    await assistant.close();
    final restored = makeController(ScriptedModel([]));
    await restored.initialize();
    await restored.openNodeReference(node.id);
    expect(restored.currentSessionId, sessionId);
    expect(restored.reference?.type, AssistantReferenceType.node);
    expect(restored.reference?.goalId, goal.id);
    expect(
      restored.transcript.whereType<UserMessage>().single.text,
      contains('这个节点'),
    );
  });
  test('首个会话前切换模型会影响新会话，历史改名仅修改指定会话', () async {
    final assistant = makeController(
      ScriptedModel([
        (_) => textResponse('第一段回答'),
        (_) => textResponse('第二段回答'),
      ]),
    );
    await assistant.initialize();
    await assistant.setDefaultModels(main: 'deepseek');
    await assistant.startNewSession();
    expect(assistant.modelProfileId, 'deepseek');
    expect(assistant.currentSessionId, isNull);
    await assistant.send('第一段讨论');
    final first = assistant.currentSessionId!;
    await assistant.renameConversation(first, '第一段');
    await assistant.startNewSession();
    expect(assistant.currentSessionId, isNull);
    await assistant.send('第二段讨论');
    final second = assistant.currentSessionId!;
    await assistant.renameConversation(second, '第二段');
    await assistant.renameConversation(first, '改过的第一段');
    expect(assistant.currentSessionId, second);
    expect(assistant.sessionTitle, '第二段');
    expect(
      assistant.conversations.singleWhere((item) => item.id == first).title,
      '改过的第一段',
    );
    await assistant.openConversation(first);
    expect(assistant.sessionTitle, '改过的第一段');
    expect(assistant.modelProfileId, 'deepseek');
  });

  test('完整任务编辑保留归属且只提交一次，取消有独立回执', () async {
    settings.permissionMode = AssistantPermissionMode.full;
    await createMission('原标题');
    final original = (await missions.reader.findAllDetails()).single;
    final assistant = makeController(
      ScriptedModel([
        (_) => toolResponse('edit-mission', 'mission', {
          'method': 'update',
          'missionId': original.mission.id,
          'title': '新标题',
          'steps': ['先阅读', '再验证'],
          'notes': '新备注',
        }),
        (_) => textResponse('已修改。'),
        (_) => toolResponse('cancel-mission', 'mission', {
          'method': 'delete',
          'missionId': original.mission.id,
        }),
        (_) => textResponse('已取消。'),
      ]),
    );
    await assistant.initialize();
    await assistant.send('修改这个任务');
    final saved = (await missions.findDetail(missionId: original.mission.id))!;
    expect(saved.mission.title, '新标题');
    expect(saved.executionPlan.steps, ['先阅读', '再验证']);
    expect(saved.executionPlan.notes, '新备注');
    expect(saved.schedule.scheduledDate, original.schedule.scheduledDate);
    await assistant.send('取消这个任务');
    expect(
      (await missions.findDetail(
        missionId: original.mission.id,
      ))!.mission.cancelledAt,
      isNotNull,
    );
    expect(
      (await missions.reader.findOperationReceipt(
        '${assistant.currentSessionId}:cancel-mission',
      ))?.kind,
      'cancelMission',
    );
    expect((await missions.reader.findAllDetails()), hasLength(1));
  });

  test('多服务目录保存后默认模型、凭据和历史身份互相独立', () async {
    final assistant = makeController(ScriptedModel([]));
    await assistant.initialize();
    final provider = ProviderConfig(
      providerId: 'custom',
      displayName: '自定义服务',
      baseAddress: 'https://example.invalid/v1',
      protocol: ModelProtocol.chatCompletions,
      credentialRef: 'MISSIONBOOK_CUSTOM_API_KEY',
    );
    final model = ProviderModel(
      profileId: 'custom',
      providerId: 'custom',
      modelId: 'custom-model',
      supportsImages: false,
    );
    await assistant.saveProvider(
      provider: provider,
      models: [model],
      baseline: assistant.providerCatalog,
      credential: 'fake-custom',
    );
    await assistant.setDefaultModels(main: 'custom');
    await assistant.startNewSession();
    expect(assistant.modelProfileId, 'custom');
    expect(assistant.hasCredential, isTrue);
    expect(
      assistant.providerCatalog.modelOfProfile('custom')?.modelId,
      'custom-model',
    );
    expect(
      await settings.resolveCredential(
        settings.catalog.providerOf('custom').credentialRef,
      ),
      'fake-custom',
    );
    expect(
      await settings.resolveCredential('DEEPSEEK_API_KEY'),
      'test-credential',
    );
    await assistant.saveProvider(
      provider: provider,
      models: [model],
      baseline: assistant.providerCatalog,
      clearCredential: true,
    );
    expect(assistant.hasCredential, isFalse);
    await assistant.setDefaultModels(main: 'deepseek-chat');
    await assistant.startNewSession();
    expect(assistant.hasCredential, isTrue);
  });

  test('保存设置期间拒绝发送和切换会话，关闭等待配置落地', () async {
    final paused = PausedSettingsStore();
    settings = paused;
    final model = ScriptedModel([]);
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.startNewSession();
    paused.loadGate = Completer<void>();
    final saving = assistant.saveProvider(
      provider: assistant.providerCatalog.providerOf('deepseek-api'),
      models: assistant.providerCatalog.modelsOfProvider('deepseek-api'),
      baseline: assistant.providerCatalog,
      credential: 'replacement-test-key',
    );
    expect(assistant.configuring, isTrue);
    expect(assistant.isRunning, isFalse);
    await expectLater(assistant.send('不应发出'), throwsStateError);
    await expectLater(assistant.startNewSession(), throwsStateError);
    await expectLater(
      assistant.setDefaultModels(main: 'deepseek'),
      throwsStateError,
    );
    var closed = false;
    final closing = assistant.close().then((_) => closed = true);
    await Future<void>.delayed(Duration.zero);
    expect(closed, isFalse);
    paused.loadGate!.complete();
    await saving;
    await closing;
    expect(model.requests, isEmpty);
    expect(assistant.configuring, isFalse);
  });

  test('编辑后重发创建新分支，原会话历史保持不变', () async {
    final assistant = makeController(
      ScriptedModel([
        (_) => textResponse('第一答'),
        (_) => textResponse('第二答'),
        (_) => textResponse('修改后答'),
      ]),
    );
    await assistant.initialize();
    await assistant.send('第一句');
    await assistant.send('第二句');
    final originalId = assistant.currentSessionId!;
    final second = assistant.transcript.whereType<UserMessage>().last;
    await assistant.editAndResend(second.id, UserMessage(text: '修改后的第二句'));
    expect(assistant.errorMessage, isNull);
    expect(assistant.currentSessionId, isNot(originalId));
    expect(
      assistant.transcript.whereType<UserMessage>().map(
        (message) => message.text,
      ),
      ['第一句', '修改后的第二句'],
    );
    expect(
      assistant.transcript.whereType<AssistantMessage>().last.text,
      '修改后答',
    );
    // 原会话保留完整两轮。
    await assistant.openConversation(originalId);
    expect(
      assistant.transcript.whereType<UserMessage>().map(
        (message) => message.text,
      ),
      ['第一句', '第二句'],
    );
  });

  test('会话列表缺失当前会话时从这里分支返回可读错误且保留原会话', () async {
    final store = HidingConversationListStore(database);
    final assistant = makeController(
      ScriptedModel([(_) => textResponse('回答')]),
      sessionStore: store,
    );
    await assistant.initialize();
    await assistant.send('第一句');
    final originalId = assistant.currentSessionId!;
    final messageId = assistant.transcript.last.id;
    store.hiddenId = originalId;
    // 触发一次列表刷新，让控制器持有的会话索引也确实缺少当前会话。
    await assistant.renameConversation(originalId, '暂不刷新');
    await expectLater(
      assistant.branchFromMessage(messageId),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          '会话列表尚未刷新，请稍后重试',
        ),
      ),
    );
    expect(assistant.currentSessionId, originalId);
    // 列表恢复并刷新后同一操作可以继续，不需要重启应用。
    store.hiddenId = null;
    await assistant.renameConversation(originalId, '恢复刷新');
    await assistant.branchFromMessage(messageId);
    expect(assistant.currentSessionId, isNot(originalId));
  });

  test('会话列表缺失当前会话时编辑重发返回可读错误且不发送新请求', () async {
    final model = ScriptedModel([(_) => textResponse('第一答')]);
    final store = HidingConversationListStore(database);
    final assistant = makeController(model, sessionStore: store);
    await assistant.initialize();
    await assistant.send('第一句');
    final originalId = assistant.currentSessionId!;
    final user = assistant.transcript.whereType<UserMessage>().single;
    store.hiddenId = originalId;
    // 触发一次列表刷新，让控制器持有的会话索引也确实缺少当前会话。
    await assistant.renameConversation(originalId, '暂不刷新');
    await expectLater(
      assistant.editAndResend(user.id, UserMessage(text: '修改后的第一句')),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          '会话列表尚未刷新，请稍后重试',
        ),
      ),
    );
    expect(assistant.currentSessionId, originalId);
    expect(model.requests, hasLength(1));
    expect(assistant.transcript.whereType<UserMessage>().single.text, '第一句');
  });

  test('重新回答不重复用户消息', () async {
    final assistant = makeController(
      ScriptedModel([
        (_) => textResponse('第一次回答'),
        (_) => textResponse('重新回答'),
      ]),
    );
    await assistant.initialize();
    await assistant.send('同一个问题');
    await assistant.regenerateLastAnswer();
    expect(
      assistant.transcript.whereType<UserMessage>().map(
        (message) => message.text,
      ),
      ['同一个问题'],
    );
    expect(
      assistant.transcript.whereType<AssistantMessage>().last.text,
      '重新回答',
    );
  });

  test('含工具结果的轮次禁止重新回答，避免自动重放业务操作', () async {
    settings.permissionMode = AssistantPermissionMode.full;
    final assistant = makeController(
      ScriptedModel([
        (_) => toolResponse('goal-call', 'goal', {
          'method': 'post',
          'title': '副作用目标',
        }),
        (_) => textResponse('已创建'),
      ]),
    );
    await assistant.initialize();
    await assistant.send('创建一个目标');
    expect(assistant.transcript.whereType<ToolResultMessage>(), isNotEmpty);
    await expectLater(assistant.regenerateLastAnswer(), throwsStateError);
  });

  test('目录保存失败时保留旧目录并回收本次新输入的 Key', () async {
    final assistant = makeController(ScriptedModel([]));
    await assistant.initialize();
    final before = assistant.providerCatalog;
    settings.failNextCatalogSave = true;
    await expectLater(
      assistant.saveProvider(
        provider: ProviderConfig(
          providerId: 'new-service',
          displayName: '新服务',
          baseAddress: 'https://new.invalid/v1',
          protocol: ModelProtocol.chatCompletions,
          credentialRef: ProviderCatalog.credentialRefFor('new-service'),
        ),
        models: [
          ProviderModel(
            profileId: 'new-model',
            providerId: 'new-service',
            modelId: 'new-model',
          ),
        ],
        baseline: assistant.providerCatalog,
        credential: 'new-secret',
      ),
      throwsStateError,
    );
    // 旧目录继续生效，失败的新服务不会半保存。
    expect(assistant.providerCatalog.providers.length, before.providers.length);
    expect(
      assistant.providerCatalog.providers.any(
        (provider) => provider.providerId == 'new-service',
      ),
      isFalse,
    );
    // 保存失败的新服务不会在凭据存储里留下本次输入的 Key（服务保存时会轮换引用）。
    expect(settings.credentials.containsValue('new-secret'), isFalse);
  });

  test('目录不再包含会话模型时历史仍可打开，发送前要求重新选择', () async {
    final provider = ProviderConfig(
      providerId: 'custom',
      displayName: '自定义服务',
      baseAddress: 'https://example.invalid/v1',
      protocol: ModelProtocol.chatCompletions,
      credentialRef: 'MISSIONBOOK_CUSTOM_API_KEY',
    );
    final model = ProviderModel(
      profileId: 'custom',
      providerId: 'custom',
      modelId: 'custom-model',
    );
    settings.catalog = settings.catalog.copyWith(
      providers: [...settings.catalog.providers, provider],
      models: [...settings.catalog.models, model],
    );
    settings.customCredential = 'fake-custom';
    final scripted = ScriptedModel([(_) => textResponse('第一句')]);
    final first = makeController(
      scripted,
      modelOverrides: {'custom': scripted},
    );
    await first.initialize();
    await first.setDefaultModels(main: 'custom');
    await first.startNewSession();
    expect((await first.send('第一句'))!.answer, '第一句');
    final sessionId = first.currentSessionId!;
    await first.close();

    // 模拟恢复了一份不包含该服务的助手设置。
    settings.catalog = ProviderCatalog.defaults();
    final second = makeController(ScriptedModel([(_) => textResponse('不应调用')]));
    await second.initialize();
    expect(second.errorMessage, isNull);
    expect(second.currentSessionId, sessionId);
    expect(second.modelProfileId, 'custom');
    expect(second.transcript.whereType<UserMessage>().single.text, '第一句');
    // 历史可读，但停用的模型不能继续发送。
    final result = await second.send('继续');
    expect(result, isNull);
    expect(second.errorMessage, contains('模型已停用'));
  });

  test('默认模型只影响新会话，当前会话模型单独切换', () async {
    final assistant = makeController(
      ScriptedModel([(_) => textResponse('旧会话回答')]),
    );
    await assistant.initialize();
    await assistant.startNewSession();
    await assistant.send('需要保留的旧讨论');
    final oldId = assistant.currentSessionId!;
    await assistant.setDefaultModels(main: 'deepseek');
    // 修改默认不会改写已经打开的会话。
    expect(assistant.modelProfileId, 'deepseek-chat');
    await assistant.startNewSession();
    await assistant.setDefaultModels(main: 'deepseek-chat');
    await assistant.openConversation(oldId);
    expect(assistant.modelProfileId, 'deepseek-chat');
    await assistant.selectSessionModel('deepseek');
    expect(assistant.modelProfileId, 'deepseek');
    // 会话切换不写回全局默认。
    expect(assistant.defaultProfileId, 'deepseek-chat');
  });
  for (final clear in [true, false]) {
    test('已有服务${clear ? '清除' : '替换'}Key 后目录失败保留旧凭据和运行配置', () async {
      final assistant = makeController(ScriptedModel([]));
      await assistant.initialize();
      final before = jsonEncode(settings.catalog.toJson());
      final credentials = Map.of(settings.credentials);
      settings.failNextCatalogSave = true;
      await expectLater(
        assistant.saveProvider(
          provider: settings.catalog.providerOf('deepseek-api'),
          models: settings.catalog.modelsOfProvider('deepseek-api'),
          baseline: assistant.providerCatalog,
          credential: clear ? null : 'replacement-key',
          clearCredential: clear,
        ),
        throwsStateError,
      );
      expect(jsonEncode(settings.catalog.toJson()), before);
      expect(settings.credentials, credentials);
      await assistant.close();
      final reopened = makeController(ScriptedModel([]));
      await reopened.initialize();
      expect(reopened.providerHasCredential('deepseek-api'), isTrue);
    });
  }

  test('Key 轮换和清除只提交指定服务，保留其他服务共享的旧 Key', () async {
    final assistant = makeController(ScriptedModel([]));
    await assistant.initialize();
    await assistant.saveProvider(
      provider: settings.catalog.providerOf('deepseek-api'),
      models: settings.catalog.modelsOfProvider('deepseek-api'),
      baseline: assistant.providerCatalog,
      credential: 'new-key',
    );
    final ref = settings.catalog.providerOf('deepseek-api').credentialRef;
    expect(ref, isNot('DEEPSEEK_API_KEY'));
    expect(settings.credentials[ref], 'new-key');
    expect(settings.credentials['DEEPSEEK_API_KEY'], 'test-credential');
    await assistant.saveProvider(
      provider: settings.catalog.providerOf('deepseek-api'),
      models: settings.catalog.modelsOfProvider('deepseek-api'),
      baseline: assistant.providerCatalog,
      clearCredential: true,
    );
    expect(settings.credentials.containsKey(ref), isFalse);
    expect(assistant.providerHasCredential('deepseek-api'), isFalse);
    expect(assistant.providerHasCredential('deepseek-anthropic'), isTrue);
  });

  test('目录已提交后返回异常时读回核实，不能删除正在使用的新 Key', () async {
    settings = CommittedThenFailSettingsStore();
    final assistant = makeController(ScriptedModel([]));
    await assistant.initialize();
    final receipt = await assistant.saveProvider(
      provider: settings.catalog.providerOf('deepseek-api'),
      models: settings.catalog.modelsOfProvider('deepseek-api'),
      baseline: assistant.providerCatalog,
      credential: 'committed-key',
    );
    expect(receipt.warnings.single, contains('读回确认'));
    final ref = assistant.providerCatalog
        .providerOf('deepseek-api')
        .credentialRef;
    expect(await settings.resolveCredential(ref), 'committed-key');
    expect(assistant.providerHasCredential('deepseek-api'), isTrue);
  });

  for (final kind in ['mission', 'goal', 'node']) {
    test('$kind 分支引用在切换和重启后恢复且已完成轮次不显示中断', () async {
      final assistant = makeController(
        ScriptedModel([(_) => textResponse('完成回答')]),
      );
      await assistant.initialize();
      if (kind == 'mission') {
        await createMission('分支任务');
        final mission = (await missions.reader.findAllDetails()).single;
        await assistant.openMissionReference(mission.mission.id);
      } else {
        final goal = goals.prepareCreation(title: '分支目标');
        await goals.create(goal);
        if (kind == 'node') {
          final node = goals.prepareNodeCreation(
            goalId: goal.id,
            title: '分支节点',
          );
          await goals.createNode(node);
          await assistant.openNodeReference(node.id);
        } else {
          await assistant.openGoalReference(goal.id);
        }
      }
      await assistant.send('根据关联对象回答');
      final reference = assistant.reference!;
      final sourceId = assistant.currentSessionId!;
      await assistant.branchFromMessage(
        assistant.transcript.whereType<AssistantMessage>().last.id,
      );
      final forkId = assistant.currentSessionId!;
      expect(assistant.canContinueInterrupted, isFalse);
      final source = assistant.conversations.singleWhere(
        (item) => item.id == sourceId,
      );
      final fork = assistant.conversations.singleWhere(
        (item) => item.id == forkId,
      );
      expect(
        [fork.missionId, fork.goalId, fork.nodeId],
        [source.missionId, source.goalId, source.nodeId],
      );
      await assistant.openConversation(sourceId);
      await assistant.openConversation(forkId);
      expect(assistant.reference!.id, reference.id);
      await assistant.close();
      final restarted = makeController(ScriptedModel([]));
      await restarted.initialize();
      await restarted.openConversation(forkId);
      expect(restarted.reference!.type, reference.type);
      expect(restarted.reference!.id, reference.id);
      expect(restarted.reference!.goalId, reference.goalId);
      expect(restarted.canContinueInterrupted, isFalse);
    });
  }

  test('全局摘要切换即时用于压缩且重开仍使用同一选择', () async {
    final main = ScriptedModel([
      for (var i = 0; i < 5; i++) (_) => textResponse('回答$i'),
    ]);
    final summary = ScriptedModel([(_) => textResponse('已经完成的讨论摘要')]);
    final assistant = makeController(
      main,
      modelOverrides: {'deepseek': summary},
    );
    await assistant.initialize();
    for (var i = 0; i < 5; i++) {
      await assistant.send('讨论$i');
    }
    await assistant.setDefaultModels(
      main: 'deepseek-chat',
      summary: 'deepseek',
    );
    expect(await assistant.compactConversation(), isNotNull);
    expect(summary.requests.single.purpose, ModelRequestPurpose.summary);
    expect(assistant.modelProfileId, 'deepseek-chat');
    final sessionId = assistant.currentSessionId!;
    await assistant.startNewSession();
    await assistant.openConversation(sessionId);
    final handle = await DriftSessionStore(
      database,
    ).open(sessionId, readOnly: true);
    final records = await handle.readRecords();
    await handle.close();
    expect(
      records
          .where((r) => r.type == 'models_changed')
          .last
          .data['summaryProfileId'],
      'deepseek',
    );
  });

  test('主模型仍在而历史摘要模型缺失时重新绑定全局摘要并可发送', () async {
    final store = DriftSessionStore(database);
    final base = AgentConfiguration.deepSeek();
    final legacySummary = ModelProfile.fromJson({
      ...base.profile('deepseek').toJson(),
      'id': 'removed-summary',
    });
    final runtime = AgentRuntime(
      configuration: AgentConfiguration(
        profiles: [...base.profiles, legacySummary],
        defaultModelProfile: 'deepseek-chat',
        summaryModelProfile: 'removed-summary',
      ),
      store: store,
      credentials: (_) => null,
      tools: [],
      authorize: (_, _, _) => const ToolDecision.allow(),
      modelOverrides: {
        'deepseek-chat': ScriptedModel([(_) => textResponse('原回答')]),
      },
    );
    final original = await runtime.createSession();
    await original.send('已有问题');
    final id = original.id;
    await runtime.close();
    final assistant = makeController(
      ScriptedModel([(_) => textResponse('成功接续')]),
    );
    await assistant.initialize();
    await assistant.selectSessionModel('deepseek-chat');
    expect((await assistant.send('继续'))!.answer, '成功接续');
    expect(assistant.currentSessionId, id);
    expect(assistant.errorMessage, isNull);
  });

  test('删除与切换串行，维护期间拒绝发送且最终会话一致', () async {
    final store = PausedDeleteStore(database);
    final assistant = makeController(
      ScriptedModel([(_) => textResponse('第一条'), (_) => textResponse('第二条')]),
      sessionStore: store,
    );
    await assistant.initialize();
    await assistant.send('第一会话');
    final first = assistant.currentSessionId!;
    await assistant.startNewSession();
    await assistant.send('第二会话');
    final second = assistant.currentSessionId!;
    await assistant.openConversation(first);
    final deletion = assistant.deleteConversation(first);
    await store.entered.future;
    expect(assistant.isBusy, isTrue);
    await expectLater(assistant.send('不能发到正在删除的会话'), throwsStateError);
    final opening = assistant.openConversation(second);
    store.release.complete();
    await Future.wait([deletion, opening]);
    expect(assistant.currentSessionId, second);
    expect(assistant.isBusy, isFalse);
    expect(assistant.conversations.map((item) => item.id), [second]);
  });

  test('运行中允许打开当前会话定位待审批，跨会话仍拒绝', () async {
    final model = TwoPhaseModel();
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.send('第一轮');
    final current = assistant.currentSessionId!;
    final sending = assistant.send('第二轮');
    for (var attempt = 0; attempt < 200 && !assistant.isRunning; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(assistant.isRunning, isTrue);
    // 审批通常发生在当前活动会话内；定位当前会话不能被运行态守卫拦下。
    await assistant.openConversation(current);
    await expectLater(
      assistant.openConversation('another-session'),
      throwsStateError,
    );
    model.gate.complete(textResponse('完成'));
    await sending;
  });

  test('连续 dispose 两次不抛', () async {
    final assistant = makeController(ScriptedModel([]));
    await assistant.initialize();
    assistant.dispose();
    // 第二次 dispose 必须幂等，不能再向已释放的 liveActivity/draftChanges 写入。
    assistant.dispose();
  });

  test('close 后再 dispose 不抛', () async {
    final assistant = makeController(ScriptedModel([]));
    await assistant.initialize();
    await assistant.close();
    assistant.dispose();
  });

  test('dispose 后迟到的既有模型通知不向已释放通知器写入', () async {
    final model = BackgroundModel();
    final assistant = makeController(model);
    await assistant.initialize();
    final sending = assistant.send('释放后到达的回复');
    await waitFor(() => model.calls == 1);
    assistant.dispose();
    // 控制器已释放，迟到的模型回复通知应由 _closed 守卫拦截而不抛错。
    model.first.complete(textResponse('迟到回复'));
    await sending.catchError((_) => null);
  });
}

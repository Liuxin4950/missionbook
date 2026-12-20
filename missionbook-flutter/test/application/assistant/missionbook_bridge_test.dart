import 'dart:async';
import 'package:mission_book/application/assistant/assistant_tool_factory.dart';
import 'package:mission_book/application/assistant/bridge_business.dart';
import 'package:mission_book/application/usage/app_usage_service.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/records/record_service.dart';
import 'package:mission_book/application/web/web_service.dart';
import 'package:mission_book/data/analysis/drift_analysis_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_memory_repository.dart';
import 'package:mission_book/data/repositories/drift_record_repository.dart';
import 'package:mission_book/data/web/web_settings_store.dart';
import '../../support/service_fixtures.dart';
import '../../support/usage_fakes.dart';
import 'dart:convert';
import 'dart:io';
import 'package:agent_core/agent_core.dart';
import 'package:dsh_client/dsh_client.dart' show DshClient, FeaturesApi;
import 'package:drift/native.dart';
import 'package:mission_book/application/assistant/development_interop.dart';
import 'package:mission_book/application/assistant/development_runtime.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/fixed_schedule_import.dart';
import 'package:mission_book/application/assistant/missionbook_bridge.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/missionbook_endpoint_io.dart';
import 'package:mission_book/data/assistant/native_development_runtime.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';

class _RealHttp extends HttpOverrides {}

class _DeferredImport extends FixedScheduleImport {
  _DeferredImport(super.missions);
  final result = Completer<bool>();
  @override
  Future<bool> commit(ScheduleProposal plan) => result.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late MissionService missions;
  late GoalService goals;
  late AssistantToolFactory factory;
  Future<String> analyze(
    String p, {
    String? imageKey,
    String? mime,
    bool json = false,
  }) async => '';
  late MissionBookBridge bridge;
  late HttpClient http;
  late String patch;
  late Uri uri;
  Future<void> openFull() async {
    await bridge.close();
    patch = await bridge.open(fullAccess: true);
    uri = Uri.parse(RegExp(r'url: (\S+)').firstMatch(patch)![1]!);
  }

  const date = '2027-03-01';
  const math = {
    'title': '高等数学',
    'date': date,
    'start': '08:00',
    'end': '09:40',
    'location': '201',
  };
  const lab = {'title': '实验', 'date': date, 'start': '13:00', 'end': '14:30'};
  setUp(() async {
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(DriftMissionRepository(db));
    goals = goalServiceForTest(DriftGoalRepository(db));
    factory = AssistantToolFactory(
      unifiedReader: DriftUnifiedReader(db),
      missions: missions,
      goals: goals,
      records: RecordService(DriftRecordRepository(db), missions),
      memory: DriftMemoryRepository(db),
      analysis: DriftAnalysisStore(db),
      usage: AppUsageService(FakeAppUsageRepository()),
      web: WebService(
        settings: const SecureWebSettings(),
        quota: DriftSearchQuota(db),
        fetchClient: () => throw StateError('不访问外部网络'),
      ),
    );
    bridge = MissionBookBridge(
      FixedScheduleImport(missions),
      LocalMcpEndpoint(),
      createBusiness: () => BridgeBusiness(factory, analyze),
    );
    patch = await bridge.open();
    uri = Uri.parse(RegExp(r'url: (\S+)').firstMatch(patch)![1]!);
    http = HttpOverrides.runZoned(
      () => HttpClient(),
      createHttpClient: _RealHttp().createHttpClient,
    )..findProxy = (_) => 'DIRECT';
  });
  tearDown(() async {
    http.close(force: true);
    await bridge.close();
    await missions.dispose();
    await goals.dispose();
    await db.close();
  });
  Future<JsonMap> rpc(
    String method,
    JsonMap params, {
    bool auth = true,
    bool browser = false,
  }) async {
    final req = await http.postUrl(uri);
    req.headers.contentType = ContentType.json;
    if (auth) {
      req.headers.set(
        'authorization',
        RegExp("Authorization: '([^']+)'").firstMatch(patch)![1]!,
      );
    }
    if (browser) req.headers.set('origin', 'http://localhost');
    req.write(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': 1,
        'method': method,
        'params': params,
      }),
    );
    final response = await req.close();
    final body = await utf8.decoder.bind(response).join();
    if (response.statusCode != 200) return {'http': response.statusCode};
    return (jsonDecode(body) as Map)['result'] as JsonMap;
  }

  Future<JsonMap> call(String name, JsonMap args) async {
    final result = await rpc('tools/call', {'name': name, 'arguments': args});
    final text = ((result['content'] as List).first as Map)['text'] as String;
    return jsonDecode(text) as JsonMap;
  }

  Future<JsonMap> approve(
    String name,
    JsonMap args, {
    String? quote,
    bool deletion = false,
  }) async {
    final result = await call(name, args);
    expect(result['status'], 'pending', reason: result.toString());
    final proposal = bridge.pending!;
    final status = await bridge.review(
      proposal,
      approve: true,
      confirmedQuote: quote,
      confirmDeletion: deletion,
    );
    final receipt = await call('proposalStatus', {'proposalId': proposal.id});
    expect(status, 'saved', reason: receipt.toString());
    expect(receipt['status'], status);
    return receipt['result'] as JsonMap;
  }

  test('完整授权自动覆盖规划业务的 Schema、读写属性和所有技能，重启默认仅日程', () async {
    expect((await call('memory', {'method': 'get'}))['code'], 'unknown_tool');
    await openFull();
    final planning = factory.bind(
      resolveCall: (_) => throw StateError('未执行'),
      userStatement: () => '',
      userMessageId: () => null,
      analyze: analyze,
    );
    final tools = (await rpc('tools/list', {}))['tools'] as List;
    expect(tools, hasLength(planning.tools.length + 3));
    final docs = await Future.wait(bridge.skills.skills.map((s) => s.load()));
    expect(docs, hasLength(6));
    for (final t in planning.tools) {
      final name = t.definition.name;
      final mapped = tools.singleWhere((e) => e['name'] == name);
      expect(mapped['inputSchema'], t.definition.inputSchema, reason: name);
      expect(mapped['annotations']['readOnlyHint'], t.readOnly, reason: name);
      expect(docs.join(), contains(name), reason: name);
    }
    expect(
      (await call('mission', {
        'method': 'get',
        'scope': 'schedule',
        'date': date,
      }))['timeContext'],
      isNotNull,
    );
    await bridge.close();
    await bridge.open();
    expect(
      (await bridge.invoke('memory', {'method': 'get'})).errorCode,
      'unknown_tool',
    );
  });

  test('实际业务提案固定输入、并发互斥、目标计划和危险操作二次确认', () async {
    await openFull();
    final goal = await approve('goal', {'method': 'post', 'title': '学习'});
    final goalId = goal['goalId'];
    expect(
      (await call('goal', {
        'method': 'get',
        'scope': 'review',
        'goalId': goalId,
      }))['goal'],
      isNotNull,
    );
    final plan = await approve('mission', {
      'method': 'post',
      'scope': 'plan',
      'title': '周一',
      'basis': {
        'goalId': goalId,
        'reviewMissionIds': <String>[],
        'analysisVersions': <String, int>{},
      },
      'items': [
        {
          'itemId': 'a',
          'kind': 'CREATE',
          'title': '预习',
          'scheduledDate': date,
          'plannedMinutes': 30,
        },
      ],
    });
    expect((plan['counts'] as Map)['changed'], 1);
    final args = <String, Object?>{
      'method': 'post',
      'title': '读书',
      'scheduledDate': date,
      'plannedMinutes': 20,
    };
    final request = bridge.invoke('mission', args);
    args['title'] = '变化';
    expect((await request).isError, false);
    final pending = bridge.pending!;
    expect(pending.business!.input['title'], '读书');
    expect(
      (await call('record', {'method': 'post', 'content': '笔记'}))['code'],
      'busy',
    );
    expect(
      await Future.wait([
        bridge.review(pending, approve: true),
        bridge.review(pending, approve: true),
      ]),
      ['saved', 'expired'],
    );
    expect(await missions.findScheduledOn(scheduledDate: date), hasLength(2));
    await call('mission', {
      'method': 'delete',
      'scope': 'batch',
      'all': true,
      'mode': 'delete',
    });
    final deletion = bridge.pending!;
    expect(deletion.business!.targets, hasLength(2));
    expect(
      await bridge.review(deletion, approve: true),
      'confirmation_required',
    );
    await FixedScheduleImport(
      missions,
    ).commit((await FixedScheduleImport(missions).prepare([math])).plan!);
    expect(
      await bridge.review(deletion, approve: true, confirmDeletion: true),
      'blocked',
    );
    expect(await missions.findScheduledOn(scheduledDate: date), hasLength(3));
    await approve('mission', {
      'method': 'delete',
      'scope': 'batch',
      'all': true,
      'mode': 'delete',
    }, deletion: true);
    expect(await missions.findScheduledOn(scheduledDate: date), isEmpty);
  });

  test('记录、记忆原话确认、清单隔离及清理回执', () async {
    await openFull();
    final record = await approve('record', {
      'method': 'post',
      'content': '实验笔记',
    });
    expect(
      (await call('record', {
        'method': 'get',
        'record': record['recordId'],
        'content': true,
      }))['items'].toString(),
      contains('实验笔记'),
    );
    const quote = '我喜欢早上读书';
    final memoryContent = '$quote ${List.filled(50, '扩展偏好').join('、')}';
    await call('memory', {
      'method': 'post',
      'layer': 'semantic',
      'content': memoryContent,
      'topic': '阅读偏好',
      'basis': quote,
    });
    final proposal = bridge.pending!;
    expect(
      await bridge.review(proposal, approve: true),
      'confirmation_required',
    );
    expect(
      await bridge.review(proposal, approve: true, confirmedQuote: '其他'),
      'confirmation_required',
    );
    expect((await call('memory', {'method': 'get'}))['items'], isEmpty);
    expect(
      await bridge.review(proposal, approve: true, confirmedQuote: quote),
      'saved',
    );
    final source = await db
        .customSelect('SELECT source_ref FROM memory_items WHERE forgotten=0')
        .getSingle();
    expect(source.read<String>('source_ref'), startsWith('development:dsh-'));
    Future<JsonMap> selection() async {
      final page = await call('memory', {'method': 'get'});
      return {
        'method': 'delete',
        'mode': 'forget',
        'selectionId': page['selectionId'],
        'items': [
          {'itemId': (page['items'] as List).single['itemId']},
        ],
      };
    }

    final old = await selection();
    await openFull();
    expect((await call('memory', old))['code'], 'invalid_selection');
    final selected = await call('memory', await selection());
    expect(selected['status'], 'pending');
    final memoryProposal = bridge.pending!.business!;
    expect(memoryProposal.memoryItems.single['content'], memoryContent);
    expect(memoryProposal.memoryItems.single['topic'], '阅读偏好');
    expect(
      await bridge.review(
        bridge.pending!,
        approve: true,
        confirmDeletion: true,
      ),
      'saved',
    );
    final receipt =
        (await call('proposalStatus', {
              'proposalId': selected['proposalId'],
            }))['result']
            as JsonMap;
    expect(receipt['status'], 'success');
    expect(
      (await call('mission', {
        'method': 'get',
        'scope': 'operation',
        'operationId': receipt['operationId'],
      }))['status'],
      'success',
    );
    expect((await call('memory', {'method': 'get'}))['items'], isEmpty);
  });

  test('执行结束必须由用户核实原话，提交后保留事实', () async {
    await openFull();
    final today = DateTime.now()
        .toUtc()
        .add(const Duration(hours: 8))
        .toIso8601String()
        .substring(0, 10);
    await approve('mission', {
      'method': 'post',
      'title': '练习',
      'scheduledDate': today,
      'plannedMinutes': 20,
    });
    final id = (await missions.findScheduledOn(
      scheduledDate: today,
    )).single.mission.id;
    await approve('mission', {
      'method': 'post',
      'scope': 'execution',
      'missionId': id,
      'type': 'START',
      'basis': null,
    });
    const quote = '练习完成了';
    await approve('mission', {
      'method': 'post',
      'scope': 'execution',
      'missionId': id,
      'type': 'END',
      'report': 'COMPLETED',
      'basis': quote,
    }, quote: quote);
    expect((await missions.findDetail(missionId: id))!.endEvent!.reason, quote);
  });

  test(
    '真实模型通过 MCP 读取技能并展开单双周课表',
    () async {
      final calls = <String>[];
      final model = HttpOverrides.runZoned(
        () => DeepSeekMessagesModel(
          apiKey: Platform.environment['MISSIONBOOK_TEST_KEY']!,
          endpoint: Uri.parse(
            '${Platform.environment['MISSIONBOOK_TEST_BASE']!}/v1/messages',
          ),
          model: Platform.environment['MISSIONBOOK_TEST_MODEL']!,
          maxTokens: 2048,
        ),
        createHttpClient: _RealHttp().createHttpClient,
      );
      final loop = AgentLoop(
        model: model,
        systemPrompt: '你是开发环境中的助手。请按需加载相关操作指南，使用 MissionBook 工具完成用户任务。待确认时停止。',
        tools: [
          for (final tool in bridge.tools)
            AgentTool(
              definition: tool.definition,
              readOnly: tool.readOnly,
              execute: (args, _) async {
                final name = tool.definition.name;
                calls.add(name);
                final result = await rpc('tools/call', {
                  'name': name,
                  'arguments': args,
                });
                final body =
                    (result['content'] as List).first['text'] as String;
                return result['isError'] == true
                    ? ToolOutput.failure('mcp', body)
                    : ToolOutput.success(body);
              },
            ),
        ],
        authorize: (_, _, _) async => const ToolDecision.allow(),
      );
      try {
        final result = await loop.run(
          input:
              '请将模拟课表导入为固定任务。第一周周一是2027年3月1日，第一到第三周的单周周一08:00到09:40上高等数学，双周周三13:00到14:30上实验，无调休。请送审后等我确认。',
        );
        expect(
          result.reason,
          AgentStopReason.completed,
          reason: '${result.failure?.code} $calls',
        );
        expect(calls, containsAllInOrder(['skill', 'previewFixed']));
        final proposal = bridge.pending!;
        expect(await missions.findScheduledOn(scheduledDate: date), isEmpty);
        expect(await bridge.review(proposal, approve: true), 'saved');
        for (final (day, title, time, minutes) in [
          (date, '高等数学', '08:00', 100),
          ('2027-03-10', '实验', '13:00', 90),
          ('2027-03-15', '高等数学', '08:00', 100),
        ]) {
          final row = (await missions.findScheduledOn(
            scheduledDate: day,
          )).single;
          expect(row.mission.title, title);
          expect(
            FixedScheduleImport.localTime(row.schedule.fixedStartAt),
            time,
          );
          expect(row.schedule.plannedDurationMinutes, minutes);
        }
      } finally {
        await loop.close();
        model.close();
      }
    },
    skip: Platform.environment['MISSIONBOOK_TEST_KEY'] == null,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test('真实回环 MCP 发现、读取技能、拒绝越权、人工保存与重复导入', () async {
    expect((await rpc('initialize', {}, auth: false))['http'], 403);
    expect((await rpc('initialize', {}, browser: true))['http'], 403);
    expect(
      (await rpc('initialize', {
        'protocolVersion': '2025-06-18',
      }))['protocolVersion'],
      '2025-06-18',
    );
    final tools = (await rpc('tools/list', {}))['tools'] as List;
    expect(
      tools.map((e) => e['name']),
      unorderedEquals([
        'skill',
        'mission',
        'previewFixed',
        'proposalStatus',
      ]),
    );
    final guide = await rpc('tools/call', {
      'name': 'skill',
      'arguments': {'name': 'missionbook-timetable'},
    });
    expect(guide['content'].toString(), contains('单双周'));
    expect(
      (await call('skill', {'method': 'get', 'name': '../private'}))['ok'],
      false,
    );
    const batch = {
      'items': [math, lab],
    };
    final proposed = await call('previewFixed', batch);
    expect(proposed['status'], 'pending', reason: proposed.toString());
    final pending = bridge.pending!;
    final id = {'proposalId': proposed['proposalId']};
    expect((await call('commit', id))['ok'], false);
    expect(
      (await call('mission', {
        'method': 'get',
        'scope': 'schedule',
        'date': date,
      }))['items'],
      isEmpty,
    );
    expect(await bridge.review(pending, approve: true), 'saved');
    expect(await bridge.review(pending, approve: true), 'expired');
    expect((await call('proposalStatus', id))['status'], 'saved');
    expect((await call('previewFixed', batch))['status'], 'duplicate');
    final rows = await missions.findScheduledOn(scheduledDate: date);
    expect(rows, hasLength(2));
    final course = rows.singleWhere((e) => e.mission.title == '高等数学');
    expect(course.schedule.timePolicy, TimePolicy.fixed);
    expect(course.schedule.fixedStartAt, DateTime.utc(2027, 3, 1));
    expect(course.schedule.plannedDurationMinutes, 100);
    expect(course.mission.location, '201');
    expect(
      (await call('mission', {
        'method': 'get',
        'scope': 'schedule',
        'date': date,
      }))['items'].toString(),
      contains('08:00'),
    );
  });
  test('拒绝无效日期、重复、重叠，预览后发生冲突则整批回滚', () async {
    for (final bad in [
      {...math, 'date': '2027-02-30'},
      {...math, 'end': '07:59'},
      math,
      {...lab, 'extra': 1},
    ]) {
      expect(
        (await call('previewFixed', {
          'items': [math, bad],
        }))['ok'],
        false,
      );
    }
    final overlap = {...math, 'title': '冲突课程'};
    expect(
      (await call('previewFixed', {
        'items': [math, overlap],
      }))['status'],
      'blocked',
    );
    await call('previewFixed', {
      'items': [math, lab],
    });
    final other = FixedScheduleImport(missions);
    await other.commit((await other.prepare([overlap])).plan!);
    expect(await bridge.review(bridge.pending!, approve: true), 'blocked');
    expect(await missions.findScheduledOn(scheduledDate: date), hasLength(1));
  });
  test('提交途中断开并重连，未知结果必须先由用户核实', () async {
    await bridge.close();
    final service = _DeferredImport(missions);
    bridge = MissionBookBridge(service, LocalMcpEndpoint());
    await bridge.open();
    const batch = {
      'items': [math],
    };
    await bridge.invoke('previewFixed', batch);
    final plan = bridge.pending!;
    final review = bridge.review(plan, approve: true);
    final closing = bridge.close();
    final reopening = bridge.open();
    expect(bridge.active, isFalse);
    service.result.completeError(StateError('模拟回执丢失'));
    expect(await review, 'outcome_unknown');
    await closing;
    await reopening;
    expect(bridge.uncertainProposal, same(plan));
    expect(
      (await bridge.invoke('previewFixed', batch)).errorCode,
      'outcome_unknown',
    );
    bridge.reconcileUnknown(plan.id, applied: false);
    final receipt = await bridge.invoke('proposalStatus', {
      'proposalId': plan.id,
    });
    expect(jsonDecode(receipt.text)['status'], 'not_applied');
    expect((await bridge.invoke('previewFixed', batch)).isError, false);
  });

  test('关闭重连保留回执、撤销未确认提案并防止重复提交', () async {
    Future<void> reconnect() async {
      patch = await bridge.open();
      uri = Uri.parse(RegExp(r'url: (\S+)').firstMatch(patch)![1]!);
    }

    const batch = {
      'items': [math],
    };
    final first =
        jsonDecode((await bridge.invoke('previewFixed', batch)).text)
            as JsonMap;
    expect(await bridge.review(bridge.pending!, approve: false), 'cancelled');
    final rejectedId = first['proposalId'] as String;
    await bridge.close();
    await reconnect();
    expect(
      jsonDecode(
        (await bridge.invoke('proposalStatus', {
          'proposalId': rejectedId,
        })).text,
      )['status'],
      'cancelled',
    );
    await call('previewFixed', batch);
    final stale = bridge.pending!;
    await bridge.close();
    expect(await bridge.review(stale, approve: true), 'expired');
    expect(await missions.findScheduledOn(scheduledDate: date), isEmpty);
    await reconnect();
    expect(
      jsonDecode(
        (await bridge.invoke('proposalStatus', {'proposalId': stale.id})).text,
      )['status'],
      'cancelled',
    );
    final saved = await bridge.invoke('previewFixed', {
      'items': [math],
    });
    final savedId = (jsonDecode(saved.text) as JsonMap)['proposalId'] as String;
    expect(await bridge.review(bridge.pending!, approve: true), 'saved');
    await bridge.close();
    await reconnect();
    expect(
      jsonDecode(
        (await bridge.invoke('proposalStatus', {'proposalId': savedId})).text,
      )['status'],
      'saved',
    );
    expect(await missions.findScheduledOn(scheduledDate: date), hasLength(1));
    await bridge.close();
    await expectLater(rpc('tools/list', {}), throwsA(isA<IOException>()));
  });
  test(
    '隔离 DSH 使用启动配置实际发现应用 MCP 工具',
    () async {
      final dir = await Directory.systemTemp.createTemp('mb-dsh-test-');
      final runtime = NativeDevelopmentRuntime(
        runtimeDirResolver: () async => dir.path,
        environment: {
          ...Platform.environment,
          'USERPROFILE': dir.path,
          'HOME': dir.path,
        },
      );
      final interop = DevelopmentInterop(runtime, bridge, onChanged: () {});
      await bridge.close();
      await interop.setEnabled(true);
      interop.fullAccess = true;
      try {
        final url = await interop.start(DevelopmentBackend.proot);
        for (var i = 0; i < 100 && !bridge.connected; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(bridge.connected, true);
        await HttpOverrides.runZoned(() async {
          final client = await DshClient.connect(launchUrl: url);
          try {
            final session = await client.createSession(cwd: dir.path);
            final catalog = await client.listSkills(session.sessionId);
            expect(
              catalog.map((s) => s.name),
              containsAll(bridge.skills.skills.map((e) => e.name)),
            );
          } finally {
            await client.close();
          }
        }, createHttpClient: _RealHttp().createHttpClient);
      } finally {
        await interop.setEnabled(false);
        expect(bridge.active, false);
        await runtime.stop();
        await dir.delete(recursive: true);
      }
    },
    skip: Platform.environment['MISSIONBOOK_TEST_LOCAL_DSH'] != '1',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

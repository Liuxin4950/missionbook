import 'dart:async';
import 'dart:convert';
import 'package:agent_core/agent_core.dart';
import 'package:flutter/foundation.dart';
import 'bridge_business.dart';
import 'planning_skills.dart';
import '../../domain/entities/mission_entities.dart';
import 'fixed_schedule_import.dart';

abstract interface class BridgeEndpoint {
  Future<String> listen(MissionBookBridge bridge);
  Future<void> close();
}

/// 两类提案共用同一审批队列、有效期和回执。调用者不能直接获得实际写工具。
class BridgeProposal {
  BridgeProposal.fixed(ScheduleProposal plan)
    : schedule = plan,
      business = null,
      id = plan.id;
  BridgeProposal.operation(BusinessProposal operation)
    : business = operation,
      schedule = null,
      id = operation.id;
  final ScheduleProposal? schedule;
  final BusinessProposal? business;
  final String id;
  final expiresAt = DateTime.now().add(const Duration(minutes: 15));
}

class MissionBookBridge extends ChangeNotifier {
  MissionBookBridge(this._service, this._endpoint, {this.createBusiness});
  final FixedScheduleImport _service;
  final BridgeEndpoint _endpoint;
  final BridgeBusiness Function()? createBusiness;
  BridgeBusiness? _business;
  bool get full => _business != null;
  late SkillCatalog skills;
  late List<AgentTool> tools;

  void _configure(bool fullAccess) {
    if (fullAccess && createBusiness == null) throw StateError('完整业务工具不可用');
    final business = _business = fullAccess ? createBusiness!() : null;
    skills = developmentSkills(
      full: full,
      hasContextTools: business?.factory.hasContextTools ?? false,
    );
    tools = List.unmodifiable([
      ...skills.tools,
      if (business == null)
        _operation(
          'mission',
          '查看指定日的任务名称、时刻和分钟数（上海时间）。仅支持 method=get, scope=schedule。',
          {
            'type': 'object',
            'additionalProperties': false,
            'required': ['method', 'date'],
            'properties': {
              'method': {
                'type': 'string',
                'enum': ['get'],
              },
              'scope': {
                'type': 'string',
                'enum': ['schedule'],
              },
              'date': {'type': 'string', 'description': 'YYYY-MM-DD'},
            },
          },
          (args) => _service.day(args['date'] as String),
        )
      else
        for (final tool in business.catalog.tools)
          if (tool.readOnly)
            tool
          else
            _operation(
              tool.definition.name,
              '${tool.definition.description} 仅只读查询直接返回；写入请求送审，凭 proposalId 查询 proposalStatus。',
              tool.definition.inputSchema,
              (args) async {
                if (tool.isReadOnly(args)) {
                  final out = await tool.execute(
                    args,
                    business.context(_token),
                  );
                  return jsonDecode(out.text) as JsonMap;
                }
                return _submitOperation(business, tool, args);
              },
              write: true,
              readOnlyWhen: tool.readOnlyWhen,
            ),
      _operation(
        'previewFixed',
        '预览固定任务并送入 MissionBook 等待用户确认。课表导入先 skill(method="get", name="missionbook-timetable") 读取指南。',
        FixedScheduleImport.schema,
        _preview,
        write: true,
      ),
      _operation(
        'proposalStatus',
        '按提案编号核对应用内的确认和保存结果。',
        _field('proposalId', '送审时返回的编号'),
        (args) async {
          final receipt = _results[args['proposalId']];
          if (receipt == null || (!full && receipt.containsKey('tool'))) {
            return {'status': 'unknown'};
          }
          return receipt;
        },
      ),
    ]);
    if (tools.map((t) => t.definition.name).toSet().length != tools.length) {
      throw StateError('互通工具重名');
    }
  }

  static JsonMap _field(String name, String description) => {
    'type': 'object',
    'additionalProperties': false,
    'required': [name],
    'properties': {
      name: {'type': 'string', 'description': description},
    },
  };
  static AgentTool _operation(
    String name,
    String description,
    JsonMap schema,
    Future<JsonMap> Function(JsonMap) handle, {
    bool write = false,
    bool Function(Map<String, Object?> input)? readOnlyWhen,
  }) => AgentTool(
    definition: ToolDefinition(
      name: name,
      description: description,
      inputSchema: schema,
    ),
    readOnly: !write,
    readOnlyWhen: readOnlyWhen,
    execute: (input, _) async =>
        ToolOutput.success(jsonEncode(await handle(input))),
  );

  final _results = <String, JsonMap>{};
  Timer? _timer;
  BridgeProposal? _pending;
  BridgeProposal? get pending => _pending;
  bool _preparing = false;
  CancellationToken _token = CancellationToken();
  final _requests = <Future<ToolOutput>>{};
  BridgeProposal? _uncertainProposal;
  BridgeProposal? get uncertainProposal => _uncertainProposal;
  bool _disposed = false;
  bool _saving = false;
  Future<String>? _reviewing;
  bool get saving => _saving;
  bool _active = false;
  bool get active => _active;
  bool _connected = false;
  bool get connected => _connected;
  int _generation = 0;
  String? _patch;
  Future<String>? _opening;
  Future<void>? _closing;
  Future<String> open({bool fullAccess = false}) async {
    if (_disposed) throw StateError('互通已释放');
    final closing = _closing;
    if (closing != null) await closing;
    if (_disposed) throw StateError('互通已释放');
    if (_patch != null) return _patch!;
    return _opening ??= _open(fullAccess).whenComplete(() => _opening = null);
  }

  Future<String> _open(bool fullAccess) async {
    if (_patch != null) return _patch!;
    final generation = ++_generation;
    _configure(fullAccess);
    _token = CancellationToken();
    final patch = await _endpoint.listen(this);
    if (generation != _generation) throw StateError('互通已取消');
    _active = true;
    _patch = patch;
    notifyListeners();
    return patch;
  }

  void markConnected() {
    if (!_active || _connected) return;
    _connected = true;
    notifyListeners();
  }

  Future<ToolOutput> invoke(String name, JsonMap args) {
    final future = _invoke(name, args);
    _requests.add(future);
    return future.whenComplete(() => _requests.remove(future));
  }

  Future<ToolOutput> _invoke(String name, JsonMap args) async {
    if (!_active) return ToolOutput.failure('inactive', '互通未开启');
    final tool = tools.where((t) => t.definition.name == name).firstOrNull;
    if (tool == null) return ToolOutput.failure('unknown_tool', '未知操作');
    try {
      final invalid = tool.validateInput(args);
      if (invalid != null) return ToolOutput.failure('invalid_input', invalid);
      final generation = _generation;
      final context =
          _business?.context(_token) ??
          ToolContext(callId: name, cancellation: _token);
      final ToolOutput output;
      if (tool.isReadOnly(args)) {
        output = await tool.execute(args, context);
      } else {
        if (_uncertainProposal != null) {
          throw const ToolRejected('outcome_unknown', '上次结果未确认，请在应用内核对实际数据');
        }
        if (_preparing || _pending != null || _saving) {
          throw const ToolRejected('busy', '已有操作等待处理');
        }
        _preparing = true;
        try {
          // 与调用者的可变对象断开，用户看到和提交的始终是同一份内容。
          output = await tool.execute(
            jsonDecode(jsonEncode(args)) as JsonMap,
            context,
          );
        } finally {
          _preparing = false;
        }
      }
      if (generation != _generation) {
        throw const ToolRejected('inactive', '连接已关闭');
      }
      return output;
    } on ArgumentError catch (e) {
      return ToolOutput.failure('invalid_input', e.message.toString());
    } on ToolRejected catch (e) {
      return ToolOutput.failure(e.code, e.message);
    } catch (_) {
      return ToolOutput.failure('failed', '操作失败，请核对输入和应用状态');
    }
  }

  Future<JsonMap> _preview(JsonMap args) async {
    final generation = _generation;
    final draft = await _service.prepare(args['items'] as List);
    if (draft.conflicts.isNotEmpty) {
      return {'status': 'blocked', 'conflicts': draft.conflicts};
    }
    final plan = draft.plan;
    if (plan == null) return {'status': 'duplicate', 'skipped': draft.skipped};
    return _enqueue(generation, BridgeProposal.fixed(plan), {
      'count': plan.items.length,
      'skipped': draft.skipped,
    });
  }

  Future<JsonMap> _submitOperation(
    BridgeBusiness business,
    AgentTool tool,
    JsonMap args,
  ) async {
    final generation = _generation;
    final proposal = await business.prepare(
      tool,
      args,
      business.context(_token),
    );
    return _enqueue(generation, BridgeProposal.operation(proposal), {
      'tool': proposal.name,
    });
  }

  JsonMap _enqueue(int generation, BridgeProposal plan, JsonMap details) {
    if (!_active || generation != _generation) {
      throw const ToolRejected('inactive', '连接已关闭');
    }
    _pending = plan;
    if (_results.length >= 32) _results.remove(_results.keys.first);
    final result = _results[plan.id] = {
      'status': 'pending',
      'proposalId': plan.id,
      ...details,
    };
    _timer = Timer(
      plan.expiresAt.difference(DateTime.now()),
      () => _finish(plan, {'status': 'expired'}),
    );
    notifyListeners();
    return result;
  }

  Future<JsonMap> _commit(BridgeProposal plan, String? quote) async {
    if (plan.business case final business?) {
      return _business!.commit(business, quote);
    }
    return {
      'status': await _service.commit(plan.schedule!) ? 'saved' : 'blocked',
    };
  }

  Future<String> review(
    BridgeProposal plan, {
    required bool approve,
    String? confirmedQuote,
    bool confirmDeletion = false,
  }) {
    if (_reviewing != null) return Future.value('expired');
    return _reviewing = _review(
      plan,
      approve: approve,
      confirmedQuote: confirmedQuote,
      confirmDeletion: confirmDeletion,
    ).whenComplete(() => _reviewing = null);
  }

  Future<String> _review(
    BridgeProposal plan, {
    required bool approve,
    String? confirmedQuote,
    bool confirmDeletion = false,
  }) async {
    if (!identical(plan, _pending) || _saving || !_active) return 'expired';
    if (!DateTime.now().isBefore(plan.expiresAt)) {
      return _finish(plan, {'status': 'expired'});
    }
    if (approve &&
        (plan.business?.quote != confirmedQuote ||
            plan.business?.irreversible == true && !confirmDeletion)) {
      return 'confirmation_required';
    }
    _timer?.cancel();
    if (!approve) return _finish(plan, {'status': 'cancelled'});
    _saving = true;
    notifyListeners();
    JsonMap receipt;
    try {
      receipt = await _commit(plan, confirmedQuote);
    } on ToolRejected catch (e) {
      receipt = {'status': 'blocked', 'code': e.code, 'message': e.message};
    } catch (_) {
      receipt = {
        'status': 'outcome_unknown',
        'message': '结果未确认，请核对应用中的实际数据，勿重试',
      };
    } finally {
      _saving = false;
    }
    return _finish(plan, receipt);
  }

  String _finish(BridgeProposal plan, JsonMap receipt) {
    final status = receipt['status'] as String;
    if (identical(plan, _pending)) {
      _uncertainProposal = status == 'outcome_unknown' ? plan : null;
      _pending = null;
      _results[plan.id] = {...?_results[plan.id], ...receipt};
      if (!_disposed) notifyListeners();
    }
    return status;
  }

  /// 解除未知结果写入的重试阻断。调用前必须在应用中逐项核实实际数据。
  void reconcileUnknown(String proposalId, {required bool applied}) {
    final proposal = _uncertainProposal;
    if (proposal == null || proposal.id != proposalId || _saving) {
      throw StateError('没有可核实的未知结果');
    }
    _uncertainProposal = null;
    _results[proposalId] = {
      ...?_results[proposalId],
      'status': applied ? 'saved' : 'not_applied',
      'message': applied ? '用户已核实写入完成' : '用户已核实未写入',
      'reconciled': true,
    };
    notifyListeners();
  }

  Future<void> close() => _closing ??= _close().whenComplete(() {
    _closing = null;
  });

  Future<void> _close() async {
    _generation++;
    _active = false;
    _connected = false;
    _token.cancel();
    _patch = null;
    _timer?.cancel();
    final pending = _pending;
    if (pending != null && !_saving) {
      _finish(pending, {'status': 'cancelled'});
    }
    if (!_disposed) notifyListeners();
    try {
      await Future.wait<void>([_endpoint.close(), ..._requests, ?_reviewing]);
    } finally {
      _business = null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(close());
    super.dispose();
  }
}

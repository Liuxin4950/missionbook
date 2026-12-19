import 'dart:convert';
import 'package:agent_core/agent_core.dart';
import 'package:uuid/uuid.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/repositories/repositories.dart';
import '../analysis/analysis_service.dart';
import 'assistant_planning_scope.dart';
import 'assistant_tool_factory.dart';
import 'assistant_tools.dart';
import 'fixed_schedule_import.dart';

/// 一个 DSH 进程对应一个业务会话。与规划聊天共享工具工厂，不共享消息、审批或清单编号。
class BridgeBusiness {
  BridgeBusiness(this.factory, AnalysisModel analyze) {
    catalog = factory.bind(
      resolveCall: (id) => _approved[id]!,
      userStatement: () => _statement,
      userMessageId: () => null,
      memoryReview: () => _review,
      analyze: analyze,
    );
  }

  final AssistantToolFactory factory;
  late final AssistantTools catalog;
  final sessionId = 'dsh-${const Uuid().v4()}';
  final _approved = <String, PreparedToolCall>{};
  String _statement = '';
  MemoryReview? _review;

  ToolContext context(CancellationToken token) => ToolContext(
    sessionId: sessionId,
    callId: const Uuid().v4(),
    cancellation: token,
  );

  Future<BusinessProposal> prepare(
    AgentTool tool,
    JsonMap args,
    ToolContext context,
  ) async {
    final name = tool.definition.name;
    final resolved = resolveToolCall(name, args);
    final canonicalName = resolved.legacyName;
    final canonicalArgs = resolved.input;
    final quote =
        switch (canonicalName) {
              'completeHistory' => canonicalArgs['statement'],
              'planMissions' => canonicalArgs['executionBasis'],
              'executeMission' ||
              'reportExecution' ||
              'correctExecutionTime' ||
              'saveMemory' ||
              'retryAnalysis' => canonicalArgs['basis'],
              _ => null,
            }
            as String?;
    if ((quote != null && quote.trim().isEmpty) ||
        (quote == null &&
            (canonicalName == 'executeMission' &&
                    canonicalArgs['type'] == 'END' ||
                canonicalName == 'retryAnalysis' &&
                    canonicalArgs['closing'] == true))) {
      throw const ToolRejected('user_basis_required', '请提供本次操作的用户原话');
    }
    final prepared = await catalog.prepare(
      name,
      args,
      sessionId: sessionId,
      awaitingUserStatement: true,
      planningScope: canonicalName == 'planMissions' &&
              canonicalArgs['basis'] != null
          ? _goalScope(canonicalArgs)
          : null,
    );
    final conflicts =
        prepared.snapshot['planConflicts'] as List<ScheduleConflict>?;
    if (conflicts != null && conflicts.isNotEmpty) {
      throw ToolRejected(
        'conflict',
        conflicts.take(20).map((e) => '${e.itemId} ${e.message}').join('\n'),
      );
    }
    final proposal = BusinessProposal._(tool, context, prepared, quote);
    if (canonicalName != 'executeMission' || canonicalArgs['type'] != 'END') {
      _validate(proposal);
    }
    return proposal;
  }

  // 普通日程没有目标窗口。显式携带规划依据时按实际提案日期固定目标和版本。
  AssistantPlanningScope _goalScope(JsonMap args) {
    final rawItems = args['items'];
    if (rawItems is! List) {
      throw const ToolRejected('invalid_input', 'items 必须是任务数组');
    }
    final rawBasis = args['basis'];
    final goalId = rawBasis is Map ? rawBasis['goalId'] : null;
    if (goalId is! String || goalId.trim().isEmpty) {
      throw const ToolRejected('invalid_input', 'basis.goalId 必须是非空目标编号');
    }
    final dates = [
      for (final item in rawItems)
        if (item is Map && item['scheduledDate'] is String)
          item['scheduledDate'] as String,
    ]..sort();
    if (dates.isEmpty) {
      return AssistantPlanningScope.forGoal(
        goalId: goalId,
        mode: AssistantPlanningMode.adaptive,
        now: (factory.clock ?? DateTime.now)(),
        timeZone: defaultScheduleTimeZone,
        days: 14,
      );
    }
    validateScheduledDate(dates.first);
    return AssistantPlanningScope.forWindow(
      goalId: goalId,
      mode: AssistantPlanningMode.rolling,
      startDate: dates.first,
      timeZone: defaultScheduleTimeZone,
      days: 14,
    );
  }

  void _validate(BusinessProposal proposal) {
    final p = proposal._prepared;
    final detail = p.snapshot['detail'] as MissionDetail?;
    final invalid = catalog.validate(
      proposal.name,
      p.input,
      planningScope: p.scope,
      originals:
          p.snapshot['planOriginals'] as Map<String, MissionDetail>? ??
          (detail == null ? const {} : {detail.mission.id: detail}),
    );
    if (invalid != null) throw ToolRejected('invalid_input', invalid);
  }

  /// 仅在本机确认后调用。原话只在本次执行期间可用，远程参数不能自行确认为用户事实。
  Future<JsonMap> commit(
    BusinessProposal proposal,
    String? confirmedQuote,
  ) async {
    final context = proposal._context;
    if (context.sessionId != sessionId ||
        proposal.quote != confirmedQuote ||
        _approved.isNotEmpty) {
      throw const ToolRejected('invalid_review', '确认内容已变化');
    }
    _approved[context.callId] = proposal._prepared;
    _statement = confirmedQuote ?? '';
    try {
      _validate(proposal);
      if (proposal.canonicalName == 'manageMemory') {
        final canonicalInput = proposal.canonicalInput;
        _review = (
          sessionId: sessionId,
          operationId: const Uuid().v5(
            Namespace.url.value,
            context.idempotencyKey,
          ),
          selectionId: canonicalInput['selectionId'] as String,
          itemIds: [
            for (final item in canonicalInput['items'] as List)
              item['itemId'] as String,
          ],
        );
      }
      ToolOutput output;
      try {
        output = await proposal._tool.execute(
          proposal._prepared.input,
          context,
        );
      } on ToolRejected {
        rethrow;
      } catch (_) {
        final receipt = await catalog.recoverOutcome(
          toolName: proposal.name,
          idempotencyKey: context.idempotencyKey,
          input: proposal._prepared.input,
        );
        if (receipt == null) rethrow;
        output = receipt;
      }
      final value = jsonDecode(output.text) as JsonMap;
      final blocked =
          output.isError ||
          value['ok'] == false ||
          value['saved'] == false ||
          value['status'] == 'blocked';
      return {
        'status': blocked
            ? 'blocked'
            : value['queued'] == true
            ? 'queued'
            : value['status'] == 'unchanged'
            ? 'unchanged'
            : 'saved',
        'result': value,
      };
    } finally {
      _approved.clear();
      _statement = '';
      _review = null;
    }
  }
}

/// 供界面核实的只读投影。执行器及原业务快照不交给界面或远端。
class BusinessProposal {
  BusinessProposal._(this._tool, this._context, this._prepared, this.quote)
    : input = freezeJsonObject(_prepared.input);
  final AgentTool _tool;
  final ToolContext _context;
  final PreparedToolCall _prepared;
  final JsonMap input;
  final String? quote;
  String get id => _context.callId;
  String get name => _tool.definition.name;
  ResolvedToolCall? get _resolved => tryResolveToolCall(name, input);
  String get canonicalName => _resolved?.legacyName ?? name;
  Map<String, Object?> get canonicalInput => _resolved?.input ?? input;
  bool get irreversible {
    final cn = canonicalName;
    final ci = canonicalInput;
    return cn == 'manageMemory' ||
        cn == 'manageMissions' && ci['action'] == 'delete' ||
        cn == 'manageGoal' &&
            const {'delete', 'detach', 'deleteFuture', 'purge'}.contains(
              ci['action'],
            );
  }
  String? get target =>
      _prepared.snapshot['targetTitle'] as String? ??
      (_prepared.snapshot['detail'] as MissionDetail?)?.mission.title;
  List<MissionDetail> get targets =>
      (_prepared.snapshot['maintenance'] as MissionMaintenanceProposal?)
          ?.items ??
      _prepared.snapshot['historyMissions'] as List<MissionDetail>? ??
      const [];
  List<Map<String, Object?>> get memoryItems =>
      (_prepared.snapshot['memoryItems'] as List?)
          ?.cast<Map<String, Object?>>() ??
      const [];
  int get excluded =>
      (_prepared.snapshot['historyExcluded'] as List?)?.length ?? 0;
}

import 'dart:convert';

import '../../domain/entities/proactive_inbox.dart';
import '../../domain/rules/execution_event_rules.dart';
import '../goals/goal_service.dart';
import '../missions/mission_service.dart';
import 'assistant_ports.dart';

/// 主动建议的生成结果；只有 `plan` 允许带草案 JSON。
class ProactiveGenerationResult {
  const ProactiveGenerationResult({
    required this.question,
    required this.quickReplies,
    this.draftPlanJson,
  });

  final String question;
  final List<String> quickReplies;
  final String? draftPlanJson;
}

/// 模型输出不符合严格 JSON 契约时的可读失败；Orchestrator 据此写 failed。
final class ProactiveGenerationException implements Exception {
  const ProactiveGenerationException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 只读事实驱动的 headless 生成器：不接收写工具，不调用主会话。
class ProactivePlanner {
  ProactivePlanner({
    required MissionService missions,
    required GoalService goals,
    required UnifiedReader unifiedReader,
    required Future<String> Function(String prompt, {bool json}) model,
    DateTime Function()? clock,
    Future<String?> Function(String? goalId)? memoryContext,
  }) : _missions = missions,
       _goals = goals,
       _unifiedReader = unifiedReader,
       _model = model,
       _clock = clock ?? DateTime.now,
       _memoryContext = memoryContext;

  static const _maxQuestionLength = 500;
  static const _maxQuickReplies = 3;
  static const _maxQuickReplyLength = 80;
  static const _maxDraftPlanBytes = 16384;
  static const _maxDraftTitleLength = 120;
  static const _maxDraftItems = 100;
  static const _allowedKeys = {'question', 'quickReplies', 'draftPlan'};
  static final _datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  final MissionService _missions;
  final GoalService _goals;
  final UnifiedReader _unifiedReader;
  final Future<String> Function(String prompt, {bool json}) _model;
  final DateTime Function() _clock;
  final Future<String?> Function(String? goalId)? _memoryContext;

  Future<ProactiveGenerationResult> generate(ProactiveInboxItem item) async {
    final detail = await _missions.findDetail(missionId: item.missionId);
    if (detail == null) {
      throw const ProactiveGenerationException('关联任务已删除，无法生成主动建议');
    }
    final mission = await _unifiedReader.getMission(mission: item.missionId);
    final times = calculateExecutionTimes(
      detail.events,
      _clock().toUtc(),
      schedule: detail.schedule,
    );
    final facts = <String, Object?>{
      'today': _today(),
      'kind': item.kind.name,
      'mission': mission,
      'phase': detail.phase.name,
      'scheduledDate': detail.schedule.scheduledDate,
      'timeZone': detail.schedule.timeZone,
      'plannedDurationMinutes': detail.schedule.plannedDurationMinutes,
      'actualFocusMinutes': times.focus.inMinutes,
      'pausedMinutes': times.paused.inMinutes,
      'completedAt': detail.completionReport?.occurredAt.toIso8601String(),
      'completionReport': detail.completionReport?.userReportedResult?.name,
      'completionReportReason': detail.completionReport?.reason,
      'failureCount': detail.failures.length,
      'failures': [
        for (final failure in detail.failures.take(10))
          {
            'category': failure.userReasonCategory,
            'text': failure.userReasonText,
          },
      ],
      'evidenceCount': detail.effectiveEvidence.length,
      'evidenceDeadlineAt': detail.schedule.evidenceDeadlineAt
          ?.toIso8601String(),
    };
    if (item.kind == ProactiveInboxKind.recover) {
      final memory = await _memoryContext?.call(item.goalId);
      if (memory != null && memory.trim().isNotEmpty) {
        facts['memory'] = memory;
      }
    }
    if (item.kind == ProactiveInboxKind.plan) {
      final goalId = item.goalId;
      if (goalId == null) {
        throw const ProactiveGenerationException('缺少关联目标，无法规划下一步');
      }
      final goal = await _goals.findById(goalId);
      if (goal == null) {
        throw const ProactiveGenerationException('关联目标已删除，无法生成主动建议');
      }
      facts['goal'] = {
        'id': goal.id,
        'title': goal.title,
        'description': goal.description,
        'why': goal.why,
      };
      facts['planningReview'] = await _unifiedReader.planningReview(
        goalId: goalId,
        limit: 20,
      );
    }
    final raw = await _model(_prompt(item.kind, facts), json: true);
    return _parse(item.kind, raw);
  }

  String _prompt(ProactiveInboxKind kind, Map<String, Object?> facts) {
    final header =
        '你是任务助手。只依据下面提供的只读事实生成主动建议，不要调用任何工具，'
        '不要编造不存在的事实。\n事实（JSON）：${jsonEncode(facts)}\n'
        '只输出一个 JSON 对象，不要输出 Markdown 或额外说明。';
    return switch (kind) {
      ProactiveInboxKind.review =>
        '$header\n场景：任务已经结束且用户报告完成。\n输出要求：\n'
            '1. 键只能是 question、quickReplies，禁止 draftPlan。\n'
            '2. question 先用一句话复盘本次执行，再提出 1 个下一步确认问句；'
            '非空且不超过 $_maxQuestionLength 字。\n'
            '3. quickReplies 为 1–$_maxQuickReplies 个可直接回复的选项，'
            '每项不超过 $_maxQuickReplyLength 字。',
      ProactiveInboxKind.recover =>
        '$header\n场景：任务未完成或有失败记录，需要先诊断卡点。事实中的 '
            'actualFocusMinutes/pausedMinutes/plannedDurationMinutes 是实际专注、'
            '暂停与计划时长；failures 是失败原因；evidenceCount/evidenceDeadlineAt '
            '是材料数量与截止；memory 是相关只读记忆。\n输出要求：\n'
            '1. 键只能是 question、quickReplies，禁止 draftPlan。\n'
            '2. question 只提出 1 个具体卡点短问句，可引用事实中的时长/失败原因；'
            '非空且不超过 $_maxQuestionLength 字。\n'
            '3. quickReplies 为 2–3 个具体、可执行的恢复动作，'
            '每项不超过 $_maxQuickReplyLength 字。\n'
            '4. 禁止泛泛安慰，禁止直接排新周计划。',
      ProactiveInboxKind.plan =>
        '$header\n场景：目标下的任务已经完成，需要复盘并规划下一段 7 天。\n输出要求：\n'
            '1. 键只能是 question、quickReplies、draftPlan。\n'
            '2. question 是 1 个复盘确认问句；非空且不超过 '
            '$_maxQuestionLength 字。\n'
            '3. quickReplies 为 1–$_maxQuickReplies 个选项，'
            '每项不超过 $_maxQuickReplyLength 字。\n'
            '4. draftPlan 可选，形如 {"title":"下一段计划","items":['
            '{"itemId":"唯一编号","kind":"CREATE|RESCHEDULE",'
            '"scheduledDate":"YYYY-MM-DD","title":"任务标题",'
            '"missionId":"仅 RESCHEDULE 必填"}]}；'
            'items 为 1–$_maxDraftItems 项，日期使用事实中的 today 往后 7 天。',
    };
  }

  ProactiveGenerationResult _parse(ProactiveInboxKind kind, String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const ProactiveGenerationException('AI 返回内容不是有效的 JSON 对象');
    }
    if (decoded is! Map) {
      throw const ProactiveGenerationException('AI 返回内容不是有效的 JSON 对象');
    }
    if (!decoded.keys.every(_allowedKeys.contains)) {
      throw const ProactiveGenerationException('AI 返回内容包含不允许的字段');
    }
    final rawQuestion = decoded['question'];
    if (rawQuestion is! String) {
      throw const ProactiveGenerationException('AI 返回内容缺少 question');
    }
    final question = rawQuestion.trim();
    if (question.isEmpty) {
      throw const ProactiveGenerationException('AI 返回的问句为空');
    }
    if (question.length > _maxQuestionLength) {
      throw const ProactiveGenerationException('AI 返回的问句过长');
    }
    final rawReplies = decoded['quickReplies'];
    if (rawReplies is! List || rawReplies.isEmpty) {
      throw const ProactiveGenerationException('AI 返回的快捷回复为空');
    }
    if (rawReplies.length > _maxQuickReplies) {
      throw const ProactiveGenerationException('AI 返回的快捷回复过多');
    }
    final quickReplies = <String>[
      for (final reply in rawReplies)
        if (reply is String && reply.length <= _maxQuickReplyLength)
          reply
        else
          throw const ProactiveGenerationException('AI 返回的快捷回复不合法'),
    ];
    final rawDraft = decoded['draftPlan'];
    String? draftPlanJson;
    if (rawDraft != null) {
      if (kind != ProactiveInboxKind.plan) {
        throw const ProactiveGenerationException('该场景不允许附带计划草案');
      }
      if (rawDraft is! Map) {
        throw const ProactiveGenerationException('AI 返回的计划草案不是 JSON 对象');
      }
      _validateDraft(rawDraft);
      draftPlanJson = jsonEncode(rawDraft);
      if (utf8.encode(draftPlanJson).length > _maxDraftPlanBytes) {
        throw const ProactiveGenerationException('AI 返回的计划草案过大');
      }
    }
    return ProactiveGenerationResult(
      question: question,
      quickReplies: List.unmodifiable(quickReplies),
      draftPlanJson: draftPlanJson,
    );
  }

  void _validateDraft(Map<dynamic, dynamic> draft) {
    final title = draft['title'];
    if (title is! String || title.trim().isEmpty) {
      throw const ProactiveGenerationException('计划草案缺少标题');
    }
    if (title.trim().length > _maxDraftTitleLength) {
      throw const ProactiveGenerationException('计划草案标题过长');
    }
    final items = draft['items'];
    if (items is! List || items.isEmpty || items.length > _maxDraftItems) {
      throw const ProactiveGenerationException('计划草案条目数量不合法');
    }
    for (final raw in items) {
      if (raw is! Map) {
        throw const ProactiveGenerationException('计划草案条目不是 JSON 对象');
      }
      final itemId = raw['itemId'];
      if (itemId is! String || itemId.trim().isEmpty) {
        throw const ProactiveGenerationException('计划草案条目缺少 itemId');
      }
      final kind = raw['kind'];
      if (kind != 'CREATE' && kind != 'RESCHEDULE') {
        throw const ProactiveGenerationException('计划草案条目的 kind 不合法');
      }
      final scheduledDate = raw['scheduledDate'];
      if (scheduledDate is! String || !_datePattern.hasMatch(scheduledDate)) {
        throw const ProactiveGenerationException(
          '计划草案条目的 scheduledDate 必须是 YYYY-MM-DD',
        );
      }
      if (kind == 'RESCHEDULE') {
        final missionId = raw['missionId'];
        if (missionId is! String || missionId.trim().isEmpty) {
          throw const ProactiveGenerationException(
            '计划草案的 RESCHEDULE 条目缺少 missionId',
          );
        }
      }
    }
  }

  String _today() => _clock().toIso8601String().substring(0, 10);
}
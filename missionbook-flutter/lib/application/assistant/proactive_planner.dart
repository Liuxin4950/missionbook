import 'dart:convert';

import 'package:timezone/timezone.dart' as tz;

import '../../domain/entities/proactive_inbox.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/rules/mission_misc_rules.dart';
import '../goals/goal_service.dart';
import '../missions/mission_service.dart';
import 'assistant_planning_scope.dart';
import 'assistant_settings.dart';
import 'assistant_ports.dart';

enum FlexibleFollowUpStage { evening, morning }

/// 主动跟进绑定当前排期版本与触发阶段，确保旧卡片不会代表新排期。
class FlexibleFollowUpIdentity {
  const FlexibleFollowUpIdentity({
    required this.missionId,
    required this.scheduleId,
    required this.stage,
  });

  static const _prefix = 'flexible-follow-up:';

  final String missionId;
  final String scheduleId;
  final FlexibleFollowUpStage stage;

  static String dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  String get id =>
      '$_prefix${base64Url.encode(utf8.encode(jsonEncode([missionId, scheduleId, stage.name])))}';

  static FlexibleFollowUpIdentity? fromItem(ProactiveInboxItem item) {
    if (!item.id.startsWith(_prefix) ||
        item.kind != ProactiveInboxKind.recover ||
        item.dedupeKey != item.id) {
      return null;
    }
    try {
      final encoded = item.id.substring(_prefix.length);
      final decoded = jsonDecode(utf8.decode(base64Url.decode(encoded)));
      if (decoded is! List ||
          decoded.length != 3 ||
          decoded[0] != item.missionId ||
          decoded[1] is! String ||
          decoded[2] is! String) {
        return null;
      }
      return FlexibleFollowUpIdentity(
        missionId: item.missionId,
        scheduleId: decoded[1] as String,
        stage: FlexibleFollowUpStage.values.byName(decoded[2] as String),
      );
    } on Object {
      return null;
    }
  }

  bool isCurrent(ScheduledMission detail, DateTime instant) {
    if (detail.mission.id != missionId ||
        detail.schedule.id != scheduleId ||
        detail.phase != MissionPhase.notStarted ||
        detail.mission.cancelledAt != null ||
        detail.schedule.timePolicy != TimePolicy.flexible ||
        detail.events.isNotEmpty) {
      return false;
    }
    final local = tz.TZDateTime.from(
      instant.toUtc(),
      tz.getLocation(detail.schedule.timeZone),
    );
    final today = dateKey(local);
    final minuteOfDay = local.hour * 60 + local.minute;
    return switch (stage) {
      FlexibleFollowUpStage.evening =>
        detail.schedule.scheduledDate == today && minuteOfDay >= 20 * 60 + 30,
      FlexibleFollowUpStage.morning =>
        missionAttention(detail.phase, detail.schedule, instant.toUtc()) ==
                MissionAttention.overdue &&
            minuteOfDay >= 8 * 60,
    };
  }
}

/// 主动编排决策等级：
/// - none：进度正常且未来排期充足，静默过期、零打扰
/// - directPlan：高置信度直接输出 1–2 周排期调整草案（无需多余追问）
/// - microQuestion：仅当缺失关键分支信息时抛出 1 个聚焦短问句
enum ProactiveDecision { none, directPlan, microQuestion }

/// 主动建议的生成结果；`plan` 与带目标的 `recover` 可附带草案 JSON。
class ProactiveGenerationResult {
  const ProactiveGenerationResult({
    required this.question,
    required this.quickReplies,
    this.draftPlanJson,
    this.decision = ProactiveDecision.microQuestion,
  });

  const ProactiveGenerationResult.noAction()
    : question = '',
      quickReplies = const [],
      draftPlanJson = null,
      decision = ProactiveDecision.none;

  final String question;
  final List<String> quickReplies;
  final String? draftPlanJson;
  final ProactiveDecision decision;

  bool get isNoAction => decision == ProactiveDecision.none;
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
    Future<Map<String, Object?>?> Function(String? goalId, String? topic)?
    planningProfile,
    this.customRole = _defaultRole,
    this.loadPersona,
  }) : _missions = missions,
       _goals = goals,
       _unifiedReader = unifiedReader,
       _model = model,
       _clock = clock ?? DateTime.now,
       _memoryContext = memoryContext,
       _planningProfile = planningProfile;

  static bool _defaultRole() => false;
  final bool Function() customRole;
  final Future<AssistantPersona> Function()? loadPersona;

  static const _maxQuestionLength = 500;
  static const _maxQuickReplies = 3;
  static const _maxQuickReplyLength = 80;
  static const _maxDraftPlanBytes = 16384;
  static const _maxDraftTitleLength = 120;
  static const _maxDraftItems = 100;
  static const _maxReasonLength = 300;
  static const _allowedKeys = {
    'decision',
    'question',
    'quickReplies',
    'draftPlan',
  };
  static final _datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  final MissionService _missions;
  final GoalService _goals;
  final UnifiedReader _unifiedReader;
  final Future<String> Function(String prompt, {bool json}) _model;
  final DateTime Function() _clock;
  final Future<String?> Function(String? goalId)? _memoryContext;
  final Future<Map<String, Object?>?> Function(String? goalId, String? topic)?
  _planningProfile;

  Future<ProactiveGenerationResult> generate(ProactiveInboxItem item) async {
    final initialPersona = loadPersona == null ? null : await loadPersona!();
    final useCustomRole = initialPersona != null
        ? (initialPersona.customMode ||
              initialPersona.customRole != null ||
              initialPersona.role == AssistantRole.reviewer)
        : customRole();
    final detail = await _missions.findDetail(missionId: item.missionId);
    if (detail == null) {
      throw const ProactiveGenerationException('关联任务已删除，无法生成主动建议');
    }
    final followUp = FlexibleFollowUpIdentity.fromItem(item);
    final triggerSignal =
        item.kind == ProactiveInboxKind.recover && followUp == null
        ? (item.id.contains(':stuck:')
              ? 'execution_stuck'
              : item.id.contains(':evidence:')
              ? 'evidence_near_deadline'
              : item.id.contains(':evidence-failed:')
              ? 'evidence_failed'
              : null)
        : null;
    final generatedAt = _clock().toUtc();
    if (followUp != null && !followUp.isCurrent(detail, generatedAt)) {
      return const ProactiveGenerationResult.noAction();
    }
    final mission = await _unifiedReader.getMission(mission: item.missionId);
    final times = detail.timesAt(generatedAt);
    final endEvent = detail.endEvent;
    final today = _dateInZone(generatedAt, detail.schedule.timeZone);
    final horizonEnd = AssistantPlanningScope.addDays(
      today,
      13,
      detail.schedule.timeZone,
    );
    final facts = <String, Object?>{
      'today': today,
      'horizonEnd': horizonEnd,
      'kind': item.kind.name,
      'triggerSignal': ?triggerSignal,
      if (followUp != null) 'followUpStage': followUp.stage.name,
      'mission': mission,
      'phase': detail.phase.name,
      'hasStartRecord': detail.hasStarted,
      'hasEndRecord': endEvent != null,
      'executionRecordCount': detail.events.length,
      'scheduledDate': detail.schedule.scheduledDate,
      'timeZone': detail.schedule.timeZone,
      'scheduleChangeReason': detail.schedule.changeReason,
      'scheduleChangedAt': detail.schedule.changedAt.toIso8601String(),
      'plannedDurationMinutes': detail.schedule.plannedDurationMinutes,
      'actualFocusMinutes': times.focus.inMinutes,
      'pausedMinutes': times.paused.inMinutes,
      'completedAt': endEvent?.occurredAt.toIso8601String(),
      'completionReport': endEvent?.userReportedResult?.name,
      'completionReportReason': endEvent?.reason,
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
    if (_planningProfile != null) {
      final profile = await _planningProfile(item.goalId, detail.mission.title);
      if (profile != null && profile.isNotEmpty) {
        facts['userProfile'] = profile;
      }
    } else if (item.kind == ProactiveInboxKind.recover) {
      final memory = await _memoryContext?.call(item.goalId);
      if (memory != null && memory.trim().isNotEmpty) {
        facts['memory'] = memory;
      }
    }
    final hasGoal = item.goalId != null && item.goalId!.trim().isNotEmpty;
    if (item.kind == ProactiveInboxKind.plan ||
        (item.kind == ProactiveInboxKind.recover && hasGoal)) {
      final goalId = item.goalId;
      if (goalId == null) {
        throw const ProactiveGenerationException('缺少关联目标，无法规划下一步');
      }
      final goal = await _goals.reader.findById(goalId);
      if (goal == null) {
        if (item.kind == ProactiveInboxKind.plan) {
          throw const ProactiveGenerationException('关联目标已删除，无法生成主动建议');
        }
      } else {
        facts['goal'] = {
          'id': goal.id,
          'title': goal.title,
          'description': goal.description,
          'why': goal.why,
        };
        facts['planningReview'] = await _unifiedReader.planningReview(
          goalId: goalId,
          windowStartDate: today,
          windowEndDate: horizonEnd,
          limit: 20,
        );
      }
    }
    final raw = await _model(
      _prompt(item, facts, useCustomRole: useCustomRole),
      json: true,
    );
    if (loadPersona != null && initialPersona != null) {
      final latestPersona = await loadPersona!();
      if (!initialPersona.sameBehavior(latestPersona)) {
        return const ProactiveGenerationResult.noAction();
      }
    }
    if (followUp != null) {
      final current = await _missions.findDetail(missionId: item.missionId);
      if (current == null || !followUp.isCurrent(current, _clock().toUtc())) {
        return const ProactiveGenerationResult.noAction();
      }
    }
    final result = _parse(item, raw);
    if (result.isNoAction) return result;
    if (followUp != null) {
      return _safeFollowUpResult(result, followUp.stage);
    }
    return result;
  }

  String _prompt(
    ProactiveInboxItem item,
    Map<String, Object?> facts, {
    required bool useCustomRole,
  }) {
    final hasGoal = item.goalId != null && item.goalId!.trim().isNotEmpty;
    final followUp = FlexibleFollowUpIdentity.fromItem(item);
    final header =
        '${useCustomRole ? '先检查角色正文是否明确承担此类主动跟进。若没有、用户偏好保持安静或不确定，直接输出 {"decision":"none","question":"","quickReplies":[]}。下列场景规则仅在角色允许主动跟进时适用。\n' : ''}'
        '评估是否需要跟进，最小化提问，'
        '充分利用自身领域知识库、userProfile（历史日均专注容量/耗时偏差/五层记忆）、'
        '已提交材料与未来 1–2 周排期事实进行判断。不要调用工具，不要编造事实。\n'
        '事实（JSON）：${jsonEncode(facts)}\n'
        '只输出一个 JSON 对象，不要输出 Markdown 或额外说明。';
    const draftSpec =
        'draftPlan 格式：{"title":"调整说明","items":[{'
        '"itemId":"唯一编号",'
        '"kind":"CREATE|RESCHEDULE|UPDATE|SKIP",'
        '"missionId":"RESCHEDULE/UPDATE/SKIP 时必填",'
        '"title":"CREATE 必填 / UPDATE 可选",'
        '"scheduledDate":"YYYY-MM-DD（CREATE/RESCHEDULE/UPDATE 必填；日期在 today 至 horizonEnd 内）",'
        '"plannedMinutes":30,'
        '"objective":"可选具体目标",'
        '"steps":["可选步骤"],'
        '"goalNodeId":"可选所属节点ID",'
        '"reason":"仅 SKIP 可选：如已被本次提交内容覆盖"'
        '}]}；CREATE 必须填正整数 plannedMinutes（结合 durationBiasRatio 估算）；items 1–$_maxDraftItems 项。';

    if (item.kind == ProactiveInboxKind.recover && followUp != null) {
      final phaseLabel = followUp.stage == FlexibleFollowUpStage.evening
          ? '今天原定任务的晚间确认'
          : '跨日后的任务恢复';
      return '$header\n场景：$phaseLabel。排期已到或已过，但没有 START 和 END 记录。'
          '无开始记录不代表任务未完成，不得声称用户没有做，也不得推断任务已完成。\n'
          '输出要求：\n'
          '1. 键只能是 decision、question、quickReplies，禁止 draftPlan。\n'
          '2. 若当前角色设定不允许主动跟进或用户偏好保持安静，直接输出 {"decision":"none","question":"","quickReplies":[]}。\n'
          '3. 若适合确认，用简短自然的问题核实任务是否实际完成；未完成时再询问是否改期或遇到卡点。\n'
          '4. 决定跟进时，快捷选项必须包含“已完成，补记记录”和“尚未完成，重新安排”，'
          '可再提供一个说明卡点的选项。\n'
          '5. 若当前排期带有 changeReason，只能把它作为最近一次变更原因，'
          '不能据此推断延期次数；避免重复给出相同顺延建议。';
    }

    final triggerHint = switch (facts['triggerSignal']) {
      'execution_stuck' => '\n触发线索：当前执行周期内暂停/延长多次（若当前角色设定不允许主动打扰或无需跟进，仍输出 none）。',
      'evidence_near_deadline' => '\n触发线索：举证材料临近截止（若当前角色设定不允许主动打扰或无需跟进，仍输出 none）。',
      'evidence_failed' => '\n触发线索：存在失败或材料超时记录（若当前角色设定不允许主动打扰或无需跟进，仍输出 none）。',
      _ => '',
    };

    return switch (item.kind) {
      ProactiveInboxKind.review =>
        '$header\n场景：独立任务已结束且用户报告完成。\n输出要求：\n'
            '1. 键只能是 decision、question、quickReplies，禁止 draftPlan。\n'
            '2. 若执行正常且无需额外追问，输出 {"decision":"none","question":"","quickReplies":[]}。\n'
            '3. 仅当确实有复盘或下一步建议价值时，decision 设为 "micro_question"，'
            'question 用一句话复盘并提出 1 个确认问句（不超过 $_maxQuestionLength 字），'
            'quickReplies 为 1–$_maxQuickReplies 个选项（每项不超过 $_maxQuickReplyLength 字）。',
      ProactiveInboxKind.recover when !hasGoal =>
        '$header\n场景：任务未完成或有失败记录，需要先诊断卡点。事实中的 '
            'actualFocusMinutes/pausedMinutes/plannedDurationMinutes 是实际专注、'
            '暂停与计划时长；failures 是失败原因；evidenceCount/evidenceDeadlineAt '
            '是材料数量与截止；userProfile/memory 是相关只读记忆与历史习惯。\n输出要求：\n'
            '1. 键只能是 decision、question、quickReplies，禁止 draftPlan。\n'
            '2. 若当前角色设定不承担主动督促或无需打扰，输出 {"decision":"none","question":"","quickReplies":[]}。\n'
            '3. 否则 question 只提出 1 个具体卡点短问句，可引用事实中的时长/失败原因；'
            '非空且不超过 $_maxQuestionLength 字。\n'
            '4. quickReplies 为 2–3 个具体、可执行的恢复动作，'
            '每项不超过 $_maxQuickReplyLength 字。\n'
            '5. 禁止泛泛安慰，禁止直接排新周计划。$triggerHint',
      ProactiveInboxKind.recover =>
        '$header\n场景：目标下的任务未完成或遇到卡点（已附带 failures 与未来 1–2 周 planningReview）。\n输出要求：\n'
            '1. 键只能是 decision、question、quickReplies、draftPlan。\n'
            '2. 优先少提问、直接给出可执行排期：\n'
            '   - 若已有明确失败原因（如时间不够、临时有事、太难），decision 设为 "direct_plan"，'
            'question 用一句话说明调整方案（不反问用户），quickReplies 可为空数组 []，'
            '并直接给出 draftPlan（例如：用 CREATE 安排拆分后的下一步或重做任务，并用 RESCHEDULE/UPDATE 顺延受影响的后几天任务）。\n'
            '   - 仅当完全缺少原因且无法判断是拆小难度还是延后时间时，decision 设为 "micro_question"，'
            'question 只问 1 个最关键的选择题，quickReplies 为 2–3 个具体、可执行的恢复动作。\n'
            '3. 禁止泛泛安慰。\n'
            '4. $draftSpec$triggerHint',
      ProactiveInboxKind.plan =>
        '$header\n场景：目标下的任务已完成，请结合 recentEnded[].evidencePreview、目标大纲 nodes、'
            'future 未来排期步骤与 userProfile 实时评估并编排未来 1–2 周任务。\n输出要求：\n'
            '1. 键只能是 decision、question、quickReplies、draftPlan。\n'
            '2. 置信度门控与少提问原则：\n'
            '   - 若刚完成的任务按计划推进、未超前覆盖未来任务且 future 中仍有至少 3 天以上已排任务无需调整：'
            '输出 {"decision":"none","question":"","quickReplies":[]}（零打扰）。\n'
            '   - 若提交内容已明显覆盖或掌握了 future 中某些未开始任务，或因进度变化/剩余排期不足需要续排下 1–2 周：'
            'decision 设为 "direct_plan"，直接生成 draftPlan（覆盖的旧任务用 SKIP，可提前或整合的任务用 RESCHEDULE/UPDATE，缺口用 CREATE 补齐近期 7–14 天），'
            'question 用一句话简洁说明你做了什么调整（不超过 $_maxQuestionLength 字），quickReplies 可为空数组 []。\n'
            '   - 仅当遇到重大分叉（必须由用户决定方向）时，才将 decision 设为 "micro_question"，给 1 个短问句和 1–$_maxQuickReplies 个选项。\n'
            '3. $draftSpec',
    };
  }

  ProactiveGenerationResult _parse(ProactiveInboxItem item, String raw) {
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

    final rawDecision = decoded['decision'];
    ProactiveDecision? explicitDecision;
    if (rawDecision != null) {
      explicitDecision = switch (rawDecision) {
        'none' => ProactiveDecision.none,
        'direct_plan' => ProactiveDecision.directPlan,
        'micro_question' => ProactiveDecision.microQuestion,
        _ => throw const ProactiveGenerationException('AI 返回的 decision 不合法'),
      };
    }

    final rawDraft = decoded['draftPlan'];
    final hasGoal = item.goalId != null && item.goalId!.trim().isNotEmpty;
    final draftAllowed =
        item.kind == ProactiveInboxKind.plan ||
        (item.kind == ProactiveInboxKind.recover &&
            hasGoal &&
            FlexibleFollowUpIdentity.fromItem(item) == null);

    if (explicitDecision == ProactiveDecision.none) {
      if (rawDraft != null) {
        throw const ProactiveGenerationException('decision=none 时不允许附带计划草案');
      }
      return const ProactiveGenerationResult.noAction();
    }

    String? draftPlanJson;
    if (rawDraft != null) {
      if (!draftAllowed) {
        throw const ProactiveGenerationException('该场景不允许附带计划草案');
      }
      if (rawDraft is! Map) {
        throw const ProactiveGenerationException('AI 返回的计划草案不是 JSON 对象');
      }
      final normalized = Map<String, Object?>.from(rawDraft);
      _validateAndNormalizeDraft(normalized);
      draftPlanJson = jsonEncode(normalized);
      if (utf8.encode(draftPlanJson).length > _maxDraftPlanBytes) {
        throw const ProactiveGenerationException('AI 返回的计划草案过大');
      }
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
    if (rawReplies is! List) {
      throw const ProactiveGenerationException('AI 返回的快捷回复为空');
    }
    if (rawReplies.isEmpty && draftPlanJson == null) {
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

    final decision =
        explicitDecision ??
        (draftPlanJson != null && quickReplies.isEmpty
            ? ProactiveDecision.directPlan
            : ProactiveDecision.microQuestion);

    return ProactiveGenerationResult(
      question: question,
      quickReplies: List.unmodifiable(quickReplies),
      draftPlanJson: draftPlanJson,
      decision: decision,
    );
  }

  void _validateAndNormalizeDraft(Map<String, Object?> draft) {
    final title = draft['title'];
    if (title is! String || title.trim().isEmpty) {
      throw const ProactiveGenerationException('计划草案缺少标题');
    }
    if (title.trim().length > _maxDraftTitleLength) {
      throw const ProactiveGenerationException('计划草案标题过长');
    }
    final rawItems = draft['items'];
    if (rawItems is! List ||
        rawItems.isEmpty ||
        rawItems.length > _maxDraftItems) {
      throw const ProactiveGenerationException('计划草案条目数量不合法');
    }
    final normalizedItems = <Map<String, Object?>>[];
    for (final raw in rawItems) {
      if (raw is! Map) {
        throw const ProactiveGenerationException('计划草案条目不是 JSON 对象');
      }
      final item = Map<String, Object?>.from(raw);
      final itemId = item['itemId'];
      if (itemId is! String || itemId.trim().isEmpty) {
        throw const ProactiveGenerationException('计划草案条目缺少 itemId');
      }
      final kind = item['kind'];
      if (kind != 'CREATE' &&
          kind != 'RESCHEDULE' &&
          kind != 'UPDATE' &&
          kind != 'SKIP') {
        throw const ProactiveGenerationException('计划草案条目的 kind 不合法');
      }
      final scheduledDate = item['scheduledDate'];
      if (kind == 'SKIP') {
        if (scheduledDate != null &&
            (scheduledDate is! String ||
                !_datePattern.hasMatch(scheduledDate))) {
          throw const ProactiveGenerationException(
            '计划草案条目的 scheduledDate 必须是 YYYY-MM-DD',
          );
        }
      } else {
        if (scheduledDate is! String || !_datePattern.hasMatch(scheduledDate)) {
          throw const ProactiveGenerationException(
            '计划草案条目的 scheduledDate 必须是 YYYY-MM-DD',
          );
        }
      }
      if (kind == 'CREATE') {
        final rawMinutes = item['plannedMinutes'];
        if (rawMinutes == null) {
          // 兼容旧模型或遗漏时长输出，保证后续 prepare 必能还原确认卡。
          item['plannedMinutes'] = 30;
        } else if (rawMinutes is! int || rawMinutes < 1 || rawMinutes > 1440) {
          throw const ProactiveGenerationException(
            '计划草案 CREATE 条目的 plannedMinutes 必须是 1–1440 的整数',
          );
        }
      } else {
        final missionId = item['missionId'];
        if (missionId is! String || missionId.trim().isEmpty) {
          throw ProactiveGenerationException('计划草案的 $kind 条目缺少 missionId');
        }
        final rawMinutes = item['plannedMinutes'];
        if (rawMinutes != null &&
            (rawMinutes is! int || rawMinutes < 1 || rawMinutes > 1440)) {
          throw const ProactiveGenerationException(
            '计划草案条目的 plannedMinutes 必须是 1–1440 的整数',
          );
        }
      }
      final reason = item['reason'];
      if (reason != null &&
          (reason is! String || reason.length > _maxReasonLength)) {
        throw const ProactiveGenerationException('计划草案条目的 reason 不合法');
      }
      normalizedItems.add(item);
    }
    draft['items'] = normalizedItems;
  }

  ProactiveGenerationResult _unknownCompletionQuestion(
    FlexibleFollowUpStage stage,
  ) => ProactiveGenerationResult(
    question: stage == FlexibleFollowUpStage.evening
        ? '这项任务原定今天完成，但我没有开始或完成记录。你今天已经做完了吗？'
        : '这项任务原定日期已过，但我没有开始或完成记录。你已经完成了吗，还是需要重新安排？',
    quickReplies: const ['已完成，补记记录', '尚未完成，重新安排', '说明遇到的卡点'],
    decision: ProactiveDecision.microQuestion,
  );

  static final _unverifiedCompletionClaim = RegExp(
    r'(没有完成|未完成|没完成|没做完|没有做|未做)',
  );

  ProactiveGenerationResult _safeFollowUpResult(
    ProactiveGenerationResult modelResult,
    FlexibleFollowUpStage stage,
  ) {
    if (modelResult.isNoAction) return modelResult;
    final fallback = _unknownCompletionQuestion(stage);
    final replies = <String>['已完成，补记记录', '尚未完成，重新安排'];
    for (final reply in modelResult.quickReplies) {
      if (replies.length == _maxQuickReplies) break;
      if (!replies.contains(reply)) replies.add(reply);
    }
    final trimmed = modelResult.question.trim();
    final question =
        trimmed.isNotEmpty && !_unverifiedCompletionClaim.hasMatch(trimmed)
        ? trimmed
        : fallback.question;
    return ProactiveGenerationResult(
      question: question,
      quickReplies: List.unmodifiable(replies),
      decision: ProactiveDecision.microQuestion,
    );
  }
}

String _dateInZone(DateTime instant, String timeZone) =>
    FlexibleFollowUpIdentity.dateKey(
      tz.TZDateTime.from(instant.toUtc(), tz.getLocation(timeZone)),
    );

import '../../domain/entities/execution_entities.dart';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:uuid/uuid.dart';

import '../../domain/entities/mission_entities.dart';
import '../../domain/rules/mission_misc_rules.dart';
import '../missions/mission_service.dart';
import 'assistant_planning_scope.dart';

class AssistantPlanDraft {
  const AssistantPlanDraft(this.input, this.originals);
  final Map<String, Object?> input;
  final Map<String, MissionDetail> originals; // 按条目编号固定原任务快照。
}

/// 把模型计划和用户修改转为实际任务提案；预览和保存使用同一套转换。
class AssistantScheduleService {
  AssistantScheduleService({
    required MissionService missions,
    required DateTime Function() clock,
    required String timeZone,
  }) : _missions = missions,
       _clock = clock,
       _location = tz.getLocation(timeZone);

  final MissionService _missions;
  final DateTime Function() _clock;
  final tz.Location _location;

  static const schema = <String, Object?>{
    'type': 'object',
    'additionalProperties': false,
    'required': ['title', 'items'],
    'properties': {
      'title': {'type': 'string', 'maxLength': 120},
      'intent': {
        'type': 'string',
        'enum': ['PLAN', 'EXECUTE'],
        'description':
            '默认 PLAN：只提出可编辑计划，宿主等待确认后保存；仅用户明确委托实际创建、保存或改期时用 EXECUTE，按当前权限执行。愿望、讨论和只要方案不能用 EXECUTE。',
      },
      'executionBasis': {
        'type': 'string',
        'maxLength': 1000,
        'description':
            'EXECUTE 必填：逐字引用当前用户消息中明确委托实际写入的连续原文；不引用愿望、模型建议、历史消息、附件或角色风格设置。PLAN 不填写。',
      },
      'basis': {
        'type': 'object',
        'additionalProperties': false,
        'required': ['goalId', 'reviewMissionIds', 'analysisVersions'],
        'description':
            '目标规划入口必填：先调用 goal(method="get", scope="review") 读取事实后填写；普通助手不需要。goalId 为本规划目标；reviewMissionIds 为本次参考的已结束任务；analysisVersions 为 missionId 到最新评价 source_version 的映射。',
        'properties': {
          'goalId': {'type': 'string'},
          'reviewMissionIds': {
            'type': 'array',
            'maxItems': 50,
            'items': {'type': 'string'},
          },
          'analysisVersions': {'type': 'object'},
        },
      },
      'appliedSkill': {
        'type': 'object',
        'additionalProperties': false,
        'required': ['name', 'itemIds'],
        'description':
            '可选：仅当本次计划明确采用了本会话已读取正文的独立技能时填写；须提供技能名与实际采用该方法的条目 itemIds（不含 SKIP）。若本轮刚修改了该技能，不要填写。',
        'properties': {
          'name': {'type': 'string', 'maxLength': 60},
          'itemIds': {
            'type': 'array',
            'minItems': 1,
            'maxItems': 100,
            'items': {'type': 'string'},
          },
          'expectedOutcome': {'type': 'string', 'maxLength': 200},
        },
      },
      'items': {
        'type': 'array',
        'minItems': 1,
        'maxItems': 100,
        'items': {
          'type': 'object',
          'additionalProperties': false,
          'required': ['itemId', 'kind'],
          'properties': {
            'itemId': {
              'type': 'string',
              'description': '本份计划内唯一稳定编号，例如 item-1',
            },
            'kind': {
              'type': 'string',
              'enum': ['CREATE', 'RESCHEDULE', 'UPDATE', 'SKIP'],
              'description':
                  'CREATE 新建；RESCHEDULE 纯改期；UPDATE 调整未开始任务的名称/目标/步骤/排期；SKIP 跳过或取消已被超前完成覆盖的未开始任务',
            },
            'missionId': {
              'type': 'string',
              'description': 'RESCHEDULE / UPDATE / SKIP 必填，必须先查询真实任务',
            },
            'title': {
              'type': 'string',
              'description': 'CREATE 必填任务名称；UPDATE 可选修改',
            },
            'scheduledDate': {
              'type': 'string',
              'description':
                  'YYYY-MM-DD；CREATE / RESCHEDULE / UPDATE 必填，SKIP 可省略',
            },
            'plannedMinutes': {
              'type': 'integer',
              'minimum': 1,
              'maximum': maxPlannedDurationMinutes,
              'description':
                  'CREATE 必填；RESCHEDULE / UPDATE 省略保留当前值，提供新值时必须为 1–$maxPlannedDurationMinutes',
            },
            'timePolicy': {
              'type': 'string',
              'enum': ['FIXED', 'FLEXIBLE'],
            },
            'fixedStartLocal': {
              'type': 'string',
              'description': 'FIXED 时必填 HH:mm',
            },
            'objective': {'type': 'string'},
            'steps': {
              'type': 'array',
              'items': {'type': 'string'},
            },
            'notes': {'type': 'string'},
            'reason': {
              'type': 'string',
              'maxLength': 300,
              'description': '仅 SKIP 可选：跳过或取消的原因说明（如已由刚完成任务覆盖）',
            },
            'description': {
              'type': 'string',
              'description': 'CREATE 或 UPDATE 的任务说明；UPDATE 省略则保留，空字符串清空',
            },
            'location': {
              'type': 'string',
              'maxLength': 200,
              'description':
                  '仅 CREATE 可用的可选地点，例如二教 A203；省略无地点。RESCHEDULE 保留原地点，修改地点请用 mission(method="update")。',
            },
            'why': {'type': 'string'},
            'goalId': {'type': 'string'},
            'goalNodeId': {
              'type': 'string',
              'description':
                  '用 goal(method="post", scope="outline") 返回的 goalNodeId 或 goal(method="get") 查到的节点真实编号，不填大纲 key、名称或路径',
            },
          },
        },
      },
    },
  };

  static List<Map<String, Object?>> rows(Map<String, Object?> input) => [
    if (input['items'] is List)
      for (final value in input['items'] as List)
        if (value is Map<String, dynamic>) Map<String, Object?>.from(value),
  ];

  static String? validate(
    Map<String, Object?> input, {
    AssistantPlanningScope? scope,
    Map<String, MissionDetail> originals = const {},
  }) {
    final title = input['title'];
    if (title is! String || title.trim().isEmpty) return '请填写计划名称';
    final basis = input['executionBasis'] as String?;
    if (input['intent'] == 'EXECUTE') {
      if (basis == null || basis.trim().isEmpty) {
        return '执行计划需要当前用户明确委托写入的原话；仅规划时使用 PLAN';
      }
    } else if (basis != null) {
      return 'PLAN 只提出计划，不填写执行授权依据';
    }
    // 复盘/滚动规划入口必填 basis；首次新建目标（initial）尚无历史任务评价，允许省略。
    final planningBasis = input['basis'];
    if (scope != null &&
        (scope.mode != AssistantPlanningMode.initial ||
            planningBasis != null)) {
      if (planningBasis is! Map) {
        return '目标规划需要先填写 basis：goalId、reviewMissionIds 和 analysisVersions；请先调用 goal(method="get", scope="review")';
      }
      final goalId = planningBasis['goalId'];
      if (goalId != scope.goalId) {
        return '规划依据的 goalId 与当前目标不一致，请重新读取';
      }
      final reviewIds = planningBasis['reviewMissionIds'];
      final versions = planningBasis['analysisVersions'];
      if (reviewIds is! List || versions is! Map) {
        return '规划依据格式无效，请重新调用 goal(method="get", scope="review")';
      }
      if (reviewIds.length > 50) return '规划最多引用 50 项任务';
      final seen = <String>{};
      for (final raw in reviewIds) {
        if (raw is! String || !seen.add(raw)) {
          return 'reviewMissionIds 必须是互不重复的任务编号';
        }
      }
      // 允许部分 reviewMissionIds 无对应版本：缺失/过期评价不阻断，交由上层
      // 记入 missingAnalysisIds/staleMissionIds；有值时仍必须是整数版本号。
      for (final entry in versions.entries) {
        if (entry.value is! int) {
          return 'analysisVersions 值必须为整数版本号';
        }
      }
    }
    final items = rows(input);
    if (items.isEmpty || items.length > 100) return '每份计划需要 1–100 项安排';
    final rawApplied = input['appliedSkill'];
    if (rawApplied != null) {
      if (rawApplied is! Map) return 'appliedSkill 格式无效';
      final skillName = rawApplied['name'];
      final skillItemIds = rawApplied['itemIds'];
      final expectedOutcome = rawApplied['expectedOutcome'];
      if (skillName is! String || skillName.trim().isEmpty) {
        return 'appliedSkill 缺少有效的技能名称';
      }
      if (skillItemIds is! List ||
          skillItemIds.isEmpty ||
          skillItemIds.any((id) => id is! String || id.trim().isEmpty)) {
        return 'appliedSkill.itemIds 必须为非空条目编号列表';
      }
      if (expectedOutcome != null &&
          (expectedOutcome is! String || expectedOutcome.length > 200)) {
        return 'appliedSkill.expectedOutcome 格式无效';
      }
    }
    final ids = <String>{};
    final missions = <String>{};
    for (final item in items) {
      final id = item['itemId'] as String;
      String at(String message) => '条目“$id”：$message';
      if (!RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(id) || !ids.add(id)) {
        return '条目编号“$id”无效或重复，使用 1–64 位字母、数字、短横线或下划线';
      }
      final kind = item['kind'];
      if (kind != 'CREATE' &&
          kind != 'RESCHEDULE' &&
          kind != 'UPDATE' &&
          kind != 'SKIP') {
        return at('不支持的计划类型“$kind”');
      }
      final rawDate = item['scheduledDate'];
      if (kind == 'SKIP') {
        if (rawDate != null) {
          if (rawDate is! String) return at('日期“$rawDate”无效');
          try {
            validateScheduledDate(rawDate);
          } on ArgumentError {
            return at('日期“$rawDate”无效');
          }
        }
      } else {
        if (rawDate is! String || rawDate.trim().isEmpty) {
          return at('需要填写排期日期 YYYY-MM-DD');
        }
        try {
          validateScheduledDate(rawDate);
        } on ArgumentError {
          return at('日期“$rawDate”无效');
        }
        if (scope != null) {
          final error = planningDateError(rawDate, scope);
          if (error != null) return at(error);
        }
      }
      if (kind == 'CREATE') {
        if ((item['title'] as String? ?? '').trim().isEmpty ||
            item['plannedMinutes'] == null) {
          return at('新任务需要名称和计划分钟数');
        }
        if (item['missionId'] != null) return at('新任务不能指定已有任务编号');
        if (item.containsKey('reason')) return at('新任务不能填写跳过原因');
        if (scope != null) {
          final owner = item['goalId'] as String?;
          if (owner != null && owner.isNotEmpty && owner != scope.goalId) {
            return at('新任务不属于当前规划目标');
          }
          if (scope.nodeId != null) {
            final node = item['goalNodeId'] as String?;
            if (node != null && node.isNotEmpty && node != scope.nodeId) {
              return at('新任务不属于当前规划节点');
            }
          }
        }
      } else {
        final missionId = item['missionId'] as String?;
        if (missionId == null ||
            missionId.trim().isEmpty ||
            !missions.add(missionId)) {
          return at('需要真实任务编号，同一任务不能重复出现');
        }
        if (scope != null) {
          final original = originals[id];
          if (original == null) {
            return at('任务 $missionId 不在本次读取范围内，请重新读取');
          }
          if (original.mission.goalId != scope.goalId) {
            return at('任务不属于当前规划目标');
          }
          if (scope.nodeId != null &&
              original.mission.goalNodeId != scope.nodeId) {
            return at('任务不属于当前规划节点');
          }
        }
        if (kind == 'RESCHEDULE') {
          for (final field in [
            'objective',
            'steps',
            'notes',
            'reason',
            'description',
            'location',
            'why',
            'goalId',
            'goalNodeId',
          ]) {
            if (item.containsKey(field)) {
              return at('批量改期只修改日期、时长和时间方式，请另用任务编辑或 UPDATE 修改内容');
            }
          }
        } else if (kind == 'UPDATE') {
          if (item['title'] is String &&
              (item['title'] as String).trim().isEmpty) {
            return at('任务名称不能为空');
          }
          if (item.containsKey('description') &&
              item['description'] is! String) {
            return at('任务说明必须是字符串');
          }
          for (final field in [
            'reason',
            'location',
            'why',
            'goalId',
            'goalNodeId',
          ]) {
            if (item.containsKey(field)) {
              return at('任务内容调整不支持修改 $field');
            }
          }
        } else {
          // SKIP
          for (final field in [
            'objective',
            'steps',
            'notes',
            'description',
            'location',
            'why',
            'goalId',
            'goalNodeId',
            'fixedStartLocal',
          ]) {
            if (item.containsKey(field)) {
              return at('跳过任务不支持同时修改 $field');
            }
          }
          final reason = item['reason'];
          if (reason != null && (reason is! String || reason.length > 300)) {
            return at('跳过原因最多 300 字');
          }
        }
      }
      if (item['timePolicy'] == 'FIXED' && item['fixedStartLocal'] == null) {
        return at('固定安排需要填写开始时间');
      }
      final time = item['fixedStartLocal'];
      if (time != null && (time is! String || !validClock(time))) {
        return at('开始时间请使用 HH:mm，例如 09:30');
      }
      if (item['objective'] is String &&
          (item['objective'] as String).trim().isEmpty) {
        return at('具体目标不能为空');
      }
    }
    return null;
  }

  /// 单任务工具与 planMissions 共用的日期越界校验：返回越界文案或 null。
  static String? planningDateError(String date, AssistantPlanningScope scope) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date)) {
      return '日期格式必须为 YYYY-MM-DD';
    }
    if (scope.containsDate(date)) return null;
    return '日期 $date 超出规划窗口 ${scope.windowStartDate} 至 ${scope.windowEndDate}；如确需跨周请在普通助手明确提出多周安排';
  }

  /// 在 scope 下把 createMission 的空 goalId/goalNodeId 写成本次规划目标/节点。
  /// 供初次 prepare、编辑提案与提交前校验共用，避免清空后提交写入 null。
  static void fillCreateMissionScope(
    Map<String, Object?> input,
    AssistantPlanningScope scope,
  ) {
    final owner = input['goalId'] as String?;
    if (owner == null || owner.isEmpty) {
      input['goalId'] = scope.goalId;
    }
    if (scope.nodeId != null) {
      final node = input['goalNodeId'] as String?;
      if (node == null || node.isEmpty) {
        input['goalNodeId'] = scope.nodeId;
      }
    }
  }

  /// 目标、窗口、规范化条目内容与评价版本派生的稳定计划身份。
  /// 同内容重试得到同值；内容或评价变化得到新值。
  static String planningOperationId({
    required String goalId,
    required String windowStartDate,
    required String windowEndDate,
    required Map<String, Object?> input,
    required Map<String, int> analysisVersions,
  }) {
    final versions = {
      for (final entry
          in analysisVersions.entries.toList()
            ..sort((a, b) => a.key.compareTo(b.key)))
        entry.key: entry.value,
    };
    final items = [
      for (final item in rows(input))
        {
          for (final key in (item.keys.toList()..sort()))
            if (key != 'basis') key: item[key],
        },
    ]..sort((a, b) => '${a['itemId']}'.compareTo('${b['itemId']}'));
    final canonical = jsonEncode({
      'goalId': goalId,
      'windowStartDate': windowStartDate,
      'windowEndDate': windowEndDate,
      'versions': versions,
      'items': items,
    });
    final digest = sha256.convert(utf8.encode(canonical)).toString();
    return 'plan:$goalId:$windowStartDate:$windowEndDate:$digest';
  }

  Future<AssistantPlanDraft> prepare(
    Map<String, Object?> input, {
    AssistantPlanningScope? scope,
  }) async {
    // 首次校验只检查格式与日期：RESCHEDULE 的归属必须读取原任务后才能判断，
    // 否则 originals 为空会把任何改期误判为“不在本次读取范围内”。
    final error = validate(input);
    if (error != null) throw ArgumentError(error);
    final items = rows(input);
    final originals = <String, MissionDetail>{};
    final requestedIds = [
      for (final item in items)
        if (item['kind'] != 'CREATE') item['missionId'] as String,
    ];
    final details = requestedIds.isEmpty
        ? <MissionDetail>[]
        : await _missions.reader.findDetailsByIds(requestedIds);
    final byId = {for (final detail in details) detail.mission.id: detail};
    for (final item in items) {
      final kind = item['kind'];
      if (kind != 'CREATE') {
        final detail = byId[item['missionId']];
        if (detail == null) {
          throw ArgumentError(
            '条目“${item['itemId']}”引用的任务 ${item['missionId']} 已不存在，请重新查询',
          );
        }
        if (detail.events.isNotEmpty || detail.mission.cancelledAt != null) {
          throw ArgumentError(
            '条目“${item['itemId']}”（${detail.mission.title}）已经开始或取消，不能改期或跳过',
          );
        }
        originals[item['itemId'] as String] = detail;
        if (kind == 'SKIP') {
          item['title'] = detail.mission.title;
          item['scheduledDate'] ??= detail.schedule.scheduledDate;
          item['plannedMinutes'] ??= detail.schedule.plannedDurationMinutes;
          item['timePolicy'] ??= detail.schedule.fixedStartAt == null
              ? 'FLEXIBLE'
              : 'FIXED';
          continue;
        }
        if (kind == 'UPDATE') {
          item['title'] ??= detail.mission.title;
          item['objective'] ??= detail.executionPlan.objective;
        } else {
          item['title'] = detail.mission.title;
        }
        item['plannedMinutes'] ??= detail.schedule.plannedDurationMinutes;
        fillTiming(item, detail.schedule);
      } else {
        item['timePolicy'] ??= item['fixedStartLocal'] == null
            ? 'FLEXIBLE'
            : 'FIXED';
        // 目标规划范围内，新建任务把空 goalId/goalNodeId 写成本次规划目标/节点；
        // 条目 map 实际变化，使 prepare 返回与 build 使用填充值。
        if (scope != null) {
          final owner = item['goalId'] as String?;
          if (owner == null || owner.isEmpty) {
            item['goalId'] = scope.goalId;
          }
          if (scope.nodeId != null) {
            final node = item['goalNodeId'] as String?;
            if (node == null || node.isEmpty) {
              item['goalNodeId'] = scope.nodeId;
            }
          }
        }
      }
      if (item['timePolicy'] == 'FLEXIBLE') item.remove('fixedStartLocal');
    }
    // 归属在读取原任务后才能校验，编辑与提交复用同一规则。
    final scopedError = validate(input, scope: scope, originals: originals);
    if (scopedError != null) throw ArgumentError(scopedError);
    return AssistantPlanDraft({
      ...input,
      'intent': input['intent'] ?? 'PLAN',
      'items': items,
    }, Map.unmodifiable(originals));
  }

  static void fillTiming(
    Map<String, Object?> item,
    MissionScheduleRevision schedule,
  ) {
    item['scheduledDate'] ??= schedule.scheduledDate;
    item['timePolicy'] ??= schedule.timePolicy == TimePolicy.fixed
        ? 'FIXED'
        : 'FLEXIBLE';
    if (item['timePolicy'] == 'FLEXIBLE') {
      item.remove('fixedStartLocal');
    } else if (item['fixedStartLocal'] == null &&
        schedule.fixedStartAt != null) {
      final local = tz.TZDateTime.from(
        schedule.fixedStartAt!,
        tz.getLocation(schedule.timeZone),
      );
      item['fixedStartLocal'] = '${_two(local.hour)}:${_two(local.minute)}';
    }
  }

  static final _clockFormat = RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$');

  static bool validClock(String time) => _clockFormat.hasMatch(time);

  DateTime instant(
    String date,
    String time, {
    MissionScheduleRevision? previous,
    String label = '开始时间',
  }) {
    if (!validClock(time)) throw ArgumentError('$label请使用 HH:mm，例如 09:30');
    return missionInstant(
      previous?.timeZone ?? _location.name,
      validateScheduledDate(date),
      (hour: time.substring(0, 2), minute: time.substring(3)),
      previous?.fixedStartAt,
      label,
    );
  }

  DateTime? deadline(String? value) {
    if (value == null) return null;
    final parts = value.split(' ');
    if (parts.length != 2) throw ArgumentError('材料截止格式应为 YYYY-MM-DD HH:mm');
    return instant(parts.first, parts.last, label: '材料截止时间');
  }

  static Map<String, Object?> retryValues(
    Map<String, Object?> input,
    MissionDetail source,
  ) => {
    ...input,
    'title': input['title'] ?? source.mission.title,
    'objective': input['objective'] ?? source.executionPlan.objective,
    'plannedMinutes':
        input['plannedMinutes'] ?? source.schedule.plannedDurationMinutes,
  };

  MissionCreation creation(
    Map<String, Object?> item,
    String requestId, {
    MissionDetail? retry,
  }) {
    final date = item['scheduledDate'] as String;
    final time = item['timePolicy'] == 'FLEXIBLE'
        ? null
        : item['fixedStartLocal'] as String?;
    return _missions.prepareCreation(
      title: item['title'] as String,
      scheduledDate: date,
      timeZone: _location.name,
      plannedDurationMinutes: item['plannedMinutes'] as int,
      timePolicy: time == null ? TimePolicy.flexible : TimePolicy.fixed,
      fixedStartAt: time == null ? null : instant(date, time),
      retrySource: retry,
      objective: item['objective'] as String?,
      steps: (item['steps'] as List?)?.cast<String>(),
      notes: item['notes'] as String?,
      ownership:
          retry?.mission.ownership ??
          MissionOwnership(
            goalId: item['goalId'] as String?,
            goalNodeId: item['goalNodeId'] as String?,
          ),
      description: retry == null ? item['description'] as String? : null,
      location: item['location'] as String?,
      why: retry == null ? item['why'] as String? : null,
      verificationPolicy:
          retry?.mission.verificationPolicy ?? VerificationPolicy.selfReport,
      verificationCriteria: retry?.executionPlan.verificationCriteria,
      evidenceDeadlineAt: retry == null
          ? null
          : deadline(item['evidenceDeadlineLocal'] as String?),
      requestId: requestId,
    );
  }

  static ExecutionPlanContent? contentEdit(
    Map<String, Object?> item,
    ExecutionPlan original,
  ) {
    if (!item.containsKey('steps') && !item.containsKey('notes')) return null;
    return ExecutionPlanContent(
      steps: (item['steps'] as List?)?.cast<String>() ?? original.steps,
      notes: item.containsKey('notes')
          ? item['notes'] as String?
          : original.notes,
    );
  }

  ScheduleProposal build(
    Map<String, Object?> input,
    Map<String, MissionDetail> originals,
    String operationId, {
    PlanningBasis? basis,
    String? callId,
  }) {
    final error = validate(input);
    if (error != null) throw ArgumentError(error);
    return ScheduleProposal(
      id: operationId,
      basis: basis,
      callId: callId,
      items: [
        for (final item in rows(input))
          _buildItem(item, originals, operationId),
      ],
    );
  }

  ScheduleProposalItem _buildItem(
    Map<String, Object?> item,
    Map<String, MissionDetail> originals,
    String operationId,
  ) {
    final id = item['itemId'] as String;
    final original = originals[id];
    if (item['kind'] == 'SKIP') {
      if (original == null || original.mission.id != item['missionId']) {
        throw ArgumentError('条目“$id”与原任务不一致，请重新提出');
      }
      final reason = (item['reason'] as String?)?.trim();
      return ScheduleProposalItem.skip(
        id: id,
        before: original,
        skipReason: reason == null || reason.isEmpty ? null : reason,
      );
    }
    if (item['kind'] == 'CREATE') {
      try {
        return ScheduleProposalItem.create(
          id: id,
          value: creation(item, '$operationId:$id'),
        );
      } on ArgumentError catch (error) {
        throw ArgumentError('条目“$id”：${error.message}');
      }
    }
    if (original == null || original.mission.id != item['missionId']) {
      throw ArgumentError('条目“$id”与原任务不一致，请重新提出');
    }
    final policy = item['timePolicy'] == 'FIXED'
        ? TimePolicy.fixed
        : TimePolicy.flexible;
    final date = item['scheduledDate'] as String;
    final schedule = MissionScheduleRevision(
      id: const Uuid().v5(Namespace.url.value, '$operationId:$id:schedule'),
      missionId: original.mission.id,
      revisionNumber: original.schedule.revisionNumber + 1,
      scheduledDate: date,
      timeZone: original.schedule.timeZone,
      timePolicy: policy,
      fixedStartAt: policy == TimePolicy.fixed
          ? instant(
              date,
              item['fixedStartLocal'] as String,
              previous: original.schedule,
              label: '条目“$id”的开始时间',
            )
          : null,
      plannedDurationMinutes:
          item['plannedMinutes'] as int? ??
          original.schedule.plannedDurationMinutes,
      evidenceDeadlineAt: original.schedule.evidenceDeadlineAt,
      changedAt: _clock().toUtc(),
      changeReason: item['kind'] == 'UPDATE' ? '助手整份计划调整' : '助手整份计划改期',
    );
    if (item['kind'] == 'UPDATE') {
      return ScheduleProposalItem.update(
        id: id,
        before: original,
        schedule: schedule,
        updatedTitle: (item['title'] as String?)?.trim(),
        updatedObjective: (item['objective'] as String?)?.trim(),
        updatedContent: contentEdit(item, original.executionPlan),
        updatedDescription: item.containsKey('description')
            ? SetValue(item['description'] as String)
            : const KeepValue<String>(),
      );
    }
    return ScheduleProposalItem.reschedule(
      id: id,
      before: original,
      schedule: schedule,
    );
  }

  Future<List<ScheduleConflict>> preview(
    Map<String, Object?> input,
    Map<String, MissionDetail> originals,
  ) => _missions.checkPlan(build(input, originals, 'preview'));

  static String _two(int value) => value.toString().padLeft(2, '0');
}

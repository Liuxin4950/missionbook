import 'package:timezone/timezone.dart' as tz;

import '../entities/goal_entities.dart';
import '../entities/mission_entities.dart';
import '../entities/record_entities.dart';

/// 记录和材料共用的内容完整性、来源与附件路径校验。
void validateContentDraft(ContentDraft item) {
  if (item.id.trim().isEmpty) throw ArgumentError('内容编号不能为空');
  if (item.capturedAt != null && !item.capturedAt!.isUtc) {
    throw ArgumentError('内容产生时刻必须使用 UTC');
  }
  switch (item.type) {
    case ContentType.text:
    case ContentType.code:
    case ContentType.manualRecord:
      if (item.source != ContentSource.user ||
          (item.content?.trim().isEmpty ?? true)) {
        throw ArgumentError('请填写正文内容');
      }
      if (item.attachmentStorageKey != null ||
          item.attachmentFileName != null ||
          item.attachmentMimeType != null) {
        throw ArgumentError('文字、代码和手动记录不能包含附件引用');
      }
    case ContentType.image:
    case ContentType.file:
      final key = item.attachmentStorageKey;
      // 只允许应用私有的平铺附件键。UUID 由准备入口提供，不允许盘符或 ../。
      if ((item.source != ContentSource.fileSystem &&
              !(item.type == ContentType.image &&
                  item.source == ContentSource.camera)) ||
          key == null ||
          !key.startsWith('attachments/') ||
          key.split('/').length != 3 ||
          key.contains('..') ||
          key.contains('\\') ||
          key.contains(':') ||
          key.endsWith('/') ||
          (item.attachmentFileName?.trim().isEmpty ?? true)) {
        throw ArgumentError('附件引用无效，请重新选择文件');
      }
  }
}

/// 可选材料允许轻量记录；只有强制材料需要事先说清验收方向与期限。
///
/// 截止下限的两种情形都在这里校验：固定任务的截止必须晚于开始时刻，
/// 自选任务的截止必须晚于排期日当天起点。创建、编辑和详情读取共用本函数，
/// 不再在事务层另写一半规则，保证“保存前预检”和“落库兜底”口径一致。
void validateEvidenceRequirement({
  required VerificationPolicy policy,
  required String? criteria,
  required MissionScheduleRevision schedule,
}) {
  if (policy == VerificationPolicy.requiredEvidence) {
    if (criteria == null || criteria.trim().isEmpty) {
      throw ArgumentError('请填写必须提交什么材料');
    }
    final deadline = schedule.evidenceDeadlineAt;
    if (deadline == null || !deadline.isUtc) {
      throw ArgumentError('强制材料必须设置有效截止时间');
    }
    if (schedule.fixedStartAt != null &&
        !deadline.isAfter(schedule.fixedStartAt!)) {
      throw ArgumentError('材料截止必须晚于任务开始时刻');
    }
    if (schedule.timePolicy == TimePolicy.flexible) {
      // 自选任务没有开始时刻，下限是“排期日当天起点”（排期时区的 00:00）。
      // scheduledDate 只是无时区的日期字符串，必须按排期时区解释成绝对时刻
      // 再比较，不能加 24 小时近似（夏令时可能让一天不等于 24 小时）。
      final parts = schedule.scheduledDate.split('-');
      final dayStart = tz.TZDateTime(
        tz.getLocation(schedule.timeZone),
        int.parse(parts[0]),
        int.parse(parts[1]),
        int.parse(parts[2]),
      );
      if (!deadline.isAfter(dayStart)) {
        throw ArgumentError('材料截止必须晚于所选计划日期的起点');
      }
    }
  } else if (schedule.evidenceDeadlineAt != null) {
    throw ArgumentError('只有强制材料任务设置材料截止时间');
  }
}

/// 目标节点状态的纯规则：节点行显示记录存在，目标进度要求所有直接任务完成。
/// END(COMPLETED) 是用户完成报告，不表示验证通过或技能掌握。

/// 一组直接关联任务里是否存在用户报告“已完成”的完成记录。
bool hasCompletionRecord(List<MissionDetail> directMissions) =>
    directMissions.any((detail) => detail.endReportedCompleted);

/// 节点状态：所有直接任务都报告完成时显示已完成；否则显示局部完成或当前阶段。
String nodeRecordLabel(List<MissionDetail> directMissions) {
  if (directMissions.isNotEmpty &&
      directMissions.every((detail) => detail.endReportedCompleted)) {
    return '已完成';
  }
  if (hasCompletionRecord(directMissions)) return '部分完成';
  if (directMissions.any(
    (detail) => detail.phase == MissionPhase.reportPending,
  )) {
    return '待确认';
  }
  if (directMissions.any(
    (detail) =>
        detail.phase == MissionPhase.running ||
        detail.phase == MissionPhase.paused,
  )) {
    return '执行中';
  }
  if (directMissions.any((detail) => detail.phase == MissionPhase.notStarted)) {
    return '已安排';
  }
  return '暂无完成记录';
}

/// 目标进度：分母是未归档节点，分子是有直接任务且全部报告完成的节点。
///
/// 每个节点只计一次；无直接任务的节点不算完成。分母为 0 时调用方显示“暂无节点”，
/// 不显示 100%。返回的记录类型一次装两个具名整数。
({int total, int completed}) goalNodeCoverage(
  List<GoalNode> nodes,
  List<MissionDetail> tasks,
) {
  final missionsByNode = <String, List<MissionDetail>>{};
  for (final task in tasks) {
    final nodeId = task.mission.goalNodeId;
    if (nodeId != null) {
      (missionsByNode[nodeId] ??= []).add(task);
    }
  }
  final completedNodeIds = missionsByNode.entries
      .where((entry) => entry.value.every((task) => task.endReportedCompleted))
      .map((entry) => entry.key)
      .toSet();
  return goalNodeCoverageFromIds(nodes, completedNodeIds);
}

/// 全部直接任务已报告完成的节点编号，可由批量查询提供。
({int total, int completed}) goalNodeCoverageFromIds(
  List<GoalNode> nodes,
  Set<String> completedNodeIds,
) {
  final active = nodes.where((node) => node.archivedAt == null).toList();
  return (
    total: active.length,
    completed: active
        .where((node) => completedNodeIds.contains(node.id))
        .length,
  );
}

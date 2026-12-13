import '../entities/mission_entities.dart';
import '../entities/operation_receipt.dart';

/// 批量存储提供的候选查询；简单测试仓储可继续使用原有详情接口。
abstract interface class MissionQueryRepository {
  /// 按编号批量装配任务事实，缺失对象不返回。
  Future<List<MissionDetail>> findDetailsByIds(List<String> ids);

  /// 累计统计的轻量事实：只返回任务、最新排期、执行事件与用户报告。
  Future<List<MissionHistoryFacts>> findFinishedFacts();

  /// 近七个上海日历日可能产生结束事实的轻量事实；有界于活跃窗口。
  Future<List<MissionHistoryFacts>> findActivityWeekFacts({
    required DateTime now,
  });

  /// 已结束记录的一页，按有效发生日期、最后事件时刻和编号排序。
  Future<MissionPageData> findFinishedPage({
    required int limit,
    required int offset,
  });

  /// 取消记录的一页，按取消时刻倒序；与执行历史分开。
  Future<MissionPageData> findCancelledPage({
    required int limit,
    required int offset,
  });
  Future<PlannedMissionSnapshot> findPlannedSnapshot();
  Future<List<MissionDetail>> findReminderCandidates();

  /// 有直接任务且全部直接任务都报告完成的目标节点。
  Future<Set<String>> findFullyCompletedGoalNodeIds(String goalId);
  Future<OperationReceiptInfo?> findOperationReceipt(String operationId);
}

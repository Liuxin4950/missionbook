import '../../domain/entities/proactive_inbox.dart';

/// 主动待办队列契约；调用方只看到领域实体，不接触 SQLite 行或 Companion。
abstract class ProactiveInboxStore {
  /// 广播流：每次成功写后发出一次；关闭后完成。
  Stream<void> get changes;

  Future<void> upsert(ProactiveInboxDraft draft, {required int now});

  /// 事实信号直出：按 dedupe_key 幂等写为 ready，终态记录不复活。
  Future<void> publishReady(
    ProactiveInboxDraft draft, {
    required String question,
    required String quickRepliesJson,
    required int now,
  });

  Future<ProactiveInboxItem?> findById(String id);

  Future<ProactiveInboxItem?> findByDedupeKey(String dedupeKey);

  Future<List<ProactiveInboxItem>> list({Set<ProactiveInboxStatus>? statuses});

  Future<ProactiveInboxItem?> claimNext({required int now});

  Future<void> markSeen(String id, {required int now});

  Future<void> consume(String id, {required int now});

  Future<void> dismiss(String id, {required int now});

  Future<void> completeGeneration(
    String id, {
    required String question,
    required String quickRepliesJson,
    String? draftPlanJson,
    required int now,
  });

  Future<void> failGeneration(
    String id, {
    required String error,
    required int availableAt,
    required int now,
  });

  Future<void> retryFailed(String id, {required int now});

  Future<int> expireDue({required int now});

  Future<int> expireForMission(String missionId, {required int now});

  Future<int> expireForGoal(String goalId, {required int now});

  /// 后台决策无需打扰时将单条待办静默过期，不计入用户忽略次数。
  Future<void> expireById(String id, {required int now}) async {}

  /// 上次异常退出遗留的生成中记录恢复为 pending；返回受影响行数。
  Future<int> recoverGenerating({required int now});

  /// 主会话需要资源时把单条生成中记录放回 pending，不增加 attempts。
  Future<int> releaseGenerating(String id, {required int now});

  /// 只关闭变更流，不关闭数据库；重复调用安全。
  Future<void> close();

  Future<void> reset();
}
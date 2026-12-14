import 'dart:async';
import '../attachments/attachment_coordinator.dart';
import '../../domain/entities/record_entities.dart';
import '../../domain/repositories/repositories.dart';
import '../../domain/rules/record_rules.dart';
import '../missions/mission_service.dart';

/// 页面和助手共用的记录内容与归属入口；执行报告直接进入任务服务。
class RecordService {
  RecordService(this._repository, this._missions);
  AttachmentCoordinator get attachments => _missions.attachments;
  final RecordRepository _repository;
  final MissionService _missions;
  Stream<void> get changes => _missions.changes;
  Future<void> delete(String id) async {
    await _repository.deleteRecord(id);
    _missions.refreshAfterExternalCommit();
  }

  Future<void> save(
    RecordDraft draft, {
    String? goalId,
    String? nodeId,
    String? missionId,
  }) async {
    validateContentDraft(draft);
    await attachments.synchronized(() async {
      final key = draft.attachmentStorageKey;
      if (key != null) await attachments.read(key);
      await _repository.saveRecord(
        draft,
        goalId: goalId,
        nodeId: nodeId,
        missionId: missionId,
      );
      attachments.markCommitted([draft]);
    });
    _missions.refreshAfterExternalCommit();
  }

  Future<void> updateContent(
    String id,
    String? original,
    String? content,
  ) async {
    await _repository.updateRecordContent(id, original, content?.trim());
    _missions.refreshAfterExternalCommit();
  }

  RecordReader get reader => _repository;

  /// 设置记录自己的归属，清空两个参数表示恢复独立记录。
  Future<void> setOwnership(
    String id, {
    String? goalId,
    String? nodeId,
    String? operationId,
  }) async {
    await _repository.updateOwnership(
      id,
      goalId: goalId,
      nodeId: nodeId,
      operationId: operationId,
    );
    _missions.refreshAfterExternalCommit();
  }

  /// 为任务提交当前内容快照，不改变来源记录的归属；回执区分按时与超时提交。
  Future<EvidenceSubmissionResult> useAsMaterial(
    String id,
    String missionId, {
    RecordDraft? expected,
    String? operationId,
  }) => _missions.useRecordAsMaterial(
    id,
    missionId,
    expected: expected == null ? null : EvidenceDraft.fromContent(expected),
    operationId: operationId,
  );
}

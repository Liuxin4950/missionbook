part of 'drift_mission_repository.dart';

/// 同一连接与事务中的任务持久化职责。
mixin _MissionEvidence on _MissionStore {
  /// 已有记录和页面草稿共用提交、截止判定、身份校验及完整阶段复查。
  @override
  Future<RecordEvidenceReceipt> attachRecordEvidence(
    String recordId,
    String missionId, {
    EvidenceDraft? expected,
    String? operationId,
  }) async {
    if (operationId == null) {
      return _attachRecordEvidence(recordId, missionId, expected: expected);
    }
    final receipt = await _support.commandResult(
      operationId,
      'record_material',
      missionId,
      {
        'recordId': recordId,
        'missionId': missionId,
        'expected': expected == null
            ? null
            : {
                'id': expected.id,
                'type': expected.type.name,
                'source': expected.source.name,
                'content': expected.content,
                'key': expected.attachmentStorageKey,
                'name': expected.attachmentFileName,
                'mime': expected.attachmentMimeType,
                'capturedAt': expected.capturedAt?.millisecondsSinceEpoch,
              },
      },
      () async {
        final result = await _attachRecordEvidence(
          recordId,
          missionId,
          expected: expected,
        );
        return result.toReceiptJson(recordId, missionId);
      },
    );
    if (receipt['evidenceId'] case final String id) {
      return (
        evidenceId: id,
        deadline: EvidenceSubmissionResult.values.singleWhere(
          (value) => evidenceDeadlineStatus(value) == receipt['deadlineStatus'],
        ),
      );
    }
    // 旧回执没有材料编号，只能从仍存在的原始关联恢复。
    final detail = await findDetail(missionId);
    final saved = detail?.evidence
        .where((e) => e.sourceRecordId == recordId)
        .firstOrNull;
    if (detail == null || saved == null) {
      throw const EvidenceConflict('原材料关联已失效，未重复提交');
    }
    return (
      evidenceId: saved.id,
      deadline: _submissionResult(detail, submittedAt: saved.submittedAt),
    );
  }

  Future<RecordEvidenceReceipt> _attachRecordEvidence(
    String recordId,
    String missionId, {
    EvidenceDraft? expected,
  }) => database.transaction(() async {
    await _acquireWrite(missionId);
    final submitted = await (database.select(
      database.evidenceRecords,
    )..where((table) => table.recordId.equals(recordId))).getSingleOrNull();
    if (submitted != null) {
      if (submitted.missionId != missionId) {
        throw const EvidenceConflict('这条记录已用于其他任务；本轮暂不支持多任务引用');
      }
      // 先确认已提交事实，再读取可变来源，重试不重新捕获内容。
      final detail = (await findDetail(missionId))!;
      return (
        evidenceId: submitted.id,
        deadline: _submissionResult(
          detail,
          submittedAt: DateTime.fromMillisecondsSinceEpoch(
            submitted.submittedAt,
            isUtc: true,
          ),
        ),
      );
    }
    final row = await (database.select(
      database.records,
    )..where((table) => table.id.equals(recordId))).getSingleOrNull();
    if (row == null) throw ArgumentError('记录不存在，请刷新');
    if (expected != null &&
        !sameEvidenceInput(
          evidenceDraftFromRecord(row, id: expected.id),
          expected,
        )) {
      throw const EvidenceConflict('预览后记录内容已变化，请刷新后重新提交');
    }

    var id = 'record:$recordId';
    if (await findOperationReceipt('revoked-evidence:$id') != null) {
      final current = await findDetail(missionId);
      if (current == null) throw const EvidenceConflict('任务不存在，请刷新');
      // 明确重新选用来源记录属于新一轮提交，旧批次重试仍由墓碑拒绝。
      id = 'record:$recordId:${current.schedule.id}';
    }
    final deadline = await _submitEvidence(
      EvidenceSubmission(
        id: id,
        missionId: missionId,
        items: [evidenceDraftFromRecord(row, id: id)],
      ),
      existingRecordId: recordId,
    );
    return (evidenceId: id, deadline: deadline);
  });

  /// 超时发生时刻和实际落库时刻分开；晚 END 不能制造早于 END 的关闭时间。
  Future<void> _insertEvidenceDeadline(
    MissionDetail detail,
    ExecutionEvent end,
    DateTime now,
  ) async {
    final deadline = detail.schedule.evidenceDeadlineAt!;
    final occurredAt = deadline.isAfter(end.occurredAt)
        ? deadline
        : end.occurredAt;
    await database
        .into(database.failureRecords)
        .insert(
          FailureRecordsCompanion.insert(
            // 编号由 END 事件派生，同一次 END 的超时事实永远只有一个编号。
            id: evidenceDeadlineFailureId(end.id),
            missionId: detail.mission.id,
            trigger: evidenceDeadlineMissedTrigger,
            occurredAt: occurredAt.millisecondsSinceEpoch,
            createdAt: now.millisecondsSinceEpoch,
          ),
        );
  }

  @override
  Future<EvidenceSubmissionResult> submitEvidence(
    EvidenceSubmission submission,
  ) => _submitEvidence(submission);

  Future<EvidenceSubmissionResult> _submitEvidence(
    EvidenceSubmission submission, {
    String? existingRecordId,
  }) async {
    if (submission.id.trim().isEmpty ||
        submission.missionId.trim().isEmpty ||
        submission.items.isEmpty) {
      throw ArgumentError('请至少添加一份有效材料');
    }
    final ids = <String>{};
    for (final item in submission.items) {
      validateContentDraft(item);
      if (item.supersedesEvidenceId != null) {
        throw ArgumentError('首次提交不能替代已有材料');
      }
      if (!ids.add(item.id)) throw ArgumentError('同批材料编号不能重复');
    }
    return database.transaction(() async {
      await _acquireWrite(submission.missionId);
      if (await findOperationReceipt('revoked-evidence:${submission.id}') !=
          null) {
        throw const EvidenceConflict('这批材料已随执行撤销并归档，请刷新后重新选择材料');
      }
      final rows = await (database.select(
        database.evidenceRecords,
      )..where((table) => table.submissionId.equals(submission.id))).get();
      // 先认出已经成功的原批次，之后才检查 CLOSED/截止；成功重试不得被新状态误拒绝。
      if (rows.isNotEmpty) {
        final saved = rows.map(evidenceFromRow).toList();
        final byId = {for (final item in saved) item.id: item};
        if (saved.length != submission.items.length ||
            saved.any((item) => item.missionId != submission.missionId) ||
            submission.items.any(
              (item) =>
                  byId[item.id] == null ||
                  !sameEvidenceInput(byId[item.id]!, item),
            )) {
          throw const EvidenceConflict('同一提交编号的材料内容不同，请重新读取记录');
        }
        // 也核对原批次关联事实，损坏历史不能被重试伪装为正常成功。
        final detail = await findDetail(submission.missionId);
        final submittedAt = saved
            .map((item) => item.submittedAt)
            .reduce((left, right) => left.isAfter(right) ? left : right);
        return _submissionResult(detail!, submittedAt: submittedAt);
      }
      final detail = await findDetail(submission.missionId);
      if (detail == null) throw const EvidenceConflict('任务不存在，请刷新');
      final now = _now();
      final latestEvent = detail.events.lastOrNull;
      // 执行前的补充材料没有事件边界；已存在事件时，系统回拨不能伪造早于该事实的提交时刻。
      if (latestEvent != null && now.isBefore(latestEvent.occurredAt)) {
        throw const EvidenceConflict('系统时间早于最新执行记录，请校正后重试');
      }
      // 超时仍保存补充材料，原失败事实保留；提交时刻不使用拍摄时刻。
      if (detail.phase == MissionPhase.evidencePending &&
          detail.mission.verificationPolicy ==
              VerificationPolicy.requiredEvidence &&
          !now.isBefore(detail.schedule.evidenceDeadlineAt!)) {
        await _insertEvidenceDeadline(detail, detail.events.last, now);
      }
      for (final draft in submission.items) {
        final item = Evidence(
          id: draft.id,
          missionId: submission.missionId,
          submissionId: submission.id,
          submittedAt: now,
          type: draft.type,
          source: draft.source,
          content: draft.content,
          attachmentStorageKey: draft.attachmentStorageKey,
          attachmentFileName: draft.attachmentFileName,
          attachmentMimeType: draft.attachmentMimeType,
          capturedAt: draft.capturedAt,
          supersedesEvidenceId: null,
        );
        await insertEvidence(
          database,
          item,
          existingRecordId: existingRecordId,
        );
      }
      final saved = (await findDetail(submission.missionId))!;
      return _submissionResult(saved, submittedAt: now);
    });
  }

  EvidenceSubmissionResult _submissionResult(
    MissionDetail detail, {
    DateTime? submittedAt,
  }) {
    final deadline = detail.schedule.evidenceDeadlineAt;
    if (deadline == null) return EvidenceSubmissionResult.noDeadline;
    final hasDeadlineFailure = detail.failures.any(
      (failure) => failure.trigger == evidenceDeadlineMissedTrigger,
    );
    // 执行中晚交的材料可以先保存，END 时才固化超时失败事实；本次回执仍按
    // 本材料真实的事务提交时刻报告，响应恢复时也从已保存快照重算。
    if (hasDeadlineFailure ||
        (submittedAt != null && !submittedAt.isBefore(deadline))) {
      return EvidenceSubmissionResult.deadlineMissed;
    }
    return EvidenceSubmissionResult.submitted;
  }

  @override
  Future<Evidence> correctEvidence(EvidenceCorrection correction) async {
    final draft = correction.item;
    if (correction.missionId.trim().isEmpty ||
        draft.supersedesEvidenceId == null ||
        draft.supersedesEvidenceId!.trim().isEmpty) {
      throw ArgumentError('请选择一份当前有效的正式材料');
    }
    validateContentDraft(draft);
    return database.transaction(() async {
      await _acquireWrite(correction.missionId);
      final existing = await (database.select(
        database.evidenceRecords,
      )..where((table) => table.id.equals(draft.id))).getSingleOrNull();
      if (existing != null) {
        final saved = evidenceFromRow(existing);
        if (saved.missionId != correction.missionId ||
            saved.submissionId != draft.id ||
            !sameEvidenceInput(saved, draft)) {
          throw const EvidenceConflict('修正编号已用于不同内容，请重新读取记录');
        }
        await findDetail(correction.missionId);
        return saved;
      }
      final detail = await findDetail(correction.missionId);
      if (detail == null) {
        throw const EvidenceConflict('任务没有可修正的正式材料，请刷新');
      }
      final original = detail.effectiveEvidence.where(
        (item) => item.id == draft.supersedesEvidenceId,
      );
      if (original.length != 1 || original.single.type != draft.type) {
        throw const EvidenceConflict('原材料已被修正或类型不同，请读取最新记录');
      }
      final source = original.single;
      final now = _now();
      if (now.isBefore(source.submittedAt)) {
        throw const EvidenceConflict('系统时间早于原材料，请校正后重试');
      }
      final saved = Evidence(
        id: draft.id,
        missionId: correction.missionId,
        submissionId: draft.id,
        submittedAt: now,
        type: draft.type,
        source: draft.source,
        content: draft.content,
        attachmentStorageKey: draft.attachmentStorageKey,
        attachmentFileName: draft.attachmentFileName,
        attachmentMimeType: draft.attachmentMimeType,
        capturedAt: draft.capturedAt,
        supersedesEvidenceId: draft.supersedesEvidenceId,
      );
      // 只改说明时附件键不变，沿用原件而不新建来源记录；换了文件才各自持有原件。
      await insertEvidence(
        database,
        saved,
        sharedAttachment:
            draft.attachmentStorageKey != null &&
            draft.attachmentStorageKey == source.attachmentStorageKey,
      );
      return saved;
    });
  }

  @override
  Future<void> skipOptionalEvidence(String missionId) =>
      database.transaction(() async {
        await _acquireWrite(missionId);
        final detail = await findDetail(missionId);
        if (detail == null) throw const EvidenceConflict('任务不存在，请刷新');
        if (detail.mission.evidenceWaivedAt != null) {
          return; // 成功后响应丢失，保留第一次放弃时刻。
        }
        if (detail.mission.verificationPolicy !=
                VerificationPolicy.optionalEvidence ||
            detail.phase != MissionPhase.evidencePending) {
          throw const EvidenceConflict('只有待补的可选材料可以放弃提交');
        }
        final now = _now();
        if (now.isBefore(detail.events.last.occurredAt)) {
          throw const EvidenceConflict('系统时间早于结束记录，请校正后重试');
        }
        await (database.update(
          database.missions,
        )..where((table) => table.id.equals(missionId))).write(
          MissionsCompanion(
            evidenceWaivedAt: Value(now.millisecondsSinceEpoch),
            updatedAt: Value(now.millisecondsSinceEpoch),
          ),
        );
      });
  @override
  Future<int> reconcileEvidenceDeadlines() => database.transaction(() async {
    // 整次补算先取得全局写权限，提交材料和超时不会同时依据旧快照成功。
    await _acquireGlobalWrite();
    final now = _now();
    // 先筛已报告完成、未提交/关闭且绑定排期已到期的强制材料任务，
    // 排除历史终态与旧排期，避免每次查询都逐一重建已关闭任务的详情。
    final candidates = await _findDeadlineCandidateIds(now);
    var count = 0;
    for (final id in candidates) {
      final detail = (await findDetail(id))!;
      // 真实阶段仍由唯一推演核心判定：只有“待补材料且已过截止”才写超时事实。
      // 与提交材料同一口径：时钟回拨不能写出早于结束事实的落库时刻。
      if (detail.phase == MissionPhase.evidencePending &&
          !now.isBefore(detail.schedule.evidenceDeadlineAt!) &&
          !now.isBefore(detail.events.last.occurredAt)) {
        await _insertEvidenceDeadline(detail, detail.events.last, now);
        count++;
      }
    }
    return count;
  });

  /// 只筛可能需要补算的事实组合，最终阶段和写入仍在原事务内按领域规则复查。
  Future<List<String>> _findDeadlineCandidateIds(DateTime now) async {
    final rows = await database
        .customSelect(
          'SELECT m.id AS mission_id FROM execution_events e '
          'JOIN missions m ON m.id = e.mission_id '
          "JOIN execution_events s ON s.mission_id = m.id AND (s.type = 'START' OR s.is_retrospective = 1) "
          'JOIN mission_schedule_revisions r ON r.id = s.schedule_revision_id '
          'WHERE m.verification_policy = ? '
          'AND m.cancelled_at IS NULL '
          'AND m.evidence_waived_at IS NULL '
          "AND e.type = 'END' AND e.user_reported_result = 'COMPLETED' "
          'AND r.evidence_deadline_at IS NOT NULL '
          'AND r.evidence_deadline_at <= ? '
          'AND NOT EXISTS (SELECT 1 FROM evidence_records v WHERE v.mission_id = m.id '
          'AND v.supersedes_evidence_id IS NULL AND v.submitted_at < r.evidence_deadline_at) '
          'AND NOT EXISTS (SELECT 1 FROM failure_records f WHERE f.mission_id = m.id)',
          variables: [
            // 筛选条件与任务表保存的策略文本一致（见 missionToCompanion）。
            Variable.withString('REQUIRED_EVIDENCE'),
            Variable.withInt(now.millisecondsSinceEpoch),
          ],
          readsFrom: {
            database.missions,
            database.missionScheduleRevisions,
            database.executionEvents,
            database.evidenceRecords,
            database.failureRecords,
          },
        )
        .get();
    return [for (final row in rows) row.read<String>('mission_id')];
  }

  @override
  Future<Set<String>> referencedAttachmentKeys() async => {
    ...await businessAttachmentKeys(),
    ...await sessionAttachmentKeys(),
  };

  /// 普通内嵌图片无需解析。只读取会话记录顶层的文件键，忽略正文和工具参数。
  Future<Set<String>> sessionAttachmentKeys() async {
    final rows = await database
        .customSelect(
          r"""
      SELECT DISTINCT json_extract(data, '$.attachment_storage_key') AS k
      FROM assistant_session_records
      WHERE (instr(data, '"attachment_storage_key"') OR instr(data, '\u'))
        AND CASE WHEN json_valid(data) THEN json_type(data, '$.attachment_storage_key') = 'text' ELSE 0 END
      """,
          readsFrom: {database.assistantSessionRecords},
        )
        .get();
    return rows
        .map((row) => row.read<String>('k'))
        .where((key) => key.isNotEmpty)
        .toSet();
  }

  Future<Set<String>> businessAttachmentKeys() async {
    // 归档键同样在 SQL 内提取：不把整份撤销归档（含全部事件与记录）搬进 Dart 再解码。
    final rows = await database
        .customSelect(
          'SELECT attachment_storage_key AS k FROM records WHERE attachment_storage_key IS NOT NULL '
          'UNION SELECT attachment_storage_key FROM evidence_records WHERE attachment_storage_key IS NOT NULL '
          "UNION SELECT json_extract(e.value, '\$.attachment_storage_key') AS k "
          "FROM operation_receipts r, json_each(r.result_json, '\$.evidence_records') e "
          "WHERE r.kind = 'missionExecutionArchive' "
          "AND json_extract(e.value, '\$.attachment_storage_key') IS NOT NULL",
          readsFrom: {
            database.records,
            database.evidenceRecords,
            database.operationReceipts,
          },
        )
        .get();
    return {for (final row in rows) row.read<String>('k')};
  }
}

import 'package:drift/drift.dart';

import '../../domain/entities/execution_entities.dart';
import '../../domain/entities/goal_entities.dart';
import '../../domain/entities/record_entities.dart';
import '../local/app_database.dart';

/// 存储协议转换集中在边界，枚举重命名不会改变 SQL 中的既有字符串。
ContentType contentTypeFromStorage(String value) => switch (value) {
  'TEXT' => ContentType.text,
  'CODE' => ContentType.code,
  'IMAGE' => ContentType.image,
  'FILE' => ContentType.file,
  'MANUAL_RECORD' => ContentType.manualRecord,
  _ => throw FormatException('未知内容类型：$value'),
};

ContentSource contentSourceFromStorage(String value) => switch (value) {
  'USER' => ContentSource.user,
  'FILE_SYSTEM' => ContentSource.fileSystem,
  'CAMERA' => ContentSource.camera,
  _ => throw FormatException('未知内容来源：$value'),
};

/// 新材料创建记录；关联记录保留来源身份，两条入口均保存提交时的内容快照。
/// sharedAttachment 用于只改说明的附件修正：沿用原件，不新建来源记录，
/// 因为 records.attachment_storage_key 唯一，同一原件不能被两条记录同时持有。
Future<void> insertEvidence(
  AppDatabase database,
  Evidence item, {
  String? existingRecordId,
  bool sharedAttachment = false,
}) async {
  final payload = evidenceToCompanion(item);
  final mission = await (database.select(
    database.missions,
  )..where((t) => t.id.equals(item.missionId))).getSingle();
  if (existingRecordId != null) {
    final record = await (database.select(
      database.records,
    )..where((row) => row.id.equals(existingRecordId))).getSingleOrNull();
    if (record == null ||
        !sameEvidenceInput(
          evidenceDraftFromRecord(record, id: item.id),
          item,
        )) {
      throw const EvidenceConflict('记录内容已变化，请重新读取后关联');
    }
  } else if (!sharedAttachment) {
    await database
        .into(database.records)
        .insert(
          RecordsCompanion.insert(
            id: item.id,
            type: payload.type.value,
            source: payload.source.value,
            content: payload.content,
            attachmentStorageKey: payload.attachmentStorageKey,
            attachmentFileName: payload.attachmentFileName,
            attachmentMimeType: payload.attachmentMimeType,
            capturedAt: payload.capturedAt,
            occurredAt:
                (item.capturedAt ?? item.submittedAt).millisecondsSinceEpoch,
            createdAt: item.submittedAt.millisecondsSinceEpoch,
            goalId: Value(mission.goalId),
            goalNodeId: Value(mission.goalNodeId),
          ),
        );
  }
  await database
      .into(database.evidenceRecords)
      .insert(
        payload.copyWith(
          recordId: Value(
            sharedAttachment ? null : (existingRecordId ?? item.id),
          ),
        ),
      );
}

/// 存储层把稳定文本/UTC 毫秒转换成业务类型，未知值立即报错。
Evidence evidenceFromRow(EvidenceRow row) => Evidence(
  id: row.id,
  missionId: row.missionId,
  submissionId: row.submissionId,
  sourceRecordId: row.recordId,
  type: contentTypeFromStorage(row.type),
  source: contentSourceFromStorage(row.source),
  content: row.content,
  attachmentStorageKey: row.attachmentStorageKey,
  attachmentFileName: row.attachmentFileName,
  attachmentMimeType: row.attachmentMimeType,
  capturedAt: row.capturedAt == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(row.capturedAt!, isUtc: true),
  submittedAt: DateTime.fromMillisecondsSinceEpoch(
    row.submittedAt,
    isUtc: true,
  ),
  supersedesEvidenceId: row.supersedesEvidenceId,
);

/// 从既有记录准备材料意图，提交身份与时刻仍由材料命令决定。
EvidenceDraft evidenceDraftFromRecord(RecordRow row, {required String id}) =>
    EvidenceDraft.fromContent(recordDraftFromRow(row, id: id));

/// 数据行转换成独立记录草稿，不经过任务材料对象。
RecordDraft recordDraftFromRow(RecordRow row, {required String id}) =>
    RecordDraft(
      id: id,
      type: contentTypeFromStorage(row.type),
      source: contentSourceFromStorage(row.source),
      content: row.content,
      attachmentStorageKey: row.attachmentStorageKey,
      attachmentFileName: row.attachmentFileName,
      attachmentMimeType: row.attachmentMimeType,
      capturedAt: row.capturedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(row.capturedAt!, isUtc: true),
    );

EvidenceRecordsCompanion evidenceToCompanion(Evidence item) =>
    EvidenceRecordsCompanion.insert(
      id: item.id,
      missionId: item.missionId,
      submissionId: item.submissionId,
      type: switch (item.type) {
        ContentType.text => 'TEXT',
        ContentType.code => 'CODE',
        ContentType.image => 'IMAGE',
        ContentType.file => 'FILE',
        ContentType.manualRecord => 'MANUAL_RECORD',
      },
      source: switch (item.source) {
        ContentSource.user => 'USER',
        ContentSource.fileSystem => 'FILE_SYSTEM',
        ContentSource.camera => 'CAMERA',
      },
      content: Value(item.content),
      attachmentStorageKey: Value(item.attachmentStorageKey),
      attachmentFileName: Value(item.attachmentFileName),
      attachmentMimeType: Value(item.attachmentMimeType),
      capturedAt: Value(item.capturedAt?.millisecondsSinceEpoch),
      submittedAt: item.submittedAt.millisecondsSinceEpoch,
      supersedesEvidenceId: Value(item.supersedesEvidenceId),
    );

/// 同批次重试逐项比较业务输入，不重新捕获提交时间，也不接受换内容复用身份。
bool sameEvidenceInput(EvidenceDraft a, EvidenceDraft b) =>
    a.id == b.id &&
    a.type == b.type &&
    a.source == b.source &&
    a.content == b.content &&
    a.attachmentStorageKey == b.attachmentStorageKey &&
    a.attachmentFileName == b.attachmentFileName &&
    a.attachmentMimeType == b.attachmentMimeType &&
    a.capturedAt?.millisecondsSinceEpoch ==
        b.capturedAt?.millisecondsSinceEpoch &&
    a.supersedesEvidenceId == b.supersedesEvidenceId;

String executionTypeText(ExecutionEventType type) => switch (type) {
  ExecutionEventType.start => 'START',
  ExecutionEventType.pause => 'PAUSE',
  ExecutionEventType.resume => 'RESUME',
  ExecutionEventType.extend => 'EXTEND',
  ExecutionEventType.stop => 'STOP',
  ExecutionEventType.end => 'END',
};

ExecutionEventsCompanion eventToCompanion(ExecutionEvent event) =>
    ExecutionEventsCompanion.insert(
      id: event.id,
      missionId: event.missionId,
      sequence: event.sequence,
      type: executionTypeText(event.type),
      occurredAt: event.occurredAt.millisecondsSinceEpoch,
      scheduleRevisionId: Value(event.scheduleRevisionId),
      grantedDurationMinutes: Value(event.grantedDurationMinutes),
      reason: Value(event.reason),
      userReportedResult: Value(switch (event.userReportedResult) {
        UserReportedResult.completed => 'COMPLETED',
        UserReportedResult.notCompleted => 'NOT_COMPLETED',
        null => null,
      }),
      submitOptionalEvidence: Value(event.submitOptionalEvidence),
      isRetrospective: Value(event.isRetrospective),
    );

ExecutionEvent eventFromRow(ExecutionEventRow row) => ExecutionEvent(
  id: row.id,
  missionId: row.missionId,
  sequence: row.sequence,
  type: switch (row.type) {
    'START' => ExecutionEventType.start,
    'PAUSE' => ExecutionEventType.pause,
    'RESUME' => ExecutionEventType.resume,
    'EXTEND' => ExecutionEventType.extend,
    'STOP' => ExecutionEventType.stop,
    'END' => ExecutionEventType.end,
    _ => throw FormatException('未知执行动作：${row.type}'),
  },
  occurredAt: DateTime.fromMillisecondsSinceEpoch(row.occurredAt, isUtc: true),
  scheduleRevisionId: row.scheduleRevisionId,
  grantedDurationMinutes: row.grantedDurationMinutes,
  reason: row.reason,
  userReportedResult: switch (row.userReportedResult) {
    'COMPLETED' => UserReportedResult.completed,
    'NOT_COMPLETED' => UserReportedResult.notCompleted,
    null => null,
    _ => throw FormatException('未知报告结果：${row.userReportedResult}'),
  },
  submitOptionalEvidence: row.submitOptionalEvidence,
  isRetrospective: row.isRetrospective,
);

FailureRecord failureFromRow(FailureRecordRow row) => FailureRecord(
  id: row.id,
  missionId: row.missionId,
  trigger: row.trigger,
  occurredAt: DateTime.fromMillisecondsSinceEpoch(row.occurredAt, isUtc: true),
  createdAt: DateTime.fromMillisecondsSinceEpoch(row.createdAt, isUtc: true),
  userReasonCategory: row.userReasonCategory,
  userReasonText: row.userReasonText,
);

/// 创建表单和两种导入协议共用初始状态与时间精度。
GoalsCompanion newGoalRow(Goal goal) => GoalsCompanion.insert(
  id: goal.id,
  title: goal.title,
  description: Value(goal.description),
  why: Value(goal.why),
  desireLevel: Value(goal.desireLevel),
  status: const Value('ACTIVE'),
  createdAt: goal.createdAt.millisecondsSinceEpoch,
  updatedAt: goal.updatedAt.millisecondsSinceEpoch,
);

GoalNodesCompanion newNodeRow(GoalNodeCreation node, int orderIndex) =>
    GoalNodesCompanion.insert(
      id: node.id,
      goalId: node.goalId,
      parentNodeId: Value(node.parentNodeId),
      title: node.title,
      description: Value(node.description),
      orderIndex: orderIndex,
      createdAt: node.createdAt.millisecondsSinceEpoch,
      updatedAt: node.createdAt.millisecondsSinceEpoch,
    );

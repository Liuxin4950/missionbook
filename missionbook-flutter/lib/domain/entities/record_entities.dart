/// 原始内容的读取形式；不代表完成或验证结论。
enum ContentType { text, code, image, file, manualRecord }

/// 内容输入渠道，不代表作者身份。
enum ContentSource { user, fileSystem, camera }

/// 记录与材料草稿共用的内容字段，不包含归属、提交、修正或任务事实。
class ContentDraft {
  const ContentDraft({
    required this.id,
    required this.type,
    required this.source,
    this.content,
    this.attachmentStorageKey,
    this.attachmentFileName,
    this.attachmentMimeType,
    this.capturedAt,
  });
  final String id;
  final ContentType type;
  final ContentSource source;
  final String? content;
  final String? attachmentStorageKey;
  final String? attachmentFileName;
  final String? attachmentMimeType;
  final DateTime? capturedAt;
}

/// 独立记录的保存意图；没有任务提交、修正或执行语义。
class RecordDraft extends ContentDraft {
  const RecordDraft({
    required super.id,
    required super.type,
    required super.source,
    super.content,
    super.attachmentStorageKey,
    super.attachmentFileName,
    super.attachmentMimeType,
    super.capturedAt,
  });

  /// 更新正文或附件说明，保留草稿身份和附件。
  RecordDraft copyWithContent(String? content) => RecordDraft(
    id: id,
    type: type,
    source: source,
    content: content,
    attachmentStorageKey: attachmentStorageKey,
    attachmentFileName: attachmentFileName,
    attachmentMimeType: attachmentMimeType,
    capturedAt: capturedAt,
  );
}

/// 已保存记录的只读投影；分页正文可截断，编辑时需另读完整内容。
class SavedRecord {
  const SavedRecord({
    required this.id,
    required this.type,
    required this.source,
    required this.occurredAt,
    required this.createdAt,
    this.content,
    this.attachmentStorageKey,
    this.attachmentFileName,
    this.attachmentMimeType,
    this.capturedAt,
    this.contentLength,
    this.contentOffset,
    this.goalId,
    this.nodeId,
    this.goalTitle,
    this.nodeTitle,
    this.materialMissionId,
    this.materialMissionTitle,
    this.nextContentOffset,
    this.contentTruncated = false,
  });
  final String id;
  final ContentType type;
  final ContentSource source;
  final String? content,
      attachmentStorageKey,
      attachmentFileName,
      attachmentMimeType;
  final DateTime? capturedAt;
  final int? contentLength, contentOffset;
  final DateTime occurredAt, createdAt;
  final String? goalId, nodeId, goalTitle, nodeTitle;
  final String? materialMissionId, materialMissionTitle;
  final int? nextContentOffset;
  final bool contentTruncated;
}

/// 有界记录列表，页面不依赖 SQL 列名或工具 JSON。
class RecordPage {
  RecordPage({
    required List<SavedRecord> items,
    required this.total,
    this.nextOffset,
  }) : items = List.unmodifiable(items);
  final List<SavedRecord> items;
  final int total;
  final int? nextOffset;
}

/// 任务材料草稿；修正目标仅属于材料，不进入记录模型。
class EvidenceDraft extends ContentDraft {
  const EvidenceDraft({
    required super.id,
    required super.type,
    required super.source,
    super.content,
    super.attachmentStorageKey,
    super.attachmentFileName,
    super.attachmentMimeType,
    super.capturedAt,
    this.supersedesEvidenceId,
  });

  EvidenceDraft.fromContent(ContentDraft value, {String? supersedesEvidenceId})
    : this(
        id: value.id,
        type: value.type,
        source: value.source,
        content: value.content,
        attachmentStorageKey: value.attachmentStorageKey,
        attachmentFileName: value.attachmentFileName,
        attachmentMimeType: value.attachmentMimeType,
        capturedAt: value.capturedAt,
        supersedesEvidenceId: supersedesEvidenceId,
      );
  final String? supersedesEvidenceId; // 修正指向旧正式材料；首次提交为空。

  /// 附件说明留空时保存为 null，纯文本内容交给提交规则校验。
  EvidenceDraft withEditorText(String? text) {
    final attachment = type == ContentType.image || type == ContentType.file;
    return copyWithContent(
      attachment && (text?.trim().isEmpty ?? true) ? null : text,
    );
  }

  /// 文本框提供新的内容，其他身份及附件引用保持不变。
  EvidenceDraft copyWithContent(String? content) => EvidenceDraft(
    id: id,
    type: type,
    source: source,
    content: content,
    attachmentStorageKey: attachmentStorageKey,
    attachmentFileName: attachmentFileName,
    attachmentMimeType: attachmentMimeType,
    capturedAt: capturedAt,
    supersedesEvidenceId: supersedesEvidenceId,
  );
}

/// 不可变的正式材料。extends 复用草稿的内容字段，super 参数传给父类构造。
/// 新增的提交批次和时刻由写入事务提供，不采用页面时间。
class Evidence extends EvidenceDraft {
  const Evidence({
    required super.id,
    required this.missionId,
    required this.submissionId,
    required this.submittedAt,
    this.sourceRecordId,
    required super.type,
    required super.source,
    super.content,
    super.attachmentStorageKey,
    super.attachmentFileName,
    super.attachmentMimeType,
    super.capturedAt,
    super.supersedesEvidenceId,
  });

  final String missionId;
  final String submissionId; // 一批材料共用的稳定身份，用于识别响应丢失后的重试。
  final DateTime submittedAt;
  final String? sourceRecordId; // 原记录可删除，材料内容仍由本对象自持。
}

/// 固定一次提交的完整输入。复制为不可修改列表，避免点击保存后草稿变化。
class EvidenceSubmission {
  EvidenceSubmission({
    required this.id,
    required this.missionId,
    required List<EvidenceDraft> items,
  }) : items = List.unmodifiable(items);
  final String id;
  final String missionId;
  final List<EvidenceDraft> items;
}

/// 一条修正的固定输入；重试沿用同一草稿 id，不覆盖原记录。
class EvidenceCorrection {
  const EvidenceCorrection({required this.missionId, required this.item});
  final String missionId;
  final EvidenceDraft item;
}

/// 材料均已保存；deadlineMissed 表示本材料提交时刻已到/超过截止，
/// noDeadline 表示该任务没有截止时刻。任务超时失败事实仍按执行规则独立固化。
enum EvidenceSubmissionResult { submitted, deadlineMissed, noDeadline }

/// 记录转材料的提交事实，包含实际分配的材料编号。
typedef RecordEvidenceReceipt = ({
  String evidenceId,
  EvidenceSubmissionResult deadline,
});

extension RecordEvidenceReceiptJson on RecordEvidenceReceipt {
  Map<String, Object?> toReceiptJson(String recordId, String missionId) => {
    'saved': true,
    'recordId': recordId,
    'missionId': missionId,
    'evidenceId': evidenceId,
    'deadlineStatus': evidenceDeadlineStatus(deadline),
  };
}

/// 工具回执对外使用的明确截止状态；无截止日期时不伪称“按时”。
String evidenceDeadlineStatus(EvidenceSubmissionResult result) =>
    switch (result) {
      EvidenceSubmissionResult.submitted => 'ON_TIME',
      EvidenceSubmissionResult.deadlineMissed => 'DEADLINE_MISSED',
      EvidenceSubmissionResult.noDeadline => 'NOT_APPLICABLE',
    };

class EvidenceConflict implements Exception {
  const EvidenceConflict(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 总结队列的对象层级；数据库和工具协议只在边界使用稳定的 [name]。
enum AnalysisScope {
  mission,
  node,
  goal;

  /// 未知层级必须报错，不能误当成目标总结或读取另一类对象。
  static AnalysisScope parse(String value) => switch (value) {
    'mission' => mission,
    'node' => node,
    'goal' => goal,
    _ => throw FormatException('未知总结层级：$value'),
  };
}

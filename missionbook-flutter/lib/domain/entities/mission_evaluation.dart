import 'dart:convert';

/// 单条完成标准在本轮评价中的支持状态；必须与用户报告结果分开看。
enum CriterionSupportStatus {
  supported('supported'),
  insufficientEvidence('insufficient_evidence'),
  conflictingEvidence('conflicting_evidence'),
  notMet('not_met');

  const CriterionSupportStatus(this.code);
  final String code;

  static CriterionSupportStatus parse(Object? raw) {
    for (final value in values) {
      if (value.code == raw) return value;
    }
    throw FormatException('未知完成标准支持状态：$raw');
  }
}

/// 任务级评价的整体证据状态；区分自报采信、材料支持、不足、冲突、未达与识别失败。
enum MissionEvidenceStatus {
  selfReportAccepted('self_report_accepted'),
  evidenceBacked('evidence_backed'),
  insufficientEvidence('insufficient_evidence'),
  conflictingEvidence('conflicting_evidence'),
  notMet('not_met'),
  unreadableEvidence('unreadable_evidence');

  const MissionEvidenceStatus(this.code);
  final String code;

  static MissionEvidenceStatus parse(Object? raw) {
    for (final value in values) {
      if (value.code == raw) return value;
    }
    throw FormatException('未知任务评价证据状态：$raw');
  }
}

/// 针对单个完成标准的结构化核对条目。
final class CriterionVerification {
  CriterionVerification({
    required this.criterion,
    required this.status,
    required this.basis,
    this.missingInfo,
    this.nextVerification,
    List<String> refIds = const [],
  }) : refIds = List.unmodifiable(refIds);

  final String criterion;
  final CriterionSupportStatus status;
  final String basis;
  final String? missingInfo;
  final String? nextVerification;
  final List<String> refIds;

  Map<String, Object?> toJson() => {
    'criterion': criterion,
    'status': status.code,
    'basis': basis,
    if (missingInfo != null && missingInfo!.trim().isNotEmpty)
      'missingInfo': missingInfo!.trim(),
    if (nextVerification != null && nextVerification!.trim().isNotEmpty)
      'nextVerification': nextVerification!.trim(),
    'refIds': refIds,
  };

  factory CriterionVerification.fromJson(Map<String, Object?> json) {
    final criterion = _requireNonEmptyString(json['criterion'], 'criterion');
    final status = CriterionSupportStatus.parse(json['status']);
    final basis = _requireNonEmptyString(json['basis'], 'basis');
    final missingInfo = _optionalTrimmedString(json['missingInfo'], 'missingInfo');
    final nextVerification = _optionalTrimmedString(
      json['nextVerification'],
      'nextVerification',
    );
    final refIds = _parseRefIds(json['refIds'], 'criteriaChecks.refIds');
    return CriterionVerification(
      criterion: criterion,
      status: status,
      basis: basis,
      missingInfo: missingInfo,
      nextVerification: nextVerification,
      refIds: refIds,
    );
  }
}

/// 与任务评价正文同轮生成、同版本落库的结构化验收结果。
final class MissionEvaluation {
  MissionEvaluation({
    required this.summary,
    required this.evidenceStatus,
    List<CriterionVerification> criteriaChecks = const [],
    List<String> missingInfo = const [],
    this.verificationSuggestion,
    List<String> refIds = const [],
    this.userReportPreserved = true,
  }) : criteriaChecks = List.unmodifiable(criteriaChecks),
       missingInfo = List.unmodifiable(missingInfo),
       refIds = List.unmodifiable(refIds);

  static const _allowedKeys = {
    'summary',
    'evidenceStatus',
    'criteriaChecks',
    'missingInfo',
    'verificationSuggestion',
    'refIds',
    'userReportPreserved',
  };

  final String summary;
  final MissionEvidenceStatus evidenceStatus;
  final List<CriterionVerification> criteriaChecks;
  final List<String> missingInfo;
  final String? verificationSuggestion;
  final List<String> refIds;
  final bool userReportPreserved;

  Map<String, Object?> toJson() => {
    'summary': summary,
    'evidenceStatus': evidenceStatus.code,
    'criteriaChecks': [for (final check in criteriaChecks) check.toJson()],
    'missingInfo': missingInfo,
    if (verificationSuggestion != null &&
        verificationSuggestion!.trim().isNotEmpty)
      'verificationSuggestion': verificationSuggestion!.trim(),
    'refIds': refIds,
    'userReportPreserved': userReportPreserved,
  };

  /// 只读投影用：接受 JSON 字符串或 Map；格式无效时返回 null，不在展示层做解析。
  static MissionEvaluation? tryParse(Object? raw) {
    if (raw == null) return null;
    try {
      final Object? decoded;
      if (raw is String) {
        if (raw.trim().isEmpty) return null;
        decoded = jsonDecode(raw);
      } else {
        decoded = raw;
      }
      if (decoded is! Map) return null;
      final map = Map<String, Object?>.from(decoded);
      final summary = _requireNonEmptyString(map['summary'], 'summary');
      final status = MissionEvidenceStatus.parse(map['evidenceStatus']);
      final checksRaw = map['criteriaChecks'];
      final checks = <CriterionVerification>[];
      if (checksRaw is List) {
        for (final item in checksRaw) {
          if (item is! Map) return null;
          checks.add(
            CriterionVerification.fromJson(Map<String, Object?>.from(item)),
          );
        }
      }
      final missing = _parseStringList(map['missingInfo'], 'missingInfo');
      final suggestion = _optionalTrimmedString(
        map['verificationSuggestion'],
        'verificationSuggestion',
      );
      final refs = _parseRefIds(map['refIds'], 'refIds');
      return MissionEvaluation(
        summary: summary,
        evidenceStatus: status,
        criteriaChecks: checks,
        missingInfo: missing,
        verificationSuggestion: suggestion,
        refIds: refs,
        userReportPreserved: map['userReportPreserved'] != false,
      );
    } on Object {
      return null;
    }
  }

  /// 严格校验模型同轮输出，阻止伪造来源引用或把缺失/识别失败材料冒充充分支持。
  factory MissionEvaluation.parseAndValidate(
    String rawJson, {
    required Set<String> allowedRefIds,
    required Set<String> readableEvidenceRefIds,
    required Set<String> unreadableRefIds,
    required bool requiresEvidence,
    String Function(String)? normalizeSummary,
  }) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException {
      throw const FormatException('任务评价返回内容不是有效 JSON');
    }
    if (decoded is! Map) {
      throw const FormatException('任务评价返回内容必须是 JSON 对象');
    }
    final map = Map<String, Object?>.from(decoded);
    if (!map.keys.every(_allowedKeys.contains)) {
      throw const FormatException('任务评价返回内容包含不允许的字段');
    }
    final rawSummary = _requireNonEmptyString(map['summary'], 'summary');
    final summary = normalizeSummary == null
        ? rawSummary
        : normalizeSummary(rawSummary).trim();
    if (summary.isEmpty) {
      throw const FormatException('任务评价正文为空');
    }
    final evidenceStatus = MissionEvidenceStatus.parse(map['evidenceStatus']);
    final hasReadableEvidence = readableEvidenceRefIds.isNotEmpty;
    if (evidenceStatus == MissionEvidenceStatus.evidenceBacked &&
        !hasReadableEvidence) {
      throw const FormatException('缺少可核验的有效材料时不能判定为已有材料支持');
    }
    if (requiresEvidence &&
        evidenceStatus == MissionEvidenceStatus.selfReportAccepted) {
      throw const FormatException('要求提交材料的任务不能仅按自报采信');
    }
    final rawChecks = map['criteriaChecks'];
    if (rawChecks is! List || rawChecks.isEmpty) {
      throw const FormatException('结构化任务评价必须包含至少一条 criteriaChecks 核对条目');
    }
    final checks = <CriterionVerification>[];
    final citedReadableRefs = <String>{};
    for (final rawItem in rawChecks) {
      if (rawItem is! Map) {
        throw const FormatException('criteriaChecks 条目必须是对象');
      }
      final check = CriterionVerification.fromJson(
        Map<String, Object?>.from(rawItem),
      );
      if (check.refIds.isEmpty) {
        throw const FormatException('每条 criteriaChecks 必须引用至少一项本轮来源');
      }
      for (final refId in check.refIds) {
        if (!allowedRefIds.contains(refId)) {
          throw FormatException('评价引用了本轮未提供的来源：$refId');
        }
        if (readableEvidenceRefIds.contains(refId)) {
          citedReadableRefs.add(refId);
        }
      }
      if (check.status == CriterionSupportStatus.supported) {
        for (final refId in check.refIds) {
          if (unreadableRefIds.contains(refId)) {
            throw FormatException('识别失败的材料不能作为已支持依据：$refId');
          }
        }
        if (requiresEvidence &&
            !check.refIds.any(readableEvidenceRefIds.contains)) {
          throw const FormatException('要求提交材料的任务中，已支持的标准必须引用可核验材料');
        }
      }
      checks.add(check);
    }
    final missingInfo = _parseStringList(map['missingInfo'], 'missingInfo');
    final suggestion = _optionalTrimmedString(
      map['verificationSuggestion'],
      'verificationSuggestion',
    );
    final refIds = _parseRefIds(map['refIds'], 'refIds');
    if (refIds.isEmpty) {
      throw const FormatException('任务评价必须至少引用一项本轮有效依据');
    }
    for (final refId in refIds) {
      if (!allowedRefIds.contains(refId)) {
        throw FormatException('评价引用了本轮未提供的来源：$refId');
      }
      if (readableEvidenceRefIds.contains(refId)) {
        citedReadableRefs.add(refId);
      }
    }
    if (evidenceStatus == MissionEvidenceStatus.evidenceBacked &&
        citedReadableRefs.isEmpty) {
      throw const FormatException('标记为已有材料支持时，必须实际引用至少一项可核验材料');
    }
    return MissionEvaluation(
      summary: summary,
      evidenceStatus: evidenceStatus,
      criteriaChecks: checks,
      missingInfo: missingInfo,
      verificationSuggestion: suggestion,
      refIds: refIds,
      userReportPreserved: true,
    );
  }
}

String _requireNonEmptyString(Object? value, String field) {
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('任务评价缺少有效字段：$field');
  }
  return value.trim();
}

String? _optionalTrimmedString(Object? value, String field) {
  if (value == null) return null;
  if (value is! String) {
    throw FormatException('任务评价字段必须为字符串：$field');
  }
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

List<String> _parseStringList(Object? value, String field) {
  if (value == null) return const [];
  if (value is! List) {
    throw FormatException('任务评价字段必须为字符串数组：$field');
  }
  final out = <String>[];
  for (final item in value) {
    if (item is! String) {
      throw FormatException('任务评价数组元素必须为字符串：$field');
    }
    final trimmed = item.trim();
    if (trimmed.isNotEmpty) out.add(trimmed);
  }
  return out;
}

List<String> _parseRefIds(Object? value, String field) {
  final list = _parseStringList(value, field);
  return list.toSet().toList();
}

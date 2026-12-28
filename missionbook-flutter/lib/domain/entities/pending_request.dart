import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dsh_client/dsh_client.dart';

import 'interaction_entities.dart';
import 'proactive_inbox.dart';

/// 统一待处理请求的类别；决定来源适配器提供的具体内容与动作。
enum PendingRequestKind {
  question,
  operationApproval,
  planReview,
  proactive,
  dshApproval,
  dshQuestion,
  capability,
  recovery,
}

/// 请求生命周期状态；由汇总服务按来源有效性投影，不承担业务事务。
enum PendingRequestStatus {
  pending,
  submitting,
  executing,
  succeeded,
  failed,
  cancelled,
  stale,
  unknown,
}

/// 请求可执行的动作；具体可用性由来源写入 [PendingRequestActionSpec]。
enum PendingRequestAction {
  answer,
  approve,
  reject,
  pass,
  edit,
  openReview,
  retry,
  checkOutcome,
  requestPermission,
  openSettings,
  dismiss,
}

/// 请求来源；用于跨入口去重与路由回对应业务域。
enum PendingRequestSource {
  chat,
  proactive,
  supervision,
  development,
  platform,
  recovery,
}

/// 请求定位信息；仅保存业务身份，不携带正文或工具参数。
final class PendingRequestTarget {
  const PendingRequestTarget({
    this.sessionId,
    this.operationId,
    this.inboxId,
    this.missionId,
    this.goalId,
    this.developmentSessionId,
    this.eventId,
    this.capability,
  });

  final String? sessionId, operationId, inboxId, missionId, goalId;
  final String? developmentSessionId, eventId, capability;

  Map<String, Object?> toJson() => {
    if (sessionId != null) 'sessionId': sessionId,
    if (operationId != null) 'operationId': operationId,
    if (inboxId != null) 'inboxId': inboxId,
    if (missionId != null) 'missionId': missionId,
    if (goalId != null) 'goalId': goalId,
    if (developmentSessionId != null)
      'developmentSessionId': developmentSessionId,
    if (eventId != null) 'eventId': eventId,
    if (capability != null) 'capability': capability,
  };

  static PendingRequestTarget? fromJson(Object? value) {
    if (value is! Map) return null;
    String? read(String key) {
      final raw = value[key];
      return raw is String ? raw : null;
    }

    return PendingRequestTarget(
      sessionId: read('sessionId'),
      operationId: read('operationId'),
      inboxId: read('inboxId'),
      missionId: read('missionId'),
      goalId: read('goalId'),
      developmentSessionId: read('developmentSessionId'),
      eventId: read('eventId'),
      capability: read('capability'),
    );
  }
}

/// 单个动作的可用性描述；`requiresUi` 的动作只打开界面而不直接提交。
final class PendingRequestActionSpec {
  const PendingRequestActionSpec({
    required this.action,
    required this.label,
    this.actionId,
    this.optionId,
    this.enabled = true,
    this.reason,
    this.requiresUi = false,
    this.fromNotification = false,
    this.takesText = false,
  });

  final PendingRequestAction action;
  final String label;

  /// 同一请求内唯一动作身份；带选项时为 `answer:<optionId>`。
  final String? actionId;
  final String? optionId;
  final bool enabled;
  final String? reason;
  final bool requiresUi;
  final bool fromNotification;
  final bool takesText;

  String get identity =>
      actionId ?? (optionId == null ? action.name : '${action.name}:$optionId');

  Map<String, Object?> toJson() => {
    'action': action.name,
    if (actionId != null) 'actionId': actionId,
    if (optionId != null) 'optionId': optionId,
    'label': label,
    'enabled': enabled,
    if (reason != null) 'reason': reason,
    if (requiresUi) 'requiresUi': true,
    if (fromNotification) 'fromNotification': true,
    if (takesText) 'takesText': true,
  };

  static PendingRequestActionSpec? fromJson(Object? value) {
    if (value is! Map) return null;
    final rawAction = value['action'];
    final rawLabel = value['label'];
    if (rawAction is! String || rawLabel is! String) return null;
    final action = _actionByName(rawAction);
    if (action == null) return null;
    final rawReason = value['reason'];
    final rawActionId = value['actionId'];
    final rawOptionId = value['optionId'];
    return PendingRequestActionSpec(
      action: action,
      label: rawLabel,
      actionId: rawActionId is String && rawActionId.isNotEmpty
          ? rawActionId
          : null,
      optionId: rawOptionId is String && rawOptionId.isNotEmpty
          ? rawOptionId
          : null,
      enabled: value['enabled'] is bool ? value['enabled']! as bool : true,
      reason: rawReason is String ? rawReason : null,
      requiresUi: value['requiresUi'] is bool
          ? value['requiresUi']! as bool
          : false,
      takesText: value['takesText'] == true,
      fromNotification: value['fromNotification'] is bool
          ? value['fromNotification']! as bool
          : false,
    );
  }
}

/// 请求公共头部；`sourceRefs` 记录合并前的来源身份，供对账与调试使用。
final class PendingRequestHeader {
  const PendingRequestHeader({
    required this.id,
    required this.version,
    required this.kind,
    required this.source,
    required this.status,
    required this.summary,
    required this.createdAt,
    required this.actions,
    this.blockingReason,
    this.expiresAt,
    this.target,
    this.resultRef,
    this.dedupeKey,
    this.sourceRefs = const [],
  });

  final String id, version, summary;
  final PendingRequestKind kind;
  final PendingRequestSource source;
  final PendingRequestStatus status;
  final String? blockingReason, dedupeKey;
  final int createdAt;
  final int? expiresAt;
  final List<PendingRequestActionSpec> actions;
  final PendingRequestTarget? target, resultRef;
  final List<String> sourceRefs;

  /// 转成不含 `sourceRefs`/`resultRef` 的摘要，避免 UI 与通知复制正文细节。
  PendingRequestSummary toSummary() => PendingRequestSummary(
    id: id,
    version: version,
    kind: kind,
    source: source,
    status: status,
    summary: summary,
    createdAt: createdAt,
    actions: actions,
    blockingReason: blockingReason,
    expiresAt: expiresAt,
    target: target,
    dedupeKey: dedupeKey,
  );

  PendingRequestHeader copyWith({
    PendingRequestStatus? status,
    int? createdAt,
    List<PendingRequestActionSpec>? actions,
    String? blockingReason,
    List<String>? sourceRefs,
    PendingRequestTarget? resultRef,
  }) => PendingRequestHeader(
    id: id,
    version: version,
    kind: kind,
    source: source,
    status: status ?? this.status,
    summary: summary,
    createdAt: createdAt ?? this.createdAt,
    actions: actions ?? this.actions,
    blockingReason: blockingReason ?? this.blockingReason,
    expiresAt: expiresAt,
    target: target,
    resultRef: resultRef ?? this.resultRef,
    dedupeKey: dedupeKey,
    sourceRefs: sourceRefs ?? this.sourceRefs,
  );
}

/// 对外暴露的请求摘要；只含头部投影，不含类型化正文。
final class PendingRequestSummary {
  const PendingRequestSummary({
    required this.id,
    required this.version,
    required this.kind,
    required this.source,
    required this.status,
    required this.summary,
    required this.createdAt,
    required this.actions,
    this.blockingReason,
    this.expiresAt,
    this.target,
    this.dedupeKey,
  });

  final String id, version, summary;
  final PendingRequestKind kind;
  final PendingRequestSource source;
  final PendingRequestStatus status;
  final String? blockingReason, dedupeKey;
  final int createdAt;
  final int? expiresAt;
  final List<PendingRequestActionSpec> actions;
  final PendingRequestTarget? target;

  static PendingRequestSummary? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final version = value['version'];
    final rawKind = value['kind'];
    final rawSource = value['source'];
    final rawStatus = value['status'];
    final summary = value['summary'];
    if (id is! String ||
        id.isEmpty ||
        version is! String ||
        version.isEmpty ||
        rawKind is! String ||
        rawSource is! String ||
        rawStatus is! String ||
        summary is! String) {
      return null;
    }
    final kind = PendingRequestKind.values.asNameMap()[rawKind];
    final source = PendingRequestSource.values.asNameMap()[rawSource];
    final status = PendingRequestStatus.values.asNameMap()[rawStatus];
    if (kind == null || source == null || status == null) return null;
    final rawActions = value['actions'];
    final actions = <PendingRequestActionSpec>[];
    if (rawActions is List) {
      for (final raw in rawActions) {
        final action = PendingRequestActionSpec.fromJson(raw);
        if (action != null) actions.add(action);
      }
    }
    return PendingRequestSummary(
      id: id,
      version: version,
      kind: kind,
      source: source,
      status: status,
      summary: summary,
      createdAt: _intField(value['createdAt']) ?? 0,
      actions: actions,
      blockingReason: _stringField(value['blockingReason']),
      expiresAt: _intField(value['expiresAt']),
      target: PendingRequestTarget.fromJson(value['target']),
      dedupeKey: _stringField(value['dedupeKey']),
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'version': version,
    'kind': kind.name,
    'source': source.name,
    'status': status.name,
    'summary': summary,
    'createdAt': createdAt,
    'actions': [for (final action in actions) action.toJson()],
    if (blockingReason != null) 'blockingReason': blockingReason,
    if (expiresAt != null) 'expiresAt': expiresAt,
    if (target != null) 'target': target!.toJson(),
    if (dedupeKey != null) 'dedupeKey': dedupeKey,
  };
}

/// 类型化正文；各来源只填充自己关心的字段，避免万能字段包。
sealed class PendingRequestContent {
  const PendingRequestContent();
}

final class QuestionPendingContent extends PendingRequestContent {
  const QuestionPendingContent({
    required this.request,
    this.fromProactive = false,
  });

  final InteractionRequest request;
  final bool fromProactive;
}

final class OperationPendingContent extends PendingRequestContent {
  const OperationPendingContent({
    required this.operationId,
    required this.toolName,
    required this.isWrite,
    required this.isPlan,
    required this.itemCount,
    required this.hasConflicts,
    required this.canConfirm,
    required this.preview,
    this.permissionReason,
    this.sessionId,
  });

  final String operationId, toolName, preview;
  final String? permissionReason, sessionId;
  final bool isWrite, isPlan, hasConflicts, canConfirm;
  final int itemCount;
}

final class ProactivePendingContent extends PendingRequestContent {
  const ProactivePendingContent({
    required this.item,
    required this.request,
    required this.hasDraft,
    required this.itemCount,
    required this.hasConflicts,
  });

  final ProactiveInboxItem item;
  final InteractionRequest request;
  final bool hasDraft, hasConflicts;
  final int itemCount;
}

final class DshApprovalPendingContent extends PendingRequestContent {
  const DshApprovalPendingContent({
    required this.request,
    required this.sessionId,
  });

  final ApprovalRequest request;
  final String sessionId;
}

final class DshQuestionPendingContent extends PendingRequestContent {
  const DshQuestionPendingContent({
    required this.request,
    required this.sessionId,
  });

  final UserQuestionRequest request;
  final String sessionId;
}

final class CapabilityPendingContent extends PendingRequestContent {
  const CapabilityPendingContent({
    required this.capability,
    required this.platformState,
  });

  final String capability, platformState;
}

final class RecoveryPendingContent extends PendingRequestContent {
  const RecoveryPendingContent({
    required this.failureCode,
    required this.message,
  });

  final String failureCode, message;
}

/// 请求聚合体；头部承担身份与展示，内容承载来源业务数据。
final class PendingRequest {
  const PendingRequest({required this.header, required this.content});

  final PendingRequestHeader header;
  final PendingRequestContent content;

  PendingRequest copyWith({
    PendingRequestHeader? header,
    PendingRequestContent? content,
  }) => PendingRequest(
    header: header ?? this.header,
    content: content ?? this.content,
  );
}

/// 持久化头部投影；不含问题正文、附件或工具参数。
final class PendingRequestSnapshot {
  const PendingRequestSnapshot({
    required this.id,
    required this.version,
    required this.kind,
    required this.source,
    required this.status,
    required this.summary,
    required this.createdAt,
    required this.updatedAt,
    required this.actions,
    this.blockingReason,
    this.expiresAt,
    this.target,
    this.resultRef,
    this.dedupeKey,
  });

  final String id, version, kind, source, status, summary;
  final String? blockingReason, dedupeKey;
  final int createdAt, updatedAt;
  final int? expiresAt;
  final List<PendingRequestActionSpec> actions;
  final PendingRequestTarget? target, resultRef;

  Map<String, Object?> toJson() => {
    'id': id,
    'version': version,
    'kind': kind,
    'source': source,
    'status': status,
    'summary': summary,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
    'actions': [for (final action in actions) action.toJson()],
    if (blockingReason != null) 'blockingReason': blockingReason,
    if (expiresAt != null) 'expiresAt': expiresAt,
    if (target != null) 'target': target!.toJson(),
    if (resultRef != null) 'resultRef': resultRef!.toJson(),
    if (dedupeKey != null) 'dedupeKey': dedupeKey,
  };

  static PendingRequestSnapshot? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = _stringField(value['id']);
    final version = _stringField(value['version']);
    final kind = _stringField(value['kind']);
    final source = _stringField(value['source']);
    final status = _stringField(value['status']);
    final summary = _stringField(value['summary']);
    final createdAt = _intField(value['createdAt']);
    final updatedAt = _intField(value['updatedAt']);
    if (id == null ||
        version == null ||
        kind == null ||
        source == null ||
        status == null ||
        summary == null ||
        createdAt == null ||
        updatedAt == null) {
      return null;
    }
    final actions = <PendingRequestActionSpec>[];
    final rawActions = value['actions'];
    if (rawActions is List) {
      for (final raw in rawActions) {
        final spec = PendingRequestActionSpec.fromJson(raw);
        if (spec == null) return null;
        actions.add(spec);
      }
    } else if (rawActions != null) {
      return null;
    }
    return PendingRequestSnapshot(
      id: id,
      version: version,
      kind: kind,
      source: source,
      status: status,
      summary: summary,
      createdAt: createdAt,
      updatedAt: updatedAt,
      actions: actions,
      blockingReason: _stringField(value['blockingReason']),
      expiresAt: _intField(value['expiresAt']),
      target: PendingRequestTarget.fromJson(value['target']),
      resultRef: PendingRequestTarget.fromJson(value['resultRef']),
      dedupeKey: _stringField(value['dedupeKey']),
    );
  }
}

/// 请求头部快照存储；实现负责坏数据容错与容量上限。
abstract interface class PendingRequestStore {
  Future<List<PendingRequestSnapshot>> loadAll();

  Future<void> replaceAll(Iterable<PendingRequestSnapshot> snapshots);

  Future<void> close();
}

/// 内存存储；用于测试与无持久化场景。
final class MemoryPendingRequestStore implements PendingRequestStore {
  MemoryPendingRequestStore([
    Iterable<PendingRequestSnapshot> initial = const [],
  ]) : _snapshots = [...initial];

  List<PendingRequestSnapshot> _snapshots;

  @override
  Future<List<PendingRequestSnapshot>> loadAll() async =>
      List<PendingRequestSnapshot>.unmodifiable(_snapshots);

  @override
  Future<void> replaceAll(Iterable<PendingRequestSnapshot> snapshots) async {
    _snapshots = [...snapshots];
  }

  @override
  Future<void> close() async {}
}

/// 对规范化 JSON 计算 SHA-256；Map 键按 UTF-8 code unit 升序，列表保持顺序。
String pendingRequestDigest(Object? value) =>
    sha256.convert(utf8.encode(_canonicalJson(value))).toString();

String _canonicalJson(Object? value) => jsonEncode(_canonicalize(value));

Object? _canonicalize(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((key) => key.toString()).toList()
      ..sort(_compareUtf8);
    return <String, Object?>{
      for (final key in keys) key: _canonicalize(value[key]),
    };
  }
  if (value is Iterable) {
    return [for (final item in value) _canonicalize(item)];
  }
  return value;
}

int _compareUtf8(String a, String b) {
  final left = utf8.encode(a);
  final right = utf8.encode(b);
  final shared = left.length < right.length ? left.length : right.length;
  for (var i = 0; i < shared; i++) {
    final diff = left[i] - right[i];
    if (diff != 0) return diff;
  }
  return left.length - right.length;
}

PendingRequestAction? _actionByName(String name) {
  for (final action in PendingRequestAction.values) {
    if (action.name == name) return action;
  }
  return null;
}

String? _stringField(Object? value) => value is String ? value : null;

int? _intField(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return null;
}

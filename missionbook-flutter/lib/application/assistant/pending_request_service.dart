import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../domain/entities/pending_request.dart';

/// 来源适配器：只读取来源公开状态并把动作回投给来源业务入口。
abstract interface class PendingRequestAdapter {
  String get adapterId;

  /// 来源状态变化时用于触发刷新；无响应式状态时可返回 null。
  Listenable? get listenable;

  List<PendingRequest> read();

  Future<PendingRequestActionResult> act(
    PendingRequest request,
    PendingRequestAction action, {
    Map<String, Object?>? input,
  });
}

enum PendingRequestActionResultStatus {
  handled,
  submitted,
  stale,
  retryable,
  unsupported,
  opened,
}

final class PendingRequestActionResult {
  const PendingRequestActionResult(this.status, {this.message, this.target});

  final PendingRequestActionResultStatus status;
  final String? message;
  final PendingRequestTarget? target;
}

/// 汇总多个来源的待处理请求，负责合并、版本门禁、单飞提交与持久快照对账。
final class PendingRequestService extends ChangeNotifier {
  PendingRequestService({
    PendingRequestStore? store,
    DateTime Function()? clock,
    this.openQuestionSession,
  }) : _store = store ?? MemoryPendingRequestStore(),
       _clock = clock ?? DateTime.now;

  final PendingRequestStore _store;
  final DateTime Function() _clock;
  final Future<void> Function(String sessionId)? openQuestionSession;

  final Map<String, PendingRequestAdapter> _adapters = {};
  final Map<String, VoidCallback> _listeners = {};
  final Map<String, PendingRequest> _recoveryRequests = {};
  final Map<String, PendingRequest> _manualRequests = {};
  final Set<String> _inflight = {};
  final Map<String, PendingRequestStatus> _temporaryStatuses = {};
  final Map<String, int> _firstSeenCreatedAt = {};
  bool _persisting = false;
  bool _persistAgain = false;
  String? _lastPersistedFingerprint;

  List<PendingRequest> _requests = const [];
  Map<String, Map<String, PendingRequestAdapter?>> _actionAdapters = const {};

  bool _disposed = false;
  bool _loaded = false;
  Future<void>? _startFuture;

  List<PendingRequest> get requests => [
    for (final request in _requests) _project(request),
  ];

  List<PendingRequestSummary> get summaries => [
    for (final request in _requests) _project(request).header.toSummary(),
  ];

  int get pendingCount => _requests
      .where((request) => request.header.status == PendingRequestStatus.pending)
      .length;

  PendingRequest? find(String id) {
    for (final request in _requests) {
      if (request.header.id == id) return _project(request);
    }
    return null;
  }

  Future<void> start() => _startFuture ??= _start();

  Future<void> _start() async {
    await _loadRecovery();
    _loaded = true;
    await refresh();
  }

  void attach(PendingRequestAdapter adapter) {
    detach(adapter.adapterId);
    _adapters[adapter.adapterId] = adapter;
    final listenable = adapter.listenable;
    if (listenable != null) {
      void listener() => unawaited(refresh());
      listenable.addListener(listener);
      _listeners[adapter.adapterId] = listener;
    }
    // 初始化屏障：恢复快照读取完成前不刷新/写库，避免空投影覆盖持久请求。
    if (_loaded) unawaited(refresh());
  }

  void detach(String adapterId) {
    final listener = _listeners.remove(adapterId);
    if (listener != null) {
      _adapters[adapterId]?.listenable?.removeListener(listener);
    }
    _adapters.remove(adapterId);
  }

  /// 登记没有独立来源适配器的本机请求（系统能力、安装故障恢复）。
  /// 同一 id 覆盖旧请求；`requiresUi` 动作由展示层打开对应平台入口。
  void putManual(PendingRequest request) {
    _manualRequests[request.header.id] = request;
    if (_loaded) unawaited(refresh());
  }

  void removeManual(String id) {
    if (_manualRequests.remove(id) != null && _loaded) {
      unawaited(refresh());
    }
  }

  Future<void> refresh() async {
    if (_disposed) return;
    final collected = <_SourceRequest>[];
    for (final adapter in _adapters.values) {
      for (final request in adapter.read()) {
        collected.add(_SourceRequest(request, adapter));
      }
    }
    // 实时来源接管同一 id 后，旧快照不能在答复完成后重新进入列表。
    final liveIds = {for (final source in collected) source.request.header.id};
    _recoveryRequests.removeWhere(
      (id, _) => liveIds.contains(id) || _manualRequests.containsKey(id),
    );
    for (final recovery in _recoveryRequests.values) {
      collected.add(_SourceRequest(recovery, null));
    }
    for (final manual in _manualRequests.values) {
      if (!liveIds.contains(manual.header.id)) {
        collected.add(_SourceRequest(manual, null));
      }
    }
    final merged = _merge(collected);
    final liveIdsAfterMerge = <String>{};
    _requests = [
      for (final request in merged.requests)
        (() {
          final id = request.header.id;
          liveIdsAfterMerge.add(id);
          final stableCreatedAt = request.header.source ==
                  PendingRequestSource.recovery
              ? request.header.createdAt
              : _firstSeenCreatedAt.putIfAbsent(
                  id,
                  () => request.header.createdAt > 0
                      ? request.header.createdAt
                      : _clock().millisecondsSinceEpoch,
                );
          if (stableCreatedAt == request.header.createdAt) return request;
          return request.copyWith(
            header: request.header.copyWith(createdAt: stableCreatedAt),
          );
        })(),
    ];
    _firstSeenCreatedAt.removeWhere((id, _) => !liveIdsAfterMerge.contains(id));
    _actionAdapters = merged.actionAdapters;
    notifyListeners();
    await _persist();
  }

  /// 冷启动时只用快照定位原会话，必须重新从原消息生成请求和动作。
  Future<void> restoreQuestion(String id, String version) async {
    final open = openQuestionSession;
    final current = find(id);
    if (open == null ||
        current?.header.source != PendingRequestSource.recovery ||
        !id.startsWith('chat:') ||
        current?.header.version != version ||
        current?.header.kind != PendingRequestKind.question) {
      return;
    }
    final sessionId = current?.header.target?.sessionId;
    if (sessionId == null) return;
    try {
      await open(sessionId);
      await refresh();
    } on Object {
      // 找不到来源时只保留恢复提示，不按快照提交动作。
    }
  }

  /// 用持久化快照重建恢复请求并与实时来源对齐；供启动恢复与运行期对账复用。
  Future<void> reconcile() async {
    await _loadRecovery();
    await refresh();
  }

  Future<PendingRequestActionResult> act(
    String id,
    String version,
    PendingRequestAction action, {
    String? actionId,
    Map<String, Object?>? input,
  }) async {
    await refresh();
    final request = find(id);
    if (request == null) {
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.stale,
      );
    }
    if (request.header.version != version) {
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.stale,
      );
    }
    if (request.header.expiresAt case final int at
        when at <= _clock().millisecondsSinceEpoch) {
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.stale,
      );
    }
    final spec = _specFor(request, action, actionId);
    if (spec == null || !spec.enabled) {
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.unsupported,
      );
    }
    if (spec.requiresUi) {
      return PendingRequestActionResult(
        PendingRequestActionResultStatus.opened,
        target: request.header.target,
      );
    }
    final adapter = _actionAdapters[id]?[spec.identity];
    if (adapter == null) {
      if (action == PendingRequestAction.dismiss) {
        _recoveryRequests.remove(id);
        _manualRequests.remove(id);
        await refresh();
        return const PendingRequestActionResult(
          PendingRequestActionResultStatus.handled,
        );
      }
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.stale,
      );
    }

    final key = id;
    if (_inflight.contains(key)) {
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.retryable,
      );
    }
    _inflight.add(key);
    _temporaryStatuses[id] = PendingRequestStatus.submitting;
    notifyListeners();

    PendingRequestActionResult result;
    try {
      final option = spec.optionId;
      result = await adapter.act(
        request,
        action,
        input: option == null || actionId == null
            ? input
            : {...?input, 'optionId': option},
      );
    } catch (error) {
      result = PendingRequestActionResult(
        PendingRequestActionResultStatus.retryable,
        message: error.toString(),
      );
    } finally {
      _inflight.remove(key);
      _temporaryStatuses.remove(id);
      await refresh();
    }
    return result;
  }

  @override
  void dispose() {
    _disposed = true;
    for (final entry in _listeners.entries) {
      _adapters[entry.key]?.listenable?.removeListener(entry.value);
    }
    _listeners.clear();
    _adapters.clear();
    _manualRequests.clear();
    unawaited(_store.close());
    super.dispose();
  }

  PendingRequest _project(PendingRequest request) {
    final temp = _temporaryStatuses[request.header.id];
    if (temp == null || request.header.status == temp) return request;
    return request.copyWith(header: request.header.copyWith(status: temp));
  }

  PendingRequestActionSpec? _specFor(
    PendingRequest request,
    PendingRequestAction action,
    String? actionId,
  ) {
    for (final spec in request.header.actions) {
      if (spec.action != action) continue;
      if (actionId == null || spec.identity == actionId) return spec;
    }
    return null;
  }

  Future<void> _loadRecovery() async {
    final snapshots = await _store.loadAll();
    _lastPersistedFingerprint = _snapshotFingerprint(snapshots);
    _recoveryRequests
      ..clear()
      ..addEntries(
        snapshots
            // 系统能力请求是平台实时状态，不能按业务请求恢复成失效快照。
            .where(
              (snapshot) => snapshot.kind != PendingRequestKind.capability.name,
            )
            .map((snapshot) => MapEntry(snapshot.id, _recoveryFrom(snapshot))),
      );
  }

  PendingRequest _recoveryFrom(PendingRequestSnapshot snapshot) {
    final actions = <PendingRequestActionSpec>[
      for (final action in snapshot.actions)
        if (action.enabled &&
            (action.action == PendingRequestAction.dismiss ||
                action.action == PendingRequestAction.openReview))
          action,
    ];
    if (actions.isEmpty) {
      actions.add(
        const PendingRequestActionSpec(
          action: PendingRequestAction.dismiss,
          label: '忽略',
        ),
      );
    }
    final header = PendingRequestHeader(
      id: snapshot.id,
      version: snapshot.version,
      kind: _kindByName(snapshot.kind) ?? PendingRequestKind.recovery,
      source: PendingRequestSource.recovery,
      status: PendingRequestStatus.stale,
      summary: '${snapshot.summary}（已失效，可重新提出）',
      createdAt: snapshot.createdAt,
      expiresAt: snapshot.expiresAt,
      actions: actions,
      blockingReason: snapshot.blockingReason,
      target: snapshot.target,
      resultRef: snapshot.resultRef,
      dedupeKey: snapshot.dedupeKey,
    );
    return PendingRequest(
      header: header,
      content: RecoveryPendingContent(
        failureCode: 'stale-on-restore',
        message: snapshot.summary,
      ),
    );
  }

  _MergeResult _merge(List<_SourceRequest> collected) {
    final groups = <String, List<_SourceRequest>>{};
    final order = <String>[];
    for (final source in collected) {
      final dedupeKey = source.request.header.dedupeKey;
      final groupKey = (dedupeKey != null && dedupeKey.isNotEmpty)
          ? 'dedupe:$dedupeKey'
          : 'single:${source.request.header.id}:${order.length}';
      groups
          .putIfAbsent(groupKey, () {
            order.add(groupKey);
            return <_SourceRequest>[];
          })
          .add(source);
    }

    final requests = <PendingRequest>[];
    final actionAdapters = <String, Map<String, PendingRequestAdapter?>>{};
    for (final groupKey in order) {
      final members = groups[groupKey]!;
      final primary = _primary(members);
      final mergedActions = <PendingRequestActionSpec>[];
      final mergedSourceRefs = <String>[];
      final actionIndexes = <String, int>{};
      final seenRefs = <String>{};
      final adaptersByAction = <String, PendingRequestAdapter?>{};

      for (final member in members) {
        for (final spec in member.request.header.actions) {
          final index = actionIndexes[spec.identity];
          if (index == null) {
            actionIndexes[spec.identity] = mergedActions.length;
            mergedActions.add(spec);
            adaptersByAction[spec.identity] = member.adapter;
          } else if (!mergedActions[index].enabled && spec.enabled) {
            mergedActions[index] = spec;
            adaptersByAction[spec.identity] = member.adapter;
          }
        }
        for (final ref in member.request.header.sourceRefs) {
          if (seenRefs.add(ref)) mergedSourceRefs.add(ref);
        }
      }

      final header = primary.request.header.copyWith(
        actions: mergedActions.isEmpty
            ? primary.request.header.actions
            : mergedActions,
        sourceRefs: mergedSourceRefs.isEmpty
            ? primary.request.header.sourceRefs
            : mergedSourceRefs,
      );
      final request = primary.request.copyWith(header: header);
      requests.add(request);
      actionAdapters[header.id] = adaptersByAction;
    }
    return _MergeResult(requests: requests, actionAdapters: actionAdapters);
  }

  _SourceRequest _primary(List<_SourceRequest> members) {
    var primary = members.first;
    var best = _kindPriority(primary.request.header.kind);
    for (final member in members.skip(1)) {
      final priority = _kindPriority(member.request.header.kind);
      if (priority < best) {
        best = priority;
        primary = member;
      }
    }
    return primary;
  }

  String _snapshotFingerprint(List<PendingRequestSnapshot> snapshots) =>
      jsonEncode([
        for (final s in snapshots)
          {
            'id': s.id,
            'version': s.version,
            'kind': s.kind,
            'source': s.source,
            'status': s.status,
            'summary': s.summary,
            'createdAt': s.createdAt,
            'blockingReason': s.blockingReason,
            'expiresAt': s.expiresAt,
            'target': s.target?.toJson(),
            'resultRef': s.resultRef,
            'dedupeKey': s.dedupeKey,
            'actions': [
              for (final a in s.actions)
                {
                  'id': a.identity,
                  'label': a.label,
                  'enabled': a.enabled,
                  'requiresUi': a.requiresUi,
                  'takesText': a.takesText,
                },
            ],
          },
      ]);

  Future<void> _persist() async {
    if (!_loaded || _disposed) return;
    if (_persisting) {
      _persistAgain = true;
      return;
    }
    _persisting = true;
    try {
      do {
        _persistAgain = false;
        final now = _clock().millisecondsSinceEpoch;
        final snapshots = <PendingRequestSnapshot>[
          for (final request in _requests)
            if (request.header.source != PendingRequestSource.supervision &&
                request.header.kind != PendingRequestKind.capability &&
                _isPersistable(request.header.status))
              PendingRequestSnapshot(
                id: request.header.id,
                version: request.header.version,
                kind: request.header.kind.name,
                source: request.header.source.name,
                status: request.header.status.name,
                summary: request.header.summary,
                createdAt: request.header.createdAt,
                updatedAt: now,
                actions: request.header.actions,
                blockingReason: request.header.blockingReason,
                expiresAt: request.header.expiresAt,
                target: request.header.target,
                resultRef: request.header.resultRef,
                dedupeKey: request.header.dedupeKey,
              ),
        ];
        final fingerprint = _snapshotFingerprint(snapshots);
        if (fingerprint == _lastPersistedFingerprint) continue;
        await _store.replaceAll(snapshots);
        _lastPersistedFingerprint = fingerprint;
      } while (_persistAgain && !_disposed);
    } catch (error) {
      debugPrint('PendingRequestService 持久化失败: $error');
    } finally {
      _persisting = false;
    }
  }
}

bool _isPersistable(PendingRequestStatus status) =>
    status == PendingRequestStatus.pending ||
    status == PendingRequestStatus.submitting ||
    status == PendingRequestStatus.executing;

int _kindPriority(PendingRequestKind kind) => switch (kind) {
  PendingRequestKind.operationApproval => 0,
  PendingRequestKind.planReview => 1,
  PendingRequestKind.proactive => 2,
  PendingRequestKind.question => 3,
  _ => 4,
};

PendingRequestKind? _kindByName(String name) {
  for (final kind in PendingRequestKind.values) {
    if (kind.name == name) return kind;
  }
  return null;
}

final class _SourceRequest {
  const _SourceRequest(this.request, this.adapter);

  final PendingRequest request;
  final PendingRequestAdapter? adapter;
}

final class _MergeResult {
  const _MergeResult({required this.requests, required this.actionAdapters});

  final List<PendingRequest> requests;
  final Map<String, Map<String, PendingRequestAdapter?>> actionAdapters;
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../domain/entities/pending_request.dart';
import '../../domain/notifications/notification_models.dart';
import '../assistant/pending_request_service.dart';
import 'notification_ports.dart';

/// 把统一待处理请求里需要用户处理的审批与问题投影为系统通知。
///
/// 只订阅 [PendingRequestService] 的变化：满足条件的 pending 请求发布通知，
/// 请求消失或进入终态时撤销；payload 只带请求身份与动作，正文留在应用内。
class PendingRequestNotifier {
  PendingRequestNotifier(this.service, this.port);

  final PendingRequestService service;
  final PendingRequestNotificationPort port;

  static const _notifiableKinds = {
    PendingRequestKind.operationApproval,
    PendingRequestKind.planReview,
    PendingRequestKind.question,
    PendingRequestKind.dshApproval,
    PendingRequestKind.dshQuestion,
  };

  /// 已展示通知的请求 id → 版本，用于同 id 覆盖与消失撤销判断。
  final Map<String, String> _shown = <String, String>{};

  bool _started = false;
  bool _closed = false;
  bool _draining = false;
  bool _drainAgain = false;

  Future<void> start() async {
    if (_started || _closed) return;
    _started = true;
    service.addListener(_onChanged);
    await _drain();
  }

  void dispose() {
    _closed = true;
    service.removeListener(_onChanged);
  }

  void _onChanged() => unawaited(_drain());

  Future<void> _drain() async {
    if (_closed || !_started) return;
    if (_draining) {
      _drainAgain = true;
      return;
    }
    _draining = true;
    try {
      do {
        _drainAgain = false;
        await _drainOnce();
      } while (_drainAgain && !_closed);
    } on Object catch (error) {
      debugPrint('待处理请求通知投递失败：$error');
    } finally {
      _draining = false;
    }
  }

  Future<void> _drainOnce() async {
    final targets = [
      for (final request in service.requests)
        if (_isNotifiable(request)) request,
    ];
    final byId = {for (final request in targets) request.header.id: request};

    for (final id in _shown.keys.toList()) {
      final current = byId[id];
      if (current != null && current.header.version == _shown[id]) continue;
      try {
        await port.cancel(id);
      } on Object catch (error) {
        debugPrint('撤销待处理请求通知失败：$error');
      }
      _shown.remove(id);
    }

    if (!port.supported) return;

    final title = '有 ${targets.length} 项待处理';
    for (final request in targets) {
      if (_closed) return;
      final header = request.header;
      if (_shown[header.id] == header.version) continue;
      try {
        await port.show(_notificationFor(header, title));
        _shown[header.id] = header.version;
      } on Object catch (error) {
        debugPrint('显示待处理请求通知失败：$error');
      }
    }
  }

  bool _isNotifiable(PendingRequest request) =>
      request.header.status == PendingRequestStatus.pending &&
      _notifiableKinds.contains(request.header.kind);

  PendingRequestNotification _notificationFor(
    PendingRequestHeader header,
    String title,
  ) {
    final actions = <PendingRequestNotificationAction>[
      PendingRequestNotificationAction(
        actionId:
            '${header.id}|${header.version}|${PendingRequestAction.openReview.name}',
        label: '打开审查/回答',
      ),
      for (final spec in header.actions)
        if (spec.fromNotification &&
            (spec.action == PendingRequestAction.approve ||
                spec.action == PendingRequestAction.reject))
          PendingRequestNotificationAction(
            actionId: '${header.id}|${header.version}|${spec.action.name}',
            label: spec.label,
          ),
    ];
    return PendingRequestNotification(
      requestId: header.id,
      requestVersion: header.version,
      title: title,
      body: _truncate(header.summary, 80),
      actions: actions,
    );
  }

  String _truncate(String value, int max) {
    final runes = value.runes;
    return runes.length <= max ? value : String.fromCharCodes(runes.take(max));
  }

  /// 处理通知点击：兼容 JSON payload（点正文，默认打开审查）与
  /// `requestId|version|action.name` 形式的按钮 actionId；失败/过期不抛错。
  Future<PendingRequestActionResult?> handleResponse(String? payload) async {
    if (_closed) return null;
    final parsed = _parse(payload);
    if (parsed == null) return null;
    final action =
        PendingRequestAction.values.asNameMap()[parsed.action] ??
        PendingRequestAction.openReview;
    try {
      return await service.act(parsed.requestId, parsed.requestVersion, action);
    } on Object catch (error) {
      // service.act 对过期/未知请求返回 stale；此处只兜底不阻断通知回调。
      debugPrint('处理待处理请求通知动作失败：$error');
      return PendingRequestActionResult(
        PendingRequestActionResultStatus.retryable,
        message: '$error',
      );
    }
  }

  ({String requestId, String requestVersion, String action})? _parse(
    String? raw,
  ) {
    if (raw == null || raw.isEmpty) return null;
    final trimmed = raw.trim();
    if (trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is! Map<String, dynamic>) return null;
        final requestId = decoded['pendingRequestId'];
        final requestVersion = decoded['pendingRequestVersion'];
        final action = decoded['pendingRequestAction'];
        if (requestId is! String || requestId.isEmpty) return null;
        if (requestVersion is! String || requestVersion.isEmpty) return null;
        return (
          requestId: requestId,
          requestVersion: requestVersion,
          action: action is String && action.isNotEmpty ? action : 'openReview',
        );
      } on Object {
        return null;
      }
    }
    // 按钮 actionId：requestId|version|action.name；requestId/version 不含 '|'。
    final last = trimmed.lastIndexOf('|');
    if (last <= 0) return null;
    final prev = trimmed.lastIndexOf('|', last - 1);
    if (prev <= 0) return null;
    final requestId = trimmed.substring(0, prev);
    final requestVersion = trimmed.substring(prev + 1, last);
    final action = trimmed.substring(last + 1);
    if (requestId.isEmpty || requestVersion.isEmpty || action.isEmpty) {
      return null;
    }
    return (
      requestId: requestId,
      requestVersion: requestVersion,
      action: action,
    );
  }
}

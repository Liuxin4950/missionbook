import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/entities/pending_request.dart';
import '../../domain/notifications/notification_models.dart';
import '../assistant/pending_request_service.dart';
import '../assistant/proactive_device_ownership.dart';
import 'notification_ports.dart';
import 'proactive_notifications.dart';

enum OverlayPresentation { shown, deferred, unavailable }

/// 同一请求的会话、应用内气泡、悬浮窗和系统通知共用投递记录。
class PendingRequestNotifier {
  PendingRequestNotifier(
    this.service,
    this.port, {
    this.policy,
    this.deviceAuthority,
    this.proactiveContactEnabled,
    this.presentOverlay,
    this.clearOverlay,
    this.loadDelivery,
    this.saveDelivery,
    this.onOpen,
    this.prepare,
    this.canInterrupt,
    this.assistantName,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final PendingRequestService service;
  final PendingRequestNotificationPort port;
  final ProactiveDeliveryPolicy? policy;
  final Future<ProactiveDeviceAuthority> Function()? deviceAuthority;
  final bool Function()? proactiveContactEnabled;
  final Future<OverlayPresentation> Function(PendingRequestSummary)?
  presentOverlay;
  final Future<void> Function()? clearOverlay;
  final Future<Map<String, Object?>> Function()? loadDelivery;
  final Future<void> Function(Map<String, Object?>)? saveDelivery;
  final Future<void> Function(String)? onOpen;
  final Future<void> Function()? prepare;
  final bool Function()? canInterrupt;
  final String Function()? assistantName;
  final DateTime Function() _clock;

  final bubble = ValueNotifier<PendingRequestSummary?>(null);
  final _delivered = <String, ({String version, int at, bool system})>{};
  ({String id, String version})? _overlay;
  // 启动时先按前台处理，等应用生命周期明确切换到后台后再走系统通知。
  bool _foreground = true;
  bool _surfaceReady = false;
  bool _inputBlocked = false;
  bool _started = false;
  bool _closed = false;
  bool _again = false;
  Future<void>? _draining;
  Timer? _retry;
  StreamSubscription<void>? _preferences;
  bool Function(PendingRequestSummary)? _matchesConversation;

  Future<void> start() async {
    if (_started || _closed) return;
    try {
      final saved = await loadDelivery?.call() ?? const {};
      if (_closed) return;
      for (final entry in saved.entries) {
        final values = entry.value;
        if (values is! Map) continue;
        if (values['version'] case final String version) {
          if (values['at'] case final int at) {
            _delivered[entry.key] = (
              version: version,
              at: at,
              system: values['system'] == true,
            );
          }
        }
      }
    } catch (_) {
      debugPrint('助手通知记录读取失败');
    }
    if (_closed) return;
    _started = true;
    service.addListener(refresh);
    _preferences = policy?.preferences.changes.listen((_) => refresh());
    await _drain();
  }

  void setForeground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    refresh();
  }

  void setSurfaceReady(bool value) {
    if (_surfaceReady == value) return;
    _surfaceReady = value;
    refresh();
  }

  /// 暂缓应用内打断，退到后台时仍可由悬浮窗或通知承接。
  void setInputBlocked(bool blocked) {
    if (_inputBlocked == blocked) return;
    _inputBlocked = blocked;
    if (!blocked) refresh();
  }

  void setConversation(bool Function(PendingRequestSummary)? matches) {
    _matchesConversation = matches;
    refresh();
  }

  void dismissBubble() {
    bubble.value = null;
    refresh();
  }

  /// 用户在悬浮气泡上收起或打开完整页面：释放展示占位但不重复打扰同一版本。
  void overlayDismissed(String id, String version) {
    if (_overlay?.id == id && _overlay?.version == version) {
      _overlay = null;
      refresh();
    }
  }

  void refresh() => unawaited(_drain());

  Future<void> dispose() async {
    _closed = true;
    _retry?.cancel();
    service.removeListener(refresh);
    await _preferences?.cancel();
    await _draining;
    await clearOverlay?.call();
    bubble.dispose();
  }

  Future<void> _drain() {
    if (_closed || !_started) return Future.value();
    _again = true;
    return _draining ??= Future<void>.microtask(_run).whenComplete(() {
      _draining = null;
      if (_again && !_closed) refresh();
    });
  }

  Future<void> _run() async {
    do {
      _again = false;
      try {
        await _route();
      } on Object {
        debugPrint('助手通知投递失败');
        _tryLater();
      }
    } while (_again && !_closed);
  }

  bool _presentable(PendingRequest request, int now) {
    final header = request.header;
    return header.status == PendingRequestStatus.pending &&
        (header.expiresAt == null || header.expiresAt! > now) &&
        header.kind != PendingRequestKind.capability &&
        header.kind != PendingRequestKind.recovery;
  }

  Future<void> _route() async {
    final now = _clock().millisecondsSinceEpoch;
    final requests = service.requests;
    final targets = requests.where((item) => _presentable(item, now)).toList();
    // 正在提交的请求仍占用原展示位置。失败后用户可以直接重试。
    final live = {
      for (final item in [
        ...targets,
        ...requests.where(
          (item) => item.header.status == PendingRequestStatus.submitting,
        ),
      ])
        item.header.id: item.header.version,
    };
    var changed = false;

    for (final entry in _delivered.entries.toList()) {
      final stillVisible = live[entry.key] == entry.value.version;
      if (entry.value.system && (!stillVisible || _foreground)) {
        await port.cancel(entry.key);
        _delivered[entry.key] = (
          version: entry.value.version,
          at: entry.value.at,
          system: false,
        );
        changed = true;
      }
      // 保留仍在对账的键，启动期间来源尚未就绪时也避免重弹。
      if (!stillVisible &&
          now - entry.value.at > const Duration(days: 30).inMilliseconds) {
        _delivered.remove(entry.key);
        changed = true;
      }
    }
    if (changed) await _persist();
    if (_closed) return;

    if (_overlay case final overlay?
        when _foreground || live[overlay.id] != overlay.version) {
      _overlay = null;
      await clearOverlay?.call();
    }
    if (bubble.value case final current?
        when !_foreground ||
            !_surfaceReady ||
            live[current.id] != current.version ||
            (_matchesConversation?.call(current) ?? false)) {
      bubble.value = null;
    }

    ProactiveDeviceAuthority? checkedAuthority;
    for (final item in targets) {
      if (_closed) return;
      final summary = item.header.toSummary();
      if (_delivered[summary.id]?.version == summary.version) continue;
      if (_foreground && (_matchesConversation?.call(summary) ?? false)) {
        await _remember(summary, system: false);
        continue;
      }
      if (canInterrupt?.call() == false) {
        _tryLater();
        return;
      }
      final prefs = policy?.preferences.value;
      final proactive = item.content is ProactivePendingContent
          ? (item.content as ProactivePendingContent).item
          : null;
      final interruptsQuietly =
          proactive != null ||
          summary.source == PendingRequestSource.supervision;
      if (interruptsQuietly && (prefs?.isQuietAt(_clock()) ?? false)) {
        continue;
      }
      if (proactive != null && proactiveContactEnabled?.call() == false) {
        continue;
      }
      if (_foreground) {
        if (!_surfaceReady || _inputBlocked) return;
        if (bubble.value != null) return;
        if (!isLive(summary)) continue;
        bubble.value = summary;
        await _remember(summary, system: false);
        return;
      }
      if (_overlay != null) return;
      if (proactive != null && deviceAuthority != null) {
        final authority = checkedAuthority ??= await deviceAuthority!();
        if (authority != ProactiveDeviceAuthority.primaryConfirmed ||
            proactiveContactEnabled?.call() == false) {
          // 同步未确认或非主设备：禁止向系统通知/悬浮窗外发主动打扰，仅保留应用内本地草案。
          continue;
        }
      }
      if (proactive != null && policy != null) {
        if (await policy!.decide(
              proactive,
              appForeground: false,
              allowSystem: true,
            ) !=
            ProactiveDeliveryDecision.systemNotification) {
          continue;
        }
      }
      if (_closed || _foreground || !isLive(summary)) continue;
      final overlay =
          await presentOverlay?.call(summary) ??
          OverlayPresentation.unavailable;
      if (overlay == OverlayPresentation.shown) {
        if (_closed || _foreground || !isLive(summary)) {
          await clearOverlay?.call();
          return;
        }
        _overlay = (id: summary.id, version: summary.version);
        await _remember(summary, system: false);
        if (proactive != null) await policy?.confirmDelivered(proactive);
        return;
      }
      if (overlay == OverlayPresentation.deferred) {
        _tryLater();
        return;
      }
      if (_closed ||
          _foreground ||
          !isLive(summary) ||
          !port.supported ||
          prefs?.systemNotificationsEnabled == false) {
        continue;
      }
      try {
        await port.show(notificationFor(summary));
      } on StateError {
        // 渠道未授权。请求仍可从应用内打开。
        continue;
      }
      if (_closed || _foreground || !isLive(summary)) {
        await port.cancel(summary.id);
        return;
      }
      await _remember(summary, system: true);
      if (proactive != null) await policy?.confirmDelivered(proactive);
    }
  }

  bool isLive(PendingRequestSummary summary) {
    final current = service.find(summary.id);
    return current != null &&
        current.header.version == summary.version &&
        _presentable(current, _clock().millisecondsSinceEpoch);
  }

  void _tryLater() {
    if (_retry?.isActive == true || _closed) return;
    _retry = Timer(const Duration(seconds: 10), refresh);
  }

  Future<void> _remember(
    PendingRequestSummary summary, {
    required bool system,
  }) async {
    _delivered[summary.id] = (
      version: summary.version,
      at: _clock().millisecondsSinceEpoch,
      system: system,
    );
    await _persist();
  }

  Future<void> _persist() async {
    if (saveDelivery == null) return;
    await saveDelivery!({
      for (final entry in _delivered.entries)
        entry.key: {
          'version': entry.value.version,
          'at': entry.value.at,
          'system': entry.value.system,
        },
    });
  }

  PendingRequestNotification notificationFor(PendingRequestSummary summary) {
    final allowed = summary.actions.where(
      (spec) => spec.enabled && !spec.requiresUi && spec.fromNotification,
    );
    final freeText = allowed.where((spec) => spec.takesText).firstOrNull;
    final choiceActions = allowed.where((spec) => !spec.takesText).toList();
    const maxChoices = 3;
    // 多个选项都很重要且超过通知按钮上限时，不截断第三项诱导误选，改为提示打开完整问题。
    final wouldTruncateChoices = choiceActions.length > maxChoices;
    final rawName = assistantName?.call().trim() ?? '';
    final name = rawName.isEmpty ? '书祺' : rawName;
    final sensitive =
        _hasSensitiveBody(summary.summary) ||
        choiceActions.any((spec) => _hasSensitiveBody(spec.label));
    final baseBody = sensitive
        ? '有一项需要你确认的学习跟进，点击应用内查看详情'
        : String.fromCharCodes(summary.summary.runes.take(180));
    final body = wouldTruncateChoices
        ? '$baseBody（共 ${choiceActions.length} 个选项，点击查看完整问题）'
        : baseBody;
    return PendingRequestNotification(
      requestId: summary.id,
      requestVersion: summary.version,
      title: summary.source == PendingRequestSource.supervision
          ? '$name · 执行提醒'
          : '$name · 待处理',
      body: body,
      assistantName: name,
      actions: wouldTruncateChoices || sensitive
          ? const []
          : [
              for (final spec in [
                ...choiceActions,
                if (choiceActions.length < maxChoices) ?freeText,
              ])
                PendingRequestNotificationAction(
                  actionId: '${summary.id}|${summary.version}|${spec.identity}',
                  label: spec.label,
                  takesText: spec.takesText,
                ),
            ],
    );
  }

  static final _sensitivePattern = RegExp(
    r'(附件|原件|原图|照片|截图|病历|身份证|密码|token|密钥|材料内容|原文)',
    caseSensitive: false,
  );

  static bool _hasSensitiveBody(String text) =>
      _sensitivePattern.hasMatch(text);

  Future<PendingRequestActionResult?> handleResponse(
    String? payload, {
    String? text,
    bool openOnly = false,
  }) async {
    if (_closed || payload == null || payload.isEmpty) return null;
    final notice = PendingRequestNotification.fromPayload(payload);
    // 由主窗口接收的通知正文只允许导航。旧版纯编号或伪装成正文的按钮不可执行。
    if (openOnly && notice == null) {
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.stale,
      );
    }
    final parts = notice == null ? payload.split('|') : const <String>[];
    if (notice == null && parts.length != 3) return null;
    await service.start();
    try {
      await prepare?.call();
    } catch (_) {
      // 来源尚未就绪时仍按现有请求判断有效性。
    }
    await service.refresh();
    if (_closed) return null;
    final id = notice?.requestId ?? parts[0];
    final version = notice?.requestVersion ?? parts[1];
    final action = notice == null ? parts[2] : 'openReview';
    final request = service.find(id);
    if (request == null ||
        request.header.version != version ||
        !isLive(request.header.toSummary())) {
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.stale,
      );
    }
    if (action == 'openReview') {
      final open = onOpen;
      if (open != null) {
        await open(id);
      } else {
        return service.act(id, version, PendingRequestAction.openReview);
      }
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.opened,
      );
    }
    final spec = request.header.actions
        .where(
          (item) =>
              item.identity == action &&
              item.fromNotification &&
              item.enabled &&
              !item.requiresUi,
        )
        .firstOrNull;
    if (spec == null) {
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.stale,
      );
    }
    if (spec.takesText && (text == null || text.trim().isEmpty)) {
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.retryable,
        message: '请输入补充情况',
      );
    }
    return service.act(
      id,
      version,
      spec.action,
      actionId: spec.identity,
      input: spec.takesText ? {'text': text} : null,
    );
  }
}

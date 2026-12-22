import 'dart:async';
import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../../application/assistant/assistant_controller.dart';
import '../../application/assistant/assistant_chat_read_aloud.dart';
import '../../application/assistant/assistant_media.dart';

import '../../application/assistant/assistant_schedule.dart';
import '../../application/assistant/assistant_speech.dart';
import '../../application/assistant/assistant_voice_call.dart';
import '../../application/assistant/assistant_reply_voice_projector.dart';
import '../../application/assistant/assistant_supervision.dart';
import '../../application/assistant/assistant_tool_router.dart';
import '../../application/assistant/pending_request_service.dart';
import '../../application/settings/device_settings_ports.dart';
import '../../application/errors/user_error_message.dart';
import '../../domain/entities/interaction_entities.dart';
import '../../domain/entities/pending_request.dart';
import '../../domain/rules/interaction_rules.dart';
import '../../application/notifications/pending_request_notifications.dart';
import 'assistant_overlay_voice.dart';
import 'assistant_voice_ticket.dart';
import 'configured_assistant_speech.dart';

/// 连接原生悬浮窗与同一个助手控制器，不持有另外一份聊天。
class AssistantWorkspaceBridge implements AssistantRecordHandoff {
  AssistantWorkspaceBridge(
    this.assistant, {
    this.speech,
    this.desktopVoice,
    AssistantVoiceController? appVoice,
    this.voiceCall,
    this.readAloud,
    this.callEnded,
    this.callMuted,
    this.onCallEnded,
    this.supervision,
    this.pendingRequests,
    this.onOpenPendingRequest,
    this.onDeliveryChanged,
    this.onNotificationAction,
    this.onOverlayDismissed,
  }) : assert(appVoice == null || desktopVoice == null) {
    _overlayVoice = AssistantOverlayVoice(
      controller: desktopVoice ?? appVoice,
      assistant: assistant,
      onStateChanged: _publishVoiceState,
      onDraftCommitted: () {
        if (_current && _watching) {
          unawaited(_notifyHost('state', _snapshot(compact: _compact)));
        }
      },
    );
    _voice = AssistantVoiceChannel(
      speech: speech,
      access: appVoice?.access,
      generation: generation,
      prepare: assistant.prepareExternalEntry,
      isCurrent: () => _current,
      draftKey: () => assistant.draftKey,
      draftFor: assistant.draftFor,
      saveDraft: assistant.saveDraft,
      canWrite: assistant.acceptsDraft,
    );
  }

  static const channel = MethodChannel('mission_book/assistant_workspace');
  static AssistantWorkspaceBridge? _active;
  static int _serial = 0;
  final AssistantController assistant;
  final ConfiguredAssistantSpeech? speech;
  final AssistantVoiceController? desktopVoice;

  /// The workspace owns the call and injects the same controller for every UI.
  final AssistantVoiceCall? voiceCall;
  final AssistantChatReadAloud? readAloud;
  final Stream<void>? callEnded;
  final Stream<bool>? callMuted;
  final Future<void> Function()? onCallEnded;
  StreamSubscription<void>? _callEndedSubscription;
  StreamSubscription<bool>? _callMutedSubscription;
  String? _callSessionId;
  String? _callDraftKey;
  Set<String> _callPriorSessionIds = {};
  int _callRevision = 0;
  int _callEndRevision = 0;
  Future<Map<String, Object?>>? _callStarting;
  Future<void>? _callEnding;
  AssistantReplyVoiceProjector? _callReplies;
  Map<String, Object?>? _lastPublishedCallState;
  late final AssistantVoiceChannel _voice;
  late final AssistantOverlayVoice _overlayVoice;

  final AssistantSupervision? supervision;

  /// 汇总各来源待处理请求；未注入时保持旧的悬浮状态行为。
  final PendingRequestService? pendingRequests;

  /// 用户在悬浮窗点选待处理条目时，交给上层定位到完整审查位置。
  final void Function(String requestId)? onOpenPendingRequest;
  final VoidCallback? onDeliveryChanged;
  final Future<PendingRequestActionResult?> Function(String, String?)?
  onNotificationAction;
  final void Function(String id, String version)? onOverlayDismissed;
  final int generation = ++_serial;
  final _attachmentIds = Expando<String>();
  final _proposalVersions = Expando<String>();
  ({String id, String draft})? _capture;
  ({String id, Uint8List bytes, String? missionId})? _record;
  Timer? _push;
  Timer? _draftPush;
  bool _watching = false;
  bool _compact = false;
  int _watchRevision = 0;
  int _snapshotRevision = 0;
  String? _lastAttachmentDraftKey;
  int _lastAttachmentCount = -1;
  bool _sending = false;
  bool _assistantChatVisible = false;
  bool _appForeground = true;
  Map<String, Object?>? _lastPublishedVoiceState;

  bool get _current => identical(_active, this);

  void install() {
    _active?.detach();
    _active = this;
    channel.setMethodCallHandler(_handle);
    assistant.addListener(_changed);
    assistant.liveActivity.addListener(_changed);
    voiceCall?.addListener(_callChanged);
    _callEndedSubscription = callEnded?.listen((_) => unawaited(_hangUpCall()));
    _callMutedSubscription = callMuted?.listen((muted) {
      if (_current) unawaited(voiceCall?.setMuted(muted));
    });
    pendingRequests?.addListener(_pendingChanged);
    _overlayVoice.attach();
    if (desktopVoice == null) {
      assistant.draftChanges.addListener(_draftChanged);
    } else {
      assistant.draftChanges.addListener(_changed);
    }
    unawaited(_announceReady());
  }

  void detach() {
    _capture = null;
    _record = null;
    // 只释放本桥接的悬浮票据；不取消 AssistantVoiceController 正在使用的录音会话。
    unawaited(_voice.release());
    _overlayVoice.detach();
    voiceCall?.removeListener(_callChanged);
    unawaited(_callEndedSubscription?.cancel());
    _callEndedSubscription = null;
    unawaited(_callMutedSubscription?.cancel());
    _callMutedSubscription = null;
    unawaited(_hangUpCall());
    _watching = false;
    _push?.cancel();
    _draftPush?.cancel();
    if (!_current) return;
    _active = null;
    assistant.removeListener(_changed);
    assistant.liveActivity.removeListener(_changed);
    pendingRequests?.removeListener(_pendingChanged);
    if (desktopVoice == null) {
      assistant.draftChanges.removeListener(_draftChanged);
    } else {
      assistant.draftChanges.removeListener(_changed);
    }
    channel.setMethodCallHandler(null);
    unawaited(_notifyHost('unavailable'));
  }

  /// 系统授权与模型选择不跟随备份替换。
  Future<void> resetObservation() async {
    supervision?.invalidate(clear: true);
    await _notifyHost('resetObservation');
  }

  /// 唯有用户点击保存记录才创建这次交接；取走前不写任何业务事实。
  @override
  AssistantRecordDraft? takeRecord(String id) {
    final request = _record;
    if (!_current || request == null || request.id != id) return null;
    _record = null;
    return AssistantRecordDraft(
      bytes: request.bytes,
      missionId: request.missionId,
    );
  }

  Future<void> _notifyHost(String name, [Object? data]) async {
    try {
      await channel.invokeMethod<void>(name, data ?? generation);
    } on PlatformException {
      // 已失效的窗口不会影响正常会话。
    } on MissingPluginException {
      // 原生宿主已拆除。
    }
  }

  Future<void> _announceReady() async {
    await _notifyHost('ready');
    _publishAttachmentState(force: true);
    unawaited(_publishVoiceState(force: true));
    _callChanged();
    _pendingChanged();
    onDeliveryChanged?.call();
  }

  Future<OverlayPresentation> presentRequest(
    PendingRequestSummary summary,
  ) async {
    if (!_current || _appForeground) return OverlayPresentation.unavailable;
    try {
      final response = await channel
          .invokeMethod<String>('presentPendingRequest', {
            'generation': generation,
            'request': summary.toJson(),
          })
          .timeout(const Duration(seconds: 2));
      return OverlayPresentation.values.asNameMap()[response] ??
          OverlayPresentation.unavailable;
    } on Object {
      return OverlayPresentation.unavailable;
    }
  }

  Future<void> clearPresentedRequest() => _notifyHost('clearPresentedRequest');

  /// 待处理摘要独立推送，不依赖面板是否处于观察状态，保证悬浮球角标实时。
  void _pendingChanged() {
    if (!_current) return;
    unawaited(_publishPendingSummary());
  }

  Future<void> _publishPendingSummary() async {
    try {
      await channel.invokeMethod<void>('pendingSummary', {
        'generation': generation,
        'assistantChatVisible': _assistantChatVisible && _appForeground,
        'pendingCount': pendingRequests?.pendingCount ?? 0,
        'pendingRequests': _pendingRequestSummaries,
      });
    } catch (error) {
      // 平台通道不可用不应干扰会话，只记录后继续。
      debugPrint('pendingSummary 推送失败：$error');
    }
  }

  void setAssistantChatVisible(bool visible) {
    if (_assistantChatVisible == visible) return;
    _assistantChatVisible = visible;
    _pendingChanged();
  }

  void setAppForeground(bool foreground) {
    if (_appForeground == foreground) return;
    _appForeground = foreground;
    _overlayVoice.setForeground(foreground);
    _pendingChanged();
  }

  Future<void> _publishVoiceState({bool force = false}) async {
    if (!_current) return;
    final state = _overlayVoice.state;
    if (!force && mapEquals(state, _lastPublishedVoiceState)) return;
    _lastPublishedVoiceState = state;
    await _notifyHost('voiceState', {'generation': generation, ...state});
  }

  List<Map<String, Object?>> get _pendingRequestSummaries =>
      pendingRequests?.summaries
          .where(
            (summary) =>
                summary.status == PendingRequestStatus.pending ||
                summary.status == PendingRequestStatus.submitting ||
                summary.status == PendingRequestStatus.executing,
          )
          .take(8)
          .map((s) => s.toJson())
          .toList() ??
      const <Map<String, Object?>>[];

  void _changed() {
    final call = voiceCall;
    if (call != null && call.active) {
      call.updateSettings(assistant.callSettings);
      final currentSession = assistant.currentSessionId;
      final switchedFromDraft =
          _callSessionId == null &&
          ((currentSession != null &&
                  _callPriorSessionIds.contains(currentSession)) ||
              (currentSession == null && assistant.draftKey != _callDraftKey));
      if (switchedFromDraft ||
          (_callSessionId != null && currentSession != _callSessionId)) {
        unawaited(_hangUpCall());
      } else {
        _callSessionId ??= currentSession;
        _callReplies?.update(
          sessionId: currentSession,
          activity: assistant.liveActivity.value,
          transcript: assistant.transcript,
        );
        _callChanged();
      }
    }
    _overlayVoice.checkDraft();
    _publishAttachmentState();
    if (!_watching || !_current || _push?.isActive == true) return;
    _push = Timer(const Duration(milliseconds: 140), () {
      if (_watching && _current) {
        unawaited(_notifyHost('state', _snapshot(compact: _compact)));
      }
    });
  }

  Map<String, Object?> _callState() {
    final call = voiceCall;
    final phase = call?.phase;
    return {
      'generation': generation,
      // Keep microphone state and assistant work independent: the listener
      // stays live while a planning turn is running.
      'phase': phase?.name ?? 'idle',
      'assistantRunning': assistant.isRunning,
      'assistantName': assistant.persona.name,
      'muted': call?.muted ?? false,
      'speaker': call?.speaker ?? true,
      'canBargeIn': call?.canBargeIn ?? false,
      'transcript': call?.transcript ?? '',
      'reply': call?.reply ?? '',
      'messages':
          call?.messages.map((message) => message.toState()).toList() ??
          const <Map<String, Object?>>[],
      'error': call?.error,
    };
  }

  void _callChanged() {
    if (!_current) return;
    if (_callEnding == null &&
        _callStarting == null &&
        voiceCall?.phase == AssistantCallPhase.error &&
        voiceCall?.active == false) {
      readAloud?.resume(
        outputReleased: voiceCall?.speechOutputReleased ?? true,
      );
    }
    final state = _callState();
    final last = _lastPublishedCallState;
    if (last != null && _sameCallState(last, state)) return;
    _lastPublishedCallState = state;
    unawaited(_notifyHost('callState', state));
  }

  static bool _sameCallState(Map<String, Object?> a, Map<String, Object?> b) {
    for (final key in const [
      'phase',
      'assistantRunning',
      'assistantName',
      'muted',
      'speaker',
      'canBargeIn',
      'transcript',
      'reply',
      'error',
    ]) {
      if (a[key] != b[key]) return false;
    }
    final left = a['messages'];
    final right = b['messages'];
    if (left is! List || right is! List || left.length != right.length) {
      return false;
    }
    for (var i = 0; i < left.length; i++) {
      final x = left[i];
      final y = right[i];
      if (x is! Map || y is! Map || x.length != y.length) return false;
      for (final key in x.keys) {
        if (!y.containsKey(key) || x[key] != y[key]) return false;
      }
    }
    return true;
  }

  Future<void> _hangUpCall() {
    _callEndRevision = ++_callRevision;
    final pending = _callEnding;
    if (pending != null) return pending;
    late final Future<void> operation;
    operation = _endCall().whenComplete(() {
      if (identical(_callEnding, operation)) _callEnding = null;
    });
    _callEnding = operation;
    return operation;
  }

  Future<void> _endCall() async {
    _callSessionId = null;
    _callDraftKey = null;
    _callPriorSessionIds = {};
    _callReplies?.dispose();
    _callReplies = null;
    await voiceCall?.hangUp();
    if (_current && _callRevision == _callEndRevision) {
      readAloud?.resume(
        outputReleased: voiceCall?.speechOutputReleased ?? true,
      );
    }
    await onCallEnded?.call();
  }

  Future<Map<String, Object?>> _startCall() {
    final existing = _callStarting;
    if (existing != null) return existing;
    final revision = ++_callRevision;
    late final Future<Map<String, Object?>> operation;
    operation = _startCallAt(revision).whenComplete(() {
      if (identical(_callStarting, operation)) _callStarting = null;
    });
    _callStarting = operation;
    return operation;
  }

  Future<Map<String, Object?>> _startCallAt(int revision) async {
    final voice = voiceCall;
    if (voice == null) {
      return {'status': 'error', 'message': '当前平台不支持语音通话'};
    }
    bool current() => _current && revision == _callRevision;
    const cancelled = {'status': 'error', 'message': '通话已取消'};
    await assistant.prepareExternalEntry();
    if (!current()) return cancelled;
    await _callEnding;
    if (!current()) return cancelled;
    if (voice.active) return {'status': 'ok'};
    try {
      await readAloud?.suspend();
    } catch (_) {
      return {'status': 'error', 'message': '无法停止聊天朗读，请检查语音引擎后重试'};
    }
    if (!current()) return cancelled;
    _callSessionId = assistant.currentSessionId;
    _callDraftKey = assistant.draftKey;
    _callPriorSessionIds = assistant.conversations
        .map((item) => item.id)
        .toSet();
    _callReplies?.dispose();
    _callReplies = AssistantReplyVoiceProjector(
      sessionId: _callSessionId,
      existingTranscript: assistant.transcript,
      onReply: voice.updateReply,
      onSessionChanged: () => unawaited(_hangUpCall()),
    );
    await voice.start();
    if (!current()) return cancelled;
    if (!voice.active) {
      _callReplies?.dispose();
      _callReplies = null;
      readAloud?.resume(outputReleased: voice.speechOutputReleased);
      return {'status': 'error', 'message': voice.error ?? '无法开始通话'};
    }
    _changed();
    return {'status': 'ok'};
  }

  /// 附件草稿即使没有打开聊天面板也必须同步给原生悬浮球，
  /// 否则截图完成后资源点无法持续显示，直到用户重新打开会话。
  void _draftChanged() {
    if (!_current || _draftPush?.isActive == true) return;
    _draftPush = Timer(const Duration(milliseconds: 140), () {
      if (_current) _publishAttachmentState();
    });
  }

  void _publishAttachmentState({bool force = false}) {
    if (!_current || desktopVoice != null) return;
    final key = assistant.draftKey;
    final count = assistant.attachmentsFor(key).length;
    if (!force &&
        key == _lastAttachmentDraftKey &&
        count == _lastAttachmentCount) {
      return;
    }
    _lastAttachmentDraftKey = key;
    _lastAttachmentCount = count;
    unawaited(
      _notifyHost('attachmentState', {
        'generation': generation,
        'key': key,
        'count': count,
      }),
    );
  }

  Future<Object?> _handle(MethodCall call) async {
    final args = call.arguments as Map? ?? const {};
    if (call.method == 'observationChanged') {
      if (!_current || args['generation'] != generation) return null;
      ObservationController.instance.update(
        Map<String, Object?>.from(args)..remove('generation'),
      );
      if (args['enabled'] == false ||
          args['paused'] == true ||
          args['granted'] == false) {
        supervision?.invalidate(clear: true);
      }
      return null;
    }
    if (call.method == 'beginVoice' ||
        call.method == 'voice' ||
        call.method == 'cancelVoice') {
      // 语音方法由 Dart 返回结构化结果，代次不符也不能抛异常给原生。
      if (!_current || args['generation'] != generation) {
        return switch (call.method) {
          'beginVoice' => _voice.beginUnavailable(),
          'voice' => _voice.voiceUnavailable(),
          _ => null,
        };
      }
      final ticket = args['ticket'] is String ? args['ticket'] as String : '';
      switch (call.method) {
        case 'beginVoice':
          return _voice.begin(ticket);
        case 'voice':
          final pcm = args['pcm'];
          final result = await _voice.voice(
            ticket,
            pcm is Uint8List ? pcm : Uint8List(0),
          );
          if (result['accepted'] == true) _changed();
          return result;
        default:
          // cancelVoice 幂等：票据不存在、已终结或工作区已切换都返回成功。
          await _voice.cancel(ticket);
          return null;
      }
    }
    try {
      if (!_current || args['generation'] != generation) {
        throw StateError('助手工作区已切换，请重试');
      }
      switch (call.method) {
        case 'getCallState':
          return _callState();
        case 'callStart':
          return await _startCall();
        case 'callSetMuted':
          await voiceCall?.setMuted(args['muted'] == true);
          return null;
        case 'callSetSpeaker':
          await voiceCall?.setSpeaker(args['speaker'] == true);
          return null;
        case 'callStopReply':
          await voiceCall?.stopReply();
          return null;
        case 'callHangup':
          await _hangUpCall();
          return null;
        case 'voiceFeedback':
          _overlayVoice.setFeedbackVisible(args['visible'] == true);
          return null;
        case 'getVoiceState':
          return _overlayVoice.state;
        case 'deliveryChanged':
          onDeliveryChanged?.call();
          return null;
        case 'notificationAction':
          final payload = args['payload'];
          if (payload is! String) return null;
          final result = await onNotificationAction?.call(
            payload,
            args['text'] as String?,
          );
          return {'status': result?.status.name, 'message': result?.message};
        case 'presentedRequestClosed':
          final id = args['id'];
          final version = args['version'];
          if (id is String && version is String) {
            onOverlayDismissed?.call(id, version);
          }
          return null;
        case 'invalidateObservation':
          supervision?.invalidate(clear: args['clear'] == true);
          return null;
        case 'observation':
          final service = supervision;
          if (service == null) return null;
          final revision = args['revision'];
          final id = args['observationId'];
          final appKey = args['appKey'];
          final label = args['app'];
          final seconds = args['seconds'];
          if (id is! String ||
              appKey is! String ||
              label is! String ||
              seconds is! int) {
            return null;
          }
          final authorization = {
            'generation': generation,
            'revision': revision,
            'observationId': id,
          };
          await service.observe(
            (id: id, appKey: appKey, label: label, seconds: seconds),
            isCurrent: () async =>
                _current &&
                await channel.invokeMethod<bool>(
                      'verifyObservation',
                      authorization,
                    ) ==
                    true,
          );
          return null;
        case 'openPendingRequest':
          final requestId = args['requestId'];
          if (requestId is! String || requestId.isEmpty) {
            throw StateError('待处理请求标识无效');
          }
          final open = onOpenPendingRequest;
          if (open == null) throw StateError('待处理请求入口未装配');
          open(requestId);
          return true;
        case 'actPendingRequest':
          final service = pendingRequests;
          if (service == null) throw StateError('待处理请求服务未装配');
          final requestId = args['requestId'];
          final requestVersion = args['requestVersion'];
          final actionName = args['action'];
          if (requestId is! String ||
              requestId.isEmpty ||
              requestVersion is! String ||
              requestVersion.isEmpty ||
              actionName is! String) {
            throw StateError('待处理动作参数无效');
          }
          final action = PendingRequestAction.values.asNameMap()[actionName];
          if (action == null) throw StateError('待处理动作不受支持');
          final rawInput = args['input'];
          final input = rawInput is Map
              ? <String, Object?>{
                  for (final entry in rawInput.entries)
                    if (entry.key is String) entry.key as String: entry.value,
                }
              : null;
          final outcome = await service.act(
            requestId,
            requestVersion,
            action,
            actionId: args['actionId'] as String?,
            input: input,
          );
          return {
            'status': outcome.status.name,
            if (outcome.message != null) 'message': outcome.message,
          };
        case 'watch':
          final revision = ++_watchRevision;
          await assistant.initialize();
          if (!_current) throw StateError('助手正在重建');
          final compact = desktopVoice != null && args['compact'] == true;
          if (revision == _watchRevision) {
            _watching = true;
            _compact = compact;
          }
          return _snapshot(compact: compact);
        case 'unwatch':
          _watchRevision++;
          _watching = false;
          return null;
        case 'beginCapture':
          await assistant.prepareExternalEntry();
          if (!_current || _capture != null) {
            throw StateError('助手尚不能开始新的截图');
          }
          final key = assistant.draftKey;
          final files = assistant.attachmentsFor(key);
          final bytes = files.fold<int>(
            0,
            (sum, file) => sum + file.bytes.length,
          );
          final ticket = (id: const Uuid().v4(), draft: key);
          _capture = ticket;
          return {
            'ticket': ticket.id,
            'draftKey': key,
            'remaining': AssistantAttachment.maxCount - files.length,
            'remainingBytes': AssistantAttachment.maxTotalBytes - bytes,
          };
        case 'deliverCapture':
          final ticket = _capture;
          if (ticket == null || args['ticket'] != ticket.id) {
            return const {'ok': false, 'message': '截图会话已失效，请重新打开'};
          }
          final rawImages = args['images'];
          final images = <AssistantAttachment>[];
          if (rawImages is List) {
            for (final entry in rawImages) {
              final rawBytes = entry is Uint8List
                  ? entry
                  : (entry is Map ? entry['bytes'] : null);
              if (rawBytes is! Uint8List || rawBytes.isEmpty) {
                return const {'ok': false, 'message': '截图数据无效'};
              }
              if (rawBytes.length > AssistantAttachment.maxImageBytes) {
                return const {'ok': false, 'message': '单张截图不能超过 4 MiB'};
              }
              images.add(
                AssistantAttachment.fromBytes(
                  '截图-${ticket.id}-${images.length + 1}.jpg',
                  rawBytes,
                ),
              );
            }
          }
          if (images.isEmpty) {
            return const {'ok': false, 'message': '没有可加入的截图'};
          }
          try {
            assistant.addAttachments(images, target: ticket.draft);
          } on FormatException catch (error) {
            return {'ok': false, 'message': error.message};
          } on StateError catch (error) {
            return {'ok': false, 'message': error.message};
          }
          _capture = null;
          if (_current && _watching) {
            unawaited(_notifyHost('state', _snapshot(compact: _compact)));
          }
          return {'ok': true, 'added': images.length};
        case 'cancelCapture':
          final ticket = _capture;
          if (ticket != null && args['ticket'] == ticket.id) {
            _capture = null;
          }
          return true;
        case 'voiceCancel':
          await _overlayVoice.cancel(args['session']);
          return null;
      }
      if (args['key'] != assistant.draftKey) throw StateError('会话已切换，请重新打开');
      switch (call.method) {
        case 'draft':
          if (args['previous'] != assistant.draft) {
            throw StateError('草稿已在另一处修改');
          }
          assistant.draft = args['text'] as String;
          return desktopVoice == null ? true : _snapshot(compact: _compact);
        case 'newSession':
          if (assistant.isBusy || _sending || _overlayVoice.recording) {
            throw StateError('请先结束当前操作');
          }
          await assistant.startNewSession();
          return _snapshot(compact: false);
        case 'clearAttachments':
          assistant.saveAttachments(null, const []);
          return _snapshot(compact: false);
        case 'voiceStart':
          if (desktopVoice == null || assistant.isBusy || _sending) {
            throw StateError('助手尚不能开始录音');
          }
          _overlayVoice.start(args);
          return _snapshot(compact: false);
        case 'voiceFinish':
          await _overlayVoice.finish(args['session']);
          if (!_current || args['key'] != assistant.draftKey) return null;
          return _snapshot(compact: false);
        case 'image':
        case 'stageRecord':
        case 'removeImage':
          final files = assistant.attachmentsFor(null);
          final index = files.indexWhere((file) => _id(file) == args['image']);
          if (index < 0) throw StateError('图片已移除');
          if (call.method == 'image') return files[index].bytes;
          if (call.method == 'stageRecord') {
            final id = const Uuid().v4();
            final reference = assistant.reference;
            _record = (
              id: id,
              bytes: files[index].bytes,
              missionId: reference?.type == AssistantReferenceType.mission
                  ? reference?.id
                  : null,
            );
            return id;
          }
          assistant.saveAttachments(null, [...files]..removeAt(index));
          return _snapshot(compact: false);
        case 'send':
          if (((assistant.isBusy || _sending) && !assistant.isRunning) ||
              assistant.compacting ||
              assistant.initializing ||
              assistant.needsOutcomeResolution ||
              _overlayVoice.recording) {
            throw StateError('请先结束当前操作');
          }
          if (desktopVoice != null && args.containsKey('text')) {
            if (args['previous'] != assistant.draft) {
              throw StateError('草稿已在另一处修改');
            }
            assistant.draft = args['text'] as String;
          }
          final text = assistant.draft.trim();
          final files = assistant.attachmentsFor(null);
          if (text.isEmpty && files.isEmpty) throw StateError('请输入内容或添加图片');
          if (!assistant.supportsImages && files.any((file) => file.isImage)) {
            throw StateError('当前模型不支持图片，请在会话中切换模型');
          }
          if (assistant.isRunning) {
            await assistant.sendDraft(
              entryPoint: AssistantToolEntryPoint.overlay,
            );
            return _snapshot(compact: false);
          }
          _sending = true;
          unawaited(_send());
          return _snapshot(compact: false);
        case 'confirm':
        case 'reject':
        case 'checkOutcome':
          final id = args['operation'] as String;
          if (call.method == 'confirm') {
            final operation = assistant.operationFor(id);
            if (operation == null ||
                _operation(operation)['confirmable'] != true) {
              throw StateError('请在完整会话核对该提案');
            }
            if (args['version'] != _version(operation)) {
              throw StateError('提案已更新，请重新查看');
            }
            final error = assistant.confirmProposal(id);
            if (error != null) throw StateError(error);
          } else if (call.method == 'reject') {
            assistant.cancelProposal(id);
          } else {
            await assistant.resolveUnknownOutcome(id);
          }
          return _snapshot();
        case 'stop':
          assistant.stop();
          return _snapshot();
      }
      throw MissingPluginException(call.method);
    } on MissingPluginException {
      rethrow;
    } catch (error) {
      throw PlatformException(
        code: 'assistant_request',
        message: userErrorMessage(error, fallback: '助手操作失败，请重试'),
      );
    }
  }

  Future<void> _send() async {
    try {
      await assistant.sendDraft(entryPoint: AssistantToolEntryPoint.overlay);
    } catch (_) {
      if (_current) await _notifyHost('error', '消息未能发送，请查看会话');
    } finally {
      _sending = false;
      _changed();
    }
  }

  String _id(AssistantAttachment file) =>
      _attachmentIds[file] ??= const Uuid().v4();
  String _version(AssistantOperation item) =>
      _proposalVersions[item.input] ??= const Uuid().v4();

  /// 唯一执行阶段，供悬浮窗按优先级展示。顺序与 C-BRIDGE@1 一致。
  String _phase() {
    final activity = assistant.activity;
    if (assistant.errorMessage != null && !assistant.isRunning) return 'failed';
    if (assistant.operations.any(
      (item) => item.status == AssistantOperationStatus.waitingConfirmation,
    )) {
      return 'waitingConfirmation';
    }
    if (_hasPendingQuestion()) return 'waitingAnswer';
    if (assistant.isRunning && activity.toolName != null) {
      return 'executingTool';
    }
    if (assistant.isRunning && activity.text.isNotEmpty) {
      return 'receivingOutput';
    }
    if (assistant.isRunning) return 'requestingModel';
    return 'idle';
  }

  /// 只统计聊天内的开放问题；主动待办有独立提醒通道，不重复计入。
  bool _hasPendingQuestion() {
    for (final message in assistant.transcript.whereType<AssistantMessage>()) {
      for (final view in assistant.interactionsFor(message)) {
        if (view.state == InteractionState.open &&
            !view.request.id.startsWith('proactive:')) {
          return true;
        }
      }
    }
    return false;
  }

  Map<String, Object?> _snapshot({bool compact = false}) {
    final activity = assistant.activity;
    final allMessages = compact ? const <AgentMessage>[] : assistant.transcript;
    final recent = allMessages.reversed
        .where((message) {
          if (message is UserMessage) {
            return message.text.isNotEmpty ||
                message.content.any((block) => block is ImageBlock);
          }
          if (message is AssistantMessage) {
            final clean = stripInteractionBlocks(
              message.text,
              hostAuthored:
                  message.provider == 'mission_book' &&
                  message.model == 'proactive',
            ).trim();
            return clean.isNotEmpty ||
                message.content.any((block) => block is ImageBlock);
          }
          return false;
        })
        .take(8)
        .toList()
        .reversed;
    final deliveries = compact
        ? const <Map<String, Object?>>[]
        : _recentDeliveries(allMessages);
    final processOperations = compact
        ? const <Map<String, Object?>>[]
        : _currentTurnProcessOperations(allMessages);
    return {
      'generation': generation,
      'revision': ++_snapshotRevision,
      'outputRevision': assistant.outputRevision,
      if (desktopVoice != null) 'compact': compact,
      'key': assistant.draftKey,
      'title': assistant.sessionTitle,
      'name': assistant.persona.name,
      'draft': assistant.draft,
      'images': [
        for (final file in assistant.attachmentsFor(null))
          if (file.isImage) {'id': _id(file), 'name': file.name},
      ],
      'attachments': [
        for (final file in assistant.attachmentsFor(null))
          {'id': _id(file), 'name': file.name, 'image': file.isImage},
      ],
      'attachmentCount': assistant.attachmentsFor(null).length,
      'messages': [
        for (final message in recent)
          {
            'id': message.id,
            'user': message is UserMessage,
            'text': _short(
              message is AssistantMessage
                  ? stripInteractionBlocks(
                      message.text,
                      hostAuthored:
                          message.provider == 'mission_book' &&
                          message.model == 'proactive',
                    )
                  : message.text,
              2600,
            ),
            'images': message.content.whereType<ImageBlock>().length,
          },
      ],
      // 正文缓冲在请求结束后仍保留。只有当前请求在流式输出时才展示它；
      // 完成、重试间隙和工具阶段由已保存消息接管，不按文字内容去重。
      'partial': !compact && assistant.isRunning && activity.modelRequestRunning
          ? _short(activity.text, 2600)
          : '',
      'busy': assistant.isBusy || _sending,
      'running': assistant.isRunning,
      'thinking': !compact && assistant.isRunning
          ? _short(activity.thinking, 2600)
          : '',
      'phase': _phase(),
      'pendingCount': pendingRequests?.pendingCount ?? 0,
      'assistantChatVisible': _assistantChatVisible && _appForeground,
      'pendingRequests': _pendingRequestSummaries,
      if (desktopVoice != null) 'canUseImages': assistant.supportsImages,
      'operations': [
        for (final item in assistant.operations.reversed.take(8))
          if (compact
              ? item.status == AssistantOperationStatus.waitingConfirmation
              : (item.status != AssistantOperationStatus.running ||
                    item.isWrite))
            _operation(item, compact: compact),
      ],
      'processOperations': processOperations,
      'deliveries': deliveries,
      'error': assistant.errorMessage,
    };
  }

  List<Map<String, Object?>> _currentTurnProcessOperations(
    List<AgentMessage> transcript,
  ) {
    final lastUserIndex = transcript.lastIndexWhere((m) => m is UserMessage);
    if (lastUserIndex < 0) return const [];
    final turnMessages = transcript
        .sublist(lastUserIndex + 1)
        .whereType<AssistantMessage>();
    final items = <Map<String, Object?>>[];
    for (final message in turnMessages) {
      for (final call in message.toolCalls) {
        final op = assistant.operationFor(call.id);
        if (op == null) continue;
        items.add({
          'id': op.callId,
          'label': _processOperationLabel(op),
          'status': op.status.name,
        });
      }
    }
    if (items.length > 12) {
      return items.sublist(items.length - 12);
    }
    return items;
  }

  String _processOperationLabel(AssistantOperation item) {
    final action = assistantToolActionLabel(
      item.toolName,
      item.input,
      isWrite: item.isWrite,
    );
    final target = item.targetTitle?.trim() ?? '';
    if (target.isEmpty || target == action) return action;
    return '$action · ${_short(target, 48)}';
  }

  List<Map<String, Object?>> _recentDeliveries(List<AgentMessage> transcript) {
    final lastUserIndex = transcript.lastIndexWhere((m) => m is UserMessage);
    if (lastUserIndex < 0) return const [];
    final turnMessages = transcript
        .sublist(lastUserIndex + 1)
        .whereType<AssistantMessage>();
    final byId = <String, Map<String, Object?>>{};
    final order = <String>[];
    for (final message in turnMessages) {
      for (final call in message.toolCalls) {
        final canonical =
            tryResolveToolCall(call.name, call.input)?.legacyName ?? call.name;
        if (!libraryDeliveryToolNames.contains(canonical)) continue;
        final op = assistant.operationFor(call.id);
        if (op == null || op.status != AssistantOperationStatus.succeeded) {
          continue;
        }
        final delivery = parseLibraryDeliveryOutput(op.output);
        if (delivery == null) continue;
        final fileId = delivery['fileId'] as String;
        if (!byId.containsKey(fileId)) order.add(fileId);
        byId[fileId] = delivery;
      }
    }
    return [for (final id in order) byId[id]!];
  }

  Map<String, Object?> _operation(
    AssistantOperation item, {
    bool compact = false,
  }) {
    final canonicalName =
        tryResolveToolCall(item.toolName, item.input)?.legacyName ??
        item.toolName;
    final isPlan = canonicalName == 'planMissions';
    final rows = isPlan
        ? AssistantScheduleService.rows(item.input)
        : [item.input];
    final hasConflicts = item.planConflicts.isNotEmpty;
    final reviewRequired = isPlan || rows.length > 6 || hasConflicts;
    final reviewReason = hasConflicts
        ? '存在 ${item.planConflicts.length} 项冲突'
        : isPlan
        ? '这是规划提案，需要核对后保存'
        : rows.length > 6
        ? '共 ${rows.length} 项，建议完整核对'
        : null;
    final preview = compact
        ? ''
        : rows
              .take(6)
              .map(
                (row) => [
                  row['title'] ??
                      item.planOriginals[row['itemId']]?.mission.title ??
                      item.targetTitle,
                  row['scheduledDate'],
                  _slotLabel(row),
                ].whereType<String>().where((s) => s.isNotEmpty).join(' · '),
              )
              .where((s) => s.isNotEmpty)
              .join('\n');
    final compactPlan =
        isPlan && rows.length <= 6 && rows.isNotEmpty && item.canConfirmPlan;
    return {
      'id': item.callId,
      // 统一请求中心用 sessionId+callId 的唯一身份；原始 callId 继续供工具操作使用。
      'pendingRequestId':
          'operation:${assistant.currentSessionId ?? ''}:${item.callId}',
      'label': switch (canonicalName) {
        'getSchedule' => '查看日程',
        'planMissions' => '安排日程',
        _ => item.targetTitle ?? (item.isWrite ? '修改操作' : '读取资料'),
      },
      'version': _version(item),
      'writes': item.isWrite,
      'preview': _short(preview, 900),
      'status': item.status.name,
      'confirmable':
          item.status == AssistantOperationStatus.waitingConfirmation &&
          (!item.isWrite || compactPlan),
      'itemCount': rows.length,
      'hasConflicts': hasConflicts,
      'reviewRequired': reviewRequired,
      'reviewReason': reviewReason,
      'actions': [
        PendingRequestActionSpec(
          action: PendingRequestAction.approve,
          label: '确认',
          enabled: !isPlan || item.canConfirmPlan,
          fromNotification: !isPlan && !item.isWrite,
        ).toJson(),
        const PendingRequestActionSpec(
          action: PendingRequestAction.reject,
          label: '取消',
          fromNotification: true,
        ).toJson(),
        if (isPlan && item.canConfirmPlan)
          const PendingRequestActionSpec(
            action: PendingRequestAction.edit,
            label: '编辑后保存',
            requiresUi: true,
          ).toJson(),
        if (reviewRequired)
          const PendingRequestActionSpec(
            action: PendingRequestAction.openReview,
            label: '查看完整提案',
            requiresUi: true,
          ).toJson(),
        if (item.status == AssistantOperationStatus.unknown)
          const PendingRequestActionSpec(
            action: PendingRequestAction.checkOutcome,
            label: '检查结果',
          ).toJson(),
      ],
      'detail':
          item.planPreviewError ??
          item.error ??
          (item.planConflicts.isEmpty
              ? null
              : _short(
                  item.planConflicts
                      .take(3)
                      .map((item) => item.message)
                      .join('\n'),
                  260,
                )),
      'missionId': _savedMission(item),
    };
  }

  String? _slotLabel(Map<String, Object?> row) {
    final start = row['fixedStartLocal'];
    final duration = row['plannedMinutes'] ?? row['plannedDurationMinutes'];
    if (duration is! int) return start as String?;
    if (start is! String) return '自选 · $duration 分钟';
    final parts = start.split(':').map(int.tryParse).toList();
    if (parts.length != 2 || parts[0] == null || parts[1] == null) {
      return '$start · $duration 分钟';
    }
    final end = parts[0]! * 60 + parts[1]! + duration;
    String digits(int value) => value.toString().padLeft(2, '0');
    final late = end >= 1440 ? '次日 ' : '';
    return '$start 至 $late${digits(end ~/ 60 % 24)}:${digits(end % 60)}';
  }

  String? _savedMission(AssistantOperation item) {
    if (item.status != AssistantOperationStatus.succeeded || !item.isWrite) {
      return null;
    }
    try {
      final decoded = jsonDecode(item.output ?? '');
      if (decoded is! Map) return null;
      final result = decoded['result'];
      final data = result is Map ? result : decoded;
      if (data['missionId'] case final String id) return id;
      final items = data['items'];
      if (items is List && items.length == 1 && items.first is Map) {
        if ((items.first as Map)['missionId'] case final String id) return id;
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  String _short(String value, int limit) => value.runes.length <= limit
      ? value
      : '${String.fromCharCodes(value.runes.take(limit))}…';
}

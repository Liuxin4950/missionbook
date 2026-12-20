import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data' show Int32List;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../../../application/assistant/assistant_settings.dart';
import '../../../application/assistant/assistant_speech.dart';
import '../../../application/assistant/pending_request_service.dart';
import '../../../application/assistant/planning_library.dart';
import '../../../application/settings/appearance_settings.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/pending_request.dart';
import '../../theme/app_settings_scopes.dart';
import '../chat/chat_composer_controls.dart';
import '../chat/chat_composer_tools.dart';
import '../shared/assistant_display_widgets.dart';
import '../shared/assistant_markdown.dart';
import '../shared/pending_request_center.dart';
import '../../widgets/app_chrome.dart';

part 'windows_overlay_chat.dart';

class WindowsAssistantOverlayApp extends StatelessWidget {
  const WindowsAssistantOverlayApp({super.key, required this.themeSettings});
  final ThemeSettings themeSettings;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: themeSettings,
    builder: (_, _) => MaterialApp(
      debugShowCheckedModeBanner: false,
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        scrollbars: false,
      ),
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeSettings.preference.themeMode,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const _WindowsOverlay(),
    ),
  );
}

const _channel = MethodChannel('mission_book/windows_overlay');
typedef _Fields = Map<Object?, Object?>;

_Fields _fields(Object? value) => value is Map ? Map.of(value) : {};
List<_Fields> _items(Object? value) => value is List
    ? [
        for (final item in value)
          if (item is Map) Map.of(item),
      ]
    : [];
String _text(_Fields fields, String key) => fields[key] as String? ?? '';
int _number(_Fields fields, String key) => fields[key] as int? ?? 0;

class _WindowsOverlay extends StatefulWidget {
  const _WindowsOverlay();

  @override
  State<_WindowsOverlay> createState() => _WindowsOverlayState();
}

class _WindowsOverlayState extends State<_WindowsOverlay>
    with SingleTickerProviderStateMixin {
  static const _edgeHandleHeight = 42.0;

  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  late final _scroll = AssistantOutputScroll(
    () => setState(() {}),
    reverse: true,
  );
  _Fields _layout = {};
  _Fields _snapshot = {};
  _Fields _pendingSummary = {};
  _Fields _voiceState = {};
  _Fields _persona = {};
  _Fields _notice = {};
  String _motion = 'system';
  String _syncedDraft = '';
  String? _error;
  bool _working = false;
  bool _dragged = false;
  late final _motionController = AnimationController(
    vsync: this,
    value: 1,
    animationBehavior: AnimationBehavior.preserve,
  );
  bool _closing = false;
  static const _toolOrder = [
    'text',
    'voice',
    'capture',
    'more',
    'main',
    'usage',
    'close',
    'back',
  ];
  static const _panels = {'chat', 'pending', 'notice'};
  String _surface(_Fields layout) {
    for (final part in _items(layout['parts'])) {
      final id = _text(part, 'id');
      if (_toolOrder.contains(id) || _panels.contains(id)) return id;
    }
    return '';
  }

  bool get _reduced =>
      _motion == 'reduced' ||
      (_motion == 'system' && MediaQuery.disableAnimationsOf(context));

  Future<void> _startMotion(String id, {required bool closing}) {
    _closing = closing;
    if (id.isEmpty || _reduced) {
      _motionController.stop();
      _motionController.value = 1;
      return Future.value();
    }
    final panel = _panels.contains(id);
    _motionController.duration = Duration(
      milliseconds: panel
          ? (closing ? 144 : 180)
          : (closing ? 153 + 3 * 18 : 220 + 3 * 22),
    );
    final animation = _motionController.forward(from: 0);
    return closing ? animation.orCancel : animation;
  }

  bool _focusAfterLayout = false;
  bool _draftConflict = false;
  String? _lastWorkspaceMethod;
  Timer? _draftTimer;
  Future<void>? _draftSaving;
  ({_Fields item, Uint8List bytes})? _preview;
  bool _startVoiceWhenReady = false;

  String get _key => _text(_snapshot, 'key');
  bool get _busy => _snapshot['busy'] == true;
  bool get _running => _snapshot['running'] == true;
  List<_Fields> get _images => _items(_snapshot['images']);
  bool get _hasChat =>
      _items(_layout['parts']).any((part) => part['id'] == 'chat');

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler(_receive);
    unawaited(_announce());
  }

  Future<void> _announce() async {
    for (var attempt = 0; attempt < 50 && mounted; attempt++) {
      try {
        await _channel.invokeMethod<void>('ready');
        return;
      } on PlatformException {
        // 宿主尚未就绪，稍后重试。
      } on MissingPluginException {
        // 宿主引擎仍在装配。
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    _motionController.dispose();
    _draftTimer?.cancel();
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _receive(MethodCall call) async {
    if (!mounted) return;
    final data = _fields(call.arguments);
    switch (call.method) {
      case 'layout':
        final surface = _surface(data);
        if (surface != _surface(_layout)) {
          unawaited(_startMotion(surface, closing: false));
        }
        setState(() {
          _layout = data;
          if (!_hasChat) _preview = null;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          unawaited(_call('painted'));
          if (_hasChat) _scroll.restore();
          if (_hasChat && _focusAfterLayout) {
            _focusAfterLayout = false;
            _inputFocus.requestFocus();
          }
        });
      case 'state':
        _acceptState(data);
      case 'voiceState':
        setState(() => _voiceState = data);
      case 'pendingSummary':
        setState(() {
          _pendingSummary = data;
          _snapshot = {
            ..._snapshot,
            'pendingCount': data['pendingCount'] ?? 0,
            'pendingRequests': data['pendingRequests'] ?? const [],
          };
        });
      case 'persona':
        setState(() => _persona = data);
      case 'motion':
        setState(() => _motion = call.arguments as String? ?? 'system');
      case 'notice':
        setState(() => _notice = data);
      case 'error':
        setState(() => _error = call.arguments as String?);
      case 'reset':
        _draftTimer?.cancel();
        _scroll.reset();
        setState(() {
          _snapshot = {};
          _pendingSummary = {};
          _voiceState = {};
          _preview = null;
          _notice = {};
          _error = null;
          _syncedDraft = '';
          _draftConflict = false;
          _input.clear();
        });
    }
  }

  void _acceptState(_Fields data, {bool replaceDraft = false}) {
    if (!mounted || data['key'] is! String) return;
    if (_pendingSummary.isNotEmpty &&
        _pendingSummary['generation'] == data['generation']) {
      data = {
        ...data,
        'pendingCount': _pendingSummary['pendingCount'] ?? 0,
        'pendingRequests': _pendingSummary['pendingRequests'] ?? const [],
      };
    }
    if (_snapshot['generation'] == data['generation'] &&
        _number(data, 'revision') < _number(_snapshot, 'revision')) {
      return;
    }
    final changed =
        _key != data['key'] || _snapshot['generation'] != data['generation'];
    final outputVersion = _outputVersionFor(data);
    if (changed) {
      _scroll.select(_text(data, 'key'), version: outputVersion);
    } else {
      _scroll.output(version: outputVersion);
    }
    final draft = _text(data, 'draft');
    setState(() {
      _snapshot = data;
      if (changed) {
        _draftTimer?.cancel();
        _preview = null;
        _error = null;
        _draftConflict = false;
      }
      if (changed || replaceDraft || _input.text == _syncedDraft) {
        if (_input.text != draft) {
          _input.value = TextEditingValue(
            text: draft,
            selection: TextSelection.collapsed(offset: draft.length),
          );
        }
        _draftConflict = false;
      } else if (draft != _syncedDraft &&
          draft != _input.text &&
          _draftSaving == null) {
        _draftConflict = true;
      }
      _syncedDraft = draft;
    });
  }

  String _outputVersionFor(_Fields data) {
    final partial = _text(data, 'partial');
    final error = _text(data, 'error');
    return '${_number(data, 'outputRevision')}:${partial.hashCode}:${error.hashCode}';
  }

  Future<void> _call(String name, [Object? args]) async {
    try {
      await _channel.invokeMethod<void>(name, args);
    } on PlatformException catch (error) {
      if (mounted && error.code != 'overlay_inactive') {
        setState(() => _error = error.message ?? '桌面悬浮球操作未完成');
      }
    }
  }

  Future<Object?> _workspace(
    String method, [
    Map<String, Object?> data = const {},
  ]) {
    _lastWorkspaceMethod = method;
    return _channel.invokeMethod<Object?>('workspace', {
      'method': method,
      'args': {'key': _key, ...data},
    });
  }

  void _showPreview(({_Fields item, Uint8List bytes})? preview) {
    if (mounted && _hasChat) setState(() => _preview = preview);
  }

  void _setError(String message) {
    if (mounted) setState(() => _error = message);
  }

  void _edited(String _) {
    setState(() {});
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 150), _saveDraft);
  }

  Future<void> _saveDraft() async {
    if (_draftSaving case final pending?) await pending;
    if (!mounted ||
        _key.isEmpty ||
        _input.text == _syncedDraft ||
        _draftConflict) {
      return;
    }
    final key = _key;
    final text = _input.text;
    final previous = _syncedDraft;
    final write = () async {
      try {
        final response = await _workspace('draft', {
          'previous': previous,
          'text': text,
        });
        if (!mounted || _key != key) return;
        if (response is Map) {
          _acceptState(_fields(response));
        } else {
          _syncedDraft = text;
        }
      } on PlatformException catch (error) {
        if (mounted && _key == key) {
          setState(() {
            _draftConflict = true;
            _error = error.message;
          });
        }
      }
    }();
    _draftSaving = write;
    await write;
    if (identical(_draftSaving, write)) _draftSaving = null;
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_working) return;
    _lastWorkspaceMethod = null;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await action();
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = error.message ?? '助手操作未完成');
    } on MissingPluginException {
      // 宿主白名单拒绝或旧宿主缺少方法时，给出可见反馈而非静默失败。
      if (mounted) {
        setState(() => _error = '无法完成：${_lastWorkspaceMethod ?? '当前操作'}');
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _action(String method, [Map<String, Object?> args = const {}]) =>
      _perform(() async {
        _acceptState(_fields(await _workspace(method, args)));
      });

  Future<void> _mode(String mode, {bool focus = false}) async {
    if (mode == 'closed' && !_reduced && _surface(_layout).isNotEmpty) {
      if (_closing) return;
      try {
        await _startMotion(_surface(_layout), closing: true);
      } on TickerCanceled {
        return;
      }
      if (!mounted || !_closing) return;
    }
    _focusAfterLayout = focus;
    if (mode != 'chat') _startVoiceWhenReady = false;
    if (mode != 'chat') {
      _draftTimer?.cancel();
      await _saveDraft();
      if (!mounted) return;
      _inputFocus.unfocus();
    }
    await _call('mode', {'value': mode, 'focus': focus});
  }

  Future<void> _openMain({String? missionId, String? recordId}) async {
    await _saveDraft();
    if (mounted) {
      await _call('openMain', {'missionId': missionId, 'recordId': recordId});
    }
  }

  Future<void> _openVoice() async {
    await _mode('chat');
    if (!mounted) return;
    // 已有语音（含主窗口发起的只读语音）进行中时直接进入会话查看状态，不重复起麦。
    if (windowsOverlayVoiceVisible(_voiceState)) return;
    if (_key.isEmpty || _snapshot['compact'] == true) {
      _startVoiceWhenReady = true;
    } else {
      await _startVoice();
    }
  }

  Future<void> _startVoice() => _perform(() async {
    final key = _key;
    final selection = _input.selection;
    _inputFocus.unfocus();
    await _saveDraft();
    if (!mounted ||
        key != _key ||
        _draftConflict ||
        windowsOverlayVoiceVisible(_voiceState)) {
      return;
    }
    _acceptState(
      _fields(
        await _workspace('voiceStart', {
          'previous': _syncedDraft,
          if (selection.isValid) ...{
            'selectionStart': selection.start,
            'selectionEnd': selection.end,
          },
        }),
      ),
    );
  });

  Future<void> _capture() async {
    await _saveDraft();
    if (mounted) await _call('capture');
  }

  Future<void> _noticeChat(String method, String idKey) => _perform(() async {
    final id = _text(_notice, idKey);
    if (id.isEmpty) return;
    await _saveDraft();
    if (!mounted) return;
    _acceptState(_fields(await _workspace(method, {idKey: id})));
    await _mode('chat', focus: true);
  });

  Future<void> _openNotice() => _noticeChat('openNotice', 'sessionId');

  Future<void> _helpStuck() => _noticeChat('helpStuck', 'missionId');

  Future<void> _returnToTask() async {
    final missionId = _text(_notice, 'missionId');
    await _action('returnToTask');
    if (missionId.isNotEmpty) await _openMain(missionId: missionId);
  }

  Future<void> _answerProactive(String optionId) => _perform(() async {
    final requestId = _text(_notice, 'requestId');
    final requestVersion = _text(_notice, 'requestVersion');
    if (requestId.isEmpty || requestVersion.isEmpty || optionId.isEmpty) {
      return;
    }
    await _saveDraft();
    if (!mounted) return;
    _acceptState(
      _fields(
        await _workspace('answerProactive', {
          'requestId': requestId,
          'requestVersion': requestVersion,
          'optionId': optionId,
        }),
      ),
    );
    setState(() => _notice = {});
    await _mode('chat', focus: true);
  });

  Future<void> _openProactive() => _perform(() async {
    final inboxId = _text(_notice, 'inboxId');
    if (inboxId.isEmpty) return;
    await _saveDraft();
    if (!mounted) return;
    _acceptState(
      _fields(
        await _workspace('openProactive', {
          'inboxId': inboxId,
          'requestId': _text(_notice, 'requestId'),
          'requestVersion': _text(_notice, 'requestVersion'),
        }),
      ),
    );
    setState(() => _notice = {});
    await _mode('chat', focus: true);
  });

  Future<void> _openPendingRequest(String requestId) => _perform(() async {
    if (requestId.isEmpty) return;
    await _saveDraft();
    if (!mounted) return;
    await _workspace('openPendingRequest', {'requestId': requestId});
  });

  Future<void> _actPendingRequest(
    PendingRequestSummary request,
    PendingRequestActionSpec spec,
  ) => _perform(() async {
    if (spec.requiresUi) {
      await _workspace('openPendingRequest', {'requestId': request.id});
      return;
    }
    String? supplement;
    if (spec.takesText) {
      supplement = await requestSupplement(context);
      if (supplement == null || !mounted) return;
    }
    final response = await _workspace('actPendingRequest', {
      'requestId': request.id,
      'requestVersion': request.version,
      'action': spec.action.name,
      'actionId': spec.identity,
      if (supplement != null)
        'input': {'text': supplement}
      else if (spec.optionId != null)
        'input': {'optionId': spec.optionId},
    });
    final result = _fields(response);
    final status = result['status'];
    if (status == PendingRequestActionResultStatus.opened.name) {
      await _workspace('openPendingRequest', {'requestId': request.id});
    } else if (status == PendingRequestActionResultStatus.stale.name) {
      _setError('请求已更新，请重新查看');
    } else if (status == PendingRequestActionResultStatus.retryable.name ||
        status == PendingRequestActionResultStatus.unsupported.name) {
      _setError(
        _text(result, 'message').isEmpty
            ? '待处理操作未完成，请重试'
            : _text(result, 'message'),
      );
    }
  });

  List<PendingRequestSummary> get _pendingRequests => [
    for (final value in _items(_snapshot['pendingRequests']))
      ?PendingRequestSummary.fromJson(value),
  ];

  Widget _part(String id) => switch (id) {
    'ball' => _ball(),
    'badge' => _badge(),
    'pendingBadge' => _pendingBadge(),
    'voiceHint' => _voiceHint(),
    'handle' => _handle(),
    'chat' => _WindowsOverlayChat(host: this),
    'pending' => _pendingNoticeCard(),
    'notice' => _noticeCard(),
    'text' => _tool(
      '文字',
      Icons.chat_bubble_outline_rounded,
      () => _mode('chat', focus: true),
    ),
    'voice' => _tool('语音', Icons.mic_none_rounded, _openVoice),
    'capture' => _tool('截图', Icons.screenshot_monitor_outlined, _capture),
    'more' => _tool('更多', Icons.more_horiz_rounded, () => _mode('more')),
    'main' => _tool('会话', Icons.open_in_new_rounded, () => _openMain()),
    'usage' => _tool(
      '感知',
      Icons.explore_outlined,
      () => _call('usage'),
      selected: _layout['usage'] == true,
      tooltip: _layout['usage'] == true ? '关闭应用感知' : '开启应用感知',
    ),
    'close' => _tool(
      '关闭',
      Icons.close_rounded,
      () => _call('closeOverlay'),
      tooltip: '关闭悬浮球',
    ),
    'back' => _tool('返回', Icons.arrow_back_rounded, () => _mode('tools')),
    _ => const SizedBox.shrink(),
  };

  String _personaName() {
    final name = _text(_persona, 'name').trim();
    return name.isEmpty ? '书祺' : name;
  }

  Widget _avatar(double size) {
    final avatar = _text(_persona, 'avatar');
    return AssistantPersonaAvatar(
      avatar: AssistantAvatar.values.firstWhere(
        (item) => item.name == avatar,
        orElse: () => AssistantAvatar.spark,
      ),
      customAvatarBase64: _persona['customAvatarBase64'] as String?,
      color: context.appColors.onPrimary,
      size: size,
    );
  }

  Widget _ball() => MouseRegion(
    cursor: SystemMouseCursors.grab,
    child: GestureDetector(
      onPanDown: (_) {
        _dragged = false;
        unawaited(_call('dragStart'));
      },
      onPanUpdate: (_) {
        _dragged = true;
        unawaited(_call('dragMove'));
      },
      onPanEnd: (_) => unawaited(_call('dragEnd')),
      onPanCancel: () {
        if (_dragged) unawaited(_call('dragEnd', {'cancel': true}));
      },
      child: Material(
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        color: context.appColors.primary,
        child: Semantics(
          label: '${_personaName()}助手，拖动到侧边收起',
          button: true,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () {
              final parts = _items(_layout['parts']);
              final hasTools = parts.any(
                (part) => part['id'] == 'text' || part['id'] == 'main',
              );
              final hasChat = parts.any((part) => part['id'] == 'chat');
              unawaited(
                _mode(
                  hasChat || hasTools || _surface(_layout) == 'pending'
                      ? 'closed'
                      : 'tools',
                ),
              );
            },
            child: LayoutBuilder(
              builder: (_, box) => _avatar(box.biggest.shortestSide),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _badge() => Material(
    color: context.appColors.primarySoft,
    borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
    child: InkWell(
      onTap: () => _mode('chat', focus: true),
      child: Semantics(
        label: '${_images.length} 张待发送图片',
        button: true,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceXs),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.image_outlined,
                  size: AppMetrics.iconXs,
                  color: context.appColors.primary,
                ),
                const SizedBox(width: 2),
                Text(
                  '${_images.length}',
                  style: AppTypography.calendarLabel.copyWith(
                    color: context.appColors.primary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _voiceHint() {
    final label = windowsOverlayVoiceLabel(_voiceState);
    if (label.isEmpty) return const SizedBox.shrink();
    final listening =
        assistantVoicePhaseFromWire(_voiceState['phase']) ==
        AssistantVoicePhase.listening;
    return Semantics(
      liveRegion: !listening,
      label: label,
      child: Material(
        color: context.appColors.primarySoft,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
          side: BorderSide(color: context.appColors.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceSm),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (listening)
                Icon(
                  Icons.mic_rounded,
                  size: AppMetrics.iconSm,
                  color: context.appColors.primary,
                )
              else
                SizedBox.square(
                  dimension: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.5,
                    color: context.appColors.primary,
                  ),
                ),
              const SizedBox(width: AppMetrics.spaceXs),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    key: const Key('windows-overlay-voice-hint'),
                    style: AppTypography.metadata.copyWith(
                      color: context.appColors.primary,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pendingBadge() {
    final count = _pendingRequests.length;
    if (count <= 0) return const SizedBox.shrink();
    return Tooltip(
      message: '有 $count 项待处理，点击查看',
      child: Material(
        color: context.appColors.warningSoft,
        borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
          onTap: () => _mode('pending'),
          child: Semantics(
            button: true,
            label: '有 $count 项待处理，点击查看',
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceSm,
                vertical: AppMetrics.spaceXs,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.notification_important_outlined,
                    size: AppMetrics.iconSm,
                    color: context.appColors.warning,
                  ),
                  const SizedBox(width: AppMetrics.spaceXs),
                  Text(
                    '待处理 $count',
                    style: AppTypography.metadata.copyWith(
                      color: context.appColors.warning,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _pendingNoticeCard() {
    final requests = _pendingRequests;
    return AppSectionCard(
      padding: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        side: BorderSide(color: context.appColors.hairline),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppMetrics.spaceMd,
              AppMetrics.spaceSm,
              AppMetrics.spaceXs,
              AppMetrics.spaceXs,
            ),
            child: Row(
              children: [
                Icon(
                  Icons.notification_important_outlined,
                  color: context.appColors.warning,
                  size: AppMetrics.iconMd,
                ),
                const SizedBox(width: AppMetrics.spaceXs),
                Expanded(
                  child: Text(
                    '待处理 ${requests.length} 项',
                    style: AppTypography.sectionTitle.copyWith(
                      color: context.appColors.textPrimary,
                    ),
                  ),
                ),
                TextButton(
                  style: chatComposerToolStyle(context, labeled: true),
                  onPressed: _working ? null : () => _mode('closed'),
                  child: const Text('稍后'),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (_working) const LinearProgressIndicator(minHeight: 2),
          if (_error case final message?)
            Padding(
              padding: const EdgeInsets.all(AppMetrics.spaceSm),
              child: Text(
                message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: context.appColors.error),
              ),
            ),
          Expanded(
            child: requests.isEmpty
                ? Center(
                    child: Text(
                      '请求已处理',
                      style: AppTypography.metadata.copyWith(
                        color: context.appColors.textSecondary,
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(AppMetrics.spaceSm),
                    itemCount: requests.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: AppMetrics.spaceSm),
                    itemBuilder: (context, index) {
                      final request = requests[index];
                      return PendingRequestActionCard(
                        summary: request,
                        busy: _working,
                        compact: true,
                        onOpen: () =>
                            unawaited(_openPendingRequest(request.id)),
                        onAct: (request, spec) =>
                            _actPendingRequest(request, spec),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _handle() => MouseRegion(
    cursor: SystemMouseCursors.click,
    child: Semantics(
      label: '展开${_personaName()}悬浮球',
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _call('reveal'),
        onHorizontalDragStart: (_) => unawaited(_call('dragStart')),
        onHorizontalDragUpdate: (_) => unawaited(_call('dragMove')),
        onHorizontalDragEnd: (_) => unawaited(_call('dragEnd')),
        child: Align(
          alignment: _layout['dock'] == -1
              ? Alignment.centerLeft
              : Alignment.centerRight,
          child: Container(
            width: AppMetrics.spaceXs,
            height: _edgeHandleHeight,
            decoration: BoxDecoration(
              color: context.appColors.primary,
              borderRadius: BorderRadius.circular(AppMetrics.radiusXs),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _tool(
    String label,
    IconData icon,
    VoidCallback open, {
    bool selected = false,
    String? tooltip,
  }) => Builder(
    builder: (context) {
      return Material(
        color: selected
            ? context.appColors.primarySoft
            : context.appColors.card,
        shape: CircleBorder(
          side: BorderSide(color: context.appColors.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          label: tooltip ?? label,
          button: true,
          selected: selected,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: open,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: const EdgeInsets.all(AppMetrics.spaceXs),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        icon,
                        color: context.appColors.primary,
                        size: AppMetrics.iconMd,
                      ),
                      Text(
                        label,
                        style: AppTypography.calendarLabel.copyWith(
                          fontWeight: FontWeight.w600,
                          color: context.appColors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _noticeCard() {
    if (_text(_notice, 'inboxId').isNotEmpty) return _proactiveNoticeCard();
    return Material(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        side: BorderSide(color: context.appColors.hairline),
      ),
      color: context.appColors.card,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceMd,
          vertical: AppMetrics.spaceXs,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SingleChildScrollView(
                child: Text(
                  _text(_notice, 'message'),
                  style: AppTypography.itemTitle.copyWith(
                    color: context.appColors.textPrimary,
                  ),
                ),
              ),
            ),
            Wrap(
              spacing: AppMetrics.spaceXs,
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  style: requestActionStyle(context),
                  onPressed: _working
                      ? null
                      : () => _action('dismissNotice', {'later': true}),
                  child: const Text('5 分钟后再提醒'),
                ),
                TextButton(
                  style: requestActionStyle(context),
                  onPressed: _working ? null : _openNotice,
                  child: const Text('回复'),
                ),
              ],
            ),
            Wrap(
              spacing: AppMetrics.spaceXs,
              alignment: WrapAlignment.end,
              children: [
                if (_text(_notice, 'missionId').isNotEmpty)
                  TextButton(
                    style: requestActionStyle(context),
                    onPressed: _working ? null : _returnToTask,
                    child: const Text('回到任务'),
                  ),
                TextButton(
                  style: requestActionStyle(context),
                  onPressed: _working ? null : _helpStuck,
                  child: const Text('我卡住了'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _proactiveNoticeCard() {
    final preview = _text(_notice, 'preview');
    final canApply = _notice['canApply'] == true;
    final options = <({String id, String label})>[
      if (_notice['options'] is List)
        for (final value in _notice['options'] as List)
          if (value is Map &&
              value['id'] is String &&
              value['label'] is String &&
              (value['id'] as String).isNotEmpty &&
              (value['label'] as String).trim().isNotEmpty)
            (
              id: value['id'] as String,
              label: (value['label'] as String).trim(),
            ),
    ];
    final quickOptions = options.where(
      (option) => option.id != 'apply' && option.id != 'undo',
    );
    final applyOption = options
        .where((option) => option.id == 'apply')
        .firstOrNull;
    final undoOption = options
        .where((option) => option.id == 'undo')
        .firstOrNull;
    return Material(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        side: BorderSide(color: context.appColors.hairline),
      ),
      color: context.appColors.card,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceMd,
          vertical: AppMetrics.spaceXs,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _text(_notice, 'message'),
                      style: AppTypography.itemTitle.copyWith(
                        color: context.appColors.textPrimary,
                      ),
                    ),
                    if (preview.isNotEmpty) ...[
                      const SizedBox(height: AppMetrics.spaceXs),
                      Text(
                        preview,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.appColors.textSecondary,
                        ),
                      ),
                    ],
                    if (quickOptions.isNotEmpty) ...[
                      const SizedBox(height: AppMetrics.spaceXs),
                      Wrap(
                        spacing: AppMetrics.spaceXs,
                        runSpacing: AppMetrics.spaceXs,
                        children: [
                          for (final option in quickOptions)
                            TextButton(
                              style: requestActionStyle(
                                context,
                                PendingRequestAction.answer,
                              ),
                              onPressed: _working
                                  ? null
                                  : () => _answerProactive(option.id),
                              child: Text(option.label),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Wrap(
              spacing: AppMetrics.spaceXs,
              alignment: WrapAlignment.end,
              children: [
                if (applyOption != null)
                  TextButton(
                    style: requestActionStyle(
                      context,
                      PendingRequestAction.approve,
                    ),
                    onPressed: _working
                        ? null
                        : () => _answerProactive(applyOption.id),
                    child: Text(applyOption.label),
                  ),
                if (undoOption != null)
                  TextButton(
                    style: requestActionStyle(context),
                    onPressed: _working
                        ? null
                        : () => _answerProactive(undoOption.id),
                    child: Text(undoOption.label),
                  ),
                TextButton(
                  style: requestActionStyle(context),
                  onPressed: _working ? null : _openProactive,
                  child: Text(canApply ? '微调' : '查看'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _motionFrame(
    List<_Fields> parts,
    List<Widget> content,
    double sx,
    double sy,
  ) {
    Rect bounds(_Fields p) => Rect.fromLTWH(
      _number(p, 'x').toDouble(),
      _number(p, 'y').toDouble(),
      _number(p, 'w').toDouble(),
      _number(p, 'h').toDouble(),
    );
    final ball = parts.where((p) => p['id'] == 'ball').firstOrNull;
    final anchor = ball == null ? null : bounds(ball).center;
    final revision = _layout['revision'];
    final frame = Int32List(1 + parts.length * 4);
    frame[0] = revision is int ? revision : 0;
    final children = <Widget>[];
    for (var i = 0; i < parts.length; i++) {
      final part = parts[i];
      final id = _text(part, 'id');
      final target = bounds(part);
      final index = _toolOrder.indexOf(id);
      final panel = _panels.contains(id);
      var opacity = 1.0;
      var scale = 1.0;
      var center = target.center;
      if ((index >= 0 || panel) && !_reduced) {
        var t = _motionController.value;
        if (!panel) {
          final delay = _closing ? (3 - index % 4) * 18 : index % 4 * 22;
          final elapsed = t * (_closing ? 207 : 286);
          t = ((elapsed - delay) / (_closing ? 153 : 220)).clamp(0.0, 1.0);
        }
        opacity = _closing
            ? 1 - const Cubic(.4, 0, .78, .25).transform(t)
            : (panel ? AppMotion.curve : const Cubic(.22, .75, .25, 1))
                  .transform(t);
        scale = panel ? .96 + .04 * opacity : .55 + .45 * opacity;
        if (!panel && anchor != null) {
          center = Offset.lerp(anchor, target.center, opacity)!;
        }
      }
      final rect = opacity == 0
          ? Rect.zero
          : Rect.fromCenter(
              center: center,
              width: target.width * scale,
              height: target.height * scale,
            );
      frame.setAll(1 + i * 4, [
        rect.left.round(),
        rect.top.round(),
        rect.right.round(),
        rect.bottom.round(),
      ]);
      children.add(
        Positioned(
          key: ValueKey(id),
          left: (center.dx - target.width / 2) * sx,
          top: (center.dy - target.height / 2) * sy,
          width: target.width * sx,
          height: target.height * sy,
          child: IgnorePointer(
            ignoring: (panel || index >= 0) && (_closing || opacity < .5),
            child: Transform.scale(
              scale: scale,
              child: Opacity(opacity: opacity, child: content[i]),
            ),
          ),
        ),
      );
    }
    if (revision is int && _surface(_layout).isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _layout['revision'] == revision) {
          unawaited(_call('motionRegion', frame));
        }
      });
    }
    return Stack(children: children);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final reduced = _reduced;
    if (_hasChat &&
        _startVoiceWhenReady &&
        _key.isNotEmpty &&
        _snapshot['compact'] != true) {
      _startVoiceWhenReady = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _hasChat) unawaited(_startVoice());
      });
    }
    return MediaQuery(
      data: media.copyWith(disableAnimations: reduced),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (_preview != null) {
              setState(() => _preview = null);
            } else {
              unawaited(_mode('closed'));
            }
          },
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            // Flutter paints the control surfaces; Win32 clips the space between them.
            backgroundColor: _number(_layout, 'dock') == 0
                ? context.appColors.card
                : Colors.transparent,
            body: LayoutBuilder(
              builder: (context, box) {
                final nativeWidth = _number(_layout, 'w');
                final nativeHeight = _number(_layout, 'h');
                if (nativeWidth <= 0 || nativeHeight <= 0) {
                  return const SizedBox.shrink();
                }
                final xScale = box.maxWidth / nativeWidth;
                final yScale = box.maxHeight / nativeHeight;
                final parts = _items(_layout['parts']);
                final content = [
                  for (final part in parts) _part(_text(part, 'id')),
                ];
                return AnimatedBuilder(
                  animation: _motionController,
                  builder: (_, _) =>
                      _motionFrame(parts, content, xScale, yScale),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

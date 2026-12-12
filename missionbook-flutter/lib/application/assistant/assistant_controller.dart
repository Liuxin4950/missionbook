import 'assistant_prompt.dart';
import 'assistant_model_catalog.dart';
import '../errors/user_error_message.dart';
import '../memory/memory_context.dart';
import '../memory/memory_usage_recorder.dart';
import '../memory/memory_service.dart';
import 'dart:async';
import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:flutter/foundation.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:uuid/uuid.dart';

import 'assistant_settings.dart';
import 'assistant_provider_catalog.dart';
import 'assistant_attachment.dart';
import 'assistant_schedule.dart';
import 'assistant_planning_scope.dart';
import '../../domain/entities/schedule_proposal.dart';
import 'assistant_conversation_store.dart';
import '../../domain/entities/execution_plan.dart';
import '../../domain/entities/mission.dart';
import '../../domain/entities/mission_detail.dart';
import '../../domain/entities/mission_maintenance.dart';
import '../../domain/entities/mission_ownership.dart';
import '../../domain/entities/mission_schedule_revision.dart';
import '../../domain/entities/scheduled_mission.dart';

import '../../domain/entities/proactive_inbox.dart';
import '../goals/goal_service.dart';
import '../notifications/proactive_delivery_policy.dart';
import '../missions/mission_service.dart';
import 'assistant_tools.dart';
import 'proactive_inbox_store.dart';
import '../records/record_service.dart';
import '../analysis/analysis_service.dart';
import '../web/web_service.dart';
import 'unified_reader.dart';
import 'context_tools.dart';
import '../usage/app_usage_service.dart';
export 'assistant_settings.dart'
    show
        AssistantPermissionMode,
        AssistantSpeechSettings,
        AssistantPersona,
        AssistantRole,
        AssistantReplyStyle,
        AssistantAvatar;
export 'assistant_provider_catalog.dart'
    show
        ProviderConfig,
        ProviderModel,
        ProviderCatalog,
        ModelSelection,
        isAssistantCredentialRef;

part 'assistant_sessions.dart';
part 'assistant_configuration.dart';
part 'assistant_operations.dart';
part 'assistant_model_gateway.dart';
part 'assistant_recent_conversations.dart';

enum AssistantReferenceType { mission, goal, node }

class AssistantReference {
  const AssistantReference({
    required this.type,
    required this.id,
    required this.title,
    this.goalId,
    this.nodeId,
    this.path,
  });

  final String? goalId;
  final String? nodeId;
  final String? path;
  String get label => switch (type) {
    AssistantReferenceType.mission => '任务',
    AssistantReferenceType.goal => '目标',
    AssistantReferenceType.node => '节点',
  };

  final AssistantReferenceType type;
  final String id;
  final String title;
}

class AssistantUnsentDraft {
  const AssistantUnsentDraft(this.text, this.attachments);
  final String text;
  final List<AssistantAttachment> attachments;
}

enum AssistantOperationStatus {
  waitingConfirmation,
  running,
  succeeded,
  failed,
  cancelled,
  unknown,
}

/// 打开持久化主动待办的结果。
enum ProactiveOpenStatus { opened, blocked, degraded, missing }

class ProactiveOpenResult {
  const ProactiveOpenResult(this.status, {this.message});
  final ProactiveOpenStatus status;
  final String? message;
}

class AssistantOperation {
  AssistantOperation({
    required this.callId,
    required this.toolName,
    required this.input,
    this.isWrite = true,
  });

  final String callId;
  final String toolName;
  Map<String, Object?> input;
  AssistantOperationStatus status = AssistantOperationStatus.running;
  String? output;
  String? error;
  MissionDetail? missionBefore;
  String? targetTitle;
  List<MissionDetail> historyMissions = const [];
  List<MissionDetail> historyExcluded = const [];
  int historySkippedCount = 0;
  List<ScheduleConflict> planConflicts = const [];
  Map<String, MissionDetail> planOriginals = const {};
  Map<String, Object?>? planningBasis;
  bool planChecking = false;
  bool planPreviewReady = false;
  String? planPreviewError;

  final bool isWrite;
}

class _PendingAuthorization {
  _PendingAuthorization(this.prepared, this.operation, {this.proactive = false});

  final PreparedToolCall prepared;
  final AssistantOperation operation;
  final bool proactive;
  final completer = Completer<ToolDecision>();
  bool decided = false;
}

/// App 级助手控制器：页面只读取快照，运行和会话生命周期长于页面。
class AssistantController extends ChangeNotifier {
  late final _sessions = _AssistantSessions(this);
  late final _config = _AssistantConfiguration(this);
  late final _operationCoordinator = _AssistantOperations(this);
  late final _gateway = _AssistantModelGateway(this);

  void _notifyListeners() {
    _gateway.interruptObsoleteRequests();
    if (!isRunning) {
      _resumeWatchdog?.cancel();
      _resumeWatchdog = null;
    }
    if (!_closed) notifyListeners();
  }

  /// 流式快照不触发整页重建；通知器可只让生成中的区域刷新。
  void _publishActivity(SessionActivity activity) {
    _activity = activity;
    if (!_closed) liveActivity.value = activity;
  }

  AssistantController({
    required AssistantConversationStore sessionStore,
    required AssistantSettingsStore settingsStore,
    required MissionService missions,
    required GoalService goals,
    RecordService? records,
    MemoryService? memory,
    AnalysisStore? analysis,
    required UnifiedReader unifiedReader,
    WebService? web,
    AppUsageService? usage,
    AgentConfiguration? configuration,
    ProactiveInboxStore? proactiveInboxStore,
    ProactiveDeliveryPolicy? proactivePolicy,
    Map<String, AgentModel> modelOverrides = const {},
    DateTime Function()? clock,
    this.resumeGrace = const Duration(seconds: 20),
    this.analysisTimeout = const Duration(seconds: 60),
    this.connectionTestTimeout = const Duration(seconds: 30),
    this.modelCatalog = const AssistantModelCatalog(),
    this.planningTimeZone = defaultScheduleTimeZone,
  }) : _sessionStore = sessionStore,
       _settingsStore = settingsStore,
       _missions = missions,
       _goals = goals,
       _memoryAssembler = memory == null
           ? null
           : MemoryContextAssembler(memory: memory, missions: missions),
       _memoryUsage = memory == null ? null : MemoryUsageRecorder(memory),
       _analysis = analysis,
       _unifiedReader = unifiedReader,
       _proactiveInboxStore = proactiveInboxStore,
       _proactivePolicy = proactivePolicy,
       _baseConfiguration = configuration,
       _modelOverrides = modelOverrides,
       _clock = clock ?? DateTime.now {
    _tools = AssistantTools(
      unifiedReader: unifiedReader,
      missions: missions,
      goals: goals,
      resolveCall: _resolveCall,
      memory: memory,
      userStatement: () =>
          _session?.transcript.whereType<UserMessage>().lastOrNull?.text ??
          _lastUserInput ??
          '',
      extraTools:
          records != null && memory != null && analysis != null && web != null
          ? contextTools(
              records: records,
              missions: missions,
              memory: memory,
              usageRecorder: _memoryUsage,
              analysis: analysis,
              web: web,
              appUsage: usage,
              analyze: analyzeOnDemand,
              snapshot: (id) => _preparedCalls[id]?.snapshot ?? const {},
              userStatement: () =>
                  _session?.transcript
                      .whereType<UserMessage>()
                      .lastOrNull
                      ?.text ??
                  _lastUserInput ??
                  '',
              userMessageId: () =>
                  _session?.transcript.whereType<UserMessage>().lastOrNull?.id,
            )
          : const [],
      clock: _clock,
      resolvePlanningScope: () => _planningScope,
      onGoalOutlineCreated: (goalId) {
        _planningScope = AssistantPlanningScope.forGoal(
          goalId: goalId,
          mode: AssistantPlanningMode.initial,
          now: _clock(),
          timeZone: planningTimeZone,
        );
        if (!_closed) _notifyListeners();
      },
    );
  }

  final AssistantConversationStore _sessionStore;
  final AssistantSettingsStore _settingsStore;
  final MissionService _missions;
  final GoalService _goals;
  final MemoryContextAssembler? _memoryAssembler;
  final MemoryUsageRecorder? _memoryUsage;
  final AnalysisStore? _analysis;
  final UnifiedReader _unifiedReader;
  final ProactiveInboxStore? _proactiveInboxStore;
  final ProactiveDeliveryPolicy? _proactivePolicy;

  /// 主动提醒投递策略；未装配时为 null，调用方自行降级。
  ProactiveDeliveryPolicy? get proactivePolicy => _proactivePolicy;
  List<Map<String, Object?>> _lastMemoryInjection = const [];
  List<Map<String, Object?>> get lastMemoryInjection => _lastMemoryInjection;
  String? _memoryWarning;
  String? get memoryWarning => _memoryWarning;
  final AgentConfiguration? _baseConfiguration;
  final Map<String, AgentModel> _modelOverrides;
  final DateTime Function() _clock;
  late final AssistantTools _tools;

  AgentRuntime? _runtime;
  AgentSession? _session;
  StreamSubscription<void>? _changes;
  StreamSubscription<AgentEvent>? _events;
  final _preparedCalls = <String, PreparedToolCall>{};
  final _pending = <String, _PendingAuthorization>{};
  final _operations = <String, AssistantOperation>{};
  final _proactiveInboxListenable =
      ValueNotifier<List<ProactiveInboxItem>>(const []);
  // ignore: cancel_subscriptions
  StreamSubscription<void>? _proactiveInboxChanges;
  bool _proactiveInboxSubscribed = false;

  ValueListenable<List<ProactiveInboxItem>> get proactiveInboxListenable =>
      _proactiveInboxListenable;
  List<ProactiveInboxItem> get proactiveInboxItems =>
      _proactiveInboxListenable.value;

  AssistantSettings _settings = AssistantSettings(
    catalog: ProviderCatalog.defaults(),
  );
  List<AssistantConversationSummary> _conversations = const [];
  List<AgentMessage> _transcript = const [];
  SessionActivity _activity = _idleActivity;
  List<ScheduledMission>? _localSchedule;
  String? _localScheduleDate;
  AssistantReference? _reference;
  String? _folderName;

  /// 当前规划会话或空白草稿所属的自定义目录。
  String? get currentFolderName => _folderName;
  String? _unavailableReference;
  String? get unavailableReference => _unavailableReference;
  String? _errorMessage;
  String? _lastUserInput;
  String? _pendingProactiveDraft;
  static const _idleActivity = SessionActivity(
    isRunning: false,
    text: '',
    thinking: '',
    attempt: 0,
  );

  /// 模型逐 token 推送的正文/思考只更新这里；正在生成的区域单独订阅，
  /// 页面其余部分只在结构变化时重建，避免整页按帧重建。
  final liveActivity = ValueNotifier<SessionActivity>(_idleActivity);
  final _unsentDrafts = <String, List<AssistantUnsentDraft>>{};
  List<AssistantUnsentDraft> get unsentDrafts =>
      List.unmodifiable(_unsentDrafts[draftKey] ?? const []);
  void retainUnsentDraft(String key, AssistantUnsentDraft draft) {
    if (!_acceptsDraft(key)) return;
    (_unsentDrafts[key] ??= []).add(draft);
    _notifyListeners();
  }

  AssistantUnsentDraft? takeUnsentDraft() {
    final drafts = _unsentDrafts[draftKey];
    if (drafts == null || drafts.isEmpty) return null;
    final draft = drafts.removeAt(0);
    if (drafts.isEmpty) _unsentDrafts.remove(draftKey);
    _notifyListeners();
    return draft;
  }

  /// 各窗口观察同一份草稿，合并同一调用内的文字和附件更新。
  final draftChanges = ValueNotifier<int>(0);
  bool _draftNotificationPending = false;

  void _notifyDraftChanged() {
    if (_draftNotificationPending || _closed) return;
    _draftNotificationPending = true;
    scheduleMicrotask(() {
      _draftNotificationPending = false;
      if (!_closed) draftChanges.value++;
    });
  }

  final _drafts = <String?, String>{};
  final _attachmentDrafts = <String?, List<AssistantAttachment>>{};
  List<AssistantAttachment> attachmentsFor(String? id) =>
      List.unmodifiable(_attachmentDrafts[id ?? draftKey] ?? const []);
  void saveAttachments(String? id, List<AssistantAttachment> attachments) {
    final key = id ?? draftKey;
    if (attachments.isEmpty) {
      if (_attachmentDrafts.remove(key) != null) _notifyDraftChanged();
    } else if (_acceptsDraft(key) &&
        !listEquals(_attachmentDrafts[key], attachments)) {
      _attachmentDrafts[key] = List.of(attachments);
      _notifyDraftChanged();
    }
  }

  /// 系统截图经校验后加入当前草稿，通知已经打开的聊天页刷新。
  void addCapturedAttachment(AssistantAttachment attachment, {String? target}) {
    final key = target ?? draftKey;
    if (!_acceptsDraft(key)) throw StateError('原会话已删除');
    final files = attachmentsFor(key);
    if (files.length >= AssistantAttachment.maxCount ||
        files.fold<int>(
              attachment.bytes.length,
              (sum, file) => sum + file.bytes.length,
            ) >
            AssistantAttachment.maxTotalBytes) {
      throw const FormatException('当前草稿附件已达上限，请先移除部分附件');
    }
    saveAttachments(key, [...files, attachment]);
    _notifyListeners();
  }

  /// 未发送的全局/对象聊天按草稿身份隔离，不需要先建立数据库会话。
  String get draftKey {
    final ref = _reference;
    final id = currentSessionId;
    if (id != null) return id;
    if (_folderName != null) {
      return 'draft:folder:${jsonEncode([_folderName, ref?.type.name, ref?.id])}';
    }
    return ref == null ? 'draft:global' : 'draft:${ref.type.name}:${ref.id}';
  }

  String get draft => draftFor(draftKey);
  String draftFor(String? id) => _drafts[id ?? draftKey] ?? '';

  /// 已删除会话不能再通过旧页面的延迟保存复活草稿；当前空白草稿和现存会话仍保留。
  bool _acceptsDraft(String key) =>
      key == draftKey ||
      key.startsWith('draft:') ||
      _conversations.any((conversation) => conversation.id == key);

  void saveDraft(String? id, String text) {
    final key = id ?? draftKey;
    if (_acceptsDraft(key) && (_drafts[key] ?? '') != text) {
      if (text.isEmpty) {
        _drafts.remove(key);
      } else {
        _drafts[key] = text;
      }
      _notifyDraftChanged();
    }
  }

  set draft(String value) {
    saveDraft(null, value);
  }

  Future<void>? _initializeFuture;
  bool _initialized = false;
  bool _initializing = false;
  bool _localLoading = false;
  bool _closed = false;
  bool _disposed = false;
  bool _sending = false;
  bool _confirmExternalWrites = false;
  bool _changingConversation = false;
  bool _sendCancelled = false;
  final Duration resumeGrace;
  final Duration analysisTimeout; // 单次分析包含图片读取的总等待上限。
  final Duration connectionTestTimeout; // 设置页连接检查的总等待上限。
  bool _backgrounded = false;
  bool _connectionInterrupted = false;
  Timer? _resumeWatchdog;

  String get _progressFingerprint =>
      '${_transcript.length}:${_transcript.lastOrNull?.id}:${_activity.requestSerial}:${_activity.modelRequestRunning}:${_activity.attempt}:${_activity.toolName}:${_activity.text}:${_activity.thinking}';

  /// 切后台不取消请求；回前台后若模型连接持续无进展，结束旧等待并开放继续入口。
  void setForeground(bool foreground) {
    if (_closed) return;
    if (!foreground) {
      _resumeWatchdog?.cancel();
      _backgrounded = true;
      return;
    }
    final returning = _backgrounded;
    _backgrounded = false;
    _refreshSnapshot();
    if (!returning || !isRunning) return;
    _watchResumedConnection();
  }

  void _watchResumedConnection() {
    _resumeWatchdog?.cancel();
    final progress = _progressFingerprint;
    _resumeWatchdog = Timer(resumeGrace, () {
      if (_closed || _backgrounded || !isRunning) return;
      if (_pending.isNotEmpty ||
          _activity.toolName != null ||
          _progressFingerprint != progress) {
        // 恢复期间有输出或正在执行工具时继续观察，不能只检查一次后永久失去恢复入口。
        _watchResumedConnection();
        return;
      }
      _connectionInterrupted = true;
      stop();
      _setError('连接已中断，正在结束旧请求；随后可继续本轮');
    });
  }

  bool get canContinueInterrupted =>
      !isBusy &&
      isProfileSelectable(modelProfileId) &&
      !needsOutcomeResolution &&
      const [
        AgentStopReason.cancelled,
        AgentStopReason.interrupted,
        AgentStopReason.failed,
      ].contains(_session?.lastStopReason);

  Future<void> continueInterrupted() async {
    if (!canContinueInterrupted) return;
    _resumeWatchdog?.cancel();
    _sending = true;
    _sendCancelled = false;
    _connectionInterrupted = false;
    _errorMessage = null;
    _notifyListeners();
    try {
      final session = _requireSession();
      await _sessions._removeStaleRecentContext(session);
      if (_sendCancelled) return;
      // 中断后可能从另一入口恢复，未核实写操作重新确认。
      _confirmExternalWrites = true;
      if (_sendCancelled) return;
      final result = await session.resume();
      _errorMessage = _connectionInterrupted
          ? '连接中断已恢复，可以继续本轮或发送新消息'
          : result.failure?.message;
      await _refreshConversations();
    } catch (error) {
      _setError(userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'));
    } finally {
      _sending = false;
      _refreshSnapshot();
    }
  }

  bool _configuring = false;
  Completer<void>? _configurationDone;
  Future<void>? _closing;

  bool get initialized => _initialized;
  bool get initializing => _initializing;
  bool get isRunning => _sending || (_session?.isRunning ?? false);
  bool get configuring => _configuring;
  bool get isBusy =>
      isRunning || _configuring || _compacting || _changingConversation;
  String? _contextEstimateKey;
  int _contextEstimate = 0;
  int get contextWindowTokens =>
      (_session?.modelProfile ?? _configuration.profile(modelProfileId))
          .contextWindowTokens;
  int get reservedOutputTokens =>
      _session?.outputTokens ??
      _configuration.profile(modelProfileId).maxOutputTokens;
  int get contextInputLimit =>
      contextWindowTokens -
      reservedOutputTokens -
      _configuration.context.headroomTokens;
  int get estimatedContextTokens {
    final session = _session;
    final profile =
        session?.modelProfile ?? _configuration.profile(modelProfileId);
    final rawMessages = session?.contextMessages ?? const <AgentMessage>[];
    // 工具正在运行时还没有结果，不能把半组调用交给严格的请求编码器。
    // 完整前缀使用同一估算器；未结束组仅按已收到的内容估算，不添加虚构结果。
    var completeLength = 0;
    final pending = <String>{};
    for (var i = 0; i < rawMessages.length; i++) {
      final message = rawMessages[i];
      if (message is AssistantMessage) {
        pending.addAll(message.toolCalls.map((c) => c.id));
      }
      if (message is ToolResultMessage) pending.remove(message.toolCallId);
      if (pending.isEmpty) completeLength = i + 1;
    }
    final messages = rawMessages.take(completeLength).toList();
    var pendingEstimate = 0.0;
    for (final message in rawMessages.skip(completeLength)) {
      final text =
          message.text +
          (message is AssistantMessage
              ? message.toolCalls.map((c) => jsonEncode(c.input)).join()
              : '');
      for (final rune in text.runes) {
        pendingEstimate += rune < 128 ? .4 : .8;
      }
    }
    final prompt = session?.systemPrompt ?? _effectiveSystemPrompt;
    final key =
        '${session?.id}:${profile.id}:${profile.model}:${profile.contextWindowTokens}:${profile.maxOutputTokens}:${session?.outputTokens}:${profile.reasoningEffort.name}:${profile.supportsImages}:${prompt.hashCode}:${rawMessages.length}:${rawMessages.firstOrNull?.id}:${rawMessages.lastOrNull?.id}';
    if (_contextEstimateKey != key) {
      _contextEstimate = const ApproximateTokenEstimator().estimate(
        profile,
        ModelRequest(
          systemPrompt: prompt,
          messages: messages,
          tools: _tools.tools.map((tool) => tool.definition).toList(),
          maxOutputTokens: session?.outputTokens ?? profile.maxOutputTokens,
        ),
      );
      _contextEstimateKey = key;
    }
    return _contextEstimate + pendingEstimate.ceil();
  }

  bool _compacting = false;
  bool get compacting => _compacting;
  Future<ContextCompaction?> compactConversation() async {
    if (isBusy || _compacting || initializing) throw StateError('请等当前操作完成');
    if (!hasCredential) throw StateError('请先配置模型');
    final session = _session;
    if (session == null || session.transcript.isEmpty) return null;
    if (session.needsOutcomeResolution) throw StateError('请先核对未确认的操作结果');
    _compacting = true;
    _notifyListeners();
    try {
      await _sessions._refreshMemoryContext(session);
      await _sessions._removeStaleRecentContext(session);
      return await session.compact();
    } finally {
      _compacting = false;
      _contextEstimateKey = null;
      if (!_closed) _refreshSnapshot();
    }
  }

  bool get hasCredential => profileHasCredential(modelProfileId);
  bool profileHasCredential(String id) => _settings.profileHasCredential(id);
  bool providerHasCredential(String providerId) {
    final provider = _settings.catalog.providers
        .where((item) => item.providerId == providerId)
        .firstOrNull;
    if (provider == null) return false;
    if (!provider.requiresCredential) return true;
    return _settings.configuredCredentials.contains(provider.credentialRef);
  }

  ProviderCatalog get providerCatalog => _settings.catalog;

  Map<String, AgentModel> _overridesFor(AgentConfiguration configuration) => {
    for (final profile in configuration.profiles)
      profile.id: ?_modelOverrides[profile.id],
  };
  bool get recentConversationSummaries => _settings.recentConversationSummaries;
  Future<void> setRecentConversationSummaries(bool enabled) =>
      _config.setRecentConversationSummaries(enabled);
  List<ProviderConfig> get providers => _settings.catalog.providers;
  List<ProviderModel> get providerModels => _settings.catalog.models;
  String? get defaultProfileId => _settings.defaultProfileId;
  String? get catalogWarning => _settings.catalogWarning;
  ProviderModel? modelForProfile(String profileId) =>
      _settings.catalog.modelOfProfile(profileId);
  ProviderConfig? providerForProfile(String profileId) =>
      _settings.catalog.providerForProfile(profileId);

  /// 开发模式按服务临时解析凭据；Key 不进入目录、日志或开发会话。
  Future<String?> resolveProviderCredential(ProviderConfig provider) async {
    if (!provider.requiresCredential) return null;
    final value = await _settingsStore.resolveCredential(
      provider.credentialRef,
    );
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  bool isProfileSelectable(String? profileId) =>
      _settings.catalog.isSelectable(profileId);

  /// 当前模型提供的思考档位；模型不存在或未声明时为空列表。
  List<ReasoningEffort> get reasoningEfforts =>
      reasoningEffortsFor(modelProfileId);

  /// 指定模型提供的思考档位；开发模式用它渲染自己的档位选择。
  List<ReasoningEffort> reasoningEffortsFor(String profileId) =>
      modelForProfile(profileId)?.offeredEfforts ?? const [];

  /// 模型实际生效的思考档位：已保存的偏好优先，但必须是该模型提供的档位。
  ReasoningEffort reasoningEffortFor(String profileId) {
    final saved = _settings.reasoningEfforts[profileId];
    final offered = modelForProfile(profileId)?.offeredEfforts;
    if (saved != null && (offered?.contains(saved) ?? true)) return saved;
    // 目录里已经没有这个模型时（会话仍引用它）不再查配置，避免抛错。
    final profile = _configuration.profiles
        .where((item) => item.id == profileId)
        .firstOrNull;
    return profile?.reasoningEffort ?? saved ?? ReasoningEffort.off;
  }

  ReasoningEffort get reasoningEffort =>
      _session?.reasoningEffort ?? reasoningEffortFor(modelProfileId);
  AssistantPermissionMode get permissionMode => _settings.permissionMode;
  AssistantSpeechSettings get speechSettings => _settings.speech;
  AssistantPersona get persona => _settings.persona;
  String get _effectiveSystemPrompt => buildAssistantSystemPrompt(persona);
  bool get hasTranscriptionCredential => _settings.hasTranscriptionCredential;
  bool get supportsImages {
    for (final profile in _configuration.profiles) {
      if (profile.id == modelProfileId) return profile.supportsImages;
    }
    // 旧会话或已删除的配置不应让能力查询抛错；按不支持图片处理。
    return false;
  }

  String get modelProfileId =>
      _session?.modelProfileId ??
      _settings.defaultProfileId ??
      ProviderCatalog.unconfiguredProfileId;
  String get modelDisplayName =>
      modelForProfile(modelProfileId)?.label ??
      _session?.modelProfile.model ??
      '未选择模型';
  String get sessionTitle =>
      _session?.title ??
      (_reference == null
          ? '新会话'
          : '${_reference!.label} · ${_reference!.title}');
  String? get currentSessionId => _session?.id;
  AssistantReference? get reference => _reference;
  String? get errorMessage => _errorMessage;
  String? get lastUserInput => _lastUserInput;
  bool get localLoading => _localLoading;
  String? get localScheduleDate => _localScheduleDate;
  List<ScheduledMission>? get localSchedule => _localSchedule;
  List<AssistantConversationSummary> get conversations =>
      List.unmodifiable(_conversations);
  List<AgentMessage> get transcript => _transcript;
  SessionActivity get activity => _activity;
  List<InterruptedModelAttempt> get interruptedAttempts =>
      _session?.interruptedAttempts ?? const [];
  SessionUsage get sessionUsage =>
      _session?.sessionUsage ?? const SessionUsage();
  List<AssistantOperation> get operations =>
      List.unmodifiable(_operations.values);
  bool get needsOutcomeResolution => _session?.needsOutcomeResolution ?? false;

  AgentConfiguration get _configuration => _config._configuration;

  Future<void> initialize() async {
    await _config.initialize();
    if (_proactiveInboxSubscribed || _closed || _proactiveInboxStore == null) {
      return;
    }
    _proactiveInboxSubscribed = true;
    _proactiveInboxChanges = _proactiveInboxStore.changes.listen(
      (_) => unawaited(_refreshProactiveInbox()),
    );
    await _refreshProactiveInbox();
  }

  Future<void> openMissionReference(String missionId) {
    _planningScope = null;
    return _sessions.openMissionReference(missionId);
  }

  Future<void> openGoalReference(String goalId) {
    _planningScope = null;
    return _sessions.openGoalReference(goalId);
  }

  Future<void> openNodeReference(String nodeId) {
    _planningScope = null;
    return _sessions.openNodeReference(nodeId);
  }

  /// 目标规划入口：打开真实目标/节点引用后设置 7–14 天窗口；打开失败不残留范围。
  Future<void> beginGoalPlanning(
    String goalId, {
    AssistantPlanningMode mode = AssistantPlanningMode.rolling,
    String? nodeId,
    String? windowStartDate,
    int? windowDays,
  }) async {
    _planningScope = null;
    final goal = await _goals.findById(goalId);
    if (goal == null) throw StateError('目标不存在或已删除');
    await _sessions.openGoalReference(goalId);
    final days =
        windowDays ?? (mode == AssistantPlanningMode.adaptive ? 14 : 7);
    if (mode == AssistantPlanningMode.rolling) {
      final start = windowStartDate ?? await _nextPlanStart(goalId);
      _planningScope = AssistantPlanningScope.forWindow(
        goalId: goalId,
        nodeId: nodeId,
        mode: mode,
        startDate: start,
        timeZone: planningTimeZone,
        days: days,
      );
    } else if (windowStartDate != null) {
      _planningScope = AssistantPlanningScope.forWindow(
        goalId: goalId,
        nodeId: nodeId,
        mode: mode,
        startDate: windowStartDate,
        timeZone: planningTimeZone,
        days: days,
      );
    } else {
      _planningScope = AssistantPlanningScope.forGoal(
        goalId: goalId,
        nodeId: nodeId,
        mode: mode,
        now: _clock(),
        timeZone: planningTimeZone,
        days: days,
      );
    }
    if (!_closed) _notifyListeners();
  }

  /// 读取目标现存未取消任务的最大排期，起点为该日期 +1 天；无任务或早于今天时取今天。
  Future<String> _nextPlanStart(String goalId) async {
    final today = AssistantPlanningScope.forGoal(
      goalId: goalId,
      mode: AssistantPlanningMode.initial,
      now: _clock(),
      timeZone: planningTimeZone,
    ).windowStartDate;
    final missions = await _missions.findForGoal(goalId);
    String? maxDate;
    for (final detail in missions) {
      if (detail.mission.cancelledAt != null) continue;
      final date = detail.schedule.scheduledDate;
      if (maxDate == null || date.compareTo(maxDate) > 0) maxDate = date;
    }
    if (maxDate == null) return today;
    final next = AssistantPlanningScope.addDays(
      maxDate,
      1,
      planningTimeZone,
    );
    return next.compareTo(today) < 0 ? today : next;
  }

  /// 读取持久化主动待办：只暴露 ready/seen/failed，按创建时间升序。
  Future<void> _refreshProactiveInbox() async {
    final store = _proactiveInboxStore;
    if (store == null || _closed || _disposed) return;
    try {
      final items = await store.list(
        statuses: {
          ProactiveInboxStatus.ready,
          ProactiveInboxStatus.seen,
          ProactiveInboxStatus.failed,
        },
      );
      if (_closed || _disposed) return;
      _proactiveInboxListenable.value = List.unmodifiable(items);
    } catch (error) {
      debugPrint('主动待办读取失败：$error');
    }
  }

  int _nowMs() => _clock().millisecondsSinceEpoch;

  bool _isAutoAppliedReceipt(String? raw) {
    if (raw == null || raw.trim().isEmpty) return false;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map && decoded['autoApplied'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<AssistantReference?> _proactiveReference(
    ProactiveInboxItem item,
  ) async {
    final hasDraft = item.draftPlanJson?.trim().isNotEmpty ?? false;
    final useGoal =
        item.goalId != null &&
        item.goalId!.trim().isNotEmpty &&
        (item.kind == ProactiveInboxKind.plan ||
            (item.kind == ProactiveInboxKind.recover && hasDraft));
    if (useGoal) {
      final goalId = item.goalId!.trim();
      final goal = await _goals.findById(goalId);
      if (goal == null) return null;
      return AssistantReference(
        type: AssistantReferenceType.goal,
        id: goalId,
        title: goal.title,
      );
    }
    final detail = await _missions.findDetail(missionId: item.missionId);
    if (detail == null) return null;
    return AssistantReference(
      type: AssistantReferenceType.mission,
      id: detail.mission.id,
      title: detail.mission.title,
      goalId: detail.mission.goalId,
      nodeId: detail.mission.goalNodeId,
      path: detail.ownershipInfo?.label,
    );
  }

  Future<void> _openProactiveReference(
    AssistantReference reference,
    ProactiveInboxItem item,
  ) {
    if (reference.type == AssistantReferenceType.goal) {
      return beginGoalPlanning(
        reference.id,
        mode: AssistantPlanningMode.adaptive,
      );
    }
    return openMissionReference(reference.id);
  }

  Future<void> _expireProactive(ProactiveInboxItem item) async {
    final store = _proactiveInboxStore;
    if (store == null) return;
    try {
      if (item.kind == ProactiveInboxKind.plan && item.goalId != null) {
        await store.expireForGoal(item.goalId!, now: _nowMs());
      } else {
        await store.expireForMission(item.missionId, now: _nowMs());
      }
    } catch (error) {
      debugPrint('主动待办过期失败：$error');
    }
  }

  /// 打开主动待办：写回问句、导航引用会话，并按类型消费或还原草案。
  Future<ProactiveOpenResult> openProactiveInbox(
    String id, {
    String? quickReply,
  }) async {
    final store = _proactiveInboxStore;
    if (store == null) {
      return const ProactiveOpenResult(ProactiveOpenStatus.missing);
    }
    await initialize();
    final item = await store.findById(id);
    if (item == null) {
      return const ProactiveOpenResult(ProactiveOpenStatus.missing);
    }
    if (isRunning || needsOutcomeResolution) {
      return const ProactiveOpenResult(
        ProactiveOpenStatus.blocked,
        message: '请先结束当前轮次，再查看主动建议',
      );
    }
    final isAutoReceipt = _isAutoAppliedReceipt(item.draftPlanJson);
    if (quickReply != null &&
        quickReply.trim() == '撤销本次调整' &&
        isAutoReceipt) {
      final undoMsg = await undoProactiveAutoApply(id);
      final ref = await _proactiveReference(item);
      if (ref != null) {
        try {
          await _openProactiveReference(ref, item);
        } catch (error) {
          debugPrint('主动待办引用已失效：$error');
        }
      }
      return ProactiveOpenResult(ProactiveOpenStatus.opened, message: undoMsg);
    }
    final reference = await _proactiveReference(item);
    if (item.isTerminal) {
      if (reference != null) {
        try {
          await _openProactiveReference(reference, item);
        } catch (error) {
          debugPrint('主动待办引用已失效：$error');
        }
      }
      return const ProactiveOpenResult(ProactiveOpenStatus.opened);
    }
    if (reference == null) {
      await _expireProactive(item);
      return const ProactiveOpenResult(
        ProactiveOpenStatus.degraded,
        message: '关联任务或目标已删除',
      );
    }
    try {
      final sessionId = await _sessions.ensureReferenceConversation(reference);
      final question = item.question?.trim() ?? '';
      if ((item.status == ProactiveInboxStatus.pending ||
              item.status == ProactiveInboxStatus.ready) &&
          question.isNotEmpty) {
        await _sessions.appendAssistantNoticeToSession(
          sessionId,
          AssistantMessage(
            content: [TextBlock(text: question)],
            provider: 'mission_book',
            model: 'proactive',
          ),
        );
        await store.markSeen(id, now: _nowMs());
      }
    } catch (error) {
      debugPrint('主动待办打开失败：$error');
      return ProactiveOpenResult(
        ProactiveOpenStatus.degraded,
        message: userErrorMessage(error, fallback: '无法打开引用会话'),
      );
    }
    try {
      await _openProactiveReference(reference, item);
    } catch (error) {
      await _expireProactive(item);
      debugPrint('主动待办导航失败：$error');
      return const ProactiveOpenResult(
        ProactiveOpenStatus.degraded,
        message: '关联任务或目标已删除',
      );
    }
    if (quickReply != null) {
      if (draft.trim().isNotEmpty) {
        return const ProactiveOpenResult(
          ProactiveOpenStatus.blocked,
          message: '请先清空当前草稿，再发送快捷回复',
        );
      }
      final reply = quickReply.trim();
      if (reply.isEmpty) {
        return const ProactiveOpenResult(
          ProactiveOpenStatus.degraded,
          message: '快捷回复为空',
        );
      }
      final rawDraft = item.draftPlanJson?.trim() ?? '';
      if (rawDraft.isNotEmpty && !isAutoReceipt) {
        _pendingProactiveDraft =
            '上一轮后台生成的主动排期草案（仅供参考，须以最新事实和用户本次回复为准）：$rawDraft';
      }
      try {
        final result = await sendMessage(UserMessage(text: reply));
        if (result == null) {
          return ProactiveOpenResult(
            ProactiveOpenStatus.degraded,
            message: errorMessage ?? '快捷回复未发送',
          );
        }
      } catch (error) {
        return ProactiveOpenResult(
          ProactiveOpenStatus.degraded,
          message: userErrorMessage(error, fallback: '快捷回复未发送'),
        );
      } finally {
        _pendingProactiveDraft = null;
      }
      await store.consume(id, now: _nowMs());
      await _refreshProactiveInbox();
      return const ProactiveOpenResult(ProactiveOpenStatus.opened);
    }
    if ((item.kind == ProactiveInboxKind.plan ||
            item.kind == ProactiveInboxKind.recover) &&
        (item.draftPlanJson?.trim().isNotEmpty ?? false) &&
        !isAutoReceipt) {
      final failure = await _restoreProactivePlan(item);
      if (failure != null) {
        debugPrint('主动计划还原失败：$failure');
        return const ProactiveOpenResult(
          ProactiveOpenStatus.degraded,
          message: '日程/任务已更新，原草案已失效，可按最新事实重新规划',
        );
      }
      await store.consume(id, now: _nowMs());
      await _refreshProactiveInbox();
      return const ProactiveOpenResult(ProactiveOpenStatus.opened);
    }
    await store.consume(id, now: _nowMs());
    await _refreshProactiveInbox();
    return const ProactiveOpenResult(ProactiveOpenStatus.opened);
  }

  Future<void> dismissProactiveInbox(String id) async {
    final store = _proactiveInboxStore;
    if (store == null) return;
    try {
      await store.dismiss(id, now: _nowMs());
    } on ProactiveInboxInvalidTransition {
      // 已消费/已过期条目不再接受忽略，保持现状。
    } on StateError {
      // 条目已被清理。
    }
    await _refreshProactiveInbox();
  }

  Future<void> retryProactiveInbox(String id) async {
    final store = _proactiveInboxStore;
    if (store == null) return;
    try {
      await store.retryFailed(id, now: _nowMs());
    } on ProactiveInboxInvalidTransition {
      // 非失败条目不能重试。
    } on StateError {
      // 条目已被清理。
    }
    await _refreshProactiveInbox();
  }

  Future<PreparedToolCall> _prepareProactiveDraft(
    ProactiveInboxItem item, {
    String? rawDraftJson,
    String? sessionId,
  }) async {
    final goalId = item.goalId?.trim() ?? '';
    if (goalId.isEmpty) throw StateError('目标已删除，无法还原草案');
    final raw = (rawDraftJson ?? item.draftPlanJson)?.trim() ?? '';
    if (raw.isEmpty) throw StateError('草案内容为空');
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      throw StateError('草案格式无效');
    }
    if (decoded is! Map) throw StateError('草案格式无效');
    final start = _today();
    final end = AssistantPlanningScope.addDays(start, 13, planningTimeZone);
    final review = await _unifiedReader.planningReview(
      goalId: goalId,
      windowStartDate: start,
      windowEndDate: end,
      limit: 20,
    );
    final window = review['window'] is Map
        ? Map<String, Object?>.from(review['window'] as Map)
        : const <String, Object?>{};
    final winStart = window['startDate'] as String?;
    final winEnd = window['endDate'] as String?;
    final timeZone = window['timeZone'] as String?;
    if (winStart == null || winEnd == null || timeZone == null) {
      throw StateError('无法读取规划窗口');
    }
    final recentEnded = review['recentEnded'] is Map
        ? (review['recentEnded'] as Map)['items']
        : null;
    final reviewIds = <String>[];
    final versions = <String, int>{};
    if (recentEnded is List) {
      for (final entry in recentEnded) {
        if (entry is! Map) continue;
        final missionId = entry['missionId'];
        if (missionId is! String || missionId.isEmpty) continue;
        reviewIds.add(missionId);
        final analysis = entry['analysis'];
        final version = analysis is Map ? analysis['source_version'] : null;
        if (entry['basisUsable'] == true && version is int) {
          versions[missionId] = version;
        }
      }
    }
    final input = Map<String, Object?>.from(decoded)
      ..remove('intent')
      ..remove('executionBasis')
      ..remove('basis');
    input['intent'] = 'PLAN';
    input['basis'] = {
      'goalId': goalId,
      'reviewMissionIds': reviewIds,
      'analysisVersions': versions,
    };
    final scope = AssistantPlanningScope(
      goalId: goalId,
      mode: AssistantPlanningMode.adaptive,
      windowStartDate: winStart,
      windowEndDate: winEnd,
      timeZone: timeZone,
    );
    return _tools.prepare(
      'planMissions',
      input,
      sessionId: sessionId,
      planningScope: scope,
    );
  }

  /// 用真实事实重新 prepare 草案并生成可编辑确认卡；不直接执行。
  Future<String?> _restoreProactivePlan(ProactiveInboxItem item) async {
    final sessionId = currentSessionId;
    if (sessionId == null) return '会话尚未打开，无法还原草案';
    try {
      final prepared = await _prepareProactiveDraft(item, sessionId: sessionId);
      final callId = 'proactive-${const Uuid().v4()}';
      final operation = AssistantOperation(
        callId: callId,
        toolName: 'planMissions',
        input: prepared.input,
        isWrite: true,
      );
      await _sessions.appendAssistantNoticeToSession(
        sessionId,
        AssistantMessage(
          content: [
            ToolCallBlock(
              id: callId,
              name: 'planMissions',
              input: prepared.input,
            ),
          ],
          provider: 'mission_book',
          model: 'proactive',
        ),
      );
      _operationCoordinator.registerProactivePlan(prepared, operation);
      _refreshOperations();
      return null;
    } on ToolRejected catch (error) {
      return error.message;
    } on ArgumentError catch (error) {
      return '${error.message ?? '草案参数无效'}';
    } on StateError catch (error) {
      return error.message;
    }
  }

  /// 在悬浮球/通知/卡片原地一键应用待确认排期草案，无需切入聊天页。
  Future<ProactiveOpenResult> applyProactivePlanInPlace(String inboxId) async {
    final store = _proactiveInboxStore;
    if (store == null) {
      return const ProactiveOpenResult(ProactiveOpenStatus.missing);
    }
    await initialize();
    final item = await store.findById(inboxId);
    if (item == null) {
      return const ProactiveOpenResult(ProactiveOpenStatus.missing);
    }
    if (item.isTerminal) {
      return const ProactiveOpenResult(ProactiveOpenStatus.opened);
    }
    if (isRunning || needsOutcomeResolution) {
      return const ProactiveOpenResult(
        ProactiveOpenStatus.blocked,
        message: '请先结束当前轮次，再应用排期',
      );
    }
    if (_isAutoAppliedReceipt(item.draftPlanJson)) {
      await store.consume(inboxId, now: _nowMs());
      await _refreshProactiveInbox();
      return const ProactiveOpenResult(
        ProactiveOpenStatus.opened,
        message: '该排期已自动应用',
      );
    }
    final reference = await _proactiveReference(item);
    if (reference == null) {
      await _expireProactive(item);
      return const ProactiveOpenResult(
        ProactiveOpenStatus.degraded,
        message: '关联任务或目标已删除',
      );
    }
    final callId = 'proactive-apply-${const Uuid().v4()}';
    try {
      final sessionId = await _sessions.ensureReferenceConversation(reference);
      final prepared = await _prepareProactiveDraft(item, sessionId: sessionId);
      final conflicts =
          prepared.snapshot['planConflicts'] as List<ScheduleConflict>? ??
          const [];
      if (conflicts.isNotEmpty) {
        return const ProactiveOpenResult(
          ProactiveOpenStatus.degraded,
          message: '存在时间冲突，请打开助手确认并调整',
        );
      }
      _preparedCalls[callId] = prepared;
      final output = await _tools.applyPreparedPlan(
        callId,
        prepared.input,
        sessionId: sessionId,
      );
      if (output.isError) {
        return ProactiveOpenResult(
          ProactiveOpenStatus.degraded,
          message: output.text,
        );
      }
      final decodedOutput = jsonDecode(output.text);
      if (decodedOutput is Map && decodedOutput['status'] == 'blocked') {
        return const ProactiveOpenResult(
          ProactiveOpenStatus.degraded,
          message: '存在时间冲突，请打开助手确认并调整',
        );
      }
      final summaryText = (item.question?.trim().isNotEmpty ?? false)
          ? '${item.question!.trim()}\n（已一键应用新排期）'
          : '已应用主动排期调整。';
      await _sessions.appendProactiveExecutionToSession(
        sessionId,
        AssistantMessage(
          content: [
            TextBlock(text: summaryText),
            ToolCallBlock(
              id: callId,
              name: 'planMissions',
              input: prepared.input,
            ),
          ],
          provider: 'mission_book',
          model: 'proactive',
        ),
        ToolResultMessage(
          toolCallId: callId,
          toolName: 'planMissions',
          text: output.text,
          isError: false,
        ),
      );
      await store.consume(inboxId, now: _nowMs());
      await _refreshProactiveInbox();
      return const ProactiveOpenResult(
        ProactiveOpenStatus.opened,
        message: '已应用新排期',
      );
    } on ToolRejected catch (error) {
      return ProactiveOpenResult(
        ProactiveOpenStatus.degraded,
        message: error.message,
      );
    } on ArgumentError catch (error) {
      return ProactiveOpenResult(
        ProactiveOpenStatus.degraded,
        message: '${error.message ?? '草案参数无效'}',
      );
    } on StateError catch (error) {
      return ProactiveOpenResult(
        ProactiveOpenStatus.degraded,
        message: error.message,
      );
    } finally {
      _preparedCalls.remove(callId);
    }
  }

  /// 完全权限模式下对高置信度、零冲突的草案自动落库，并返回可撤销回执。
  Future<Map<String, Object?>?> tryAutoApplyProactivePlan(
    ProactiveInboxItem item,
    String draftPlanJson,
  ) async {
    await initialize();
    if (permissionMode != AssistantPermissionMode.full) return null;
    final goalId = item.goalId?.trim() ?? '';
    if (goalId.isEmpty) return null;
    final goal = await _goals.findById(goalId);
    if (goal == null) return null;
    final callId = 'proactive-auto-${const Uuid().v4()}';
    try {
      final reference = AssistantReference(
        type: AssistantReferenceType.goal,
        id: goalId,
        title: goal.title,
      );
      final sessionId = await _sessions.ensureReferenceConversation(reference);
      final prepared = await _prepareProactiveDraft(
        item,
        rawDraftJson: draftPlanJson,
        sessionId: sessionId,
      );
      final conflicts =
          prepared.snapshot['planConflicts'] as List<ScheduleConflict>? ??
          const [];
      if (conflicts.isNotEmpty) return null;
      final originals =
          prepared.snapshot['planOriginals'] as Map<String, MissionDetail>? ??
          const {};
      final rows = AssistantScheduleService.rows(prepared.input);
      final editedBefore = <Map<String, Object?>>[];
      final skippedBefore = <Map<String, Object?>>[];
      for (final row in rows) {
        final itemId = row['itemId'] as String?;
        final kind = row['kind'] as String?;
        final original = itemId == null ? null : originals[itemId];
        if (original == null) continue;
        if (kind == 'RESCHEDULE' || kind == 'UPDATE') {
          editedBefore.add({
            'missionId': original.mission.id,
            'title': original.mission.title,
            'objective': original.executionPlan.objective,
            'steps': original.executionPlan.steps,
            'notes': original.executionPlan.notes,
            'scheduledDate': original.schedule.scheduledDate,
            'plannedMinutes': original.schedule.plannedDurationMinutes,
            'timePolicy': original.schedule.timePolicy.name,
            'fixedStartAt': original.schedule.fixedStartAt
                ?.toUtc()
                .toIso8601String(),
          });
        } else if (kind == 'SKIP') {
          skippedBefore.add({
            'missionId': original.mission.id,
            'title': original.mission.title,
            'objective': original.executionPlan.objective,
            'steps': original.executionPlan.steps,
            'notes': original.executionPlan.notes,
            'scheduledDate': original.schedule.scheduledDate,
            'timeZone': original.schedule.timeZone,
            'plannedMinutes': original.schedule.plannedDurationMinutes,
            'timePolicy': original.schedule.timePolicy.name,
            'fixedStartAt': original.schedule.fixedStartAt
                ?.toUtc()
                .toIso8601String(),
            'goalId': original.mission.goalId,
            'goalNodeId': original.mission.goalNodeId,
            'description': original.mission.description,
            'location': original.mission.location,
            'why': original.mission.why,
            'verificationPolicy': original.mission.verificationPolicy.name,
            'verificationCriteria': original.executionPlan.verificationCriteria,
            'evidenceDeadlineAt': original.schedule.evidenceDeadlineAt
                ?.toUtc()
                .toIso8601String(),
          });
        }
      }
      _preparedCalls[callId] = prepared;
      final output = await _tools.applyPreparedPlan(
        callId,
        prepared.input,
        sessionId: sessionId,
      );
      if (output.isError) return null;
      final decoded = jsonDecode(output.text);
      if (decoded is! Map ||
          (decoded['status'] != 'success' && decoded['ok'] != true)) {
        return null;
      }
      final createdIds = <String>[
        if (decoded['items'] is List)
          for (final entry in decoded['items'] as List)
            if (entry is Map &&
                entry['kind'] == 'CREATE' &&
                entry['missionId'] is String)
              entry['missionId'] as String,
      ];
      await _sessions.appendProactiveExecutionToSession(
        sessionId,
        AssistantMessage(
          content: [
            TextBlock(
              text: '完全权限下已自动应用排期调整（可随时撤销）。',
            ),
            ToolCallBlock(
              id: callId,
              name: 'planMissions',
              input: prepared.input,
            ),
          ],
          provider: 'mission_book',
          model: 'proactive',
        ),
        ToolResultMessage(
          toolCallId: callId,
          toolName: 'planMissions',
          text: output.text,
          isError: false,
        ),
      );
      return {
        'autoApplied': true,
        'planId': decoded['operationId'] ?? decoded['planId'],
        'createdIds': createdIds,
        'editedBefore': editedBefore,
        'skippedBefore': skippedBefore,
      };
    } catch (error) {
      debugPrint('完全权限自动应用失败，已回退确认卡：$error');
      return null;
    } finally {
      _preparedCalls.remove(callId);
    }
  }

  /// 撤销完全权限自动应用的排期变更；已开始或已结束的任务保持原样。
  Future<String> undoProactiveAutoApply(String inboxId) async {
    final store = _proactiveInboxStore;
    if (store == null) return '未找到待办存储';
    await initialize();
    final item = await store.findById(inboxId);
    if (item == null) return '未找到该条调整记录';
    final raw = item.draftPlanJson?.trim() ?? '';
    if (!_isAutoAppliedReceipt(raw)) return '该条目不支持自动撤销';
    final receipt = Map<String, Object?>.from(jsonDecode(raw) as Map);
    var partial = false;
    final createdIds = [
      if (receipt['createdIds'] is List)
        for (final id in receipt['createdIds'] as List)
          if (id is String) id,
    ];
    final deleteIds = <String>[];
    for (final id in createdIds) {
      final detail = await _missions.findDetail(missionId: id);
      if (detail == null) continue;
      if (detail.events.isEmpty && detail.mission.cancelledAt == null) {
        deleteIds.add(id);
      } else {
        partial = true;
      }
    }
    if (deleteIds.isNotEmpty) {
      final proposal = await _missions.prepareMaintenance(
        action: MissionMaintenanceAction.delete,
        ids: deleteIds,
      );
      await _missions.applyMaintenance(proposal);
    }
    if (receipt['editedBefore'] is List) {
      for (final rawEntry in receipt['editedBefore'] as List) {
        if (rawEntry is! Map) continue;
        final id = rawEntry['missionId'] as String?;
        if (id == null) continue;
        final detail = await _missions.findDetail(missionId: id);
        if (detail == null ||
            detail.events.isNotEmpty ||
            detail.mission.cancelledAt != null) {
          partial = true;
          continue;
        }
        final policyName = rawEntry['timePolicy'] as String?;
        final policy = TimePolicy.values.firstWhere(
          (v) => v.name == policyName,
          orElse: () => TimePolicy.flexible,
        );
        final fixedStr = rawEntry['fixedStartAt'] as String?;
        await _missions.edit(
          original: detail,
          title: rawEntry['title'] as String? ?? detail.mission.title,
          objective:
              rawEntry['objective'] as String? ?? detail.executionPlan.objective,
          scheduledDate:
              rawEntry['scheduledDate'] as String? ??
              detail.schedule.scheduledDate,
          plannedDurationMinutes:
              rawEntry['plannedMinutes'] as int? ??
              detail.schedule.plannedDurationMinutes,
          timePolicy: policy,
          fixedStartAt: fixedStr == null ? null : DateTime.tryParse(fixedStr),
          content: ExecutionPlanContent(
            steps:
                (rawEntry['steps'] as List?)?.cast<String>() ??
                detail.executionPlan.steps,
            notes: rawEntry['notes'] as String?,
          ),
        );
      }
    }
    if (receipt['skippedBefore'] is List) {
      for (final rawEntry in receipt['skippedBefore'] as List) {
        if (rawEntry is! Map) continue;
        final id = rawEntry['missionId'] as String?;
        if (id != null) {
          final detail = await _missions.findDetail(missionId: id);
          if (detail != null && detail.mission.cancelledAt == null) {
            partial = true;
            continue;
          }
        }
        final policyName = rawEntry['timePolicy'] as String?;
        final policy = TimePolicy.values.firstWhere(
          (v) => v.name == policyName,
          orElse: () => TimePolicy.flexible,
        );
        final verifyName = rawEntry['verificationPolicy'] as String?;
        final verificationPolicy = VerificationPolicy.values.firstWhere(
          (v) => v.name == verifyName,
          orElse: () => VerificationPolicy.selfReport,
        );
        final fixedStr = rawEntry['fixedStartAt'] as String?;
        final deadlineStr = rawEntry['evidenceDeadlineAt'] as String?;
        await _missions.create(
          title: rawEntry['title'] as String? ?? '已恢复任务',
          scheduledDate: rawEntry['scheduledDate'] as String? ?? _today(),
          timeZone: rawEntry['timeZone'] as String? ?? planningTimeZone,
          plannedDurationMinutes: rawEntry['plannedMinutes'] as int? ?? 30,
          timePolicy: policy,
          fixedStartAt: fixedStr == null ? null : DateTime.tryParse(fixedStr),
          objective: rawEntry['objective'] as String?,
          steps: (rawEntry['steps'] as List?)?.cast<String>(),
          notes: rawEntry['notes'] as String?,
          verificationPolicy: verificationPolicy,
          verificationCriteria: rawEntry['verificationCriteria'] as String?,
          evidenceDeadlineAt: deadlineStr == null
              ? null
              : DateTime.tryParse(deadlineStr),
          ownership: MissionOwnership(
            goalId: rawEntry['goalId'] as String?,
            goalNodeId: rawEntry['goalNodeId'] as String?,
          ),
          description: rawEntry['description'] as String?,
          location: rawEntry['location'] as String?,
          why: rawEntry['why'] as String?,
        );
      }
    }
    if (!item.isTerminal) {
      try {
        await store.consume(inboxId, now: _nowMs());
      } on ProactiveInboxInvalidTransition {
        // 已被消费。
      }
    }
    await _refreshProactiveInbox();
    return partial ? '已撤销未开始项，已开始的任务保留原样' : '已撤销本次自动排期调整';
  }

  Future<void> openGlobalConversation() async {
    _planningScope = null;
    await _sessions.openGlobalConversation();
  }

  /// 系统入口接续当前会话；等待正在进行的导航，不抢占模型或切换对象。
  Future<void> prepareExternalEntry() async {
    await initialize();
    await _sessions._navigate(() async {});
  }

  /// 创建指定目录的空白草稿，首次发送时持久化会话。
  Future<void> startNewSession({
    bool clearReference = true,
    String? folderName,
  }) {
    _planningScope = null;
    return _sessions.startNewSession(
      clearReference: clearReference,
      folderName: folderName,
    );
  }

  /// 将已有会话移至指定目录，传入 null 可移回未分组。
  Future<void> moveConversationToFolder(String id, String? folderName) {
    _planningScope = null;
    return _sessions.moveConversationToFolder(id, folderName);
  }

  /// 切换历史会话时清除规划范围，避免旧目标的 7 天窗口泄漏到其它会话。
  Future<void> openConversation(String id) {
    _planningScope = null;
    return _sessions.openConversation(id);
  }

  /// 从指定消息创建分支会话。
  Future<void> branchFromMessage(String messageId) =>
      _sessions.branchFromMessage(messageId);

  /// 编辑用户消息并在新分支中发送，不修改原会话。
  Future<AgentRunResult?> editAndResend(
    String messageId,
    UserMessage message,
  ) => _sessions.editAndResend(messageId, message);

  /// 重新回答最后一个轮次；含业务工具的轮次会被拒绝。
  Future<AgentRunResult?> regenerateLastAnswer() =>
      _sessions.regenerateLastAnswer();

  Future<void> deleteConversation(String id) =>
      _sessions.deleteConversation(id);

  Future<void> renameCurrentSession(String title) =>
      _sessions.renameCurrentSession(title);

  Future<void> renameConversation(String id, String title) =>
      _sessions.renameConversation(id, title);

  Future<AgentRunResult?> send(String input) => _sessions.send(input);

  Future<AgentRunResult?> sendMessage(
    UserMessage message, {
    bool confirmWrites = false,
  }) => _sessions.sendMessage(message, confirmWrites: confirmWrites);

  Future<String?> saveNotice(
    AssistantMessage notice,
    CancellationToken token,
  ) => _sessions.saveNotice(notice, token);

  /// 分心提醒写入任务的引用会话；不切换当前会话，也不另建“主动提醒”会话。
  Future<String?> appendMissionNotice(
    String missionId,
    AssistantMessage notice,
    CancellationToken token,
  ) async {
    await initialize();
    if (token.isCancelled || _closed || isBusy) return null;
    final detail = await _missions.findDetail(missionId: missionId);
    if (detail == null) return null;
    final reference = AssistantReference(
      type: AssistantReferenceType.mission,
      id: detail.mission.id,
      title: detail.mission.title,
      goalId: detail.mission.goalId,
      nodeId: detail.mission.goalNodeId,
      path: detail.ownershipInfo?.label,
    );
    final sessionId = await _sessions.ensureReferenceConversation(reference);
    token.throwIfCancelled();
    await _sessions.appendAssistantNoticeToSession(sessionId, notice);
    return sessionId;
  }

  void stop() => _sessions.stop();

  Future<void> resolveUnknownOutcome(String callId) =>
      _operationCoordinator.resolveUnknownOutcome(callId);

  String? updateProposal(String callId, Map<String, Object?> input) =>
      _operationCoordinator.updateProposal(callId, input);

  /// 用户编辑后检查当前排期；旧检查返回时不能覆盖后来的一份预览。
  Future<String?> refreshPlanPreview(String callId) =>
      _operationCoordinator.refreshPlanPreview(callId);

  String? confirmProposal(String callId) =>
      _operationCoordinator.confirmProposal(callId);

  void cancelProposal(String callId) =>
      _operationCoordinator.cancelProposal(callId);

  /// 测试用：直接走真实授权流程，验证取消时等待方都能拿到结果。
  @visibleForTesting
  Future<ToolDecision> authorizeToolCallForTesting(
    ToolDefinition tool,
    ToolCallBlock call,
    CancellationToken cancellation,
  ) => _operationCoordinator._authorize(tool, call, cancellation);

  /// 测试用：等待确认中的决策 Future，验证取消后不会悬挂。
  @visibleForTesting
  Future<ToolDecision>? pendingDecision(String callId) =>
      _operationCoordinator.pendingDecision(callId);

  /// 一次提交服务、模型与凭据；目录是唯一运行来源。
  Future<ProviderSaveReceipt> saveProvider({
    required ProviderConfig provider,
    required List<ProviderModel> models,
    Set<String> deletedProfileIds = const {},
    String? credential,
    bool clearCredential = false,
  }) => _config.saveProvider(
    provider: provider,
    models: models,
    deletedProfileIds: deletedProfileIds,
    credential: credential,
    clearCredential: clearCredential,
  );

  /// 已删除模型的历史消息仍使用会话快照回放。
  Future<ProviderSaveReceipt> deleteProvider(String providerId) =>
      _config.deleteProvider(providerId);

  Future<void> setDefaultModels({required String? main, String? summary}) =>
      _config.setDefaultModels(main: main, summary: summary);

  /// 只影响当前会话的主模型，不修改新会话默认值。
  Future<void> selectSessionModel(String profileId) =>
      _config.selectSessionModel(profileId);

  Future<void> setProviderArchived(String providerId, bool archived) =>
      _config.setProviderArchived(providerId, archived);

  Future<void> setModelArchived(String profileId, bool archived) =>
      _config.setModelArchived(profileId, archived);

  Future<void> saveCredentialForProvider(String providerId, String value) =>
      _config.saveCredentialForProvider(providerId, value);

  Future<void> setReasoningEffort(ReasoningEffort effort) =>
      _config.setReasoningEffort(effort);

  Future<void> setPermissionMode(AssistantPermissionMode mode) =>
      _config.setPermissionMode(mode);

  Future<void> savePersona(AssistantPersona persona) =>
      _config.savePersona(persona);

  Future<void> saveSpeechSettings(
    AssistantSpeechSettings settings, {
    String? credential,
  }) => _config.saveSpeechSettings(settings, credential: credential);

  /// 独立分析请求不携带会话、记忆或工具；主会话开始时取消并让队列恢复。
  Future<String> analyze(
    String prompt, {
    String? imageKey,
    String? mime,
    bool json = false,
  }) => _gateway.analyze(prompt, imageKey: imageKey, mime: mime, json: json);
  Future<String> analyzeOnDemand(
    String prompt, {
    String? imageKey,
    String? mime,
    bool json = false,
  }) => _gateway.analyzeOnDemand(
    prompt,
    imageKey: imageKey,
    mime: mime,
    json: json,
  );

  Future<String> testConnection() => _gateway.testConnection();

  final AssistantModelCatalog modelCatalog;
  final String planningTimeZone;

  AssistantPlanningScope? _planningScope;
  AssistantPlanningScope? get planningScope => _planningScope;

  /// 优先使用表单中的 Key；留空时按该服务已保存的凭据引用解析。
  Future<List<String>> fetchProviderModels({
    required String address,
    required ModelProtocol protocol,
    String credential = '',
    String? credentialRef,
    CancellationToken? cancellation,
  }) async {
    final key = credential.trim().isNotEmpty
        ? credential.trim()
        : (credentialRef == null
                  ? null
                  : await _settingsStore.resolveCredential(credentialRef)) ??
              '';
    return modelCatalog.fetch(
      address: address,
      protocol: protocol,
      credential: key,
      cancellation: cancellation,
    );
  }

  Future<void> loadLocalSchedule({String? date}) =>
      _gateway.loadLocalSchedule(date: date);

  void clearLocalSchedule() => _gateway.clearLocalSchedule();

  void clearError() {
    if (_errorMessage == null) return;
    _errorMessage = null;
    _notifyListeners();
  }

  Future<ToolDecision> _authorize(
    ToolDefinition tool,
    ToolCallBlock call,
    CancellationToken cancellation,
  ) => _operationCoordinator._authorize(tool, call, cancellation);

  PreparedToolCall _resolveCall(String callId) =>
      _operationCoordinator._resolveCall(callId);

  AssistantOperation _operationFor(ToolCallBlock call) =>
      _operationCoordinator._operationFor(call);

  Future<void> _openSession(String id) => _sessions._openSession(id);

  Future<void> _closeSession() => _sessions._closeSession();

  void _refreshSnapshot() => _sessions._refreshSnapshot();

  void _refreshOperations() => _operationCoordinator._refreshOperations();

  Future<void> _refreshConversations() => _sessions._refreshConversations();

  AgentSession _requireSession() => _sessions._requireSession();

  void _ensureUsable() => _sessions._ensureUsable();

  String _today() => _sessions._today();

  void _setError(String message) {
    _errorMessage = message;
    _notifyListeners();
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _resumeWatchdog?.cancel();
    if (_closed) return;
    _closed = true;
    _gateway.interruptObsoleteRequests();
    stop();
    final inboxChanges = _proactiveInboxChanges;
    _proactiveInboxChanges = null;
    if (inboxChanges != null) unawaited(inboxChanges.cancel());
    await _configurationDone?.future;
    await _sessions._navigation;
    await _changes?.cancel();
    await _events?.cancel();
    await _closeSession();
    await _runtime?.close();
    await _memoryUsage?.drain();
    _runtime = null;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(close());
    liveActivity.dispose();
    draftChanges.dispose();
    _proactiveInboxListenable.dispose();
    super.dispose();
  }
}

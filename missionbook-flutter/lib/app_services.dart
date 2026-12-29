part of 'app.dart';

/// 一个工作区的一组服务；先于页面创建，悬浮窗可从同一 Dart 引擎访问。
class _AppServices {
  _AppServices({
    AppDatabase? database,
    ProactivePreferencesStore? proactivePreferences,
  }) : _proactivePreferences = proactivePreferences {
    // Flutter 创建这个 State 后调用一次 initState。
    // 生产不传 database，由 AppDatabase 按平台选择原生文件或浏览器存储；
    // 测试注入内存库，避免打开用户数据。
    _database = database ?? AppDatabase();
    // 将同一个数据库交给真实仓储。
    final repository = DriftMissionRepository(_database);
    // 这里只创建一个共享的任务业务对象，不执行创建或查询。
    // 页面稍后通过 create / findScheduledOn / findDetail 选择具体操作；
    // 三个方法使用同一个仓储、同一个数据库连接。
    // 平台能力只在 App 装配；业务服务依赖可注入接口，不反向引用 data 实现。
    _attachmentStore = attachment_platform.createImageStore();
    _attachments = AttachmentCoordinator(
      referencedKeys: () async {
        final referenced = await repository.referencedAttachmentKeys();
        final syncStore = _snapshotSyncStore;
        final protected = {...referenced, ...syncStore.pendingAttachmentKeys};
        try {
          protected.addAll(await syncStore.preservedAttachmentKeys());
        } catch (_) {
          // 同步前快照读取失败时至少保留数据库引用与待应用附件键。
        }
        return protected;
      },
      files: AttachmentFileService(
        store: _attachmentStore,
        picker: attachment_platform.createImagePicker(),
        filePicker: attachment_platform.createFilePicker(),
      ),
    );
    final api = MissionBookApi.configured();
    _releases = api == null
        ? null
        : ReleaseManager(api, createReleaseStore(api.baseUrl, api.channel));
    CloudAccountController? account;
      final syncStore = DriftSnapshotSyncStore(
        database: _database,
        attachmentStore: _attachmentStore,
        fileStorage: createSnapshotSyncFileStorage(),
        deviceId: () => account?.currentDevice?.deviceId ?? 'device',
        attachmentGuard: _withAttachmentLock,
        removeDeletedReferences: _attachments.removeDeletedReferences,
      );
      _snapshotSyncStore = syncStore;
    if (api == null) {
      _cloudAccount = null;
      _snapshotSync = null;
    } else {
      account = CloudAccountController(
        remote: api,
        store: SecureCloudSessionStore(serverBaseUrl: api.baseUrl),
      );
      _cloudAccount = account;
      _snapshotSync = SnapshotSyncService(
        remote: api,
        store: syncStore,
        catalog: syncAggregateCatalog,
        serverUrl: api.baseUrl.toString(),
        currentAccountId: () => account?.currentUser?.id,
        modelConfig: ModelConfigSyncService(
          remote: api,
          local: SecureModelConfigSyncStore(),
          authorized: account.withValidAccessToken,
          server: api.baseUrl.toString(),
          accountId: () => account?.currentUser?.id,
          applyGuard: _applyModelConfig,
          onApplied: () => syncReloadRequester?.call('模型配置已更新，请重新检查服务状态'),
        ),
        runAuthorized: account.withValidAccessToken,
        applyGuard: _applySyncAction,
        onReloadRequested: (notice) => syncReloadRequester?.call(notice),
      );
    }
    _dataManagement = DataManagementService(
      local: syncStore,
      catalog: syncAggregateCatalog,
      sync: _snapshotSync,
      applyGuard: _applySyncAction,
      onReload: (notice) => syncReloadRequester?.call(notice),
    );
    _missionService = MissionService(repository, attachments: _attachments);
    // 启动顺序：先清理无引用附件（与同步下载共用互斥队列，避免误删刚下载的附件），
    // 再恢复账号会话并按当前前后台状态触发同步。
    unawaited(() async {
      try {
        await _attachments.initialize();
      } catch (error) {
        debugPrint('启动清理无引用附件失败：$error');
      }
      final cloudAccount = account;
      if (cloudAccount == null) return;
      try {
        await cloudAccount.initialize();
        final sync = _snapshotSync;
        if (sync != null) {
          await sync.initialize();
          final lifecycle = WidgetsBinding.instance.lifecycleState;
          final foreground =
              lifecycle == null ||
              lifecycle == AppLifecycleState.resumed ||
              lifecycle == AppLifecycleState.inactive;
          sync.onAppStarted(foreground: foreground);
        }
      } catch (error) {
        debugPrint('云端同步初始化失败：$error');
      }
    }());
    final packages = GoalPackageImportService(
      stage: GoalImportDatabase(),
      repository: DriftGoalPackageRepository(_database),
      onCommitted: () {
        _goalService.refreshAfterExternalCommit();
        _missionService.refreshAfterExternalCommit();
      },
    );
    _goalService = GoalService(
      DriftGoalRepository(_database),
      filePicker: goal_file_platform.createGoalFilePicker(),
      packages: packages,
    );
    // 记录与个人笔记/技能各自负责内容与长期学习，所有仓储共享同一个数据库连接。
    final recordRepository = DriftRecordRepository(
      _database,
      materials: repository,
    );
    _knowledgeRepository = DriftAssistantKnowledgeRepository(_database);
    _knowledge = AssistantKnowledgeService(_knowledgeRepository);
    final deviceState = AssistantDeviceState(_database);
    _usage = AppUsageService(
      createAppUsageRepository(),
      executionStart: deviceState.executionStart,
    );
    _records = RecordService(recordRepository, _missionService);
    final analysisStore = DriftAnalysisStore(_database);
    _web = WebService(
      settings: const SecureWebSettings(),
      quota: DriftSearchQuota(_database),
      fetchClient: publicHttpClient,
    );
    final unifiedReader = DriftUnifiedReader(_database);
    final proactiveInboxStore = DriftProactiveInboxStore(_database);
    _proactiveInboxStore = proactiveInboxStore;
    final diagnostics = ProactiveDiagnostics();
    _proactiveDiagnostics = diagnostics;
    _proactiveDeviceOwnership = ProactiveDeviceOwnershipService(
      store: DriftProactiveDeviceOwnershipStore(_database),
      currentDeviceId: () => _cloudAccount?.currentDevice?.deviceId ?? 'local-device',
      isSyncEnabled: () {
        final sync = _snapshotSync;
        return sync != null && (!sync.initialized ||
            (sync.signedIn && sync.preferences.scope.isNotEmpty));
      },
      isSyncConfirmed: () {
        final sync = _snapshotSync;
        return sync != null &&
            sync.initialized &&
            sync.signedIn &&
            sync.preferences.scope.contains(SyncScopeCategory.goals) &&
            _cloudAccount?.currentDevice != null &&
            !sync.hasPendingConflicts &&
            sync.lastError == null;
      },
      confirmPrimary: (id) => _snapshotSync!.confirmsSetting(proactivePrimaryDeviceSettingKey, id),
    );
    final proactivePreferences = _proactivePreferences;
    _proactivePolicy = proactivePreferences == null
        ? null
        : ProactiveDeliveryPolicy(
            preferences: proactivePreferences,
            inbox: proactiveInboxStore,
            now: DateTime.now,
          );
    final planningLibrary = createPlanningLibrary();
    final planningDevelopment = planningLibrary == null
        ? null
        : PlanningDevelopment(
            library: planningLibrary,
            client: () => _development.client,
            hostIdentity: () {
              final uri = Uri.tryParse(_development.webLaunchUrl ?? '');
              if (uri == null) return '';
              if (uri.host == '127.0.0.1' || uri.host == 'localhost') {
                return 'local-dsh';
              }
              return uri.authority;
            },
            load: (id) => deviceState.load('planning:$id'),
            save: (id, state) => deviceState.save('planning:$id', state),
          );
    final planningWorkspace = createPlanningWorkspacePort();
    PlanningExecutionOrchestrator? planningExecution;
    if (planningLibrary != null && planningWorkspace.supported) {
      planningExecution = PlanningExecutionOrchestrator(
        library: planningLibrary,
        workspacePort: planningWorkspace,
        development: () => _development,
        permissionMode: () => _assistant.permissionMode,
        loadTasks: () => deviceState.load('planning_dev_tasks_v1'),
        saveTasks: (state) => deviceState.save('planning_dev_tasks_v1', state),
      );
    }
    _planningExecution = planningExecution;
    _planningSchedules = PlanningScheduleService(
      store: DeviceStatePlanningScheduleStore(deviceState),
      onDeliver: (task) => _assistant.deliverScheduledTask(task),
    );
    _assistant = AssistantController(
      library: planningLibrary,
      planningDelegate: planningDevelopment?.run,
      planningGoalStore: DeviceStatePlanningGoalStore(deviceState),
      executionOrchestrator: planningExecution,
      planningSchedules: _planningSchedules,
      records: _records,
      knowledge: _knowledge,
      analysis: analysisStore,
      onAnalysisResumed: () => _analysis.resumeBlocked(),
      unifiedReader: unifiedReader,
      web: _web,
      usage: _usage,
      sessionStore: DriftSessionStore(_database, reclaimStaleOnStart: !kIsWeb),
      settingsStore: const SecureAssistantSettingsStore(),
      missions: _missionService,
      goals: _goalService,
      proactiveInboxStore: proactiveInboxStore,
      proactivePolicy: _proactivePolicy,
      deviceOwnership: _proactiveDeviceOwnership,
      diagnostics: diagnostics,
    );
    // 平台端口的具体实现只在装配点创建，页面经 PlatformPortsScope 读取。
    platformPorts = PlatformPorts(
      attachments: createAssistantAttachmentPicker(),
      backupFiles: createBackupFilePicker(),
      speechModels: createSpeechModelStore(),
      todayWidgetAppearance: const PlatformTodayWidgetAppearanceStore(),
      usageWidgetAppearance: const PlatformUsageWidgetAppearanceStore(),
      desktopInput: DesktopInputChannel(),
      fileSources: createPlatformFileSourcePort(),
      fileExport: createPlatformFileExportPort(),
      htmlPreview: createPlanningHtmlPreviewPort(),
    );
    // 开发模式只有一个状态所有者：这里创建，经 AssistantScope 注入聊天页
    // 与设置页，应用工作区关闭时释放一次。页面不得自行创建第二个控制器。
    final endpoint = createBridgeEndpoint();
    _development = DevelopmentModeController(
      bridge: endpoint == null
          ? null
          : MissionBookBridge(
              FixedScheduleImport(_missionService),
              endpoint,
              createBusiness: () =>
                  BridgeBusiness(_assistant.toolFactory, _assistant.analyze),
            ),
      runtime: createDevelopmentRuntime(),
      resolveCredential: _assistant.resolveProviderCredential,
    );
    _analysis = AnalysisService(
      preferencesStore: const SecureAnalysisPreferences(),
      missions: _missionService,
      store: analysisStore,
      model: _assistant.analyze,
      mainBusy: () => _assistant.isRunning,
      missionChanges: _missionService.changes,
      goalChanges: _goalService.changes,
      diagnostics: diagnostics,
      onPublished: (work) =>
          unawaited(_proactiveOrchestrator.onAnalysisPublished(work)),
    );
    var assistantWasRunning = _assistant.isRunning;
    _assistant.addListener(() {
      final running = _assistant.isRunning;
      if (assistantWasRunning && !running) {
        _analysis.wake();
      }
      assistantWasRunning = running;
      if (_assistant.initialized) {
        _development.updateModelConfig(_assistant.providerCatalog);
      }
    });
    // 统一待处理请求：五个来源适配器共享同一控制器实例；持久化只存头部快照，
    // 启动时先恢复，实时来源出现同 id/version 时以实时请求为准。
    _pendingRequests =
        PendingRequestService(
            store: DriftPendingRequestStore(_database),
            openQuestionSession: (id) async {
              await _assistant.initialize();
              if (!_assistant.isBusy && !_assistant.needsOutcomeResolution) {
                await _assistant.openConversation(id);
              }
            },
          )
          ..attach(AssistantQuestionPendingAdapter(_assistant))
          ..attach(AssistantOperationPendingAdapter(_assistant))
          ..attach(ProactivePendingAdapter(_assistant))
          ..attach(DevelopmentApprovalPendingAdapter(_development))
          ..attach(DevelopmentQuestionPendingAdapter(_development));
    if (planningExecution != null) {
      _pendingRequests.attach(
        PlanningExecutionPendingAdapter(planningExecution),
      );
    }
    _deviceCapabilities = DeviceCapabilityService(
      pendingRequests: _pendingRequests,
      gateway: createDeviceCapabilityGateway(),
    );
    if (proactivePreferences != null && _usage.supported) {
      _supervision = AssistantSupervision(
        _assistant,
        _missionService,
        preferences: proactivePreferences,
        executionStart: deviceState.executionStart,
        loadState: () => deviceState.load('supervision'),
        saveState: (state) => deviceState.save('supervision', state),
      );
      _pendingRequests.attach(_supervision!);
    }
    final planningProfile = UserPlanningProfileBuilder(
      missions: _missionService,
      knowledge: _knowledge,
    );
    // 主动编排只读业务事实，生成结果进入持久化队列；可选学习更新走唯一知识写入口。
    _proactiveOrchestrator = ProactiveOrchestrator(
      store: proactiveInboxStore,
      missions: _missionService,
      goals: _goalService,
      knowledge: _knowledge,
      deviceOwnership: _proactiveDeviceOwnership,
      diagnostics: diagnostics,
      proactiveContactEnabled: () =>
          _proactivePreferences?.value.proactiveContactEnabled ?? true,
      planner: ProactivePlanner(
        missions: _missionService,
        goals: _goalService,
        unifiedReader: unifiedReader,
        model: _assistant.analyze,
        diagnostics: diagnostics,
        loadPersona: () async {
          await _assistant.initialize();
          return _assistant.persona;
        },
        planningProfile: (
          goalId,
          topic, {
          int? targetPlannedMinutes,
          bool includeGoalTelemetry = true,
          Set<String> requestedSkillNames = const {},
        }) => planningProfile.build(
          goalId: goalId,
          topic: topic,
          targetPlannedMinutes: targetPlannedMinutes,
          includeGoalTelemetry: includeGoalTelemetry,
          includeSkillBodies: true,
          requestedSkillNames: requestedSkillNames,
        ),
      ),
      tryAutoApply: (item, draftJson) => _assistant.tryAutoApplyProactivePlan(
        item,
        draftJson,
        authorityVerified: true,
      ),
      mainBusy: () => _assistant.isRunning || _assistant.needsOutcomeResolution,
    );
    final speech = ConfiguredAssistantSpeech(
      const SecureAssistantSettingsStore(),
    );
    _assistantVoice = AssistantVoiceController(
      speech,
      operationTimeout: const Duration(seconds: 60),
    );
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      _todayWidget = TodayWidgetBridge(_missionService);
      final callAudio = AndroidVoiceCallAudio();
      final voiceOutput = ConfiguredAssistantVoiceOutput(
        base: callAudio,
        readTtsSettings: () => _assistant.ttsSettings,
        resolveCredential: _assistant.resolveTtsCredential,
        resolveDeepSeekModelKey: _assistant.resolveDeepSeekModelKeyForTts,
      );
      final call = AssistantVoiceCall(
        bargeInAvailable: false,
        audio: voiceOutput.forVoiceCall(),
        transcriber: ConfiguredAssistantCallTranscriber(speech),
        access: _assistantVoice.access,
        readSettings: () => _assistant.callSettings,
        submit: (text) => _assistant.sendVoiceMessage(
          text,
          entryPoint: AssistantToolEntryPoint.overlay,
        ),
      );
      _callAudio = callAudio;
      _voiceOutput = voiceOutput;
      _voiceCall = call;
      _readAloud = AssistantChatReadAloud(_assistant, voiceOutput);
      _overlay = AssistantWorkspaceBridge(
        _assistant,
        speech: speech,
        appVoice: _assistantVoice,
        voiceCall: call,
        readAloud: _readAloud,
        callEnded: callAudio.callEnded,
        callMuted: callAudio.muteRequested,
        supervision: _supervision,
        onDeliveryChanged: () => _requestDelivery.refresh(),
        onNotificationAction: (payload, text) =>
            _requestDelivery.handleResponse(payload, text: text),
        onOverlayDismissed: (id, version) =>
            _requestDelivery.overlayDismissed(id, version),
        pendingRequests: _pendingRequests,
        onOpenPendingRequest: requestPendingRequestOpen,
      )..install();
    } else if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      final platformAudio = AndroidVoiceCallAudio();
      final voiceOutput = ConfiguredAssistantVoiceOutput(
        base: platformAudio,
        readTtsSettings: () => _assistant.ttsSettings,
        resolveCredential: _assistant.resolveTtsCredential,
        resolveDeepSeekModelKey: _assistant.resolveDeepSeekModelKeyForTts,
      );
      _callAudio = platformAudio;
      _voiceOutput = voiceOutput;
      _readAloud = AssistantChatReadAloud(_assistant, voiceOutput);
      _overlay = AssistantWorkspaceBridge(
        _assistant,
        desktopVoice: _assistantVoice,
        readAloud: _readAloud,
        supervision: _supervision,
        onDeliveryChanged: () => _requestDelivery.refresh(),
        onNotificationAction: (payload, text) =>
            _requestDelivery.handleResponse(payload, text: text),
        onOverlayDismissed: (id, version) =>
            _requestDelivery.overlayDismissed(id, version),
        pendingRequests: _pendingRequests,
        onOpenPendingRequest: requestPendingRequestOpen,
      )..install();
    }
    _requestDelivery = PendingRequestNotifier(
      _pendingRequests,
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? const AndroidPendingRequestNotificationPort()
          : !kIsWeb && defaultTargetPlatform == TargetPlatform.windows
          ? WindowsPendingRequestNotificationPort()
          : const UnsupportedPendingRequestNotificationPort(),
      policy: _proactivePolicy,
      deviceAuthority: _proactiveDeviceOwnership.evaluateAuthority,
      proactiveContactEnabled: () =>
          _proactivePreferences?.value.proactiveContactEnabled ?? true,
      presentOverlay: _overlay?.presentRequest,
      clearOverlay: _overlay?.clearPresentedRequest,
      loadDelivery: () => deviceState.load('request_delivery'),
      saveDelivery: (state) => deviceState.save('request_delivery', state),
      canInterrupt: () => !_assistantVoice.active && !_assistantInputBlocked,
      onOpen: (id) async => requestPendingRequestOpen(id),
      assistantName: () => _assistant.persona.name,
      prepare: () async {
        await _assistant.initialize();
        await _pendingRequests.refresh();
      },
    );
    _requestDelivery.setConversation(_conversationMatches);
    _assistant.addListener(_syncAssistantContext);
    if (proactivePreferences != null) {
      var lastProactiveContact =
          proactivePreferences.value.proactiveContactEnabled;
      _proactiveContactSubscription = proactivePreferences.changes.listen((_) {
        final enabled = proactivePreferences.value.proactiveContactEnabled;
        if (!lastProactiveContact && enabled) {
          unawaited(_proactiveOrchestrator.onForegroundResumed());
        }
        lastProactiveContact = enabled;
      });
    }
    if (_snapshotSync != null) {
      _snapshotSync.addListener(_onSnapshotSyncChanged);
    }
    unawaited(_startRequestDelivery());
    // 工作区就绪后启动主动编排：先恢复遗留 generating，再开始消费。
    unawaited(_proactiveOrchestrator.start());
    unawaited(_planningSchedules.start());
  }

  late final AppDatabase _database;
  late final MissionService _missionService;
  late final ReleaseManager? _releases;
  late final CloudAccountController? _cloudAccount;
  late final SnapshotSyncService? _snapshotSync;
  late final DriftSnapshotSyncStore _snapshotSyncStore;
  late final DataManagementService _dataManagement;
  Future<T> Function<T>(Future<T> Function() action)? syncApplyRunner;
  void Function(String notice)? syncReloadRequester;

  Future<T> _applyModelConfig<T>(
    String accountId,
    Future<T> Function() action,
  ) {
    final account = _cloudAccount;
    if (account == null) throw StateError('未配置云端账号');
    return account.withStableSession(
      accountId,
      () => _applySyncAction(action),
    );
  }

  final _syncApplyQueue = SyncApplyQueue();

  Future<T> _applySyncAction<T>(Future<T> Function() action) async {
    return _syncApplyQueue.run(() {
      final runner = syncApplyRunner;
      return runner == null ? action() : runner(action);
    });
  }

  Future<T> _withAttachmentLock<T>(Future<T> Function() action) =>
      _attachments.synchronized(action);
  late final GoalService _goalService;
  late final DriftAssistantKnowledgeRepository _knowledgeRepository;
  late final ProactiveDeviceOwnershipService _proactiveDeviceOwnership;
  late final ProactiveDiagnostics _proactiveDiagnostics;
  ProactiveDiagnostics get proactiveDiagnostics => _proactiveDiagnostics;
  StreamSubscription<void>? _proactiveContactSubscription;
  late final AssistantKnowledgeService _knowledge;
  late final AppUsageService _usage;
  late final RecordService _records;
  late final WebService _web;
  late final AssistantController _assistant;
  late final PlanningExecutionOrchestrator? _planningExecution;
  late final PlanningScheduleService _planningSchedules;
  late final PlatformPorts platformPorts;
  late final DriftProactiveInboxStore _proactiveInboxStore;
  final ProactivePreferencesStore? _proactivePreferences;
  ProactiveDeliveryPolicy? _proactivePolicy;
  ProactiveDeliveryPolicy? get proactivePolicy => _proactivePolicy;
  final _proactiveOpen = StreamController<String>.broadcast(sync: true);
  final _pendingProactiveInboxIds = <String>[];
  bool _appForeground = false;
  AssistantSupervision? _supervision;
  late final PendingRequestNotifier _requestDelivery;
  Future<void>? _deliveryClose;

  Future<void> _startRequestDelivery() async {
    try {
      await _pendingRequests.start();
      await _assistant.initialize();
      if (_assistant.initialized) {
        _development.updateModelConfig(_assistant.providerCatalog);
      }
      await _pendingRequests.refresh();
      await _deviceCapabilities.refresh();
      if (_deliveryClose == null) await _requestDelivery.start();
    } on Object catch (error) {
      debugPrint('助手通知初始化失败：${error.runtimeType}');
    }
  }

  Future<void> closeRequestDelivery() => _deliveryClose ??= () async {
    _assistant.removeListener(_syncAssistantContext);
    await _requestDelivery.dispose();
  }();

  /// 主动待办打开请求：冷启动/后台点击先入缓冲，外壳订阅后按顺序重放。
  Stream<String> get proactiveOpenRequests async* {
    if (_pendingProactiveInboxIds.isNotEmpty) {
      final pending = List<String>.of(_pendingProactiveInboxIds);
      _pendingProactiveInboxIds.clear();
      for (final id in pending) {
        yield id;
      }
    }
    yield* _proactiveOpen.stream;
  }

  /// 待处理请求打开请求：菜单/悬浮/通知先入缓冲，外壳订阅后按顺序重放。
  Stream<String> get pendingRequestOpenRequests async* {
    if (_pendingPendingRequestIds.isNotEmpty) {
      final pending = List<String>.of(_pendingPendingRequestIds);
      _pendingPendingRequestIds.clear();
      for (final id in pending) {
        yield id;
      }
    }
    yield* _pendingRequestOpen.stream;
  }

  void requestPendingRequestOpen(String requestId) {
    final id = requestId.trim();
    if (id.isEmpty) return;
    if (_pendingRequestOpen.hasListener) {
      _pendingRequestOpen.add(id);
      return;
    }
    // 无订阅者时最多缓冲 32 条并去重，避免冷启动期间堆积过期入口。
    if (_pendingPendingRequestIds.contains(id)) return;
    if (_pendingPendingRequestIds.length >= _pendingRequestOpenBufferLimit) {
      _pendingPendingRequestIds.removeAt(0);
    }
    _pendingPendingRequestIds.add(id);
  }

  bool get appForeground => _appForeground;
  bool _assistantChatVisible = false;
  bool _assistantInputBlocked = false;
  String _assistantContextKey = '';
  String _lastSyncOwnershipKey = '';

  void _onSnapshotSyncChanged() {
    final sync = _snapshotSync;
    if (sync == null || sync.busy || _deliveryClose != null) return;
    final key =
        '${sync.initialized}|${sync.signedIn}|'
        '${sync.preferences.scope.contains(SyncScopeCategory.goals)}|'
        '${sync.lastSuccessAt?.millisecondsSinceEpoch}|'
        '${sync.hasPendingConflicts}|${sync.lastError}';
    if (key == _lastSyncOwnershipKey) return;
    _lastSyncOwnershipKey = key;
    _proactiveDeviceOwnership.notifyChanged();
    _requestDelivery.refresh();
  }

  bool _conversationMatches(PendingRequestSummary summary) =>
      _assistantChatVisible &&
      _appForeground &&
      _assistant.matchesConversation(summary);

  void _syncAssistantContext() {
    if (_deliveryClose != null) return;
    final reference = _assistant.reference;
    final key =
        '${_assistant.currentSessionId}|${reference?.type.name}:${reference?.id}';
    if (key == _assistantContextKey) return;
    _assistantContextKey = key;
    if (_assistantChatVisible) _requestDelivery.refresh();
  }

  void setAppForeground(bool value) {
    _appForeground = value;
    _requestDelivery.setForeground(value);
    final overlay = _overlay;
    if (overlay != null) {
      overlay.setAppForeground(value);
    } else if (!value && _assistantVoice.active) {
      unawaited(_assistantVoice.cancel());
    }
  }

  void requestProactiveInbox(
    String inboxId, {
    String? actionId,
    List<String> quickReplies = const [],
  }) {
    final id = inboxId.trim();
    if (id.isEmpty) return;
    final cleanAction = actionId?.trim() ?? '';
    final payload = cleanAction.isEmpty
        ? id
        : jsonEncode({
            'inboxId': id,
            'actionId': cleanAction,
            if (quickReplies.isNotEmpty) 'quickReplies': quickReplies,
          });
    if (_proactiveOpen.hasListener) {
      _proactiveOpen.add(payload);
    } else if (!_pendingProactiveInboxIds.contains(payload)) {
      _pendingProactiveInboxIds.add(payload);
    }
  }

  late final ProactiveOrchestrator _proactiveOrchestrator;
  late final PendingRequestService _pendingRequests;
  PendingRequestService get pendingRequests => _pendingRequests;
  late final DeviceCapabilityService _deviceCapabilities;
  final _pendingRequestOpen = StreamController<String>.broadcast(sync: true);
  final _pendingPendingRequestIds = <String>[];
  static const _pendingRequestOpenBufferLimit = 32;
  late final DevelopmentModeController _development;
  late final AnalysisService _analysis;
  late final AssistantVoiceController _assistantVoice;
  AssistantVoiceCall? _voiceCall;
  AssistantChatReadAloud? _readAloud;
  ConfiguredAssistantVoiceOutput? _voiceOutput;
  AndroidVoiceCallAudio? _callAudio;
  late final AttachmentCoordinator _attachments;
  late final AttachmentStore _attachmentStore;
  AssistantWorkspaceBridge? _overlay;
  void setAssistantChatVisible(bool visible) {
    _assistantChatVisible = visible;
    _overlay?.setAssistantChatVisible(visible);
    if (_deliveryClose == null) _requestDelivery.refresh();
  }

  /// 键盘/输入区正在编辑时暂缓弹出新气泡，保留角标与待处理请求。
  void setAssistantInputBlocked(bool blocked) {
    if (_assistantInputBlocked == blocked) return;
    _assistantInputBlocked = blocked;
    if (!blocked && _deliveryClose == null) _requestDelivery.refresh();
  }

  TodayWidgetBridge? _todayWidget;
  Future<void> Function()? closeFrontend;
  Future<void>? _closing;

  void stopExternalEntry() => _overlay?.detach();

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    await closeResources(
      [
        (name: 'assistant request delivery', close: closeRequestDelivery),
        (name: 'assistant native bridge', close: stopExternalEntry),
        (
          name: 'development bridge',
          close: () => _development.setBridgeEnabled(false),
        ),
        (name: 'frontend', close: () async => closeFrontend?.call()),
        (name: 'snapshot sync', close: () async => _snapshotSync?.close()),
        (name: 'cloud account', close: () async => _cloudAccount?.dispose()),
        (name: 'today widget', close: () async => _todayWidget?.close()),
        (name: 'voice call', close: () async => _voiceCall?.hangUp()),
        (name: 'chat speech', close: () async => _readAloud?.close()),
        (name: 'call audio', close: () async => _callAudio?.dispose()),
        (name: 'voice', close: _assistantVoice.close),
        // 待处理请求读取聊天/开发控制器，须在它们释放前停用。
        (
          name: 'pending requests',
          close: () async {
            _deviceCapabilities.dispose();
            _pendingRequests.dispose();
            _supervision?.dispose();
          },
        ),
        (name: 'pending request open', close: _pendingRequestOpen.close),
        // 主动编排先停止写入，再释放它依赖的任务/目标订阅与数据库。
        (
          name: 'proactive contact listener',
          close: () async {
            await _proactiveContactSubscription?.cancel();
            _snapshotSync?.removeListener(_onSnapshotSyncChanged);
          },
        ),
        (name: 'proactive orchestrator', close: _proactiveOrchestrator.dispose),
        (
          name: 'proactive device ownership',
          close: _proactiveDeviceOwnership.close,
        ),
        (name: 'proactive inbox', close: _proactiveInboxStore.close),
        // 聊天页与设置页共享这个控制器；只在这里停止本机 DSH 并释放订阅。
        (name: 'development', close: _development.dispose),
        (
          name: 'planning execution',
          close: () async => _planningExecution?.dispose(),
        ),
        (
          name: 'planning schedules',
          close: () async => _planningSchedules.dispose(),
        ),
        (name: 'assistant', close: _assistant.close),
        (name: 'analysis', close: _analysis.dispose),
        (name: 'goal import', close: _goalService.packages.dispose),
        (name: 'missions', close: _missionService.dispose),
        (name: 'goals', close: _goalService.dispose),
        (name: 'assistant listeners', close: _assistant.dispose),
        (name: 'proactive notifications', close: () => _proactiveOpen.close()),
        (name: 'voice listeners', close: _assistantVoice.dispose),
        (name: 'call listeners', close: () => _voiceCall?.dispose()),
        (name: 'chat speech listeners', close: () => _readAloud?.dispose()),
        (name: 'knowledge', close: _knowledgeRepository.close),
        (name: 'database', close: _database.close),
      ],
      onError: (name, error, stack) {
        debugPrint('工作区释放失败 [$name]：$error\n$stack');
      },
    );
  }
}

/// Android 引擎没有 View 时仍可启动/关闭唯一的助手工作区。
class _AppRuntime extends ValueNotifier<_AppServices?> {
  _AppRuntime({ProactivePreferencesStore? proactivePreferences})
    : _open = (() => _AppServices(proactivePreferences: proactivePreferences)),
      super(_AppServices(proactivePreferences: proactivePreferences));

  /// 重建测试工作区仍须使用注入的隔离数据库，禁止退回用户默认库。
  _AppRuntime.forTesting(AppDatabase database, AppDatabase Function()? reopen)
    : _open = (() {
        if (reopen == null) throw StateError('测试工作区重建需要隔离数据库工厂');
        return _AppServices(database: reopen());
      }),
      super(_AppServices(database: database));

  final _AppServices Function() _open;
  static const _lifecycle = MethodChannel('mission_book/workspace_lifecycle');
  Future<void>? _closing;

  void install() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _lifecycle.setMethodCallHandler((call) async {
      if (call.method == 'close') {
        await closeWorkspace();
      } else if (call.method == 'open') {
        await _closing;
        value ??= _open();
      } else {
        throw MissingPluginException(call.method);
      }
    });
  }

  Future<void> closeWorkspace() async {
    final services = value;
    if (services != null) {
      _closing = services.close();
      value = null;
    }
    await _closing;
  }

  Future<void> reload(_AppServices previous) async {
    if (!identical(value, previous)) return;
    await closeWorkspace();
    value ??= _open();
  }
}

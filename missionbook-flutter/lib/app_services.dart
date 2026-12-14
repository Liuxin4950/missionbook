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
      referencedKeys: repository.referencedAttachmentKeys,
      files: AttachmentFileService(
        store: _attachmentStore,
        picker: attachment_platform.createImagePicker(),
        filePicker: attachment_platform.createFilePicker(),
      ),
    );
    _missionService = MissionService(repository, attachments: _attachments);
    _cloudApi = MissionBookApi.configured();
    final api = _cloudApi;
    _missionSync = api == null
        ? null
        : MissionSyncService(
            api,
            DriftMissionSyncReplica(
              repository,
              server: api.baseUrl,
              onCommitted: _missionService.refreshAfterExternalCommit,
            ),
          );
    // 启动即回收无引用原件：崩溃或取消留下的副本不必等用户下次打开编辑器才清理。
    // 协调器只执行一次并与提交互斥；失败只记录，不影响启动和后续准备。
    unawaited(() async {
      try {
        await _attachments.initialize();
      } catch (error) {
        debugPrint('启动清理无引用附件失败：$error');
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
    // 记录与记忆各自负责内容和长期上下文，所有仓储共享同一个数据库连接。
    final recordRepository = DriftRecordRepository(
      _database,
      materials: repository,
    );
    _memory = MemoryService(DriftMemoryRepository(_database));
    _usage = AppUsageService(createAppUsageRepository());
    _records = RecordService(recordRepository, _missionService, _attachments);
    final analysisStore = DriftAnalysisStore(_database);
    _web = WebService(
      settings: const SecureWebSettings(),
      quota: DriftSearchQuota(_database),
      fetchClient: publicHttpClient,
    );
    final unifiedReader = DriftUnifiedReader(_database);
    final proactiveInboxStore = DriftProactiveInboxStore(_database);
    _proactiveInboxStore = proactiveInboxStore;
    final proactivePreferences = _proactivePreferences;
    _proactivePolicy = proactivePreferences == null
        ? null
        : ProactiveDeliveryPolicy(
            preferences: proactivePreferences,
            inbox: proactiveInboxStore,
            now: DateTime.now,
          );
    _assistant = AssistantController(
      records: _records,
      memory: _memory,
      analysis: analysisStore,
      unifiedReader: unifiedReader,
      web: _web,
      usage: _usage,
      sessionStore: DriftSessionStore(_database, reclaimStaleOnStart: !kIsWeb),
      settingsStore: const SecureAssistantSettingsStore(),
      missions: _missionService,
      goals: _goalService,
      proactiveInboxStore: proactiveInboxStore,
      proactivePolicy: _proactivePolicy,
    );
    // 平台端口的具体实现只在装配点创建，页面经 PlatformPortsScope 读取。
    platformPorts = PlatformPorts(
      attachments: createAssistantAttachmentPicker(),
      backupFiles: createBackupFilePicker(),
      speechModels: createSpeechModelStore(),
      todayWidgetAppearance: const PlatformTodayWidgetAppearanceStore(),
      usageWidgetAppearance: const PlatformUsageWidgetAppearanceStore(),
    );
    // 开发模式只有一个状态所有者：这里创建，经 AssistantScope 注入聊天页
    // 与设置页，应用工作区关闭时释放一次。页面不得自行创建第二个控制器。
    _development = DevelopmentModeController(
      runtime: createDevelopmentRuntime(),
      resolveCredential: _assistant.resolveProviderCredential,
    );
    _analysis = AnalysisService(
      preferencesStore: const SecureAnalysisPreferences(),
      memorySettings: DriftMemorySettingsStore(_database),
      missions: _missionService,
      store: analysisStore,
      model: _assistant.analyze,
      mainBusy: () => _assistant.isRunning,
      missionChanges: _missionService.changes,
      onPublished: (work) {
        if (work.scope.name == 'mission') {
          unawaited(_proactiveOrchestrator.onAnalysisPublished(work));
        }
      },
    );
    final planningProfile = UserPlanningProfileBuilder(
      missions: _missionService,
      memory: MemoryContextAssembler(
        memory: _memory,
        missions: _missionService,
      ),
    );
    // 主动编排只读业务事实，生成结果进入持久化队列；主会话忙时自动让路。
    _proactiveOrchestrator = ProactiveOrchestrator(
      store: proactiveInboxStore,
      missions: _missionService,
      goals: _goalService,
      planner: ProactivePlanner(
        missions: _missionService,
        goals: _goalService,
        unifiedReader: unifiedReader,
        model: _assistant.analyze,
        planningProfile: (goalId, topic) =>
            planningProfile.build(goalId: goalId, topic: topic),
      ),
      tryAutoApply: _assistant.tryAutoApplyProactivePlan,
      mainBusy: () =>
          _assistant.isRunning || _assistant.needsOutcomeResolution,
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
      _overlay = AssistantWorkspaceBridge(
        _assistant,
        speech: speech,
        supervision: AssistantSupervision(_assistant, _missionService),
      )..install();
    } else if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      _overlay = AssistantWorkspaceBridge(
        _assistant,
        desktopVoice: _assistantVoice,
        supervision: AssistantSupervision(_assistant, _missionService),
      )..install();
    }
    // 工作区就绪后启动主动编排：先恢复遗留 generating，再开始消费。
    unawaited(_proactiveOrchestrator.start());
  }

  late final AppDatabase _database;
  late final MissionService _missionService;
  late final MissionBookApi? _cloudApi;
  late final MissionSyncService? _missionSync;
  late final GoalService _goalService;
  late final MemoryService _memory;
  late final AppUsageService _usage;
  late final RecordService _records;
  late final WebService _web;
  late final AssistantController _assistant;
  late final PlatformPorts platformPorts;
  late final DriftProactiveInboxStore _proactiveInboxStore;
  final ProactivePreferencesStore? _proactivePreferences;
  ProactiveDeliveryPolicy? _proactivePolicy;
  ProactiveDeliveryPolicy? get proactivePolicy => _proactivePolicy;
  final _proactiveOpen = StreamController<String>.broadcast(sync: true);
  final _pendingProactiveInboxIds = <String>[];
  bool _appForeground = true;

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

  bool get appForeground => _appForeground;

  void setAppForeground(bool value) => _appForeground = value;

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
  late final DevelopmentModeController _development;
  late final AnalysisService _analysis;
  late final AssistantVoiceController _assistantVoice;
  late final AttachmentCoordinator _attachments;
  late final AttachmentStore _attachmentStore;
  AssistantWorkspaceBridge? _overlay;
  TodayWidgetBridge? _todayWidget;
  Future<void> Function()? closeFrontend;
  Future<void>? _closing;

  void stopExternalEntry() => _overlay?.detach();

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    stopExternalEntry();
    await closeResources(
      [
        (name: 'frontend', close: () async => closeFrontend?.call()),
        (name: 'mission sync', close: () async => _missionSync?.close()),
        (name: 'today widget', close: () async => _todayWidget?.close()),
        (name: 'voice', close: _assistantVoice.close),
        // 主动编排先停止写入，再释放它依赖的任务/目标订阅与数据库。
        (
          name: 'proactive orchestrator',
          close: _proactiveOrchestrator.dispose,
        ),
        (name: 'proactive inbox', close: _proactiveInboxStore.close),
        // 聊天页与设置页共享这个控制器；只在这里停止本机 DSH 并释放订阅。
        (name: 'development', close: _development.dispose),
        (name: 'assistant', close: _assistant.close),
        (name: 'analysis', close: _analysis.dispose),
        (
          name: 'goal import',
          close: () async => _goalService.packages?.dispose(),
        ),
        (name: 'missions', close: _missionService.dispose),
        (name: 'goals', close: _goalService.dispose),
        (name: 'assistant listeners', close: _assistant.dispose),
        (
          name: 'proactive notifications',
          close: () => _proactiveOpen.close(),
        ),
        (name: 'voice listeners', close: _assistantVoice.dispose),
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
    : _proactivePreferences = proactivePreferences,
      super(_AppServices(proactivePreferences: proactivePreferences));

  /// 测试注入：首个工作区使用独立数据库；后续重建走生产默认装配。
  _AppRuntime.forTesting(AppDatabase database)
    : _proactivePreferences = null,
      super(_AppServices(database: database));

  final ProactivePreferencesStore? _proactivePreferences;
  static const _lifecycle = MethodChannel('mission_book/workspace_lifecycle');
  Future<void>? _closing;

  void install() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _lifecycle.setMethodCallHandler((call) async {
      if (call.method == 'close') {
        await closeWorkspace();
      } else if (call.method == 'open') {
        await _closing;
        value ??= _AppServices(
          proactivePreferences: _proactivePreferences,
        );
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
    value ??= _AppServices(proactivePreferences: _proactivePreferences);
  }
}

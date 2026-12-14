part of 'assistant_controller.dart';

final class ProviderSaveReceipt {
  const ProviderSaveReceipt({
    required this.providerId,
    this.warnings = const [],
  });

  final String providerId;
  final List<String> warnings;
}

class _AssistantConfiguration {
  _AssistantConfiguration(this._controller);
  final AssistantController _controller;

  bool get canContinueInterrupted => _controller.canContinueInterrupted;
  bool get initialized => _controller.initialized;
  bool get initializing => _controller.initializing;
  bool get isRunning => _controller.isRunning;
  bool get configuring => _controller.configuring;
  bool get isBusy => _controller.isBusy;
  int get contextWindowTokens => _controller.contextWindowTokens;
  int get estimatedContextTokens => _controller.estimatedContextTokens;
  bool get compacting => _controller.compacting;
  bool get hasCredential => _controller.hasCredential;
  AssistantPermissionMode get permissionMode => _controller.permissionMode;
  AssistantSpeechSettings get speechSettings => _controller.speechSettings;
  AssistantPersona get persona => _controller.persona;
  String get _effectiveSystemPrompt => _controller._effectiveSystemPrompt;
  bool get hasTranscriptionCredential => _controller.hasTranscriptionCredential;
  bool get supportsImages => _controller.supportsImages;
  String get modelProfileId => _controller.modelProfileId;
  String get sessionTitle => _controller.sessionTitle;
  String? get currentSessionId => _controller.currentSessionId;
  AssistantReference? get reference => _controller.reference;
  String? get errorMessage => _controller.errorMessage;
  String? get lastUserInput => _controller.lastUserInput;
  bool get localLoading => _controller.localLoading;
  String? get localScheduleDate => _controller.localScheduleDate;
  List<ScheduledMission>? get localSchedule => _controller.localSchedule;
  List<AssistantConversationSummary> get conversations =>
      _controller.conversations;
  List<AgentMessage> get transcript => _controller.transcript;
  SessionActivity get activity => _controller.activity;
  List<AssistantOperation> get operations => _controller.operations;
  bool get needsOutcomeResolution => _controller.needsOutcomeResolution;

  AgentConfiguration get _configuration {
    final base =
        _controller._baseConfiguration ?? AgentConfiguration.deepSeek();
    return _controller._settings.catalog.compileConfiguration(
      base: base,
      reasoningEfforts: _controller._settings.reasoningEfforts,
    );
  }

  Future<void> initialize() => _controller._initializeFuture ??= _initialize();

  Future<void> _initialize() async {
    if (_controller._initialized ||
        _controller._initializing ||
        _controller._closed) {
      return;
    }
    _controller._initializing = true;
    _controller._notifyListeners();
    AgentRuntime? runtime;
    try {
      _controller._settings = await _controller._settingsStore.load();
      if (_controller._closed) {
        return;
      }
      runtime = _buildRuntime();
      _controller._runtime = runtime;
      await _controller._refreshConversations();
      if (_controller._closed) {
        return;
      }
      if (_controller._conversations.isNotEmpty) {
        await _controller._openSession(_controller._conversations.first.id);
      }
      _controller._initialized = true;
      _controller._errorMessage = null;
    } catch (error) {
      _controller._initializeFuture = null;
      if (identical(_controller._runtime, runtime)) {
        await runtime?.close();
        _controller._runtime = null;
      }
      _controller._errorMessage = userErrorMessage(
        error,
        fallback: '助手初始化失败，请重试',
      );
    } finally {
      _controller._initializing = false;
      _controller._notifyListeners();
    }
  }

  AgentRuntime _buildRuntime() {
    final configuration = _configuration;
    return AgentRuntime(
      configuration: configuration,
      store: _controller._sessionStore,
      credentials: _controller._settingsStore.resolveCredential,
      tools: _controller._tools.tools,
      authorize: _controller._authorize,
      modelOverrides: _controller._overridesFor(configuration),
    );
  }

  Future<void> _rebuildRuntime({String? reopenSessionId}) async {
    await _controller._closeSession();
    await _controller._runtime?.close();
    _controller._settings = await _controller._settingsStore.load();
    _controller._runtime = _buildRuntime();
    if (reopenSessionId != null) {
      await _controller._openSession(reopenSessionId);
    }
  }

  Future<ProviderSaveReceipt> saveProvider({
    required ProviderConfig provider,
    required List<ProviderModel> models,
    Set<String> deletedProfileIds = const {},
    String? credential,
    bool clearCredential = false,
  }) => _updateConfiguration(
    () => _saveProvider(
      provider: provider,
      models: models,
      deletedProfileIds: Set.of(deletedProfileIds),
      credential: credential,
      clearCredential: clearCredential,
    ),
  );

  Future<ProviderSaveReceipt> _saveProvider({
    required ProviderConfig provider,
    required List<ProviderModel> models,
    Set<String> deletedProfileIds = const {},
    String? credential,
    bool clearCredential = false,
  }) async {
    final settings = _controller._settings;
    final catalog = settings.catalog;
    final warnings = <String>[];
    final previous = catalog.providers
        .where((item) => item.providerId == provider.providerId)
        .firstOrNull;
    final oldRef = previous?.credentialRef ?? provider.credentialRef;
    final newKey = clearCredential ? '' : credential?.trim() ?? '';
    final rotatesCredential = clearCredential || newKey.isNotEmpty;
    final savedProvider = provider.copyWith(
      credentialRef: rotatesCredential
          ? ProviderCatalog.credentialRefFor(const Uuid().v4())
          : oldRef,
    );

    for (final model in models) {
      if (model.providerId != provider.providerId) {
        throw ArgumentError(
          '模型 ${model.profileId} 不属于服务 ${provider.providerId}',
        );
      }
    }

    final incoming = {for (final model in models) model.profileId: model};
    final existing = catalog.modelsOfProvider(
      provider.providerId,
      includeArchived: true,
    );
    for (final id in deletedProfileIds) {
      if (incoming.containsKey(id) ||
          !existing.any((model) => model.profileId == id)) {
        throw ArgumentError('删除的模型不属于当前服务，或仍在保存列表中');
      }
      if (id == catalog.selection.defaultProfileId ||
          id == _controller._session?.modelProfileId) {
        throw StateError('请先切换默认模型或当前会话模型，再删除此模型');
      }
    }
    final mergedModels = [
      for (final model in existing)
        if (!deletedProfileIds.contains(model.profileId))
          incoming.remove(model.profileId) ?? model.copyWith(archived: true),
      ...incoming.values,
    ];

    final nextCatalog = ProviderCatalog(
      providers: [
        for (final item in catalog.providers)
          if (item.providerId != provider.providerId) item,
        savedProvider,
      ],
      models: [
        for (final item in catalog.models)
          if (item.providerId != provider.providerId) item,
        ...mergedModels,
      ],
      selection: catalog.selection.copyWith(
        clearSummary: deletedProfileIds.contains(
          catalog.selection.summaryProfileId,
        ),
      ),
    );

    if (nextCatalog.selection.defaultProfileId != null &&
        !nextCatalog.isSelectable(nextCatalog.selection.defaultProfileId)) {
      throw StateError('请先把默认模型切换到其他模型，再停用当前默认模型');
    }
    final currentModel = _controller._session?.modelProfileId;
    if (currentModel != null &&
        catalog.isSelectable(currentModel) &&
        !nextCatalog.isSelectable(currentModel)) {
      throw StateError('请先为当前会话选择其他模型，再停用该模型或服务');
    }

    final sessionId = _controller.currentSessionId;
    if (newKey.isNotEmpty) {
      await _controller._settingsStore.saveCredential(
        savedProvider.credentialRef,
        newKey,
      );
    }
    try {
      await _controller._settingsStore.saveCatalog(nextCatalog);
    } on Object {
      final AssistantSettings persisted;
      try {
        persisted = await _controller._settingsStore.load();
      } on Object {
        throw StateError('无法核实目录保存结果，凭据已保留，请重新打开模型设置');
      }
      if (jsonEncode(persisted.catalog.toJson()) ==
          jsonEncode(nextCatalog.toJson())) {
        warnings.add('保存返回异常，已读回确认新配置生效');
      } else {
        if (newKey.isNotEmpty) {
          try {
            await _controller._settingsStore.saveCredential(
              savedProvider.credentialRef,
              '',
            );
          } on Object {
            throw StateError('目录保存失败，旧配置仍生效，本次新 Key 清理失败，该引用未被使用');
          }
        }
        rethrow;
      }
    }

    try {
      await _rebuildRuntime(reopenSessionId: sessionId);
    } on Object {
      warnings.add('模型目录已保存，当前会话重载失败，请重新打开会话');
    }
    if (rotatesCredential &&
        !nextCatalog.providers.any((item) => item.credentialRef == oldRef)) {
      try {
        await _controller._settingsStore.saveCredential(oldRef, '');
      } on Object {
        warnings.add('新配置已生效，旧 Key 清理失败，该引用已停止使用');
      }
    }

    return ProviderSaveReceipt(
      providerId: provider.providerId,
      warnings: warnings,
    );
  }

  Future<ProviderSaveReceipt> deleteProvider(String providerId) =>
      _updateConfiguration(() async {
        final catalog = _controller._settings.catalog;
        final provider = catalog.providerOf(providerId);
        final removed = catalog
            .modelsOfProvider(providerId)
            .map((model) => model.profileId)
            .toSet();
        final next = catalog.copyWith(
          providers: catalog.providers
              .where((item) => item.providerId != providerId)
              .toList(),
          models: catalog.models
              .where((item) => item.providerId != providerId)
              .toList(),
          selection: catalog.selection.copyWith(
            clearDefault: removed.contains(catalog.selection.defaultProfileId),
            clearSummary: removed.contains(catalog.selection.summaryProfileId),
          ),
        );
        final store = _controller._settingsStore;
        final sessionId = _controller.currentSessionId;
        final warnings = <String>[];
        _controller._gateway.cancelIndependentRequests();
        try {
          await store.saveCatalog(next);
        } on Object {
          final AssistantSettings persisted;
          try {
            persisted = await store.load();
          } on Object {
            throw StateError('无法核实删除结果，凭据已保留，请重新打开模型设置');
          }
          if (jsonEncode(persisted.catalog.toJson()) !=
              jsonEncode(next.toJson())) {
            rethrow;
          }
        }
        try {
          await _rebuildRuntime(reopenSessionId: sessionId);
        } on Object {
          warnings.add('当前会话未能重新打开，请从历史进入');
        }
        if (!next.providers.any(
          (item) => item.credentialRef == provider.credentialRef,
        )) {
          try {
            await store.saveCredential(provider.credentialRef, '');
          } on Object {
            warnings.add('旧 Key 未能清理，已停止使用该引用');
          }
        }
        return ProviderSaveReceipt(providerId: providerId, warnings: warnings);
      });

  Future<void> setProviderArchived(String providerId, bool archived) =>
      _updateConfiguration(() async {
        final settings = _controller._settings;
        final catalog = settings.catalog;
        catalog.providerOf(providerId);
        if (archived) {
          final selectableDefaults = catalog
              .modelsOfProvider(providerId)
              .where(
                (model) =>
                    model.profileId == catalog.selection.defaultProfileId,
              );
          if (selectableDefaults.isNotEmpty) {
            throw StateError('请先把默认模型切换到其他服务，再停用该服务');
          }
          final sessionModelId = _controller._session?.modelProfileId;
          if (sessionModelId != null &&
              catalog.modelOfProfile(sessionModelId)?.providerId ==
                  providerId) {
            throw StateError('请先为当前会话选择其他模型，再停用该服务');
          }
        }
        final next = catalog.copyWith(
          providers: [
            for (final item in catalog.providers)
              item.providerId == providerId
                  ? item.copyWith(archived: archived)
                  : item,
          ],
        );
        await _controller._settingsStore.saveCatalog(next);
        await _reloadSettings();
      });

  Future<void> setModelArchived(String profileId, bool archived) =>
      _updateConfiguration(() async {
        final settings = _controller._settings;
        final catalog = settings.catalog;
        final model = catalog.modelOfProfile(profileId);
        if (model == null) {
          throw ArgumentError('不存在模型：$profileId');
        }
        if (archived) {
          if (catalog.selection.defaultProfileId == profileId) {
            throw StateError('请先把默认模型切换到其他模型，再停用该模型');
          }
          if (_controller._session?.modelProfileId == profileId) {
            throw StateError('请先为当前会话选择其他模型，再停用该模型');
          }
        }
        final next = catalog.copyWith(
          models: [
            for (final item in catalog.models)
              item.profileId == profileId
                  ? item.copyWith(archived: archived)
                  : item,
          ],
        );
        await _controller._settingsStore.saveCatalog(next);
        await _reloadSettings();
      });

  Future<void> setDefaultModels({required String? main, String? summary}) =>
      _updateConfiguration(() async {
        final settings = _controller._settings;
        final catalog = settings.catalog;
        if (main != null && !catalog.isSelectable(main)) {
          throw StateError('该模型已停用，不能设为默认模型');
        }
        if (main != null && !settings.profileHasCredential(main)) {
          throw StateError('该服务还没有配置凭据');
        }
        if (summary != null) {
          if (!catalog.isSelectable(summary)) {
            throw StateError('摘要模型已停用，请选择其他模型');
          }
          if (!settings.profileHasCredential(summary)) {
            throw StateError('摘要模型所属服务还没有配置凭据');
          }
        }
        await _controller._settingsStore.saveSelection(
          ModelSelection(defaultProfileId: main, summaryProfileId: summary),
        );
        await _reloadSettings();
      });

  Future<void> selectSessionModel(String profileId) =>
      _updateConfiguration(() async {
        final settings = _controller._settings;
        final catalog = settings.catalog;
        final session = _controller._session;
        if (session == null) {
          throw StateError('请先打开或新建一个会话');
        }
        if (!catalog.isSelectable(profileId)) {
          throw StateError('该模型已停用，请选择可用模型');
        }
        if (!settings.profileHasCredential(profileId)) {
          throw StateError('该服务还没有配置凭据');
        }
        final summary = _configuration.summaryModelProfile;
        if (session.modelProfileId == profileId &&
            session.summaryProfileId == summary) {
          return;
        }
        await session.selectModels(conversation: profileId, summary: summary);
        await _applyReasoningEffort();
      });

  Future<void> _applySummaryModel() async {
    final session = _controller._session;
    if (session == null ||
        !_controller._settings.catalog.isSelectable(session.modelProfileId)) {
      return;
    }
    final summary = _configuration.summaryModelProfile;
    if (summary != session.summaryProfileId) {
      await session.selectModels(summary: summary);
    }
  }

  Future<void> saveCredentialForProvider(String providerId, String value) =>
      _updateConfiguration(() async {
        final catalog = _controller._settings.catalog;
        await _saveProvider(
          provider: catalog.providerOf(providerId),
          models: catalog.modelsOfProvider(providerId),
          credential: value,
          clearCredential: value.trim().isEmpty,
        );
        await _controller._analysis?.resumeBlocked();
      });

  Future<void> setReasoningEffort(ReasoningEffort effort) =>
      _updateConfiguration(() async {
        final model = _controller._settings.catalog.modelOfProfile(
          modelProfileId,
        );
        if (model != null && !model.offers(effort)) {
          throw StateError('当前模型不提供该思考档位');
        }
        await _controller._settingsStore.saveReasoningEffort(
          modelProfileId,
          effort,
        );
        _controller._settings = await _controller._settingsStore.load();
        await _applyReasoningEffort();
      });

  Future<void> setRecentConversationSummaries(bool enabled) =>
      _updateConfiguration(() async {
        await _controller._settingsStore.saveRecentConversationSummaries(
          enabled,
        );
        _controller._settings = await _controller._settingsStore.load();
      });

  Future<void> _applyReasoningEffort() async {
    final session = _controller._session;
    if (session == null) {
      return;
    }
    if (_controller._settings.catalog.modelOfProfile(session.modelProfileId) ==
        null) {
      return;
    }
    final effort = _controller.reasoningEffortFor(session.modelProfileId);
    if (session.reasoningEffort != effort) {
      await session.configureGeneration(thinking: effort);
    }
  }

  Future<void> setPermissionMode(AssistantPermissionMode mode) =>
      _updateConfiguration(() async {
        await _controller._settingsStore.savePermissionMode(mode);
        await _reloadSettings();
      });

  Future<void> savePersona(AssistantPersona persona) =>
      _updateConfiguration(() async {
        persona.validate();
        await _controller._settingsStore.savePersona(persona);
        await _reloadSettings();
        if (_controller._session != null) {
          await _controller._session!.setSystemPrompt(_effectiveSystemPrompt);
        }
      });

  Future<void> saveSpeechSettings(
    AssistantSpeechSettings settings, {
    String? credential,
  }) => _updateConfiguration(() async {
    settings.validate();
    if (credential != null) {
      await _controller._settingsStore.saveCredential(
        'MISSIONBOOK_TRANSCRIPTION_API_KEY',
        credential,
      );
    }
    await _controller._settingsStore.saveSpeechSettings(settings);
    await _reloadSettings();
  });

  Future<T> _updateConfiguration<T>(Future<T> Function() update) async {
    if (!_controller._initialized && _controller._runtime == null) {
      await initialize();
    }
    _controller._ensureUsable();
    if (isRunning) {
      throw StateError('请先结束本轮，再修改助手设置');
    }
    _controller._configuring = true;
    final done = Completer<void>();
    _controller._configurationDone = done;
    _controller._notifyListeners();
    try {
      return await update();
    } finally {
      _controller._configuring = false;
      _controller._configurationDone = null;
      done.complete();
      if (!_controller._closed) {
        _controller._notifyListeners();
      }
    }
  }

  Future<void> _reloadSettings() async {
    _controller._settings = await _controller._settingsStore.load();
    await _applySummaryModel();
    await _controller._analysis?.resumeBlocked();
    _controller._errorMessage = null;
    _controller._notifyListeners();
  }
}

@visibleForTesting
AgentRuntime? assistantRuntimeForTesting(AssistantController controller) =>
    controller._runtime;

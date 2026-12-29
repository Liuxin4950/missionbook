part of 'assistant_controller.dart';

final class ProviderSaveReceipt {
  const ProviderSaveReceipt({required this.catalog, this.warnings = const []});

  final ProviderCatalog catalog;
  final List<String> warnings;
}

extension AssistantConfiguration on AssistantController {
  Future<void> _loadSettings() async {
    final settings = await _settingsStore.load();
    _settings = settings;
    _compiled = null;
  }

  Future<void> _initialize() async {
    if (_initialized || _initializing || _closed) {
      return;
    }
    _initializing = true;
    _notifyListeners();
    AgentRuntime? runtime;
    try {
      await _loadSettings();
      if (_closed) {
        return;
      }
      runtime = _buildRuntime();
      _runtime = runtime;
      await _sessions._refreshConversations();
      if (_closed) {
        return;
      }
      _sessions._errorMessage = null;
      if (_sessions._conversations.isNotEmpty) {
        await _sessions._openSession(_sessions._conversations.first.id);
      }
      _initialized = true;
    } catch (error) {
      _initializeFuture = null;
      if (identical(_runtime, runtime)) {
        await runtime?.close();
        _runtime = null;
      }
      _sessions._errorMessage = userErrorMessage(
        error,
        fallback: '助手初始化失败，请重试',
      );
    } finally {
      _initializing = false;
      _notifyListeners();
    }
  }

  AgentRuntime _buildRuntime() {
    final configuration = _configuration;
    final hasUnifiedSkill = _tools.tools.any(
      (tool) => tool.definition.name == 'skill',
    );
    return AgentRuntime(
      configuration: configuration,
      store: _sessionStore,
      credentials: _settingsStore.resolveCredential,
      tools: _tools.tools,
      skills: hasUnifiedSkill ? null : skills,
      authorize: _operationCoordinator._authorize,
      modelOverrides: _overridesFor(configuration),
    );
  }

  Future<void> _rebuildRuntime({String? reopenSessionId}) async {
    await _sessions._closeSession();
    await _runtime?.close();
    await _loadSettings();
    _runtime = _buildRuntime();
    if (reopenSessionId != null) {
      await _sessions._openSession(reopenSessionId);
    }
  }

  bool _sameCatalog(ProviderCatalog a, ProviderCatalog b) =>
      identical(a, b) || jsonEncode(a.toJson()) == jsonEncode(b.toJson());

  Future<ProviderCatalog> _catalogForEdit([ProviderCatalog? baseline]) async {
    final stored = await _settingsStore.readCatalog();
    if ((stored != null && !_sameCatalog(stored, providerCatalog)) ||
        (baseline != null && !_sameCatalog(baseline, providerCatalog))) {
      throw StateError('模型目录已发生变化，请重新加载助手后再编辑');
    }
    return providerCatalog;
  }

  Future<ProviderSaveReceipt> saveProvider({
    required ProviderConfig provider,
    required List<ProviderModel> models,
    required ProviderCatalog baseline,
    String? credential,
    bool clearCredential = false,
  }) => _updateConfiguration(() async {
    final catalog = await _catalogForEdit(baseline);
    final previous = catalog.findProvider(provider.providerId);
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

    final remaining = {for (final model in models) model.profileId};
    final deleted = {
      for (final old in catalog.modelsOfProvider(provider.providerId))
        if (!remaining.contains(old.profileId)) old.profileId,
    };
    if (deleted.contains(catalog.selection.defaultProfileId) ||
        deleted.contains(_sessions.active?.modelProfileId)) {
      throw StateError('请先切换默认模型或当前会话模型，再删除此模型');
    }
    final nextCatalog = ProviderCatalog(
      providers: [
        for (final item in catalog.providers)
          if (item.providerId != provider.providerId) item,
        savedProvider,
      ],
      models: [
        for (final item in catalog.models)
          if (item.providerId != provider.providerId) item,
        ...models,
      ],
      selection: catalog.selection.copyWith(
        clearSummary: deleted.contains(catalog.selection.summaryProfileId),
      ),
    );

    if (nextCatalog.selection.defaultProfileId != null &&
        !nextCatalog.isSelectable(nextCatalog.selection.defaultProfileId)) {
      throw StateError('请先把默认模型切换到其他模型，再停用当前默认模型');
    }
    final currentModel = _sessions.active?.modelProfileId;
    if (currentModel != null &&
        catalog.isSelectable(currentModel) &&
        !nextCatalog.isSelectable(currentModel)) {
      throw StateError('请先为当前会话选择其他模型，再停用该模型或服务');
    }

    if (newKey.isNotEmpty) {
      await _settingsStore.saveCredential(savedProvider.credentialRef, newKey);
    }
    return _commitProvider(
      nextCatalog,
      previousRef: rotatesCredential ? previous?.credentialRef : null,
      stagedRef: newKey.isEmpty ? null : savedProvider.credentialRef,
    );
  });

  /// 保存和删除共用提交顺序。写入结果不明时先核对，不能清理仍在使用的凭据。
  Future<ProviderSaveReceipt> _commitProvider(
    ProviderCatalog next, {
    String? previousRef,
    String? stagedRef,
  }) async {
    final sessionId = currentSessionId;
    final warnings = <String>[];
    try {
      await _settingsStore.saveCatalog(next);
    } catch (_) {
      final ProviderCatalog? stored;
      try {
        stored = await _settingsStore.readCatalog();
      } catch (_) {
        throw StateError('无法核实目录保存结果，凭据已保留，请重新打开模型设置');
      }
      if (stored == null || !_sameCatalog(stored, next)) {
        if (stagedRef != null &&
            stored != null &&
            !stored.providers.any((p) => p.credentialRef == stagedRef)) {
          try {
            await _settingsStore.saveCredential(stagedRef, '');
          } catch (_) {
            throw StateError('目录保存失败，本次新 Key 清理失败，该引用未被使用');
          }
        }
        rethrow;
      }
      warnings.add('保存返回异常，已读回确认新配置生效');
    }
    try {
      await _rebuildRuntime(reopenSessionId: sessionId);
      if (sessionId != null) {
        await _applyReasoningEffort();
      }
    } catch (_) {
      warnings.add('模型目录已保存，当前会话重载失败，请重新打开会话');
    }
    if (previousRef != null &&
        !next.providers.any((p) => p.credentialRef == previousRef)) {
      try {
        await _settingsStore.saveCredential(previousRef, '');
      } catch (_) {
        warnings.add('新配置已生效，旧 Key 清理失败，该引用已停止使用');
      }
    }
    return ProviderSaveReceipt(catalog: next, warnings: warnings);
  }

  Future<ProviderSaveReceipt> deleteProvider(String providerId) =>
      _updateConfiguration(() async {
        final catalog = await _catalogForEdit();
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
        _gateway.cancelIndependentRequests();
        return _commitProvider(next, previousRef: provider.credentialRef);
      });

  Future<void> restoreModel(String profileId) => _updateConfiguration(() async {
    final catalog = await _catalogForEdit();
    final model = catalog.modelOfProfile(profileId);
    if (model == null) throw ArgumentError('不存在模型：$profileId');
    if (!model.archived) return;
    await _settingsStore.saveCatalog(
      catalog.copyWith(
        models: [
          for (final item in catalog.models)
            if (item == model) item.copyWith(archived: false) else item,
        ],
      ),
    );
    await _reloadSettings();
  });

  Future<void> setDefaultModels({required String? main, String? summary}) =>
      _updateConfiguration(() async {
        final settings = _settings;
        final catalog = await _catalogForEdit();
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
        await _settingsStore.saveCatalog(
          catalog.copyWith(
            selection: ModelSelection(
              defaultProfileId: main,
              summaryProfileId: summary,
            ),
          ),
        );
        await _reloadSettings();
        // 默认模型属于运行时配置：不重建运行时，新会话仍会用旧模型。
        await _rebuildRuntime(reopenSessionId: currentSessionId);
      });

  Future<void> selectSessionModel(String profileId) async {
    final sessionId = currentSessionId;
    if (isRunning && sessionId != null) {
      final settings = _settings;
      if (!settings.catalog.isSelectable(profileId)) {
        throw StateError('该模型已停用，请选择可用模型');
      }
      if (!settings.profileHasCredential(profileId)) {
        throw StateError('该服务还没有配置凭据');
      }
      if (profileId == _sessions.active?.modelProfileId) {
        _nextTurnModelSelections.remove(sessionId);
      } else {
        _nextTurnModelSelections[sessionId] = profileId;
      }
      _notifyListeners();
      return;
    }
    await _updateConfiguration(() async {
      final settings = _settings;
      final catalog = settings.catalog;
      final session = _sessions.active;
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
  }

  /// 在新一轮开始前应用生成期间暂存的模型选择。
  Future<void> _applyNextTurnSettings(AgentSession session) async {
    final selected = _nextTurnModelSelections[session.id];
    final queuedEffort = _nextTurnReasoningSelections[session.id];
    if (selected == null && queuedEffort == null) return;
    if (selected != null &&
        (!_settings.catalog.isSelectable(selected) ||
            !_settings.profileHasCredential(selected))) {
      _nextTurnModelSelections.remove(session.id);
      throw StateError('已暂存的模型不可用，请重新选择模型');
    }
    if (selected != null) {
      await session.selectModels(
        conversation: selected,
        summary: _configuration.summaryModelProfile,
      );
    }
    final profileId = selected ?? session.modelProfileId;
    final effort = queuedEffort ?? reasoningEffortFor(profileId);
    if (session.reasoningEffort != effort ||
        session.outputTokens != session.modelProfile.maxOutputTokens) {
      await session.configureGeneration(
        thinking: effort,
        clearMaxOutputTokens: true,
      );
    }
    _nextTurnModelSelections.remove(session.id);
    _nextTurnReasoningSelections.remove(session.id);
    _notifyListeners();
  }

  Future<void> _applySummaryModel() async {
    final session = _sessions.active;
    if (session == null ||
        !_settings.catalog.isSelectable(session.modelProfileId)) {
      return;
    }
    final summary = _configuration.summaryModelProfile;
    if (summary != session.summaryProfileId) {
      await session.selectModels(summary: summary);
    }
  }

  Future<void> setReasoningEffort(ReasoningEffort effort) async {
    if (isRunning) {
      final selectedProfileId = modelProfileId;
      final model = _settings.catalog.modelOfProfile(selectedProfileId);
      if (model != null && !model.offers(effort)) {
        throw StateError('当前模型不提供该思考档位');
      }
      await _settingsStore.saveReasoningEffort(selectedProfileId, effort);
      final sessionId = currentSessionId;
      if (sessionId != null) {
        _nextTurnReasoningSelections[sessionId] = effort;
      }
      await _loadSettings();
      if (!_closed) _notifyListeners();
      return;
    }
    await _updateConfiguration(() async {
      final model = _settings.catalog.modelOfProfile(modelProfileId);
      if (model != null && !model.offers(effort)) {
        throw StateError('当前模型不提供该思考档位');
      }
      await _settingsStore.saveReasoningEffort(modelProfileId, effort);
      await _loadSettings();
      await _applyReasoningEffort();
    });
  }

  Future<void> setRecentConversationSummaries(bool enabled) =>
      _updateConfiguration(() async {
        await _settingsStore.saveRecentConversationSummaries(enabled);
        await _loadSettings();
      });

  Future<void> _applyReasoningEffort() async {
    final session = _sessions.active;
    if (session == null) {
      return;
    }
    if (_settings.catalog.modelOfProfile(session.modelProfileId) == null) {
      return;
    }
    final effort = reasoningEffortFor(session.modelProfileId);
    if (session.reasoningEffort != effort ||
        session.outputTokens != session.modelProfile.maxOutputTokens) {
      await session.configureGeneration(
        thinking: effort,
        clearMaxOutputTokens: true,
      );
    }
  }

  Future<void> setPermissionMode(AssistantPermissionMode mode) =>
      _updateConfiguration(() async {
        if (mode == permissionMode) return;
        await _settingsStore.savePermissionMode(mode);
        _settings = _settings.copyWith(permissionMode: mode);
      });

  Future<void> saveExecutionPolicy(AssistantExecutionPolicy policy) =>
      _updateConfiguration(() async {
        policy.validate();
        final sessionId = currentSessionId;
        await _settingsStore.saveExecutionPolicy(policy);
        await _rebuildRuntime(reopenSessionId: sessionId);
        if (sessionId != null) {
          await _applyReasoningEffort();
        }
      });

  AssistantPlanningStrategy get planningStrategy => _settings.planningStrategy;
  PlanningMessageMode get planningMessageMode => _settings.planningMessageMode;

  Future<void> savePlanningMessageMode(PlanningMessageMode mode) async {
    if (mode == _settings.planningMessageMode) return;
    await _settingsStore.savePlanningMessageMode(mode);
    _settings = _settings.copyWith(planningMessageMode: mode);
    if (!_closed) _notifyListeners();
  }

  AssistantPlanningAuthorization? get planningAuthorization =>
      _settings.planningAuthorization;

  Future<void> savePlanningStrategy(AssistantPlanningStrategy strategy) async {
    await _settingsStore.savePlanningStrategy(strategy);
    _settings = _settings.copyWith(planningStrategy: strategy);
    if (!_closed) _notifyListeners();
  }

  Future<void> savePlanningAuthorization(
    AssistantPlanningAuthorization? authorization,
  ) async {
    authorization?.validate();
    await _settingsStore.savePlanningAuthorization(authorization);
    _settings = authorization == null
        ? _settings.copyWith(clearPlanningAuthorization: true)
        : _settings.copyWith(planningAuthorization: authorization);
    if (authorization == null ||
        authorization.revoked ||
        !authorization.confirmed) {
      _interactions.invalidateProposalAuthorization(authorization?.id);
    }
    if (!_closed) _notifyListeners();
  }

  Future<void> savePersona(
    AssistantPersona persona, {
    String source = 'user',
  }) => _updateConfiguration(() async {
    persona.validate();
    await _settingsStore.savePersona(persona, source: source);
    await _reloadSettings();
    final session = _sessions.active;
    if (session != null && !session.hasOpenTurn) {
      await session.invalidateToolResults(
        toolNames: const {
          'persona',
          'skill',
          'getAssistantPersona',
          'loadSkill',
        },
        persist: false,
      );
      if (session.systemPrompt != _effectiveSystemPrompt) {
        await session.setSystemPrompt(_effectiveSystemPrompt);
      }
    }
  });

  Future<List<AssistantPersonaRevision>> readPersonaHistory() {
    final store = _settingsStore;
    return store is AssistantPersonaHistoryStore
        ? (store as AssistantPersonaHistoryStore).readPersonaHistory()
        : Future.value(const []);
  }

  Future<void> saveSpeechSettings(
    AssistantSpeechSettings settings, {
    String? credential,
  }) => _updateConfiguration(() async {
    settings.validate();
    if (credential != null) {
      await _settingsStore.saveCredential(
        'MISSIONBOOK_TRANSCRIPTION_API_KEY',
        credential,
      );
    }
    await _settingsStore.saveSpeechSettings(settings);
    await _reloadSettings();
  });

  Future<void> saveCallSettings(AssistantCallSettings settings) =>
      _updateConfiguration(() async {
        await _settingsStore.saveCallSettings(settings);
        await _reloadSettings();
      });

  Future<void> saveTtsSettings(
    AssistantTtsSettings settings, {
    String? credentialRef,
    String? credentialValue,
    bool clearCredential = false,
    String? customHeaders,
    bool clearCustomHeaders = false,
  }) => _updateConfiguration(() async {
    settings.validate();
    final ref = credentialRef ?? settings.activeCredentialRef;
    if (ref != null && ref.startsWith(AppStorageKeys.ttsCredentialPrefix)) {
      if (clearCredential) {
        await _settingsStore.saveCredential(ref, '');
      } else if (credentialValue != null && credentialValue.trim().isNotEmpty) {
        await _settingsStore.saveCredential(ref, credentialValue.trim());
      }
    }
    if (clearCustomHeaders) {
      await _settingsStore.saveCredential(
        AppStorageKeys.ttsCustomHeadersRef,
        '',
      );
    } else if (customHeaders != null && customHeaders.trim().isNotEmpty) {
      await _settingsStore.saveCredential(
        AppStorageKeys.ttsCustomHeadersRef,
        customHeaders.trim(),
      );
    }
    await _settingsStore.saveTtsSettings(settings);
    await _reloadSettings();
  });

  /// 仅供语音输出引擎读取 TTS 独立凭据（严禁越权读取聊天模型凭据）。
  Future<String?> resolveTtsCredential(String ref) async {
    if (!ref.startsWith(AppStorageKeys.ttsCredentialPrefix)) return null;
    return _settingsStore.resolveCredential(ref);
  }

  /// 仅当用户显式开启 DeepSeek 语音复用模型 Key 时，返回已配置的 DeepSeek 服务商 Key。
  Future<String?> resolveDeepSeekModelKeyForTts() async {
    for (final provider in _settings.catalog.providers) {
      if (provider.archived) continue;
      if (provider.modelProvider == 'deepseek' ||
          provider.providerId.startsWith('deepseek')) {
        final key = await _settingsStore.resolveCredential(
          provider.credentialRef,
        );
        if (key != null && key.trim().isNotEmpty) return key.trim();
      }
    }
    return null;
  }

  Future<T> _updateConfiguration<T>(Future<T> Function() update) async {
    if (!_initialized && _runtime == null) {
      await (_initializeFuture ??= _initialize());
    }
    _sessions._ensureUsable();
    if (isRunning) {
      throw StateError('请先结束本轮，再修改助手设置');
    }
    final done = Completer<void>();
    _configurationDone = done;
    _notifyListeners();
    try {
      return await update();
    } finally {
      _configurationDone = null;
      done.complete();
      if (!_closed) {
        _notifyListeners();
      }
    }
  }

  Future<void> _reloadSettings() async {
    await _loadSettings();
    await _applySummaryModel();
    if (onAnalysisResumed case final resume?) {
      await resume();
    } else {
      await _analysis?.resumeBlocked();
    }
    _sessions._errorMessage = null;
  }
}

@visibleForTesting
AgentRuntime? assistantRuntimeForTesting(AssistantController controller) =>
    controller._runtime;

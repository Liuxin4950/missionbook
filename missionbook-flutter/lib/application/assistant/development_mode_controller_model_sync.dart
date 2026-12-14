part of 'development_mode_controller.dart';

extension _DevelopmentModeModelSync on DevelopmentModeController {
  Future<bool> _syncModels() {
    final running = _models.syncOperation;
    if (running != null) return running;
    final operation = _performSyncModelsUntilCurrent();
    _models.syncOperation = operation;
    return operation.whenComplete(() {
      if (identical(_models.syncOperation, operation)) {
        _models.syncOperation = null;
      }
    });
  }

  Future<bool> _performSyncModelsUntilCurrent() async {
    while (!_conn.disposed) {
      final client = _conn.client;
      if (client == null) return false;
      final generation = _models.modelSyncGeneration;
      final sessionId = _sess.currentSessionId;
      final result = await _performSyncModels();
      if (identical(client, _conn.client) &&
          generation == _models.modelSyncGeneration &&
          sessionId == _sess.currentSessionId) {
        return result;
      }
      if (_conn.client == null) return false;
    }
    return false;
  }

  Future<bool> _performSyncModels({
    ProviderModel? requested,
    String? effort,
  }) async {
    final client = _conn.client;
    final config = _models.modelConfig;
    final configGeneration = _models.modelSyncGeneration;
    final connectionGeneration = _conn.connectionGeneration;
    final sessionIdAtStart = _sess.currentSessionId;
    bool current() =>
        !_conn.disposed &&
        identical(client, _conn.client) &&
        connectionGeneration == _conn.connectionGeneration &&
        configGeneration == _models.modelSyncGeneration &&
        sessionIdAtStart == _sess.currentSessionId;
    if (client == null) return false;
    if (!_st.settings.syncModelsToDsh && requested == null && effort == null) {
      _models.modelWarning = null;
      _models.modelsDirty = false;
      return true;
    }
    if (_sess.awaitingRestoredModel) {
      _models.modelWarning = '正在等待 DSH 恢复会话模型';
      _models.modelsDirty = true;
      return false;
    }
    if (config == null) {
      _models.modelWarning = '助手还没有可用的共享模型，请先在助手设置中配置模型与 Key';
      _models.modelsDirty = true;
      _notify();
      return false;
    }
    _models.syncingModels = true;
    _notify();
    try {
      final cachedCatalog = _models.hostModels;
      final fastTarget = requested ?? _targetModel(config);
      final useCachedProviders =
          _models.providersSynced &&
          !_models.modelsDirty &&
          cachedCatalog != null &&
          fastTarget != null &&
          findDevelopmentModel(cachedCatalog, fastTarget) != null;
      late final ModelCatalog catalog;
      final missingCredentials = <String>{};
      if (useCachedProviders) {
        catalog = cachedCatalog;
      } else {
        final grouped = <ProviderConfig, List<ProviderModel>>{};
        for (final model in config.models) {
          final provider = config.providerOf(model);
          if (provider == null || provider.archived || model.archived) continue;
          (grouped[provider] ??= []).add(model);
        }
        if (grouped.isEmpty) {
          await _removeSharedProviders(client);
          _models.modelWarning = '助手还没有可用的共享模型，请先在助手设置中配置模型与 Key';
          _models.modelsDirty = true;
          _models.providersSynced = false;
          return false;
        }
        final initial = await client.providerSettings();
        if (initial == null) {
          _models.modelWarning = '本机 DSH 没有提供模型服务适配器';
          _models.modelsDirty = true;
          _models.providersSynced = false;
          return false;
        }
        var settings = initial;
        var revision = settings.revision;
        final activeRoutes = <String>{};
        for (final entry in grouped.entries) {
          final provider = entry.key;
          final profile = buildDevelopmentProviderProfile(
            provider,
            entry.value,
          );
          activeRoutes.add(profile.route);
          final existing = settings.byRoute(profile.route);
          if (existing == null || !_providerMatches(existing, profile)) {
            settings = await client.saveProvider(
              profile,
              expectedRevision: revision,
            );
            revision = settings.revision;
          }
          final ref = developmentCredentialRef(provider);
          if (provider.requiresCredential) {
            final key = (await _resolveCredential(provider))?.trim();
            if (key == null || key.isEmpty) {
              missingCredentials.add(provider.providerId);
              await _clearCredentialIfConfigured(client, ref);
            } else if (_models.lastResolvedKeys[ref] != key) {
              await client.setProviderKey(key, ref: ref);
              _models.lastResolvedKeys[ref] = key;
            }
          } else {
            await _clearCredentialIfConfigured(client, ref);
          }
        }
        for (final profile in settings.profiles) {
          if (!profile.route.startsWith('mb-') ||
              activeRoutes.contains(profile.route)) {
            continue;
          }
          settings = await client.removeProvider(
            profile.route,
            expectedRevision: revision,
          );
          revision = settings.revision;
          await _clearCredentialIfConfigured(
            client,
            deriveProviderKeyRef(profile.route),
          );
        }
        catalog = await client.listModels();
        if (!current()) return false;
        _models.hostModels = catalog;
      }
      final target = requested ?? _targetModel(config);
      final targetInfo = target == null
          ? null
          : findDevelopmentModel(catalog, target);
      if (target == null ||
          targetInfo == null ||
          missingCredentials.contains(target.providerId)) {
        _models.modelWarning = missingCredentials.contains(target?.providerId)
            ? '当前模型的服务缺少 Key，请先在助手设置中补全'
            : '当前模型在开发环境中不可用，请检查助手模型设置';
        _models.modelsDirty = true;
        _models.providersSynced = false;
        return false;
      }
      _models.providersSynced = missingCredentials.isEmpty;
      if (sessionIdAtStart != null) {
        final provider = config.providerOf(target);
        if (provider == null) {
          _models.modelWarning = '模型的服务配置已失效';
          _models.modelsDirty = true;
          return false;
        }
        final offered = _offeredEfforts(target, targetInfo);
        if (effort != null && !offered.contains(effort)) {
          throw StateError('当前模型不再提供该思考档位');
        }
        final active = missionBookModelForSelection(
          config,
          _models.activeModelSelection,
        );
        final sameModel = active?.profileId == target.profileId;
        final candidates = [
          effort,
          if (sameModel) _models.activeModelSelection?.reasoningEffort,
          if (!sameModel && _st.settings.modelProfileId == target.profileId)
            _st.settings.reasoningEffort,
          target.reasoningEffort.name,
          targetInfo.defaultEffort,
          ...offered,
        ];
        final route = developmentProviderRoute(provider.providerId);
        final keepHostDefault =
            sameModel &&
            effort == null &&
            _models.activeModelSelection?.reasoningEffort == null;
        final selectedEffort = keepHostDefault
            ? null
            : candidates
                  .whereType<String>()
                  .where(offered.contains)
                  .firstOrNull;
        final selection = await client.setModel(
          sessionIdAtStart,
          provider: route,
          model: target.modelId,
          reasoningEffort: selectedEffort,
        );
        if (!current()) return false;
        _models.activeModelSelection = selection;
        if (selection.provider != route ||
            selection.model != target.modelId ||
            selection.reasoningEffort != selectedEffort) {
          throw StateError('DSH 返回的模型或思考档位与请求不一致');
        }
      }
      _models.modelWarning = null;
      _models.modelsDirty = false;
      return true;
    } catch (error) {
      if (!current()) return false;
      _models.modelWarning = describeError(error);
      _models.modelsDirty = true;
      _models.providersSynced = false;
      return false;
    } finally {
      _models.syncingModels = false;
      _notify();
    }
  }

  bool _providerMatches(ProviderProfile existing, ProviderProfile next) =>
      existing.displayName == next.displayName &&
      existing.api == next.api &&
      existing.baseUrl == next.baseUrl &&
      existing.apiKeyEnv == next.apiKeyEnv &&
      listEquals(
        existing.models.map(_modelSpecKey).toList(),
        next.models.map(_modelSpecKey).toList(),
      );
  String _modelSpecKey(ProviderModelSpec spec) => [
    spec.id,
    spec.name ?? '',
    spec.contextWindow?.toString() ?? '',
    spec.maxTokens?.toString() ?? '',
    (spec.input ?? const []).join(','),
    spec.extra['reasoningEfforts']?.toString() ?? '',
  ].join('|');
  Future<void> _clearCredentialIfConfigured(
    DshClient client,
    String ref,
  ) async {
    _models.lastResolvedKeys.remove(ref);
    try {
      final statuses = await client.describeCredentials([ref]);
      final status = statuses[ref];
      if (status?.configured == true && status?.writable == true) {
        await client.clearProviderKey(ref: ref);
      }
    } catch (_) {}
  }

  Future<void> _removeSharedProviders(DshClient client) async {
    final initial = await client.providerSettings();
    if (initial == null) return;
    var settings = initial;
    while (true) {
      final target = settings.profiles
          .where((profile) => profile.route.startsWith('mb-'))
          .firstOrNull;
      if (target == null) return;
      settings = await client.removeProvider(
        target.route,
        expectedRevision: settings.revision,
      );
      await _clearCredentialIfConfigured(
        client,
        deriveProviderKeyRef(target.route),
      );
    }
  }
}

part of 'development_mode_controller.dart';

/// 开发模式的模型目录、Provider 配置与凭据同步逻辑，归属同一状态所有者。
extension _DevelopmentModeModelSync on DevelopmentModeController {
  Future<bool> _syncModels() {
    final running = _syncOperation;
    if (running != null) return running;
    final operation = _performSyncModelsUntilCurrent();
    _syncOperation = operation;
    return operation.whenComplete(() {
      if (identical(_syncOperation, operation)) _syncOperation = null;
    });
  }

  Future<bool> _performSyncModelsUntilCurrent() async {
    while (!_disposed) {
      final client = _client;
      if (client == null) return false;
      final generation = _modelSyncGeneration;
      final sessionId = _currentSessionId;
      final result = await _performSyncModels();
      if (identical(client, _client) &&
          generation == _modelSyncGeneration &&
          sessionId == _currentSessionId) {
        return result;
      }
      if (_client == null) return false;
    }
    return false;
  }

  Future<bool> _performSyncModels({
    ProviderModel? requested,
    String? effort,
  }) async {
    final client = _client;
    final config = _modelConfig;
    final configGeneration = _modelSyncGeneration;
    final connectionGeneration = _connectionGeneration;
    final sessionIdAtStart = _currentSessionId;
    bool current() =>
        !_disposed &&
        identical(client, _client) &&
        connectionGeneration == _connectionGeneration &&
        configGeneration == _modelSyncGeneration &&
        sessionIdAtStart == _currentSessionId;
    if (client == null) return false;
    if (!_settings.syncModelsToDsh && requested == null && effort == null) {
      _modelWarning = null;
      _modelsDirty = false;
      return true;
    }
    if (_awaitingRestoredModel) {
      _modelWarning = '正在等待 DSH 恢复会话模型';
      _modelsDirty = true;
      return false;
    }
    if (config == null) {
      _modelWarning = '助手还没有可用的共享模型，请先在助手设置中配置模型与 Key';
      _modelsDirty = true;
      _notify();
      return false;
    }
    _syncingModels = true;
    _notify();
    try {
      final cachedCatalog = _hostModels;
      final fastTarget = requested ?? _targetModel(config);
      final useCachedProviders =
          _providersSynced &&
          !_modelsDirty &&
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
          // 用户在助手设置里删除了全部模型：同步清除 DSH 中由 MissionBook
          // 创建的 provider 与凭据，避免旧模型继续可用。
          await _removeSharedProviders(client);
          _modelWarning = '助手还没有可用的共享模型，请先在助手设置中配置模型与 Key';
          _modelsDirty = true;
          _providersSynced = false;
          return false;
        }

        final initial = await client.providerSettings();
        if (initial == null) {
          _modelWarning = '本机 DSH 没有提供模型服务适配器';
          _modelsDirty = true;
          _providersSynced = false;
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
            } else if (_lastResolvedKeys[ref] != key) {
              await client.setProviderKey(key, ref: ref);
              _lastResolvedKeys[ref] = key;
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
        _hostModels = catalog;
      }

      final target = requested ?? _targetModel(config);
      final targetInfo = target == null
          ? null
          : findDevelopmentModel(catalog, target);
      if (target == null ||
          targetInfo == null ||
          missingCredentials.contains(target.providerId)) {
        _modelWarning = missingCredentials.contains(target?.providerId)
            ? '当前模型的服务缺少 Key，请先在助手设置中补全'
            : '当前模型在开发环境中不可用，请检查助手模型设置';
        _modelsDirty = true;
        _providersSynced = false;
        return false;
      }
      _providersSynced = missingCredentials.isEmpty;

      if (sessionIdAtStart != null) {
        final provider = config.providerOf(target);
        if (provider == null) {
          _modelWarning = '模型的服务配置已失效';
          _modelsDirty = true;
          return false;
        }
        final offered = _offeredEfforts(target, targetInfo);
        if (effort != null && !offered.contains(effort)) {
          throw StateError('当前模型不再提供该思考档位');
        }
        final active = missionBookModelForSelection(
          config,
          _activeModelSelection,
        );
        final sameModel = active?.profileId == target.profileId;
        final candidates = [
          effort,
          if (sameModel) _activeModelSelection?.reasoningEffort,
          if (!sameModel && _settings.modelProfileId == target.profileId)
            _settings.reasoningEffort,
          target.reasoningEffort.name,
          targetInfo.defaultEffort,
          ...offered,
        ];
        final route = developmentProviderRoute(provider.providerId);
        // 恢复时空档位也属于会话选择，DSH 会自行使用服务端默认值。
        final keepHostDefault =
            sameModel &&
            effort == null &&
            _activeModelSelection?.reasoningEffort == null;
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
        _activeModelSelection = selection;
        if (selection.provider != route ||
            selection.model != target.modelId ||
            selection.reasoningEffort != selectedEffort) {
          throw StateError('DSH 返回的模型或思考档位与请求不一致');
        }
      }
      _modelWarning = null;
      _modelsDirty = false;
      return true;
    } catch (error) {
      if (!current()) return false;
      _modelWarning = describeError(error);
      _modelsDirty = true;
      _providersSynced = false;
      return false;
    } finally {
      _syncingModels = false;
      _notify();
    }
  }

  bool _providerMatches(ProviderProfile existing, ProviderProfile next) {
    if (existing.displayName != next.displayName ||
        existing.api != next.api ||
        existing.baseUrl != next.baseUrl ||
        existing.apiKeyEnv != next.apiKeyEnv ||
        existing.models.length != next.models.length) {
      return false;
    }
    for (var index = 0; index < next.models.length; index++) {
      final left = _modelSpecKey(existing.models[index]);
      final right = _modelSpecKey(next.models[index]);
      if (left != right) return false;
    }
    return true;
  }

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
    _lastResolvedKeys.remove(ref);
    try {
      final statuses = await client.describeCredentials([ref]);
      final status = statuses[ref];
      if (status?.configured == true && status?.writable == true) {
        await client.clearProviderKey(ref: ref);
      }
    } catch (_) {
      // 凭据不存在或不可写时无需清理。
    }
  }

  /// 删除 MissionBook 创建的全部 provider 和凭据（用户清空了模型目录时）。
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

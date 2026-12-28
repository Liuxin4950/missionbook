part of 'development_mode_controller.dart';

extension _DevelopmentModeModelSync on DevelopmentModeController {
  Future<bool> _syncModels({bool applyToSession = false}) {
    final running = _models.syncOperation;
    if (running != null) {
      if (!applyToSession || _models.applyingSelection) return running;
      // 后台只同步了服务目录，发送仍须确认会话模型。
      final session = _activeSession;
      return running.then((ok) => ok && session == _activeSession
          ? _syncModels(applyToSession: true)
          : false);
    }
    _models.applyingSelection = applyToSession;
    final operation = _performSyncModelsUntilCurrent(applyToSession);
    _models.syncOperation = operation;
    return operation.whenComplete(() {
      if (identical(_models.syncOperation, operation)) {
        _models.syncOperation = null;
      }
    });
  }

  Future<bool> _performSyncModelsUntilCurrent(bool applyToSession) async {
    final requestedSession = _activeSession;
    while (!_conn.disposed) {
      final client = _conn.client;
      if (client == null) return false;
      final generation = _models.modelSyncGeneration;
      final sessionId = _sess.currentSessionId;
      final result = await _performSyncModels(
        applyToSession: applyToSession && requestedSession == _activeSession,
      );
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
    bool applyToSession = true,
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
      if (_models.hostProviderSettings == null) {
        try {
          final loaded = await client.providerSettings();
          if (current()) _models.hostProviderSettings = loaded;
        } catch (_) {}
      }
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
        for (final (:provider, :model) in config.choices) {
          (grouped[provider] ??= []).add(model);
        }
        final initial = await client.providerSettings();
        if (!current()) return false;
        if (initial == null && grouped.isNotEmpty) {
          throw StateError('本机 DSH 没有提供模型服务适配器');
        }
        var settings = initial;
        final activeRoutes = <String>{};
        for (final entry in grouped.entries) {
          final provider = entry.key;
          final profile = buildDevelopmentProviderProfile(
            provider,
            entry.value,
          );
          activeRoutes.add(profile.route);
          if (!current()) return false;
          final existing = settings!.byRoute(profile.route);
          if (existing == null ||
              !developmentProviderProfilesEqual(existing, profile)) {
            settings = await client.saveProvider(
              profile,
              expectedRevision: settings.revision,
            );
            if (!current()) return false;
          }
          final ref = developmentCredentialRef(provider);
          if (provider.requiresCredential) {
            final key = (await _resolveCredential(provider))?.trim();
            if (!current()) return false;
            if (key == null || key.isEmpty) {
              missingCredentials.add(provider.providerId);
              await _clearCredentialIfConfigured(client, ref);
            } else if (_models.lastResolvedKeys[ref] != key) {
              _models.lastResolvedKeys.remove(ref);
              await client.setProviderKey(key, ref: ref);
              if (!current()) return false;
              _models.lastResolvedKeys[ref] = key;
            }
          } else {
            await _clearCredentialIfConfigured(client, ref);
          }
        }
        for (final profile in settings?.profiles ?? const <ProviderProfile>[]) {
          if (!current()) return false;
          if (!profile.route.startsWith('mb-') ||
              activeRoutes.contains(profile.route)) {
            continue;
          }
          settings = await client.removeProvider(
            profile.route,
            expectedRevision: settings!.revision,
          );
          if (!current()) return false;
          await _clearCredentialIfConfigured(
            client,
            deriveProviderKeyRef(profile.route),
          );
        }
        if (!current()) return false;
        _models.hostProviderSettings = settings;
        if (grouped.isEmpty) {
          _models.modelWarning = '助手还没有可用的共享模型，请先在助手设置中配置模型与 Key';
          _models.modelsDirty = true;
          _models.providersSynced = false;
          return false;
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
      if (applyToSession && sessionIdAtStart != null) {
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
        final route = developmentProviderRoute(target.providerId);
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
        final previous = _models.activeModelSelection;
        final selection = previous != null &&
            previous.provider == route &&
            previous.model == target.modelId &&
            previous.reasoningEffort == selectedEffort
            ? previous
            : await client.setModel(
                sessionIdAtStart,
                provider: route,
                model: target.modelId,
                reasoningEffort: selectedEffort,
              );
        if (!current()) return false;
        if (selection.provider != route ||
            selection.model != target.modelId ||
            selection.reasoningEffort != selectedEffort) {
          throw StateError('DSH 返回的模型或思考档位与请求不一致');
        }
        _models.activeModelSelection = selection;
        if (requested != null) _sess.issue = null;
      }
      _models.modelWarning = null;
      _models.modelsDirty = false;
      return true;
    } catch (error) {
      if (!current()) return false;
      if (DevelopmentSessionIssue.fromError(error) != null) {
        _recordSessionError(error);
        _models.modelWarning = null;
        return false;
      }
      _models.modelWarning = describeError(error);
      _models.modelsDirty = true;
      _models.providersSynced = false;
      return false;
    } finally {
      _models.syncingModels = false;
      _notify();
    }
  }

  Future<void> _clearCredentialIfConfigured(
    DshClient client,
    String ref,
  ) async {
    final generation = _models.modelSyncGeneration;
    _models.lastResolvedKeys.remove(ref);
    try {
      final statuses = await client.describeCredentials([ref]);
      if (generation != _models.modelSyncGeneration ||
          !identical(client, _conn.client) ||
          _conn.disposed) {
        return;
      }
      final status = statuses[ref];
      if (status?.configured == true && status?.writable == true) {
        await client.clearProviderKey(ref: ref);
      }
    } catch (_) {}
  }
}

import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

enum DevelopmentBackend {
  proot(
    wireName: 'proot',
    label: '标准模式（PRoot）',
    description: '无需 Root，由 PRoot 翻译路径与系统调用运行 Linux 环境。',
  ),
  chroot(
    wireName: 'chroot',
    label: 'Root 模式（chroot）',
    description: '需要设备已 Root 并授权，直接进入 rootfs 启动，兼容性更好。',
  );

  const DevelopmentBackend({
    required this.wireName,
    required this.label,
    required this.description,
  });
  final String wireName;
  final String label;
  final String description;

  /// 未知或空值回退到默认的 PRoot，绝不把无法识别的值当成 chroot。
  static DevelopmentBackend parse(String? value) =>
      value?.trim().toLowerCase() == chroot.wireName ? chroot : proot;
}

class DevelopmentRootStatus {
  const DevelopmentRootStatus({
    this.checked = false,
    this.available = false,
    this.manager = '',
    this.suPath,
    this.reasonCode = '',
    this.uid,
  });
  final bool checked;
  final bool available;
  final String manager;
  final String? suPath;
  final String reasonCode;
  final int? uid;
  factory DevelopmentRootStatus.fromMap(Map<String, Object?> value) =>
      DevelopmentRootStatus(
        checked: value['checked'] as bool? ?? false,
        available: value['available'] as bool? ?? false,
        manager: value['manager'] as String? ?? '',
        suPath: value['suPath'] as String?,
        reasonCode: value['reasonCode'] as String? ?? '',
        uid: (value['uid'] as num?)?.toInt(),
      );
}

enum DevelopmentViewMode {
  native(
    wireName: 'native',
    label: '精简视图',
    description: 'MissionBook 原生界面，适配手机竖屏与基础开发交互。',
  ),
  web(
    wireName: 'web',
    label: '完整 DSH',
    description: '内嵌 DeepSeek Harness 官方完整界面，保留全部插件、团队智能体与指令生态。',
  );

  const DevelopmentViewMode({
    required this.wireName,
    required this.label,
    required this.description,
  });
  final String wireName;
  final String label;
  final String description;
  static DevelopmentViewMode parse(String? value) =>
      value?.trim().toLowerCase() == web.wireName ? web : native;
}

class DevelopmentModeSettings {
  const DevelopmentModeSettings({
    this.permissionPreset = '',
    this.lastSessionId,
    this.backend = DevelopmentBackend.proot,
    this.modelProfileId,
    this.reasoningEffort,
    this.syncModelsToDsh = true,
    this.viewMode = DevelopmentViewMode.native,
  });
  final String permissionPreset;
  final String? lastSessionId;

  /// 用户选择的运行方式；默认 PRoot，绝不静默切到 chroot。
  final DevelopmentBackend backend;
  final String? modelProfileId;
  final String? reasoningEffort;
  final bool syncModelsToDsh;
  final DevelopmentViewMode viewMode;
  DevelopmentModeSettings copyWith({
    String? permissionPreset,
    String? lastSessionId,
    DevelopmentBackend? backend,
    bool? syncModelsToDsh,
    DevelopmentViewMode? viewMode,
  }) => DevelopmentModeSettings(
    permissionPreset: permissionPreset ?? this.permissionPreset,
    lastSessionId: lastSessionId ?? this.lastSessionId,
    backend: backend ?? this.backend,
    modelProfileId: modelProfileId,
    reasoningEffort: reasoningEffort,
    syncModelsToDsh: syncModelsToDsh ?? this.syncModelsToDsh,
    viewMode: viewMode ?? this.viewMode,
  );
  DevelopmentModeSettings withModel(String profileId, String? effort) =>
      DevelopmentModeSettings(
        permissionPreset: permissionPreset,
        lastSessionId: lastSessionId,
        backend: backend,
        modelProfileId: profileId,
        reasoningEffort: effort,
        syncModelsToDsh: syncModelsToDsh,
        viewMode: viewMode,
      );
}

class DevelopmentModeSettingsStore {
  DevelopmentModeSettingsStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions(encryptedSharedPreferences: true),
          );
  static const _permissionPresetKey = 'assistant_development_permission_preset';
  static const _lastSessionKey = 'assistant_development_last_session';
  static const _backendKey = 'assistant_development_backend';
  static const _modelProfileKey = 'assistant_development_model_profile';
  static const _reasoningEffortKey = 'assistant_development_reasoning_effort';
  static const _syncModelsKey = 'assistant_development_sync_models';
  static const _viewModeKey = 'assistant_development_view_mode';
  static const _modelSelectionKey = 'assistant_development_model_selection';
  final FlutterSecureStorage _storage;
  Future<DevelopmentModeSettings> load() async {
    final raw = await _storage.read(key: _modelSelectionKey);
    final selection = raw == null
        ? null
        : jsonDecode(raw) as Map<String, dynamic>;
    final syncRaw = await _storage.read(key: _syncModelsKey);
    final viewModeRaw = await _storage.read(key: _viewModeKey);
    return DevelopmentModeSettings(
      permissionPreset: await _storage.read(key: _permissionPresetKey) ?? '',
      lastSessionId: await _storage.read(key: _lastSessionKey),
      backend: DevelopmentBackend.parse(await _storage.read(key: _backendKey)),
      modelProfileId: selection == null
          ? await _storage.read(key: _modelProfileKey)
          : selection['profileId'] as String?,
      reasoningEffort: selection == null
          ? await _storage.read(key: _reasoningEffortKey)
          : selection['effort'] as String?,
      syncModelsToDsh: syncRaw?.trim().toLowerCase() != 'false',
      viewMode: DevelopmentViewMode.parse(viewModeRaw),
    );
  }

  Future<void> save(DevelopmentModeSettings settings) async {
    if (settings.permissionPreset.isEmpty) {
      await _storage.delete(key: _permissionPresetKey);
    } else {
      await _storage.write(
        key: _permissionPresetKey,
        value: settings.permissionPreset,
      );
    }
    final sessionId = settings.lastSessionId?.trim();
    if (sessionId == null || sessionId.isEmpty) {
      await _storage.delete(key: _lastSessionKey);
    } else {
      await _storage.write(key: _lastSessionKey, value: sessionId);
    }
    if (settings.backend == DevelopmentBackend.proot) {
      await _storage.delete(key: _backendKey);
    } else {
      await _storage.write(key: _backendKey, value: settings.backend.wireName);
    }
    if (settings.syncModelsToDsh) {
      await _storage.delete(key: _syncModelsKey);
    } else {
      await _storage.write(key: _syncModelsKey, value: 'false');
    }
    if (settings.viewMode == DevelopmentViewMode.native) {
      await _storage.delete(key: _viewModeKey);
    } else {
      await _storage.write(
        key: _viewModeKey,
        value: settings.viewMode.wireName,
      );
    }
    await _storage.write(
      key: _modelSelectionKey,
      value: jsonEncode({
        'profileId': settings.modelProfileId,
        'effort': settings.reasoningEffort,
      }),
    );
  }
}

enum DevelopmentRuntimeHostKind { androidLinux, windowsNative, linuxNative }

class LocalDevelopmentRuntime {
  LocalDevelopmentRuntime({String? baseUrl})
    : _baseUrl = _normalizeBaseUrl(baseUrl);
  DevelopmentRuntimeHostKind get hostKind =>
      DevelopmentRuntimeHostKind.androidLinux;
  bool get supportsBackendSelection =>
      hostKind == DevelopmentRuntimeHostKind.androidLinux;
  String? get defaultWorkspacePath => '/root';
  static const _methodChannel = MethodChannel(
    'mission_book/development_runtime',
  );
  static const _eventChannel = EventChannel(
    'mission_book/development_runtime/events',
  );
  static const _defaultRemoteBaseUrl =
      'https://github.com/Liuxin4950/MissionBook/releases/download/development-runtime';
  static const downloadBaseUrl = String.fromEnvironment(
    'MISSIONBOOK_DEVELOPMENT_RUNTIME_BASE_URL',
    defaultValue: _defaultRemoteBaseUrl,
  );
  final String _baseUrl;
  bool? _bundledAvailable;
  String _abi = '';
  static String _normalizeBaseUrl(String? value) {
    final trimmed = value?.trim() ?? '';
    return trimmed.isEmpty ? downloadBaseUrl : trimmed;
  }

  @visibleForTesting
  static bool remoteBaseUsable(String baseUrl) {
    final uri = Uri.tryParse(baseUrl.trim());
    return uri != null && uri.hasScheme && uri.toString().trim().isNotEmpty;
  }

  Stream<DevelopmentRuntimeProgress> get progress => _eventChannel
      .receiveBroadcastStream()
      .map(DevelopmentRuntimeProgress.fromEvent);
  DevelopmentRootStatus? _rootStatusCache;
  Future<DevelopmentRuntimeStatus> status({DevelopmentBackend? backend}) async {
    final result = DevelopmentRuntimeStatus.fromMap(
      await _methodChannel.invokeMapMethod<String, Object?>('status', {
            if (backend != null) 'backend': backend.wireName,
          }) ??
          {},
    );
    _remember(result);
    return result;
  }

  Future<DevelopmentRootStatus> probeRoot({bool force = false}) async {
    final cached = _rootStatusCache;
    if (!force && cached != null) return cached;
    final result = DevelopmentRootStatus.fromMap(
      await _methodChannel.invokeMapMethod<String, Object?>('probeRoot') ?? {},
    );
    return _rootStatusCache = result;
  }

  Future<DevelopmentRuntimeStatus> install() async {
    await _ensureRuntimeSource();
    final result = DevelopmentRuntimeStatus.fromMap(
      await _methodChannel.invokeMapMethod<String, Object?>('install', {
            'baseUrl': _baseUrl,
          }) ??
          {},
    );
    _remember(result);
    return result;
  }

  Future<void> cancelInstall() =>
      _methodChannel.invokeMethod<void>('cancelInstall');
  Future<DevelopmentRuntimeUpdate> checkUpdate() async {
    await _ensureRuntimeSource();
    return DevelopmentRuntimeUpdate.fromMap(
      await _methodChannel.invokeMapMethod<String, Object?>('checkUpdate', {
            'baseUrl': _baseUrl,
          }) ??
          {},
    );
  }

  /// Only present during a user-authorized local launch.
  ({String overlay, Map<String, String> guides})? missionBookLaunch;
  void Function()? onHostExit;

  Future<bool> isHostRunning(DevelopmentBackend backend) async =>
      await _methodChannel.invokeMethod<bool>('hostRunning', {
        'backend': backend.wireName,
      }) ??
      false;

  Future<String> start({
    DevelopmentBackend backend = DevelopmentBackend.proot,
  }) async =>
      await _methodChannel.invokeMethod<String>('start', {
        'backend': backend.wireName,
        'missionBookOverlay': ?missionBookLaunch?.overlay,
        'missionBookGuides': ?missionBookLaunch?.guides,
      }) ??
      (throw StateError('本地环境没有返回连接地址'));
  Future<void> stop() => _methodChannel.invokeMethod<void>('stop');
  void _remember(DevelopmentRuntimeStatus status) {
    _bundledAvailable = status.bundledAvailable;
    _abi = status.abi;
  }

  Future<void> _ensureRuntimeSource() async {
    var bundled = _bundledAvailable;
    bundled ??= (await status()).bundledAvailable;
    if (bundled) return;
    if (remoteBaseUsable(_baseUrl)) {
      debugPrint('[development_runtime] 内置运行环境缺失，使用远端地址 $_baseUrl');
      return;
    }
    final expectedManifest =
        'assets/development_runtime/manifest-${_abi.isEmpty ? '<abi>' : _abi}.json';
    throw PlatformException(
      code: 'runtime_bundled_missing',
      message:
          '安装包未内置本地运行环境（缺少 $expectedManifest），且未配置可用的发布地址，'
          '已停止远端请求。需由构建脚本 tool/development_runtime/build_manifest.ps1 '
          '与 sign_manifest.ps1 生成并放入内置资产，'
          '或用 --dart-define=MISSIONBOOK_DEVELOPMENT_RUNTIME_BASE_URL 指向已发布地址。',
      details: {'expectedManifest': expectedManifest},
    );
  }
}

class DevelopmentRuntimeStatus {
  const DevelopmentRuntimeStatus({
    this.abi = '',
    this.backend = DevelopmentBackend.proot,
    this.installed = false,
    this.corrupt = false,
    this.runtimeVersion,
    this.dshVersion,
    this.nodeVersion,
    this.ubuntuVersion,
    this.bridgeVersion,
    this.toolchain = const {},
    this.runtimeWarning,
    this.running = false,
    this.launchUrl,
    this.bundledAvailable = false,
    this.signature = 'unverified',
    this.signatureWarning,
  });
  final String abi;
  final DevelopmentBackend backend;
  final bool installed, corrupt, running, bundledAvailable;
  final String? runtimeVersion, dshVersion, nodeVersion;
  final String? ubuntuVersion, bridgeVersion, runtimeWarning, launchUrl;
  final Map<String, String> toolchain;
  final String signature;
  final String? signatureWarning;
  List<String> get missingCoreTools => [
    for (final tool in const ['node', 'git', 'python'])
      if ((toolchain[tool] ?? '').trim().isEmpty &&
          !(tool == 'node' && (nodeVersion?.trim().isNotEmpty ?? false)))
        tool,
  ];
  DevelopmentRuntimeStatus copyWith({
    String? abi,
    DevelopmentBackend? backend,
    bool? installed,
    bool? corrupt,
    String? runtimeVersion,
    String? dshVersion,
    String? nodeVersion,
    String? ubuntuVersion,
    String? bridgeVersion,
    Map<String, String>? toolchain,
    String? runtimeWarning,
    bool? running,
    String? launchUrl,
    bool? bundledAvailable,
    String? signature,
    String? signatureWarning,
  }) => DevelopmentRuntimeStatus(
    abi: abi ?? this.abi,
    backend: backend ?? this.backend,
    installed: installed ?? this.installed,
    corrupt: corrupt ?? this.corrupt,
    runtimeVersion: runtimeVersion ?? this.runtimeVersion,
    dshVersion: dshVersion ?? this.dshVersion,
    nodeVersion: nodeVersion ?? this.nodeVersion,
    ubuntuVersion: ubuntuVersion ?? this.ubuntuVersion,
    bridgeVersion: bridgeVersion ?? this.bridgeVersion,
    toolchain: toolchain ?? this.toolchain,
    runtimeWarning: runtimeWarning ?? this.runtimeWarning,
    running: running ?? this.running,
    launchUrl: launchUrl ?? this.launchUrl,
    bundledAvailable: bundledAvailable ?? this.bundledAvailable,
    signature: signature ?? this.signature,
    signatureWarning: signatureWarning ?? this.signatureWarning,
  );
  factory DevelopmentRuntimeStatus.fromMap(Map<String, Object?> value) {
    final rawToolchain = value['toolchain'];
    final parsedToolchain = <String, String>{};
    if (rawToolchain is Map) {
      for (final entry in rawToolchain.entries) {
        final key = '${entry.key}'.trim().toLowerCase();
        final text = '${entry.value ?? ''}'.trim();
        if (key.isNotEmpty && text.isNotEmpty) parsedToolchain[key] = text;
      }
    }
    final warning = value['runtimeWarning'] as String?;
    return DevelopmentRuntimeStatus(
      abi: value['abi'] as String? ?? '',
      backend: DevelopmentBackend.parse(value['backend'] as String?),
      installed: value['installed'] as bool? ?? false,
      corrupt: value['corrupt'] as bool? ?? false,
      runtimeVersion: value['runtimeVersion'] as String?,
      dshVersion: value['dshVersion'] as String?,
      nodeVersion: value['nodeVersion'] as String?,
      ubuntuVersion: value['ubuntuVersion'] as String?,
      bridgeVersion: value['bridgeVersion'] as String?,
      toolchain: Map.unmodifiable(parsedToolchain),
      runtimeWarning: warning?.trim().isEmpty == true ? null : warning,
      running: value['running'] as bool? ?? false,
      launchUrl: value['launchUrl'] as String?,
      bundledAvailable: value['bundledAvailable'] as bool? ?? false,
      signature: value['signature'] as String? ?? 'unverified',
      signatureWarning: value['signatureWarning'] as String?,
    );
  }
}

class DevelopmentRuntimeUpdate {
  const DevelopmentRuntimeUpdate({
    this.abi = '',
    this.installedVersion,
    this.remoteVersion,
    this.bytes = 0,
    this.updateAvailable = false,
  });
  final String abi;
  final String? installedVersion, remoteVersion;
  final int bytes;
  final bool updateAvailable;
  factory DevelopmentRuntimeUpdate.fromMap(Map<String, Object?> value) =>
      DevelopmentRuntimeUpdate(
        abi: value['abi'] as String? ?? '',
        installedVersion: value['installedVersion'] as String?,
        remoteVersion: value['remoteVersion'] as String?,
        bytes: (value['rootfsBytes'] as num?)?.toInt() ?? 0,
        updateAvailable: value['updateAvailable'] as bool? ?? false,
      );
}

class DevelopmentRuntimeProgress {
  const DevelopmentRuntimeProgress({
    required this.phase,
    required this.received,
    required this.total,
  });
  final String phase;
  final int received;
  final int total;
  bool get extracting => phase == 'extracting';
  bool get installed => phase == 'installed';
  factory DevelopmentRuntimeProgress.fromEvent(Object? event) {
    final value = Map<String, Object?>.from(event! as Map);
    return DevelopmentRuntimeProgress(
      phase: value['phase'] as String? ?? '',
      received: (value['received'] as num?)?.toInt() ?? 0,
      total: (value['total'] as num?)?.toInt() ?? 0,
    );
  }
}

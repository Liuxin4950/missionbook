import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 本机运行 Linux 环境的方式。
///
/// `wireName` 是与 Android 原生通道、原生实现共用的稳定名称，不使用枚举下标，
/// 避免新增方式时悄悄改变已有值。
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

/// 本机 Root 的探测结果；只在用户显式检测后产生，不缓存授权状态到磁盘。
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

  /// KernelSU、Magisk、APatch 或 generic；未检测到时为空。
  final String manager;
  final String? suPath;

  /// `root_denied`、`root_timeout`、`root_unavailable` 等；可用时为空。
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

/// 开发模式的界面承载方式：保留移动端友好的原生精简视图，同时允许切换到完整的 DSH 官方界面。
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

/// 开发模式的本机运行环境配置；凭据不写在这里。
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

  /// 开发模式自己选中的共享模型；为空时跟随助手默认模型。
  final String? modelProfileId;

  /// 开发模式自己选中的思考档位；为空时跟随该模型的默认档位。
  final String? reasoningEffort;

  /// 是否自动把 MissionBook 助手配置的模型与 Key 同步到本机 DSH。
  /// 关闭后由 DSH 自身独立管理模型与凭据，MissionBook 不再写入 `mb-*` 路由。
  final bool syncModelsToDsh;

  /// 开发模式当前偏好的展示视图（精简原生视图 / 完整 DSH 官方界面）。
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

/// 只保存开发模式自己的小配置；模型与 Key 继续使用助手现有安全存储。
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

  final FlutterSecureStorage _storage;

  static const _modelSelectionKey = 'assistant_development_model_selection';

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
    // PRoot 是默认值；只有显式选择 chroot 才写入，避免旧版本读到未知值。
    if (settings.backend == DevelopmentBackend.proot) {
      await _storage.delete(key: _backendKey);
    } else {
      await _storage.write(key: _backendKey, value: settings.backend.wireName);
    }
    // 自动同步默认为 true；仅在关闭时持久化 false，兼容旧版本配置。
    if (settings.syncModelsToDsh) {
      await _storage.delete(key: _syncModelsKey);
    } else {
      await _storage.write(key: _syncModelsKey, value: 'false');
    }
    // 视图模式默认为 native；仅在切换为 web 时持久化。
    if (settings.viewMode == DevelopmentViewMode.native) {
      await _storage.delete(key: _viewModeKey);
    } else {
      await _storage.write(
        key: _viewModeKey,
        value: settings.viewMode.wireName,
      );
    }
    // 模型和档位属于同一次选择；一次写入避免中断后读到跨模型的组合。
    await _storage.write(
      key: _modelSelectionKey,
      value: jsonEncode({
        'profileId': settings.modelProfileId,
        'effort': settings.reasoningEffort,
      }),
    );
  }
}

/// 开发模式宿主的运行环境形态；用于区分 Android 隔离环境与 Windows 本机进程。
enum DevelopmentRuntimeHostKind { androidLinux, windowsNative }

/// Android 原生宿主提供的本机 PRoot/DSH 生命周期。
///
/// 原生层拥有下载、校验、解包和进程所有权；Dart 只消费状态与进度。
class LocalDevelopmentRuntime {
  LocalDevelopmentRuntime({String? baseUrl}) : _baseUrl = _normalizeBaseUrl(baseUrl);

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

  /// 发布地址固定；测试构建可用 `--dart-define` 指向本机测试服务或已发布的地址。
  static const downloadBaseUrl = String.fromEnvironment(
    'MISSIONBOOK_DEVELOPMENT_RUNTIME_BASE_URL',
    defaultValue: _defaultRemoteBaseUrl,
  );

  /// 默认地址指向已发布的 `development-runtime` Release（2026-12-07）；
  /// 若将来替换为尚未发布的 tag，应在此登记。
  static const unpublishedReleaseTags = <String>{};

  final String _baseUrl;

  /// 最近一次原生状态里的内置可用性；用于在安装/更新前决定是否允许远端。
  bool? _bundledAvailable;
  String _abi = '';

  static String _normalizeBaseUrl(String? value) {
    final trimmed = value?.trim() ?? '';
    return trimmed.isEmpty ? downloadBaseUrl : trimmed;
  }

  /// 发布地址是否明确可用：为空，或仍指向已知未发布的 release tag 时不可用。
  @visibleForTesting
  static bool remoteBaseUsable(String baseUrl) {
    final trimmed = baseUrl.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme) return false;
    final segments = uri.pathSegments;
    final downloadIndex = segments.indexOf('download');
    if (downloadIndex >= 1 &&
        segments[downloadIndex - 1] == 'releases' &&
        downloadIndex + 1 < segments.length &&
        unpublishedReleaseTags.contains(segments[downloadIndex + 1])) {
      return false;
    }
    return true;
  }

  Stream<DevelopmentRuntimeProgress> get progress => _eventChannel
      .receiveBroadcastStream()
      .map(DevelopmentRuntimeProgress.fromEvent);

  /// 本次进程内缓存 Root 探测结果；用户重复点击不再触发新的 `su` 授权。
  DevelopmentRootStatus? _rootStatusCache;

  Future<DevelopmentRuntimeStatus> status({
    DevelopmentBackend? backend,
  }) async {
    final result = DevelopmentRuntimeStatus.fromMap(
      await _methodChannel.invokeMapMethod<String, Object?>('status', {
            if (backend != null) 'backend': backend.wireName,
          }) ??
          {},
    );
    _remember(result);
    return result;
  }

  /// 显式探测 Root：首次调用会触发系统/Root 管理器的授权，之后返回进程内缓存。
  /// `force` 用于用户在授权被拒绝/超时后点“重新授权”时绕过缓存，重新发起一次授权。
  Future<DevelopmentRootStatus> probeRoot({bool force = false}) async {
    final cached = _rootStatusCache;
    if (!force && cached != null) return cached;
    final result = DevelopmentRootStatus.fromMap(
      await _methodChannel.invokeMapMethod<String, Object?>('probeRoot') ?? {},
    );
    _rootStatusCache = result;
    return result;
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

  /// 取消正在进行的下载或解包；原生层清理临时文件后抛取消错误。
  Future<void> cancelInstall() =>
      _methodChannel.invokeMethod<void>('cancelInstall');

  /// 读取清单并与已安装版本比较；不下载 rootfs。
  Future<DevelopmentRuntimeUpdate> checkUpdate() async {
    await _ensureRuntimeSource();
    return DevelopmentRuntimeUpdate.fromMap(
      await _methodChannel.invokeMapMethod<String, Object?>('checkUpdate', {
            'baseUrl': _baseUrl,
          }) ??
          {},
    );
  }

  Future<String> start({
    DevelopmentBackend backend = DevelopmentBackend.proot,
  }) async =>
      await _methodChannel.invokeMethod<String>('start', {
        'backend': backend.wireName,
      }) ??
      (throw StateError('本地环境没有返回连接地址'));

  Future<void> stop() => _methodChannel.invokeMethod<void>('stop');

  void _remember(DevelopmentRuntimeStatus status) {
    _bundledAvailable = status.bundledAvailable;
    _abi = status.abi;
  }

  /// 内置资产存在时走内置；否则只有明确配置了可用发布地址才允许远端。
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
  final bool installed;

  /// 版本文件存在但 rootfs/DSH 缺失，需要重新安装。
  final bool corrupt;
  final String? runtimeVersion;

  /// 已安装清单中的组件版本；缺失时为 null，不推断。
  final String? dshVersion;
  final String? nodeVersion;
  final String? ubuntuVersion;
  final String? bridgeVersion;

  /// 运行环境中基础开发工具链的可用状态与版本（键：`node`/`npm`/`pnpm`/`git`/`python`/`curl`/`ssh`/`rg`）。
  final Map<String, String> toolchain;

  /// 非致命的运行环境提示（如 Node.js 版本低于 DSH 0.3.0 推荐值）。
  final String? runtimeWarning;
  final bool running;

  /// 仅用于同一进程内的状态查询，不展示、不写日志。
  final String? launchUrl;

  /// 安装包是否同时内置了清单与归档；false 时是否允许远端由发布地址决定。
  final bool bundledAvailable;

  /// 清单发布者签名状态：`verified`、`unverified`（未配置公钥）或 `invalid`。
  final String signature;

  /// 未配置公钥等可读告警；正常校验通过时为 null。
  final String? signatureWarning;

  String? get gitVersion => toolchain['git'];
  String? get pythonVersion => toolchain['python'];
  String? get pnpmVersion => toolchain['pnpm'];

  /// 核心基础工具缺失列表（未检测到 node / git / python）。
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
      runtimeWarning: (value['runtimeWarning'] as String?)?.trim().isEmpty == true
          ? null
          : value['runtimeWarning'] as String?,
      running: value['running'] as bool? ?? false,
      launchUrl: value['launchUrl'] as String?,
      bundledAvailable: value['bundledAvailable'] as bool? ?? false,
      signature: value['signature'] as String? ?? 'unverified',
      signatureWarning: value['signatureWarning'] as String?,
    );
  }
}

/// 远端清单与已安装版本的比较结果。
class DevelopmentRuntimeUpdate {
  const DevelopmentRuntimeUpdate({
    this.abi = '',
    this.installedVersion,
    this.remoteVersion,
    this.bytes = 0,
    this.updateAvailable = false,
  });

  final String abi;
  final String? installedVersion;
  final String? remoteVersion;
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

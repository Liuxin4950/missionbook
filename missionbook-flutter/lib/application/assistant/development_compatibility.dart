import 'package:dsh_client/dsh_client.dart';

/// DSH 版本相对已验证范围的位置；未知版本不阻断基本聊天，只降级功能。
enum DevelopmentCompatibilityState { verified, newer, older, unknown }

/// 已验证的 DSH 版本范围：`>=0.2.0 <0.4.0`。
const _dshVerifiedMinimum = _SemanticVersion(0, 2, 0, []);
const _dshVerifiedMaximumExclusive = _SemanticVersion(0, 4, 0, []);

/// 对 DSH 版本做语义化比较并分类。
///
/// 空值、缺少完整 `major.minor.patch` 或非法文本返回 [unknown]。支持
/// `-rc.N` 等预发布标识；兼容范围按 `major.minor.patch` 判断，因此
/// `0.2.2-rc.1` 与 `0.3.0-rc.1` 均落在已验证范围内，`0.4.0` 归为未验证的较新版本。
DevelopmentCompatibilityState classifyDshVersion(String? version) {
  final parsed = _SemanticVersion.tryParse(version);
  if (parsed == null) return DevelopmentCompatibilityState.unknown;
  final core = parsed.withoutPreRelease;
  if (core.compareTo(_dshVerifiedMinimum) < 0) {
    return DevelopmentCompatibilityState.older;
  }
  if (core.compareTo(_dshVerifiedMaximumExclusive) >= 0) {
    return DevelopmentCompatibilityState.newer;
  }
  return DevelopmentCompatibilityState.verified;
}

extension DevelopmentCompatibilityStateText on DevelopmentCompatibilityState {
  /// 设置页使用的短标签。
  String get label => switch (this) {
    DevelopmentCompatibilityState.verified => '已验证',
    DevelopmentCompatibilityState.newer => '较新未验证',
    DevelopmentCompatibilityState.older => '较旧',
    DevelopmentCompatibilityState.unknown => '未知',
  };

  /// 兼容状态说明；未知或较新时明确说明只按实际能力降级。
  String get description => switch (this) {
    DevelopmentCompatibilityState.verified => 'DSH 版本在已验证范围（0.2.x–0.3.x）内。',
    DevelopmentCompatibilityState.newer => 'DSH 版本高于已验证范围，功能按实际能力降级，基本聊天仍可使用。',
    DevelopmentCompatibilityState.older => 'DSH 版本低于已验证范围，部分功能可能缺失。',
    DevelopmentCompatibilityState.unknown => '无法解析 DSH 版本，功能按实际能力降级。',
  };
}

/// 连接后可用的开发功能快照。
///
/// 端点缺失时对应字段为 false，调用方据此禁用入口，而不是发送注定失败的请求。
class DevelopmentFeatureSupport {
  const DevelopmentFeatureSupport({
    this.canReadPluginBundles = false,
    this.canReadPluginEntries = false,
    this.canTogglePluginBundles = false,
    this.canTogglePluginEntries = false,
    this.canReadSkills = false,
    this.canReadSkillFiles = false,
    this.canReadRuntimeCapabilities = false,
    this.canReachNativeUi = false,
  });

  /// 纯工厂：只用端点探测函数和少量显式布尔值，便于单元测试。
  factory DevelopmentFeatureSupport.fromProbe(
    bool Function(String) supportsEndpoint, {
    required bool canReadFileBytes,
    required bool canReadRuntimeCapabilities,
    required bool canReachBridge,
  }) => DevelopmentFeatureSupport(
    canReadPluginBundles: supportsEndpoint('pluginManager/listBundles'),
    canReadPluginEntries: supportsEndpoint('pluginManager/listPlugins'),
    canTogglePluginBundles: supportsEndpoint('pluginManager/setBundleEnabled'),
    canTogglePluginEntries: supportsEndpoint('pluginManager/setPluginEnabled'),
    canReadSkills: supportsEndpoint('skills/list'),
    canReadSkillFiles:
        canReadFileBytes &&
        supportsEndpoint('workspaceFiles/stat') &&
        supportsEndpoint('workspaceFiles/readBytes'),
    canReadRuntimeCapabilities: canReadRuntimeCapabilities,
    canReachNativeUi: canReachBridge,
  );

  /// 生产工厂：从已连接的 [DshClient] 读取端点与传输能力。
  ///
  /// [runtimeCapabilities] 读取成功时说明该端点确实可用；
  /// [bridgeCapabilities] 为 null（无协商端点或读取失败）时不把 native-ui
  /// 当成可用，避免未知能力被当作已支持。
  factory DevelopmentFeatureSupport.fromClient(
    DshClient client, {
    RuntimeCapabilities? runtimeCapabilities,
    DshGoBridgeCapabilities? bridgeCapabilities,
  }) => DevelopmentFeatureSupport.fromProbe(
    client.supportsEndpoint,
    canReadFileBytes: client.canReadFileBytes,
    canReadRuntimeCapabilities:
        client.canReadRuntimeCapabilities || runtimeCapabilities != null,
    canReachBridge:
        bridgeCapabilities?.capabilities.contains('native-ui') ?? false,
  );

  final bool canReadPluginBundles;
  final bool canReadPluginEntries;
  final bool canTogglePluginBundles;
  final bool canTogglePluginEntries;
  final bool canReadSkills;
  final bool canReadSkillFiles;
  final bool canReadRuntimeCapabilities;
  final bool canReachNativeUi;
}

/// 对诊断与错误文本脱敏：移除 token、带 token 的启动 URL、API Key 和
/// Bearer 凭据，同时保留错误码与有限的可读信息。
String redactDevelopmentDiagnostics(String text) {
  var value = text;
  // 带 token 的完整启动 URL：整段替换，避免残留端口或查询参数。
  value = value.replaceAll(
    RegExp(r'https?://[^\s]*[?&]token=[^\s&#]+', caseSensitive: false),
    'http://127.0.0.1/***',
  );
  value = value.replaceAll(
    RegExp(r'token\s*=\s*[^\s&#]+', caseSensitive: false),
    'token=***',
  );
  value = value.replaceAll(RegExp(r'\bsk-[A-Za-z0-9_-]+'), 'sk-***');
  value = value.replaceAll(
    RegExp(r'\bBearer\s+[A-Za-z0-9._~+/=-]+', caseSensitive: false),
    'Bearer ***',
  );
  value = value.replaceAll(
    RegExp(r'\bDEEPSEEK_API_KEY\s*=\s*\S+', caseSensitive: false),
    'DEEPSEEK_API_KEY=***',
  );
  return value;
}

/// 只用于版本比较的最小语义化实现（主/次/补丁 + 预发布标识）。
class _SemanticVersion implements Comparable<_SemanticVersion> {
  const _SemanticVersion(this.major, this.minor, this.patch, this.preRelease);

  static final _pattern = RegExp(
    r'^[vV]?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$',
  );
  static final _identifier = RegExp(r'^[0-9A-Za-z-]+$');

  final int major;
  final int minor;
  final int patch;

  /// 空列表表示正式版本。
  final List<String> preRelease;

  _SemanticVersion get withoutPreRelease =>
      _SemanticVersion(major, minor, patch, const []);

  static _SemanticVersion? tryParse(String? text) {
    final value = text?.trim();
    if (value == null || value.isEmpty) return null;
    final match = _pattern.firstMatch(value);
    if (match == null) return null;
    final major = int.tryParse(match.group(1)!);
    final minor = int.tryParse(match.group(2)!);
    final patch = int.tryParse(match.group(3)!);
    if (major == null || minor == null || patch == null) return null;
    final rawPreRelease = match.group(4);
    final preRelease = rawPreRelease == null
        ? const <String>[]
        : rawPreRelease.split('.');
    if (preRelease.any((id) => id.isEmpty || !_identifier.hasMatch(id))) {
      return null;
    }
    return _SemanticVersion(major, minor, patch, preRelease);
  }

  @override
  int compareTo(_SemanticVersion other) {
    var core = _compareInt(major, other.major);
    if (core != 0) return core;
    core = _compareInt(minor, other.minor);
    if (core != 0) return core;
    core = _compareInt(patch, other.patch);
    if (core != 0) return core;
    // 正式版本高于同号预发布版本。
    if (preRelease.isEmpty && other.preRelease.isEmpty) return 0;
    if (preRelease.isEmpty) return 1;
    if (other.preRelease.isEmpty) return -1;
    final length = preRelease.length < other.preRelease.length
        ? preRelease.length
        : other.preRelease.length;
    for (var index = 0; index < length; index++) {
      final left = preRelease[index];
      final right = other.preRelease[index];
      final leftNumber = int.tryParse(left);
      final rightNumber = int.tryParse(right);
      if (leftNumber != null && rightNumber != null) {
        final result = _compareInt(leftNumber, rightNumber);
        if (result != 0) return result;
      } else if (leftNumber != null) {
        // 数字标识低于字母数字标识。
        return -1;
      } else if (rightNumber != null) {
        return 1;
      } else {
        final result = left.compareTo(right);
        if (result != 0) return result;
      }
    }
    return _compareInt(preRelease.length, other.preRelease.length);
  }

  static int _compareInt(int left, int right) =>
      left == right ? 0 : (left < right ? -1 : 1);
}

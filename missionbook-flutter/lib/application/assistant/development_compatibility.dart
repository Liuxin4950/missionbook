import 'package:dsh_client/dsh_client.dart';

enum DevelopmentCompatibilityState { verified, newer, older, unknown }

final _versionPattern = RegExp(
  r'^[vV]?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$',
);
DevelopmentCompatibilityState classifyDshVersion(String? version) {
  final match = _versionPattern.firstMatch(version?.trim() ?? '');
  if (match == null) return DevelopmentCompatibilityState.unknown;
  final preRelease = match.group(4);
  if (preRelease != null &&
      preRelease
          .split('.')
          .any(
            (id) => id.isEmpty || !RegExp(r'^[0-9A-Za-z-]+$').hasMatch(id),
          )) {
    return DevelopmentCompatibilityState.unknown;
  }
  final major = int.parse(match.group(1)!);
  final minor = int.parse(match.group(2)!);
  if (major == 0 && minor < 2) return DevelopmentCompatibilityState.older;
  return major > 0 || minor >= 4
      ? DevelopmentCompatibilityState.newer
      : DevelopmentCompatibilityState.verified;
}

extension DevelopmentCompatibilityStateText on DevelopmentCompatibilityState {
  String get label => switch (this) {
    DevelopmentCompatibilityState.verified => '已验证',
    DevelopmentCompatibilityState.newer => '较新未验证',
    DevelopmentCompatibilityState.older => '较旧',
    DevelopmentCompatibilityState.unknown => '未知',
  };
  String get description => switch (this) {
    DevelopmentCompatibilityState.verified => 'DSH 版本在已验证范围（0.2.x–0.3.x）内。',
    DevelopmentCompatibilityState.newer => 'DSH 版本高于已验证范围，功能按实际能力降级，基本聊天仍可使用。',
    DevelopmentCompatibilityState.older => 'DSH 版本低于已验证范围，部分功能可能缺失。',
    DevelopmentCompatibilityState.unknown => '无法解析 DSH 版本，功能按实际能力降级。',
  };
}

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
  final bool canReadPluginBundles, canReadPluginEntries;
  final bool canTogglePluginBundles, canTogglePluginEntries;
  final bool canReadSkills, canReadSkillFiles;
  final bool canReadRuntimeCapabilities, canReachNativeUi;
}

String redactDevelopmentDiagnostics(String text) {
  var value = text;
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
  return value.replaceAll(
    RegExp(r'\bDEEPSEEK_API_KEY\s*=\s*\S+', caseSensitive: false),
    'DEEPSEEK_API_KEY=***',
  );
}

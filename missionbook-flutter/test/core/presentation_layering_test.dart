import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('domain 不依赖外层模块或 Flutter / Drift', () {
    final offenders = <String>[];
    for (final file in _layerFiles('domain')) {
      for (final directive in _directives(file)) {
        final path = _internalPath(file.path, directive.uri);
        if (path != null &&
            (path.startsWith('lib/application/') ||
                path.startsWith('lib/data/') ||
                path.startsWith('lib/presentation/'))) {
          offenders.add('${file.path} -> ${directive.uri}');
        }
        if (directive.uri.startsWith('package:flutter/') ||
            directive.uri.startsWith('package:drift')) {
          offenders.add('${file.path} -> ${directive.uri}');
        }
      }
    }
    expect(offenders, isEmpty);
  });

  test('application 不依赖 presentation，也不依赖或转导出 data', () {
    // 1.0 起 application → data 的五个转导出例外全部消除，集合必须为空。
    const facadeExports = <String, String>{};
    final foundFacadeExports = <String>{};
    final offenders = <String>[];

    for (final file in _layerFiles('application')) {
      for (final directive in _directives(file)) {
        final path = _internalPath(file.path, directive.uri);
        if (path == null) continue;
        if (path.startsWith('lib/presentation/')) {
          offenders.add('${file.path} -> ${directive.uri}');
        }
        if (!path.startsWith('lib/data/')) continue;

        final expected = facadeExports[file.path];
        if (directive.kind != 'export' || expected != path) {
          offenders.add('${file.path} -> ${directive.uri}');
        } else {
          foundFacadeExports.add(file.path);
        }
      }
    }

    expect(facadeExports, isEmpty);
    expect(offenders, isEmpty);
    expect(foundFacadeExports, isEmpty);
  });

  test('data 不依赖 presentation 或 UI theme', () {
    final offenders = <String>[];
    for (final file in _layerFiles('data')) {
      for (final directive in _directives(file)) {
        final path = _internalPath(file.path, directive.uri);
        if (path?.startsWith('lib/presentation/') ?? false) {
          offenders.add('${file.path} -> ${directive.uri}');
        }
        if (path?.startsWith('lib/core/theme/') ?? false) {
          offenders.add('${file.path} -> ${directive.uri}');
        }
      }
    }
    expect(offenders, isEmpty);
  });

  test('整个 presentation（含 AppShell）不直接依赖 data', () {
    final offenders = <String>[];
    for (final file in _layerFiles('presentation')) {
      for (final directive in _directives(file)) {
        final path = _internalPath(file.path, directive.uri);
        if (path?.startsWith('lib/data/') ?? false) {
          offenders.add('${file.path} -> ${directive.uri}');
        }
      }
    }
    expect(offenders, isEmpty);
  });

  test('agent_core 内核不硬编码业务工具名或业务实体主键', () {
    final forbidden = RegExp(
      r'''['"](?:createPlanningFile|appendPlanningFile|replacePlanningFile|executeMission|missionId|goalId|nodeId|selectionId)['"]''',
    );
    final offenders = <String>[];
    for (final entity in Directory(
      'packages/agent_core/lib',
    ).listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final source = entity.readAsStringSync();
      for (final match in forbidden.allMatches(source)) {
        offenders.add(
          '${entity.path.replaceAll('\\', '/')} -> ${match.group(0)}',
        );
      }
    }
    expect(offenders, isEmpty);
  });

  test('presentation 不引用厂商模型常量，也不越权新建 MethodChannel', () {
    // 仅允许原生 WebView / 桌面悬浮窗 / 导航壳 / 权限网关保留底层频道，新增业务页面必须走 PlatformPorts。
    const allowedMethodChannels = <String>{
      'lib/presentation/assistant/chat/development_web_surface_io.dart',
      'lib/presentation/assistant/chat/development_web_surface_linux.dart',
      'lib/presentation/assistant/desktop/windows_assistant_overlay.dart',
      'lib/presentation/onboarding/android_permission_gateway.dart',
      'lib/presentation/shell/app_shell.dart',
    };
    final offenders = <String>[];
    for (final file in _layerFiles('presentation')) {
      final source = file.readAsStringSync();
      if (source.contains('DeepSeekFlash')) {
        offenders.add('${file.path}: 不允许在 UI 层引用厂商常量 DeepSeekFlash');
      }
      if (source.contains('MethodChannel(') &&
          !allowedMethodChannels.contains(file.path)) {
        offenders.add('${file.path}: 不允许在业务页面直接声明 MethodChannel');
      }
    }
    expect(offenders, isEmpty);
  });
}

List<File> _layerFiles(String layer) => Directory('lib/$layer')
    .listSync(recursive: true)
    .whereType<File>()
    .where((file) => file.path.endsWith('.dart'))
    .map((file) => File(file.path.replaceAll('\\', '/')))
    .toList();

List<({String kind, String uri})> _directives(File file) {
  final source = file.readAsStringSync();
  final directivePattern = RegExp(
    r'''^\s*(import|export)\s+([^;]+);''',
    multiLine: true,
  );
  final uriPattern = RegExp(r'''['"]([^'"]+)['"]''');
  final directives = <({String kind, String uri})>[];
  for (final match in directivePattern.allMatches(source)) {
    final kind = match.group(1)!;
    final clause = match.group(2)!;
    for (final uri in uriPattern.allMatches(clause)) {
      directives.add((kind: kind, uri: uri.group(1)!));
    }
  }
  return directives;
}

String? _internalPath(String sourceFile, String uri) {
  const packagePrefix = 'package:mission_book/';
  if (uri.startsWith(packagePrefix)) {
    return 'lib/${uri.substring(packagePrefix.length)}';
  }
  if (uri.startsWith('package:') || uri.startsWith('dart:')) return null;

  final segments = sourceFile.split('/')..removeLast();
  for (final segment in uri.split('/')) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (segments.isNotEmpty) segments.removeLast();
    } else {
      segments.add(segment);
    }
  }
  return segments.join('/');
}

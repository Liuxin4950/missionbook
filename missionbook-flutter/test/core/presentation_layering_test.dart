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
    // 既有例外：桌面拖放覆盖层与原生输入通道同文件，保留主题令牌引用。
    const knownExceptions = <String>{
      'lib/data/platform/desktop_input_channel.dart -> ../../core/theme/app_tokens.dart',
      'lib/data/platform/desktop_input_channel.dart -> ../../core/theme/colors.dart',
    };
    final offenders = <String>[];
    for (final file in _layerFiles('data')) {
      for (final directive in _directives(file)) {
        final path = _internalPath(file.path, directive.uri);
        if (path?.startsWith('lib/presentation/') ?? false) {
          final offender = '${file.path} -> ${directive.uri}';
          if (!knownExceptions.contains(offender)) offenders.add(offender);
        }
        if (path?.startsWith('lib/core/theme/') ?? false) {
          final offender = '${file.path} -> ${directive.uri}';
          if (!knownExceptions.contains(offender)) offenders.add(offender);
        }
      }
    }
    expect(offenders, isEmpty);
  });

  test('整个 presentation（含 AppShell）不直接依赖 data', () {
    // 既有例外：桌面输入通道与平台文件选择以 data/platform 通道形式直接调用。
    const knownExceptions = <String>{
      'lib/presentation/assistant/chat/assistant_page.dart -> ../../../data/platform/desktop_input_channel.dart',
      'lib/presentation/assistant/chat/assistant_page.dart -> ../../../data/platform/file_picker.dart',
      'lib/presentation/assistant/chat/planning_library_page.dart -> ../../../data/platform/desktop_input_channel.dart',
    };
    final offenders = <String>[];
    for (final file in _layerFiles('presentation')) {
      for (final directive in _directives(file)) {
        final path = _internalPath(file.path, directive.uri);
        if (path?.startsWith('lib/data/') ?? false) {
          final offender = '${file.path} -> ${directive.uri}';
          if (!knownExceptions.contains(offender)) offenders.add(offender);
        }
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

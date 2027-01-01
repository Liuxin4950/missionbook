import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_core/agent_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_tool_router.dart';
import 'package:mission_book/application/assistant/planning_library.dart';
import 'package:mission_book/data/assistant/native_development_runtime.dart';
import 'package:mission_book/data/assistant/planning_workspace_io.dart';

void main() {
  test('NativePlanningWorkspacePort 默认创建独立四分目录，物化输入并回收 HTML 交付物', () async {
    final temp = await Directory.systemTemp.createTemp('mb_ws_test_');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final library = _MemoryLibrary();
    final src = await library.saveTextFile('原稿.txt', '第一章 起点');
    final port = NativePlanningWorkspacePort(baseDirResolver: () async => temp);

    final ws = await port.prepare(
      taskId: '12345678-abcd-ef00',
      taskTitle: '小说阅读器',
      inputFileIds: [src['fileId']! as String],
      library: library,
    );
    expect(ws.isIsolated, isTrue);
    expect(await Directory(ws.workingDirectory).exists(), isTrue);
    expect(await Directory(ws.inputsPath).exists(), isTrue);
    expect(await Directory(ws.deliverablesPath).exists(), isTrue);
    expect(await Directory(ws.verificationPath).exists(), isTrue);
    expect(ws.materializedInputs, hasLength(1));
    expect(
      await File(ws.materializedInputs.single.path).readAsString(),
      '第一章 起点',
    );

    // 模拟开发助手将最终 HTML 阅读器写入 deliverables/。
    final readerFile = File(
      '${ws.deliverablesPath}${Platform.pathSeparator}小说阅读器.html',
    );
    await readerFile.writeAsString('<html><body><h1>阅读器</h1></body></html>');

    final collected = await port.collectDeliverables(
      workspace: ws,
      library: library,
    );
    expect(collected, hasLength(1));
    expect(collected.single['name'], '小说阅读器.html');
    expect(collected.single['extension'], 'html');
    expect(
      isHtmlLibraryFile(
        collected.single['extension'] as String?,
        collected.single['name'] as String,
      ),
      isTrue,
    );
  });

  test('NativePlanningWorkspacePort 显式指定项目目录时允许直接工作且拒绝不存在路径', () async {
    final temp = await Directory.systemTemp.createTemp('mb_proj_test_');
    final projectDir = Directory('${temp.path}${Platform.pathSeparator}app');
    await projectDir.create(recursive: true);
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final port = NativePlanningWorkspacePort(baseDirResolver: () async => temp);

    final ws = await port.prepare(
      taskId: 'abcd1234-5678',
      taskTitle: '修改已有项目',
      explicitProjectPath: projectDir.path,
    );
    expect(ws.isIsolated, isFalse);
    expect(ws.workingDirectory, projectDir.absolute.path);

    await expectLater(
      port.prepare(
        taskId: 'abcd1234-9999',
        taskTitle: '无效路径',
        explicitProjectPath: '${temp.path}${Platform.pathSeparator}missing',
      ),
      throwsFormatException,
    );
  });

  test('Windows 缺失系统 Node.js 时可自动调用应用独立目录便携版 Node 安装器', () async {
    final temp = await Directory.systemTemp.createTemp('mb_win_node_test_');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final nodeDir = Directory('${temp.path}${Platform.pathSeparator}node');
    final nodeExe = '${nodeDir.path}${Platform.pathSeparator}node.exe';
    final npmCmd = '${nodeDir.path}${Platform.pathSeparator}npm.cmd';
    var provisionCalled = false;
    final phases = <String>[];

    final runtime = NativeDevelopmentRuntime(
      host: NativeDevelopmentHost.windows,
      autoInstallPortableNode: true,
      runtimeDirResolver: () async => temp.path,
      environment: const {},
      fileExists: (path) {
        final local = path.replaceAll('\\', Platform.pathSeparator);
        return local.startsWith(temp.path) && File(local).existsSync();
      },
      runProcess: (exe, args, {environment, workingDirectory}) async {
        if (args.contains('--version')) {
          return ProcessResult(1, 0, exe.endsWith('node.exe') ? 'v24.13.0' : '0.3.2', '');
        }
        return ProcessResult(1, 1, '', '');
      },
      startProcess: (exe, args, {environment, workingDirectory}) async {
        // 模拟 npm install 成功落盘 @deepseek-ai/dsh。
        final bin = File(
          [temp.path, 'node_modules', '@deepseek-ai', 'dsh', 'lib', 'bin.js'].join(Platform.pathSeparator),
        );
        await bin.parent.create(recursive: true);
        await bin.writeAsString('// dsh');
        return _CompletedProcess();
      },
      portableNodeProvisioner: ({
        required runtimeDir,
        required onProgress,
        required isCancelled,
      }) async {
        provisionCalled = true;
        onProgress('downloading_node', 50, 100);
        await nodeDir.create(recursive: true);
        await File(nodeExe).writeAsString('node');
        await File(npmCmd).writeAsString('npm');
        onProgress('extracting_node', 100, 100);
        return (nodePath: nodeExe, npmPath: npmCmd);
      },
    );
    final sub = runtime.progress.listen((p) => phases.add(p.phase));
    addTearDown(() async {
      await sub.cancel();
      await runtime.stop();
    });

    final status = await runtime.install();
    await Future<void>.delayed(Duration.zero);
    expect(provisionCalled, isTrue);
    expect(status.installed, isTrue);
    expect(phases, containsAllInOrder(['downloading_node', 'extracting_node', 'installed']));
  });

  test('devExecute 工具路由与中文标签正确解析 run / rework / get', () {
    expect(
      resolveToolCall('devExecute', {'method': 'get'}).legacyName,
      'getDevEnvironment',
    );
    expect(
      resolveToolCall('devExecute', {
        'method': 'post',
        'scope': 'run',
        'taskTitle': '阅读器',
        'instruction': '构建 HTML 阅读器',
      }).legacyName,
      'runDevTask',
    );
    expect(
      resolveToolCall('devExecute', {
        'method': 'post',
        'scope': 'rework',
        'taskId': 't1',
        'instruction': '修复夜间模式按钮',
      }).legacyName,
      'reworkDevTask',
    );
    expect(
      assistantToolActionLabel(
        'devExecute',
        {'method': 'post', 'scope': 'run', 'taskTitle': 'a', 'instruction': 'b'},
        isWrite: true,
      ),
      '委派开发助手执行',
    );
  });
}

class _CompletedProcess implements NativeManagedProcess {
  @override
  int get pid => 12345;
  @override
  Stream<List<int>> get stdout => const Stream.empty();
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  Future<int> get exitCode => Future.value(0);
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
}

class _MemoryLibrary implements PlanningLibrary {
  final Map<String, ({String name, String text})> _files = {};
  var _seq = 0;

  @override
  Future<Map<String, Object?>> saveTextFile(
    String name,
    String content, {
    bool overwrite = false,
    Map<String, Object?>? provenance,
  }) async {
    final id = 'f-${++_seq}';
    _files[id] = (name: name, text: content);
    return describe(id);
  }

  @override
  Future<Map<String, Object?>> describe(
    String id, {
    bool ensureIndex = false,
    CancellationToken? token,
  }) async {
    final f = _files[id]!;
    return {
      'fileId': id,
      'name': f.name,
      'kind': 'text',
      'extension': planningFileExtension(f.name) ?? 'txt',
      'characters': f.text.runes.length,
      'lines': f.text.split('\n').length,
      'bytes': utf8.encode(f.text).length,
    };
  }

  @override
  Future<Uint8List?> readOriginalBytes(
    String id, {
    int maxBytes = 20 * 1024 * 1024,
  }) async => Uint8List.fromList(utf8.encode(_files[id]!.text));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

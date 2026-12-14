import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/development_runtime.dart';
import 'package:mission_book/data/assistant/windows_development_runtime.dart';

class _StubProcess implements WindowsManagedProcess {
  _StubProcess({this.pid = 4321});

  @override
  final int pid;
  final StreamController<List<int>> stdoutController =
      StreamController<List<int>>();
  final StreamController<List<int>> stderrController =
      StreamController<List<int>>();
  final Completer<int> exitCompleter = Completer<int>();
  bool killed = false;

  @override
  Stream<List<int>> get stdout => stdoutController.stream;

  @override
  Stream<List<int>> get stderr => stderrController.stream;

  @override
  Future<int> get exitCode => exitCompleter.future;

  void emitStdout(String text) => stdoutController.add(utf8.encode(text));

  void emitStderr(String text) => stderrController.add(utf8.encode(text));

  void complete([int code = 0]) {
    if (!exitCompleter.isCompleted) exitCompleter.complete(code);
    unawaited(stdoutController.close());
    unawaited(stderrController.close());
  }

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    complete(0);
    return true;
  }
}

void main() {
  test('status 优先探测应用托管目录的 bin.js 并报告已安装', () async {
    final runtimeDir =
        r'C:\Users\Tester\AppData\Local\MissionBook\development_runtime';
    final managedBin =
        '$runtimeDir\\node_modules\\@deepseek-ai\\dsh\\lib\\bin.js';
    final runtime = WindowsDevelopmentRuntime(
      runtimeDirResolver: () async => runtimeDir,
      environment: const {
        'PROCESSOR_ARCHITECTURE': 'AMD64',
        'USERPROFILE': r'C:\Users\Tester',
      },
      fileExists: (path) => path == managedBin,
      runProcess: (exe, args, {environment, workingDirectory}) async {
        if (exe == 'where.exe' && args.first == 'node.exe') {
          return ProcessResult(
            1,
            0,
            'C:\\Program Files\\nodejs\\node.exe\r\n',
            '',
          );
        }
        if (exe == r'C:\Program Files\nodejs\node.exe' &&
            args.length == 1 &&
            args.first == '--version') {
          return ProcessResult(2, 0, 'v24.21.0\r\n', '');
        }
        if (exe == r'C:\Program Files\nodejs\node.exe' &&
            args.length == 2 &&
            args.first == managedBin &&
            args[1] == '--version') {
          return ProcessResult(3, 0, '0.2.2-rc.5\r\n', '');
        }
        return ProcessResult(4, 1, '', 'not found');
      },
    );

    expect(runtime.hostKind, DevelopmentRuntimeHostKind.windowsNative);
    expect(runtime.supportsBackendSelection, isFalse);
    expect(runtime.defaultWorkspacePath, r'C:\Users\Tester');

    final status = await runtime.status();
    expect(status.abi, 'x86_64');
    expect(status.installed, isTrue);
    expect(status.corrupt, isFalse);
    expect(status.nodeVersion, '24.21.0');
    expect(status.dshVersion, '0.2.2-rc.5');
    expect(status.runtimeVersion, 'windows-dsh0.2.2-rc.5-node24.21.0');
  });

  test('status 在应用托管目录无 dsh 时回退到全局 dsh 及其同级 bin.js', () async {
    final globalBin =
        r'D:\Environment\nodejs\npm-global\node_modules\@deepseek-ai\dsh\lib\bin.js';
    final runtime = WindowsDevelopmentRuntime(
      runtimeDirResolver: () async => r'C:\temp\empty_runtime',
      environment: const {'PROCESSOR_ARCHITECTURE': 'ARM64'},
      fileExists: (path) => path == globalBin,
      runProcess: (exe, args, {environment, workingDirectory}) async {
        if (exe == 'where.exe' && args.first == 'node.exe') {
          return ProcessResult(
            1,
            0,
            'D:\\Environment\\nodejs\\node.exe\r\n',
            '',
          );
        }
        if (exe == 'where.exe' && args.first == 'dsh.cmd') {
          return ProcessResult(
            2,
            0,
            'D:\\Environment\\nodejs\\npm-global\\dsh.cmd\r\n',
            '',
          );
        }
        if (exe == r'D:\Environment\nodejs\node.exe' &&
            args.first == '--version') {
          return ProcessResult(3, 0, 'v24.21.0\n', '');
        }
        if (exe == r'D:\Environment\nodejs\node.exe' &&
            args.first == globalBin &&
            args[1] == '--version') {
          return ProcessResult(4, 0, '0.2.2-rc.5\n', '');
        }
        return ProcessResult(5, 1, '', '');
      },
    );

    final status = await runtime.status();
    expect(status.abi, 'arm64');
    expect(status.installed, isTrue);
    expect(status.dshVersion, '0.2.2-rc.5');
  });

  test('status 在缺少 Node.js 时返回未安装', () async {
    final runtime = WindowsDevelopmentRuntime(
      runtimeDirResolver: () async => r'C:\temp\runtime',
      environment: const {},
      fileExists: (_) => false,
      runProcess: (exe, args, {environment, workingDirectory}) async =>
          ProcessResult(1, 1, '', 'not found'),
    );

    final status = await runtime.status();
    expect(status.installed, isFalse);
    expect(status.nodeVersion, isNull);
    expect(status.dshVersion, isNull);
  });

  test('install 在缺少 Node.js/npm 时抛出 windows_node_missing', () async {
    final runtime = WindowsDevelopmentRuntime(
      runtimeDirResolver: () async => r'C:\temp\runtime',
      environment: const {},
      fileExists: (_) => false,
      runProcess: (exe, args, {environment, workingDirectory}) async =>
          ProcessResult(1, 1, '', ''),
    );

    await expectLater(
      runtime.install(),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'windows_node_missing',
        ),
      ),
    );
  });

  test('install 成功发送进度并在 cancelInstall 时抛出取消错误', () async {
    final tempDir = await Directory.systemTemp.createTemp('mb_win_rt_test_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    // 托管 bin.js 的绝对前缀随平台目录变化，按固定后缀识别，避免把 Linux
    // 临时目录误当成 Windows 盘符路径。
    bool isManagedBin(String path) => path
        .replaceAll('/', '\\')
        .endsWith(r'\node_modules\@deepseek-ai\dsh\lib\bin.js');
    var installedOnDisk = false;
    final installProc = _StubProcess(pid: 8801);
    final phases = <String>[];

    final runtime = WindowsDevelopmentRuntime(
      runtimeDirResolver: () async => tempDir.path,
      environment: const {'PROCESSOR_ARCHITECTURE': 'AMD64'},
      fileExists: (path) => installedOnDisk && isManagedBin(path),
      runProcess: (exe, args, {environment, workingDirectory}) async {
        if (exe == 'where.exe' && args.first == 'node.exe') {
          return ProcessResult(1, 0, 'C:\\nodejs\\node.exe\r\n', '');
        }
        if (exe == 'where.exe' && args.first == 'npm.cmd') {
          return ProcessResult(2, 0, 'C:\\nodejs\\npm.cmd\r\n', '');
        }
        if (exe == r'C:\nodejs\node.exe' && args.first == '--version') {
          return ProcessResult(3, 0, 'v24.21.0\r\n', '');
        }
        if (exe == r'C:\nodejs\node.exe' &&
            args.length == 2 &&
            isManagedBin(args.first) &&
            args[1] == '--version') {
          return ProcessResult(4, 0, '0.2.2-rc.5\r\n', '');
        }
        return ProcessResult(5, 1, '', '');
      },
      startProcess: (exe, args, {environment, workingDirectory}) async {
        expect(exe, 'cmd.exe');
        expect(args.last, startsWith('@deepseek-ai/dsh@'));
        Future<void>.delayed(const Duration(milliseconds: 10), () {
          installedOnDisk = true;
          installProc.complete(0);
        });
        return installProc;
      },
    );

    final sub = runtime.progress.listen((event) => phases.add(event.phase));
    addTearDown(sub.cancel);

    final status = await runtime.install();
    await Future<void>.delayed(Duration.zero);
    expect(status.installed, isTrue);
    expect(phases, ['preparing', 'downloading', 'installed']);

    // 验证 cancelInstall 会中止安装进程并抛出 runtime_install_cancelled
    final cancelProc = _StubProcess(pid: 8802);
    final taskkillCalls = <List<String>>[];
    // 只有安装进程真正启动后 cancelInstall 才能终止它；用启动信号替代固定延时，
    // 避免慢环境在进程尚未拉起时就取消而误判。
    final started = Completer<void>();
    final cancelRuntime = WindowsDevelopmentRuntime(
      runtimeDirResolver: () async => tempDir.path,
      environment: const {},
      fileExists: (_) => false,
      runProcess: (exe, args, {environment, workingDirectory}) async {
        if (exe == 'where.exe' && args.first == 'node.exe') {
          return ProcessResult(1, 0, 'C:\\nodejs\\node.exe\r\n', '');
        }
        if (exe == 'where.exe' && args.first == 'npm.cmd') {
          return ProcessResult(2, 0, 'C:\\nodejs\\npm.cmd\r\n', '');
        }
        if (exe == 'taskkill') {
          taskkillCalls.add(args);
          cancelProc.complete(1);
          return ProcessResult(3, 0, '', '');
        }
        return ProcessResult(4, 1, '', '');
      },
      startProcess: (exe, args, {environment, workingDirectory}) async {
        if (!started.isCompleted) started.complete();
        return cancelProc;
      },
    );

    final installing = cancelRuntime.install();
    await started.future.timeout(const Duration(seconds: 2));
    await cancelRuntime.cancelInstall();

    await expectLater(
      installing,
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'runtime_install_cancelled',
        ),
      ),
    );
    expect(taskkillCalls, isNotEmpty);
  });

  test('start 解析回环地址并在 stop 时终止进程树；拒绝非回环地址和提前退出', () async {
    final managedBin = r'C:\runtime\node_modules\@deepseek-ai\dsh\lib\bin.js';
    final dshProc = _StubProcess(pid: 9001);
    final taskkillArgs = <List<String>>[];

    final runtime = WindowsDevelopmentRuntime(
      runtimeDirResolver: () async => r'C:\runtime',
      preparePatchFile: (_) async => r'C:\runtime\dsh-web.patch.yml',
      prepareDshHome: (_) async => r'C:\runtime\dsh_home',
      environment: const {'USERPROFILE': r'C:\Users\Tester'},
      fileExists: (path) => path == managedBin,
      runProcess: (exe, args, {environment, workingDirectory}) async {
        if (exe == 'where.exe' && args.first == 'node.exe') {
          return ProcessResult(1, 0, 'C:\\nodejs\\node.exe\r\n', '');
        }
        if (exe == 'taskkill') {
          taskkillArgs.add(args);
          dshProc.complete(0);
          return ProcessResult(2, 0, '', '');
        }
        return ProcessResult(3, 1, '', '');
      },
      startProcess: (exe, args, {environment, workingDirectory}) async {
        expect(exe, r'C:\nodejs\node.exe');
        expect(environment?['DSH_HOME'], r'C:\runtime\dsh_home');
        expect(args, [
          managedBin,
          'web',
          '--patch',
          r'C:\runtime\dsh-web.patch.yml',
          '--host',
          '127.0.0.1',
          '--port',
          '0',
          '--no-open',
        ]);
        Future<void>.delayed(const Duration(milliseconds: 10), () {
          dshProc.emitStdout(
            'dsh web: http://127.0.0.1:43123/?token=secret-tk\n',
          );
        });
        return dshProc;
      },
    );

    final launchUrl = await runtime.start();
    expect(launchUrl, 'http://127.0.0.1:43123?token=secret-tk');
    // 再次调用复用同一进程
    expect(await runtime.start(), launchUrl);

    await runtime.stop();
    expect(taskkillArgs.single, ['/PID', '9001', '/T', '/F']);

    // 非回环地址必须拒绝
    final nonLoopbackProc = _StubProcess(pid: 9002);
    final nonLoopbackRuntime = WindowsDevelopmentRuntime(
      runtimeDirResolver: () async => r'C:\runtime',
      preparePatchFile: (_) async => r'C:\runtime\dsh-web.patch.yml',
      prepareDshHome: (_) async => r'C:\runtime\dsh_home',
      environment: const {},
      fileExists: (path) => path == managedBin,
      runProcess: (exe, args, {environment, workingDirectory}) async {
        if (exe == 'where.exe' && args.first == 'node.exe') {
          return ProcessResult(1, 0, 'C:\\nodejs\\node.exe\r\n', '');
        }
        if (exe == 'taskkill') {
          nonLoopbackProc.complete(0);
          return ProcessResult(2, 0, '', '');
        }
        return ProcessResult(3, 1, '', '');
      },
      startProcess: (exe, args, {environment, workingDirectory}) async {
        Future<void>.delayed(const Duration(milliseconds: 10), () {
          nonLoopbackProc.emitStdout(
            'dsh web: http://192.168.1.5:3080/?token=abc\n',
          );
        });
        return nonLoopbackProc;
      },
    );
    await expectLater(
      nonLoopbackRuntime.start(),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'windows_start_failed',
        ),
      ),
    );

    // 提前退出立即失败
    final crashProc = _StubProcess(pid: 9003);
    final crashRuntime = WindowsDevelopmentRuntime(
      runtimeDirResolver: () async => r'C:\runtime',
      preparePatchFile: (_) async => r'C:\runtime\dsh-web.patch.yml',
      prepareDshHome: (_) async => r'C:\runtime\dsh_home',
      environment: const {},
      fileExists: (path) => path == managedBin,
      runProcess: (exe, args, {environment, workingDirectory}) async {
        if (exe == 'where.exe' && args.first == 'node.exe') {
          return ProcessResult(1, 0, 'C:\\nodejs\\node.exe\r\n', '');
        }
        return ProcessResult(3, 1, '', '');
      },
      startProcess: (exe, args, {environment, workingDirectory}) async {
        Future<void>.delayed(const Duration(milliseconds: 10), () {
          crashProc.emitStderr('EADDRINUSE\n');
          crashProc.complete(1);
        });
        return crashProc;
      },
    );
    await expectLater(
      crashRuntime.start(),
      throwsA(
        isA<PlatformException>()
            .having((e) => e.code, 'code', 'windows_start_failed')
            .having((e) => e.message, 'message', contains('EADDRINUSE')),
      ),
    );
  });

  test('checkUpdate 对比已安装与远端 DSH 版本', () async {
    final managedBin = r'C:\runtime\node_modules\@deepseek-ai\dsh\lib\bin.js';
    final runtime = WindowsDevelopmentRuntime(
      runtimeDirResolver: () async => r'C:\runtime',
      environment: const {'PROCESSOR_ARCHITECTURE': 'AMD64'},
      fileExists: (path) => path == managedBin,
      runProcess: (exe, args, {environment, workingDirectory}) async {
        if (exe == 'where.exe' && args.first == 'node.exe') {
          return ProcessResult(1, 0, 'C:\\nodejs\\node.exe\r\n', '');
        }
        if (exe == 'where.exe' && args.first == 'npm.cmd') {
          return ProcessResult(2, 0, 'C:\\nodejs\\npm.cmd\r\n', '');
        }
        if (exe == r'C:\nodejs\node.exe' && args.first == '--version') {
          return ProcessResult(3, 0, 'v24.21.0\r\n', '');
        }
        if (exe == r'C:\nodejs\node.exe' && args.first == managedBin) {
          return ProcessResult(4, 0, '0.2.2-rc.5\r\n', '');
        }
        if (exe == 'cmd.exe' && args.contains('view')) {
          return ProcessResult(5, 0, '0.2.3\r\n', '');
        }
        return ProcessResult(6, 1, '', '');
      },
    );

    final update = await runtime.checkUpdate();
    expect(update.installedVersion, '0.2.2-rc.5');
    expect(update.remoteVersion, '0.2.3');
    expect(update.updateAvailable, isTrue);
  });

  test('checkUpdate 优先解析 dist-tags 中的 DSH 3.0 通道并探测基础工具链', () async {
    final managedBin = r'C:\runtime\node_modules\@deepseek-ai\dsh\lib\bin.js';
    final runtime = WindowsDevelopmentRuntime(
      runtimeDirResolver: () async => r'C:\runtime',
      environment: const {'PROCESSOR_ARCHITECTURE': 'AMD64'},
      fileExists: (path) => path == managedBin,
      runProcess: (exe, args, {environment, workingDirectory}) async {
        if (exe == 'where.exe' && args.first == 'node.exe') {
          return ProcessResult(1, 0, 'C:\\nodejs\\node.exe\r\n', '');
        }
        if (exe == 'where.exe' && args.first == 'npm.cmd') {
          return ProcessResult(2, 0, 'C:\\nodejs\\npm.cmd\r\n', '');
        }
        if (exe == 'where.exe' && args.first == 'git.exe') {
          return ProcessResult(3, 0, 'C:\\Git\\cmd\\git.exe\r\n', '');
        }
        if (exe == 'where.exe' && args.first == 'python.exe') {
          return ProcessResult(4, 0, 'C:\\Python312\\python.exe\r\n', '');
        }
        if (exe == 'where.exe' && args.first == 'pnpm.cmd') {
          return ProcessResult(5, 0, 'C:\\nodejs\\pnpm.cmd\r\n', '');
        }
        if (exe == r'C:\nodejs\node.exe' && args.first == '--version') {
          return ProcessResult(6, 0, 'v24.21.0\r\n', '');
        }
        if (exe == r'C:\nodejs\node.exe' && args.first == managedBin) {
          return ProcessResult(7, 0, '0.3.0-rc.1\r\n', '');
        }
        if (exe == r'C:\Git\cmd\git.exe' && args.first == '--version') {
          return ProcessResult(8, 0, 'git version 2.54.0.windows.1\r\n', '');
        }
        if (exe == r'C:\Python312\python.exe' && args.first == '--version') {
          return ProcessResult(9, 0, 'Python 3.12.15\r\n', '');
        }
        if (exe == 'cmd.exe' && args.contains(r'C:\nodejs\pnpm.cmd')) {
          return ProcessResult(10, 0, '11.28.5\r\n', '');
        }
        if (exe == 'cmd.exe' && args.contains('dist-tags')) {
          return ProcessResult(
            11,
            0,
            '{"latest":"0.2.2-rc.5","next":"0.3.0-rc.1"}\r\n',
            '',
          );
        }
        return ProcessResult(12, 1, '', '');
      },
    );

    final status = await runtime.status();
    expect(status.dshVersion, '0.3.0-rc.1');
    expect(status.toolchain['git'], '2.54.0.windows.1');
    expect(status.toolchain['python'], '3.12.15');
    expect(status.toolchain['pnpm'], '11.28.5');
    expect(status.runtimeWarning, contains('24.22.3'));
    expect(status.missingCoreTools, isEmpty);

    final update = await runtime.checkUpdate();
    expect(update.remoteVersion, '0.3.0-rc.1');
    expect(update.updateAvailable, isFalse);
  });

  test('preparePatchFileAt 复用已有相同补丁并在主目录不可写时回退临时目录', () async {
    final root = await Directory.systemTemp.createTemp('mb_patch_test_');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    final sep = Platform.isWindows ? '\\' : '/';
    final primaryDir = '${root.path}${sep}primary';
    final first = await WindowsDevelopmentRuntime.preparePatchFileAt(
      primaryDir,
      fallbackDir: '${root.path}${sep}fallback',
    );
    final file = File(first);
    expect(await file.exists(), isTrue);
    final beforeStat = await file.stat();

    // 等极短时间后再次调用，若直接复用则修改时间不变且不重写。
    await Future<void>.delayed(const Duration(milliseconds: 25));
    final second = await WindowsDevelopmentRuntime.preparePatchFileAt(
      primaryDir,
      fallbackDir: '${root.path}${sep}fallback',
    );
    expect(second, first);
    final afterStat = await file.stat();
    expect(afterStat.modified, beforeStat.modified);

    // 主路径是一个普通文件（不是目录）时 create(recursive: true) 抛 FileSystemException，
    // 必须自动回退到 fallback/missionbook_dsh/dsh-web.patch.yml。
    final blockedPath = '${root.path}${sep}blocked_file';
    await File(blockedPath).writeAsString('not-a-dir');
    final fallbackPatch = await WindowsDevelopmentRuntime.preparePatchFileAt(
      blockedPath,
      fallbackDir: '${root.path}${sep}fallback',
    );
    expect(fallbackPatch, contains('missionbook_dsh'));
    expect(await File(fallbackPatch).exists(), isTrue);
  });

  test('prepareDshHomeAt 在主目录不可写时回退临时目录且启动错误优先保留非栈行', () async {
    final root = await Directory.systemTemp.createTemp('mb_dsh_home_test_');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    final sep = Platform.isWindows ? '\\' : '/';
    final okHome = await WindowsDevelopmentRuntime.prepareDshHomeAt(
      '${root.path}${sep}primary',
      fallbackDir: '${root.path}${sep}fallback',
    );
    // 落盘 helper 在非 Windows 上按平台分隔符返回真实路径，Windows 生产路径保持反斜杠。
    expect(okHome, '${root.path}${sep}primary${sep}dsh_home');
    expect(await Directory(okHome).exists(), isTrue);

    final blocked = '${root.path}${sep}blocked_file';
    await File(blocked).writeAsString('not-a-dir');
    final fallbackHome = await WindowsDevelopmentRuntime.prepareDshHomeAt(
      blocked,
      fallbackDir: '${root.path}${sep}fallback',
    );
    expect(fallbackHome, contains('missionbook_dsh'));
    expect(await Directory(fallbackHome).exists(), isTrue);

    final managedBin = r'C:\runtime\node_modules\@deepseek-ai\dsh\lib\bin.js';
    final crashProc = _StubProcess(pid: 9004);
    final runtime = WindowsDevelopmentRuntime(
      runtimeDirResolver: () async => r'C:\runtime',
      preparePatchFile: (_) async => r'C:\runtime\dsh-web.patch.yml',
      prepareDshHome: (_) async => r'C:\runtime\dsh_home',
      environment: const {},
      fileExists: (path) => path == managedBin,
      runProcess: (exe, args, {environment, workingDirectory}) async {
        if (exe == 'where.exe' && args.first == 'node.exe') {
          return ProcessResult(1, 0, 'C:\\nodejs\\node.exe\r\n', '');
        }
        return ProcessResult(3, 1, '', '');
      },
      startProcess: (exe, args, {environment, workingDirectory}) async {
        Future<void>.delayed(const Duration(milliseconds: 10), () {
          crashProc.emitStderr('Error: EACCES: permission denied\n');
          for (var i = 0; i < 15; i++) {
            crashProc.emitStderr(
              '    at frame$i (file:///dsh/lib/boot.js:$i:1)\n',
            );
          }
          crashProc.complete(1);
        });
        return crashProc;
      },
    );

    await expectLater(
      runtime.start(),
      throwsA(
        isA<PlatformException>()
            .having((e) => e.code, 'code', 'windows_start_failed')
            .having(
              (e) => e.message,
              'message',
              contains('EACCES: permission denied'),
            )
            .having((e) => e.message, 'message', isNot(contains('at frame14'))),
      ),
    );
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart' show DshLaunchUrl;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../application/assistant/development_runtime.dart';

/// 按当前桌面/移动平台返回对应的本机开发模式运行时实现。
LocalDevelopmentRuntime createDevelopmentRuntime() => Platform.isWindows
    ? WindowsDevelopmentRuntime()
    : LocalDevelopmentRuntime();

/// 抽象进程运行器，便于在单元测试中替换真实 Windows 子进程。
typedef WindowsProcessRunner =
    Future<ProcessResult> Function(
      String executable,
      List<String> arguments, {
      Map<String, String>? environment,
      String? workingDirectory,
    });

/// 抽象长驻进程启动器，便于注入可控的标准输出与退出状态。
typedef WindowsProcessStarter =
    Future<WindowsManagedProcess> Function(
      String executable,
      List<String> arguments, {
      Map<String, String>? environment,
      String? workingDirectory,
    });

/// 可测试的受控进程接口，统一真实 `Process` 与测试桩。
abstract class WindowsManagedProcess {
  int get pid;
  Stream<List<int>> get stdout;
  Stream<List<int>> get stderr;
  Future<int> get exitCode;
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]);
}

class _RealWindowsManagedProcess implements WindowsManagedProcess {
  _RealWindowsManagedProcess(this._process);

  final Process _process;

  @override
  int get pid => _process.pid;

  @override
  Stream<List<int>> get stdout => _process.stdout;

  @override
  Stream<List<int>> get stderr => _process.stderr;

  @override
  Future<int> get exitCode => _process.exitCode;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) =>
      _process.kill(signal);
}

/// Windows 本机 DSH 运行环境：直接探测或通过 npm 安装 `@deepseek-ai/dsh`，
/// 并以子进程方式托管 `dsh web --host 127.0.0.1 --port 0 --no-open`。
class WindowsDevelopmentRuntime extends LocalDevelopmentRuntime {
  WindowsDevelopmentRuntime({
    WindowsProcessRunner? runProcess,
    WindowsProcessStarter? startProcess,
    Future<String> Function()? runtimeDirResolver,
    Future<String> Function(String runtimeDir)? preparePatchFile,
    Future<String> Function(String runtimeDir)? prepareDshHome,
    Map<String, String>? environment,
    bool Function(String path)? fileExists,
    Duration startTimeout = const Duration(seconds: 45),
    Duration checkUpdateTimeout = const Duration(seconds: 15),
  }) : _runProcess = runProcess ?? _defaultRunProcess,
       _startProcess = startProcess ?? _defaultStartProcess,
       _runtimeDirResolver = runtimeDirResolver ?? _defaultRuntimeDir,
       _preparePatchFile = preparePatchFile ?? _defaultPreparePatchFile,
       _prepareDshHome = prepareDshHome ?? _defaultPrepareDshHome,
       _environment = environment ?? Platform.environment,
       _fileExists = fileExists ?? ((path) => File(path).existsSync()),
       _startTimeout = startTimeout,
       _checkUpdateTimeout = checkUpdateTimeout;

  final WindowsProcessRunner _runProcess;
  final WindowsProcessStarter _startProcess;
  final Future<String> Function() _runtimeDirResolver;
  final Future<String> Function(String runtimeDir) _preparePatchFile;
  final Future<String> Function(String runtimeDir) _prepareDshHome;
  final Map<String, String> _environment;
  final bool Function(String path) _fileExists;
  final Duration _startTimeout;
  final Duration _checkUpdateTimeout;

  final StreamController<DevelopmentRuntimeProgress> _progressController =
      StreamController<DevelopmentRuntimeProgress>.broadcast();

  WindowsManagedProcess? _process;
  String? _launchUrl;
  WindowsManagedProcess? _installProcess;
  bool _installCancelled = false;

  @override
  DevelopmentRuntimeHostKind get hostKind =>
      DevelopmentRuntimeHostKind.windowsNative;

  @override
  bool get supportsBackendSelection => false;

  @override
  String? get defaultWorkspacePath {
    for (final key in const ['USERPROFILE', 'HOME']) {
      final value = _environment[key]?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    final current = Directory.current.path.trim();
    return current.isEmpty ? null : current;
  }

  @override
  Stream<DevelopmentRuntimeProgress> get progress => _progressController.stream;

  static Future<ProcessResult> _defaultRunProcess(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
    String? workingDirectory,
  }) => Process.run(
    executable,
    arguments,
    environment: environment,
    workingDirectory: workingDirectory,
  );

  static Future<WindowsManagedProcess> _defaultStartProcess(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
    String? workingDirectory,
  }) async {
    final process = await Process.start(
      executable,
      arguments,
      environment: environment,
      workingDirectory: workingDirectory,
    );
    return _RealWindowsManagedProcess(process);
  }

  static Future<String> _defaultPreparePatchFile(String runtimeDir) =>
      preparePatchFileAt(runtimeDir);

  static Future<String> _defaultPrepareDshHome(String runtimeDir) =>
      prepareDshHomeAt(runtimeDir);

  @visibleForTesting
  static Future<String> prepareDshHomeAt(
    String runtimeDir, {
    String? fallbackDir,
  }) async {
    try {
      return await _ensureWritableDir(_joinDiskPath([runtimeDir, 'dsh_home']));
    } on FileSystemException {
      final fallback = _joinDiskPath([
        fallbackDir ?? Directory.systemTemp.path,
        'missionbook_dsh',
        'dsh_home',
      ]);
      return _ensureWritableDir(fallback);
    }
  }

  static Future<String> _ensureWritableDir(String dir) async {
    await Directory(dir).create(recursive: true);
    final probe = File(_joinDiskPath([dir, '.missionbook_write_probe.$pid']));
    await probe.writeAsString('', flush: true);
    await probe.delete();
    return dir;
  }

  @visibleForTesting
  static Future<String> preparePatchFileAt(
    String runtimeDir, {
    String? fallbackDir,
  }) async {
    try {
      return await _ensurePatchFileAt(runtimeDir);
    } on FileSystemException {
      final fallback = _joinDiskPath([
        fallbackDir ?? Directory.systemTemp.path,
        'missionbook_dsh',
      ]);
      return _ensurePatchFileAt(fallback);
    }
  }

  static Future<String> _ensurePatchFileAt(String dir) async {
    final patchPath = _joinDiskPath([dir, 'dsh-web.patch.yml']);
    final target = File(patchPath);
    try {
      if (await target.exists() &&
          await target.readAsString() == _windowsWebPatchYaml) {
        return patchPath;
      }
    } on FileSystemException {
      // 文件不可读时继续尝试重写或走临时目录回退。
    }
    await Directory(dir).create(recursive: true);
    final temp = File(
      _joinDiskPath([
        dir,
        'dsh-web.patch.$pid.${DateTime.now().microsecondsSinceEpoch}.tmp',
      ]),
    );
    await temp.writeAsString(_windowsWebPatchYaml, flush: true);
    try {
      await temp.rename(patchPath);
    } on FileSystemException {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
      await target.writeAsString(_windowsWebPatchYaml, flush: true);
    }
    return patchPath;
  }

  static const _windowsWebPatchYaml = '''- id: directory-picker
  disabled: true
- insert:
    - id: missionbook-directory-picker-browse
      name: '@deepseek-ai/dsh-host-directory-picker-browse'
''';

  static Future<String> _defaultRuntimeDir() async {
    try {
      final supportDir = await getApplicationSupportDirectory();
      final path = supportDir.path.trim();
      if (path.isNotEmpty) {
        return _joinWindowsPath([path, 'development_runtime']);
      }
    } catch (_) {
      // 无 Flutter 绑定或平台目录不可用时回退 LOCALAPPDATA。
    }
    final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
    if (localAppData != null && localAppData.isNotEmpty) {
      return _joinWindowsPath([
        localAppData,
        'MissionBook',
        'development_runtime',
      ]);
    }
    return _joinWindowsPath([Directory.systemTemp.path, 'missionbook_dsh']);
  }

  @override
  Future<DevelopmentRuntimeStatus> status({DevelopmentBackend? backend}) async {
    final abi = _detectAbi();
    final nodePath = await _locateNode();
    final nodeFuture = nodePath == null
        ? Future<String?>.value(null)
        : _readNodeVersion(nodePath);
    final runtimeDir = await _runtimeDirResolver();
    final dshFuture = _locateDsh(runtimeDir: runtimeDir, nodePath: nodePath);
    final toolchainFuture = _probeToolchain(nodePath: nodePath);
    final nodeVersion = await nodeFuture;
    final dsh = await dshFuture;
    final dshVersion = dsh == null
        ? null
        : await _readDshVersion(dsh, nodePath: nodePath);
    final toolchain = await toolchainFuture;
    if (nodeVersion != null && nodeVersion.isNotEmpty) {
      toolchain['node'] = nodeVersion;
    }
    final installed =
        nodePath != null &&
        dsh != null &&
        dshVersion != null &&
        dshVersion.isNotEmpty;
    final managedPackageJson = _joinWindowsPath([runtimeDir, 'package.json']);
    final corrupt =
        !installed && dsh == null && _fileExists(managedPackageJson);
    final running = _process != null && _launchUrl != null;
    final runtimeVersion = installed
        ? 'windows-dsh$dshVersion'
              '${nodeVersion == null || nodeVersion.isEmpty ? '' : '-node$nodeVersion'}'
        : null;
    final runtimeWarning = _nodeCompatibilityWarning(
      dshVersion: dshVersion,
      nodeVersion: nodeVersion,
    );
    return DevelopmentRuntimeStatus(
      abi: abi,
      backend: DevelopmentBackend.proot,
      installed: installed,
      corrupt: corrupt,
      runtimeVersion: runtimeVersion,
      dshVersion: dshVersion,
      nodeVersion: nodeVersion,
      toolchain: Map.unmodifiable(toolchain),
      runtimeWarning: runtimeWarning,
      running: running,
      launchUrl: running ? _launchUrl : null,
      bundledAvailable: true,
      signature: 'verified',
    );
  }

  /// 检查 DSH 0.3.0+ 是否运行在低于官方 engines 要求（^24.22.3 || >=26.13.1）的 Node 上。
  static String? _nodeCompatibilityWarning({
    required String? dshVersion,
    required String? nodeVersion,
  }) {
    if (dshVersion == null ||
        dshVersion.isEmpty ||
        nodeVersion == null ||
        nodeVersion.isEmpty) {
      return null;
    }
    if (_compareSemverLike(dshVersion, '0.3.0-alpha.0') < 0) return null;
    final major = int.tryParse(nodeVersion.split('.').firstOrNull ?? '');
    if (major == null) return null;
    final ok = major >= 26
        ? _compareSemverLike(nodeVersion, '26.13.1') >= 0
        : major == 25 ||
              (major == 24 && _compareSemverLike(nodeVersion, '24.22.3') >= 0);
    if (ok) return null;
    return '当前 Node $nodeVersion 低于 DSH 0.3.0 推荐版本（24.22.3+ 或 26.13.1+），建议升级 Node.js。';
  }

  @override
  Future<DevelopmentRootStatus> probeRoot({bool force = false}) async =>
      const DevelopmentRootStatus(
        checked: true,
        available: false,
        reasonCode: 'unsupported_platform',
      );

  @override
  Future<DevelopmentRuntimeStatus> install() async {
    _installCancelled = false;
    final nodePath = await _locateNode();
    final npmPath = await _locateNpm();
    if (nodePath == null || npmPath == null) {
      throw PlatformException(
        code: 'windows_node_missing',
        message: '未检测到 Node.js 或 npm，请先安装 Node.js 20+ 后重试。',
      );
    }

    _throwIfInstallCancelled();
    _emitProgress(phase: 'preparing', received: 0, total: 0);

    final runtimeDir = await _runtimeDirResolver();
    await Directory(runtimeDir).create(recursive: true);
    _throwIfInstallCancelled();
    _emitProgress(phase: 'downloading', received: 0, total: 0);

    var packageSpec = '@deepseek-ai/dsh@next';
    try {
      final resolved = await _resolveRemoteDshTarget(npmPath);
      if (resolved != null && resolved.isNotEmpty) {
        packageSpec = '@deepseek-ai/dsh@$resolved';
      }
    } catch (_) {
      // 无法提前解析 dist-tags 时回退到 next，确保拉取最新 3.0 通道。
    }

    final command = _buildCommandInvocation(npmPath, [
      'install',
      '--prefix',
      runtimeDir,
      '--no-audit',
      '--no-fund',
      '--engine-strict=false',
      packageSpec,
    ]);
    final process = await _startProcess(
      command.executable,
      command.arguments,
      environment: _childEnvironment(),
      workingDirectory: runtimeDir,
    );
    _installProcess = process;
    if (_installCancelled) {
      // 取消发生在进程启动前时，立即终止刚拉起的安装进程，避免继续安装。
      await _terminateProcessTree(process);
    }

    final stderrTail = <String>[];
    final stdoutSub = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((_) {});
    final stderrSub = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          final trimmed = line.trim();
          if (trimmed.isNotEmpty) {
            stderrTail.add(trimmed);
            if (stderrTail.length > 8) stderrTail.removeAt(0);
          }
        });

    try {
      final exitCode = await process.exitCode;
      if (_installCancelled) {
        throw PlatformException(
          code: 'runtime_install_cancelled',
          message: '安装已取消，可以重新开始。',
        );
      }
      if (exitCode != 0) {
        final detail = stderrTail.join(' ').trim();
        throw PlatformException(
          code: 'windows_install_failed',
          message: detail.isEmpty
              ? '安装 @deepseek-ai/dsh 失败（退出码 $exitCode）。'
              : '安装 @deepseek-ai/dsh 失败：$detail',
        );
      }
      _emitProgress(phase: 'installed', received: 1, total: 1);
      return await status();
    } finally {
      _installProcess = null;
      await stdoutSub.cancel();
      await stderrSub.cancel();
    }
  }

  @override
  Future<void> cancelInstall() async {
    _installCancelled = true;
    final process = _installProcess;
    if (process != null) {
      await _terminateProcessTree(process);
    }
  }

  void _throwIfInstallCancelled() {
    if (!_installCancelled) return;
    throw PlatformException(
      code: 'runtime_install_cancelled',
      message: '安装已取消，可以重新开始。',
    );
  }

  @override
  Future<DevelopmentRuntimeUpdate> checkUpdate() async {
    final current = await status();
    final npmPath = await _locateNpm();
    if (npmPath == null) {
      throw PlatformException(
        code: 'windows_node_missing',
        message: '未检测到 Node.js 或 npm，请先安装 Node.js 20+ 后重试。',
      );
    }
    final remote = await _resolveRemoteDshTarget(npmPath);
    final installed = current.dshVersion?.trim();
    final updateAvailable =
        remote != null &&
        remote.isNotEmpty &&
        (installed == null ||
            installed.isEmpty ||
            _compareSemverLike(remote, installed) > 0);
    return DevelopmentRuntimeUpdate(
      abi: current.abi,
      installedVersion: installed,
      remoteVersion: remote == null || remote.isEmpty ? null : remote,
      updateAvailable: updateAvailable,
    );
  }

  /// 查询 `@deepseek-ai/dsh` 的 `dist-tags`，在 `latest` 与 `next` 之间取更高语义化版本；
  /// 若远端只返回纯版本号或失败则回退 `npm view @deepseek-ai/dsh version`。
  Future<String?> _resolveRemoteDshTarget(String npmPath) async {
    final distCommand = _buildCommandInvocation(npmPath, [
      'view',
      '@deepseek-ai/dsh',
      'dist-tags',
      '--json',
    ]);
    try {
      final result = await _runProcess(
        distCommand.executable,
        distCommand.arguments,
        environment: _childEnvironment(),
      ).timeout(_checkUpdateTimeout);
      if (result.exitCode == 0) {
        final raw = '${result.stdout}'.trim();
        if (raw.isNotEmpty) {
          try {
            final decoded = jsonDecode(raw);
            if (decoded is Map) {
              final candidates = <String>[
                for (final tag in const ['latest', 'next'])
                  if (decoded[tag] case final value?
                      when '$value'.trim().isNotEmpty)
                    '$value'.trim(),
              ];
              if (candidates.isNotEmpty) {
                candidates.sort((a, b) => _compareSemverLike(b, a));
                return candidates.first;
              }
            } else if (decoded is String && decoded.trim().isNotEmpty) {
              return decoded.trim();
            }
          } on FormatException {
            // 兼容仅返回单个纯版本号字符串的环境。
            if (!raw.contains('{')) return raw;
          }
        }
      }
    } catch (_) {
      // 回退到旧版 `npm view @deepseek-ai/dsh version`。
    }

    final fallback = _buildCommandInvocation(npmPath, [
      'view',
      '@deepseek-ai/dsh',
      'version',
    ]);
    final result = await _runProcess(
      fallback.executable,
      fallback.arguments,
      environment: _childEnvironment(),
    ).timeout(_checkUpdateTimeout);
    if (result.exitCode != 0) {
      final stderr = '${result.stderr}'.trim();
      throw PlatformException(
        code: 'windows_update_check_failed',
        message: stderr.isEmpty ? '检查 @deepseek-ai/dsh 更新失败。' : stderr,
      );
    }
    final remote = '${result.stdout}'.trim();
    return remote.isEmpty ? null : remote;
  }

  @override
  Future<String> start({
    DevelopmentBackend backend = DevelopmentBackend.proot,
  }) async {
    final existing = _launchUrl;
    if (_process != null && existing != null) {
      return existing;
    }
    final nodePath = await _locateNode();
    if (nodePath == null) {
      throw PlatformException(
        code: 'windows_node_missing',
        message: '未检测到 Node.js，请先安装 Node.js 20+ 后重试。',
      );
    }
    final runtimeDir = await _runtimeDirResolver();
    final dsh = await _locateDsh(runtimeDir: runtimeDir, nodePath: nodePath);
    if (dsh == null) {
      throw PlatformException(
        code: 'windows_dsh_missing',
        message: '本机尚未安装 @deepseek-ai/dsh，请先点击安装。',
      );
    }

    final patchPath = await _preparePatchFile(runtimeDir);
    final dshHome = await _prepareDshHome(runtimeDir);
    final command = dsh.binJsPath != null
        ? (
            executable: nodePath,
            arguments: [
              dsh.binJsPath!,
              'web',
              '--patch',
              patchPath,
              '--host',
              '127.0.0.1',
              '--port',
              '0',
              '--no-open',
            ],
          )
        : _buildCommandInvocation(dsh.commandPath!, [
            'web',
            '--patch',
            patchPath,
            '--host',
            '127.0.0.1',
            '--port',
            '0',
            '--no-open',
          ]);

    final env = _childEnvironment();
    env['DSH_HOME'] = dshHome;
    env.putIfAbsent('NODE_OPTIONS', () => '--dns-result-order=ipv4first');

    final process = await _startProcess(
      command.executable,
      command.arguments,
      environment: env,
      workingDirectory: defaultWorkspacePath,
    );

    final launchCompleter = Completer<String>();
    final messageLines = <String>[];
    final recentLines = <String>[];

    void handleLine(String line) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) {
        recentLines.add(trimmed);
        if (recentLines.length > 12) recentLines.removeAt(0);
        if (!trimmed.startsWith('at ')) {
          messageLines.add(trimmed);
          if (messageLines.length > 8) messageLines.removeAt(0);
        }
      }
      if (launchCompleter.isCompleted) return;
      final parsed = DshLaunchUrl.tryParse(line);
      if (parsed == null) return;
      if (!isLoopbackLaunchUri(parsed.baseUri)) {
        launchCompleter.completeError(
          PlatformException(
            code: 'windows_start_failed',
            message: 'DSH 返回了非本机回环地址，已拒绝连接。',
          ),
        );
        return;
      }
      final fullUrl = parsed.baseUri
          .replace(queryParameters: {'token': parsed.token})
          .toString();
      launchCompleter.complete(fullUrl);
    }

    final stdoutSub = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(handleLine, onError: (_) {});
    final stderrSub = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(handleLine, onError: (_) {});

    unawaited(
      process.exitCode.then((code) {
        if (identical(_process, process)) {
          _process = null;
          _launchUrl = null;
        }
        if (!launchCompleter.isCompleted) {
          final lines = messageLines.isNotEmpty ? messageLines : recentLines;
          final detail = lines.join(' ').trim();
          launchCompleter.completeError(
            PlatformException(
              code: 'windows_start_failed',
              message: detail.isEmpty
                  ? 'DSH 启动失败（退出码 $code）。'
                  : 'DSH 启动失败（退出码 $code）：$detail',
            ),
          );
        }
      }),
    );

    try {
      final launchUrl = await launchCompleter.future.timeout(_startTimeout);
      _process = process;
      _launchUrl = launchUrl;
      return launchUrl;
    } catch (error) {
      await _terminateProcessTree(process);
      await stdoutSub.cancel();
      await stderrSub.cancel();
      if (error is TimeoutException) {
        throw PlatformException(
          code: 'windows_start_failed',
          message: '等待本机 DSH 启动超时，请重试。',
        );
      }
      rethrow;
    }
  }

  @override
  Future<void> stop() async {
    final process = _process;
    _process = null;
    _launchUrl = null;
    if (process == null) return;
    await _terminateProcessTree(process);
  }

  void _emitProgress({
    required String phase,
    required int received,
    required int total,
  }) {
    if (_progressController.isClosed) return;
    _progressController.add(
      DevelopmentRuntimeProgress(
        phase: phase,
        received: received,
        total: total,
      ),
    );
  }

  String _detectAbi() {
    final raw =
        (_environment['PROCESSOR_ARCHITECTURE'] ??
                _environment['PROCESSOR_ARCHITEW6432'] ??
                '')
            .trim()
            .toUpperCase();
    return switch (raw) {
      'AMD64' || 'X86_64' || 'X64' => 'x86_64',
      'ARM64' || 'AARCH64' => 'arm64',
      'X86' => 'x86',
      '' => 'x86_64',
      _ => raw.toLowerCase(),
    };
  }

  Map<String, String> _childEnvironment() =>
      Map<String, String>.from(_environment);

  Future<Map<String, String>> _probeToolchain({
    required String? nodePath,
  }) async {
    final results = await Future.wait([
      _probeToolVersion(
        key: 'git',
        names: const ['git.exe', 'git'],
        args: const ['--version'],
        parser: (out) => RegExp(
          r'git version\s+([0-9A-Za-z._-]+)',
        ).firstMatch(out)?.group(1),
      ),
      _probeToolVersion(
        key: 'python',
        names: const ['python.exe', 'python3.exe', 'py.exe'],
        args: const ['--version'],
        parser: (out) =>
            RegExp(r'Python\s+([0-9A-Za-z._-]+)').firstMatch(out)?.group(1),
      ),
      _probeToolVersion(
        key: 'npm',
        names: const ['npm.cmd', 'npm'],
        args: const ['--version'],
        parser: (out) => RegExp(
          r'([0-9]+\.[0-9]+\.[0-9A-Za-z._-]+)',
        ).firstMatch(out)?.group(1),
      ),
      _probeToolVersion(
        key: 'pnpm',
        names: const ['pnpm.cmd', 'pnpm'],
        args: const ['--version'],
        parser: (out) => RegExp(
          r'([0-9]+\.[0-9]+\.[0-9A-Za-z._-]+)',
        ).firstMatch(out)?.group(1),
      ),
      _probeToolVersion(
        key: 'curl',
        names: const ['curl.exe', 'curl'],
        args: const ['--version'],
        parser: (out) =>
            RegExp(r'curl\s+([0-9A-Za-z._-]+)').firstMatch(out)?.group(1),
      ),
      _probeToolVersion(
        key: 'rg',
        names: const ['rg.exe', 'rg'],
        args: const ['--version'],
        parser: (out) =>
            RegExp(r'ripgrep\s+([0-9A-Za-z._-]+)').firstMatch(out)?.group(1),
      ),
    ]);
    return {
      for (final entry in results)
        if (entry != null) entry.key: entry.value,
    };
  }

  Future<MapEntry<String, String>?> _probeToolVersion({
    required String key,
    required List<String> names,
    required List<String> args,
    required String? Function(String output) parser,
  }) async {
    try {
      final path = await _whereFirst(names);
      if (path == null) return null;
      final cmd = _buildCommandInvocation(path, args);
      final result = await _runProcess(
        cmd.executable,
        cmd.arguments,
        environment: _childEnvironment(),
      ).timeout(const Duration(seconds: 2));
      if (result.exitCode != 0) return null;
      final combined = '${result.stdout}\n${result.stderr}'.trim();
      final version = parser(combined);
      if (version == null || version.trim().isEmpty) return null;
      return MapEntry(key, version.trim());
    } catch (_) {
      return null;
    }
  }

  Future<String?> _locateNode() async {
    final fromWhere = await _whereFirst(['node.exe', 'node']);
    if (fromWhere != null) return fromWhere;
    for (final candidate in [
      r'C:\Program Files\nodejs\node.exe',
      r'C:\Program Files (x86)\nodejs\node.exe',
      if (_environment['ProgramFiles'] case final pf? when pf.isNotEmpty)
        _joinWindowsPath([pf, 'nodejs', 'node.exe']),
    ]) {
      if (_fileExists(candidate)) return candidate;
    }
    return null;
  }

  Future<String?> _locateNpm() async {
    final fromWhere = await _whereFirst(['npm.cmd', 'npm']);
    if (fromWhere != null) return fromWhere;
    for (final candidate in [
      r'C:\Program Files\nodejs\npm.cmd',
      r'C:\Program Files (x86)\nodejs\npm.cmd',
      if (_environment['ProgramFiles'] case final pf? when pf.isNotEmpty)
        _joinWindowsPath([pf, 'nodejs', 'npm.cmd']),
    ]) {
      if (_fileExists(candidate)) return candidate;
    }
    return null;
  }

  Future<String?> _whereFirst(List<String> names) async {
    for (final name in names) {
      try {
        final result = await _runProcess(
          'where.exe',
          [name],
          environment: _childEnvironment(),
        ).timeout(const Duration(seconds: 3));
        if (result.exitCode != 0) continue;
        final lines = '${result.stdout}'
            .split(RegExp(r'\r?\n'))
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty)
            .toList();
        if (lines.isEmpty) continue;
        // `where.exe dsh` 可能同时返回无后缀的 Git Bash 脚本和 `.cmd`/`.ps1`；
        // 优先选择 Windows 可执行的 `.exe` / `.cmd`。
        for (final ext in const ['.exe', '.cmd', '.bat']) {
          final preferred = lines.firstWhere(
            (line) => line.toLowerCase().endsWith(ext),
            orElse: () => '',
          );
          if (preferred.isNotEmpty) return preferred;
        }
        return lines.first;
      } catch (_) {
        // 忽略单个探测命令失败，继续后续候选路径。
      }
    }
    return null;
  }

  Future<({String? binJsPath, String? commandPath})?> _locateDsh({
    required String runtimeDir,
    required String? nodePath,
  }) async {
    final managedBinJs = _joinWindowsPath([
      runtimeDir,
      'node_modules',
      '@deepseek-ai',
      'dsh',
      'lib',
      'bin.js',
    ]);
    if (nodePath != null && _fileExists(managedBinJs)) {
      return (binJsPath: managedBinJs, commandPath: null);
    }
    final localAppData = _environment['LOCALAPPDATA']?.trim();
    if (localAppData != null && localAppData.isNotEmpty) {
      final legacyBinJs = _joinWindowsPath([
        localAppData,
        'MissionBook',
        'development_runtime',
        'node_modules',
        '@deepseek-ai',
        'dsh',
        'lib',
        'bin.js',
      ]);
      if (legacyBinJs != managedBinJs &&
          nodePath != null &&
          _fileExists(legacyBinJs)) {
        return (binJsPath: legacyBinJs, commandPath: null);
      }
    }

    final globalCommand = await _whereFirst(['dsh.cmd', 'dsh']);
    if (globalCommand == null) return null;
    final parent = _windowsDirname(globalCommand);
    if (parent != null) {
      final siblingBinJs = _joinWindowsPath([
        parent,
        'node_modules',
        '@deepseek-ai',
        'dsh',
        'lib',
        'bin.js',
      ]);
      if (nodePath != null && _fileExists(siblingBinJs)) {
        return (binJsPath: siblingBinJs, commandPath: globalCommand);
      }
    }
    return (binJsPath: null, commandPath: globalCommand);
  }

  Future<String?> _readNodeVersion(String nodePath) async {
    try {
      final result = await _runProcess(nodePath, [
        '--version',
      ], environment: _childEnvironment()).timeout(const Duration(seconds: 3));
      if (result.exitCode != 0) return null;
      final raw = '${result.stdout}'.trim();
      if (raw.isEmpty) return null;
      return raw.startsWith('v') || raw.startsWith('V')
          ? raw.substring(1)
          : raw;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _readDshVersion(
    ({String? binJsPath, String? commandPath}) dsh, {
    required String? nodePath,
  }) async {
    try {
      final command = (dsh.binJsPath != null && nodePath != null)
          ? (executable: nodePath, arguments: [dsh.binJsPath!, '--version'])
          : _buildCommandInvocation(dsh.commandPath!, ['--version']);
      final result = await _runProcess(
        command.executable,
        command.arguments,
        environment: _childEnvironment(),
      ).timeout(const Duration(seconds: 4));
      if (result.exitCode != 0) return null;
      final lines = '${result.stdout}'
          .split(RegExp(r'\r?\n'))
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList();
      return lines.isEmpty ? null : lines.last;
    } catch (_) {
      return null;
    }
  }

  Future<void> _terminateProcessTree(WindowsManagedProcess process) async {
    try {
      await _runProcess('taskkill', [
        '/PID',
        '${process.pid}',
        '/T',
        '/F',
      ], environment: _childEnvironment()).timeout(const Duration(seconds: 3));
    } catch (_) {
      // 进程可能已退出或测试环境无 taskkill；继续尝试常规 kill。
    }
    try {
      process.kill();
    } catch (_) {}
    try {
      await process.exitCode.timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  static ({String executable, List<String> arguments}) _buildCommandInvocation(
    String executable,
    List<String> arguments,
  ) {
    final lower = executable.toLowerCase();
    if (lower.endsWith('.cmd') || lower.endsWith('.bat')) {
      return (
        executable: 'cmd.exe',
        arguments: ['/c', executable, ...arguments],
      );
    }
    return (executable: executable, arguments: arguments);
  }

  @visibleForTesting
  static bool isLoopbackLaunchUri(Uri uri) {
    final host = uri.host.trim().toLowerCase();
    return host == '127.0.0.1' || host == 'localhost' || host == '::1';
  }

  static int _compareSemverLike(String left, String right) {
    if (left == right) return 0;
    final leftMatch = RegExp(
      r'^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?',
    ).firstMatch(left);
    final rightMatch = RegExp(
      r'^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?',
    ).firstMatch(right);
    if (leftMatch == null || rightMatch == null) {
      return left == right ? 0 : 1;
    }
    for (var i = 1; i <= 3; i++) {
      final a = int.parse(leftMatch.group(i)!);
      final b = int.parse(rightMatch.group(i)!);
      if (a != b) return a.compareTo(b);
    }
    final aPre = leftMatch.group(4);
    final bPre = rightMatch.group(4);
    if (aPre == null && bPre == null) return 0;
    if (aPre == null) return 1;
    if (bPre == null) return -1;
    return aPre.compareTo(bPre);
  }

  static String _joinWindowsPath(List<String> segments) {
    final cleaned = <String>[];
    for (final raw in segments) {
      final value = raw.replaceAll('/', '\\').trim();
      if (value.isEmpty) continue;
      if (cleaned.isEmpty) {
        cleaned.add(value.replaceAll(RegExp(r'\\+$'), ''));
      } else {
        cleaned.add(value.replaceAll(RegExp(r'^\\+|\\+$'), ''));
      }
    }
    return cleaned.join('\\');
  }

  /// 落盘 helper 的路径拼接：生产只在 Windows 调用，Windows 上保持反斜杠语义；
  /// 其他平台（Linux/macOS 单测）按平台分隔符拼接，保证返回值与真实目录一致。
  static String _joinDiskPath(List<String> segments) {
    if (Platform.isWindows) return _joinWindowsPath(segments);
    final cleaned = <String>[];
    for (final raw in segments) {
      var value = raw.replaceAll('\\', '/').trim();
      if (value.isEmpty) continue;
      if (cleaned.isEmpty) {
        cleaned.add(value.replaceAll(RegExp(r'/+$'), ''));
      } else {
        final part = value.replaceAll(RegExp(r'^/+'), '');
        if (part.isNotEmpty) cleaned.add(part);
      }
    }
    final joined = cleaned.join('/');
    return joined.isEmpty ? Directory.systemTemp.path : joined;
  }

  static String? _windowsDirname(String path) {
    final normalized = path.replaceAll('/', '\\');
    final index = normalized.lastIndexOf('\\');
    if (index <= 0) return null;
    return normalized.substring(0, index);
  }
}

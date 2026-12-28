import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:dsh_client/dsh_client.dart' show DshLaunchUrl;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:pub_semver/pub_semver.dart';

import '../../application/assistant/development_runtime.dart';
import 'portable_windows_node.dart';

/// 桌面原生开发模式运行时的宿主平台。
enum NativeDevelopmentHost { windows, linux }

/// 按当前桌面/移动平台返回对应的本机开发模式运行时实现。
LocalDevelopmentRuntime createDevelopmentRuntime() {
  if (Platform.isWindows) {
    return NativeDevelopmentRuntime(
      host: NativeDevelopmentHost.windows,
      autoInstallPortableNode: true,
    );
  }
  if (Platform.isLinux) {
    return NativeDevelopmentRuntime(host: NativeDevelopmentHost.linux);
  }
  return LocalDevelopmentRuntime();
}

/// 可注入的便携版 Node.js 独立目录安装器（测试可替换网络下载）。
typedef PortableNodeProvisioner =
    Future<({String nodePath, String npmPath})> Function({
      required String runtimeDir,
      required void Function(String phase, int received, int total) onProgress,
      required bool Function() isCancelled,
    });

/// 抽象进程运行器，便于在单元测试中替换真实原生子进程。
typedef NativeProcessRunner =
    Future<ProcessResult> Function(
      String executable,
      List<String> arguments, {
      Map<String, String>? environment,
      String? workingDirectory,
    });

/// 抽象长驻进程启动器，便于注入可控的标准输出与退出状态。
typedef NativeProcessStarter =
    Future<NativeManagedProcess> Function(
      String executable,
      List<String> arguments, {
      Map<String, String>? environment,
      String? workingDirectory,
    });

/// 可测试的受控进程接口，统一真实 `Process` 与测试桩。
abstract class NativeManagedProcess {
  int get pid;
  Stream<List<int>> get stdout;
  Stream<List<int>> get stderr;
  Future<int> get exitCode;
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]);
}

class _RealNativeManagedProcess implements NativeManagedProcess {
  _RealNativeManagedProcess(this._process);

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

/// 桌面原生 DSH 运行环境：直接探测或通过 npm 安装 `@deepseek-ai/dsh`，
/// 并以子进程方式托管 `dsh web --host 127.0.0.1 --port 0 --no-open`。
class NativeDevelopmentRuntime extends LocalDevelopmentRuntime {
  NativeDevelopmentRuntime({
    NativeDevelopmentHost? host,
    NativeProcessRunner? runProcess,
    NativeProcessStarter? startProcess,
    Future<String> Function()? runtimeDirResolver,
    Future<String> Function(String runtimeDir)? preparePatchFile,
    Future<String> Function(String runtimeDir)? prepareDshHome,
    Map<String, String>? environment,
    bool Function(String path)? fileExists,
    String Function()? detectAbi,
    Duration startTimeout = const Duration(seconds: 45),
    Duration checkUpdateTimeout = const Duration(seconds: 15),
    bool autoInstallPortableNode = false,
    PortableNodeProvisioner? portableNodeProvisioner,
  }) : _host = host ?? _defaultHost(),
       _runProcess = runProcess ?? _defaultRunProcess,
       _startProcess = startProcess ?? _defaultStartProcess,
       _runtimeDirResolver = runtimeDirResolver ?? _defaultRuntimeDir,
       _preparePatchFile = preparePatchFile ?? _defaultPreparePatchFile,
       _prepareDshHome = prepareDshHome ?? _defaultPrepareDshHome,
       _environment = environment ?? Platform.environment,
       _fileExists = fileExists ?? ((path) => File(path).existsSync()),
       _abiResolver = detectAbi,
       _startTimeout = startTimeout,
       _checkUpdateTimeout = checkUpdateTimeout,
       _autoInstallPortableNode = autoInstallPortableNode,
       _portableNodeProvisioner = portableNodeProvisioner;

  static NativeDevelopmentHost _defaultHost() => Platform.isWindows
      ? NativeDevelopmentHost.windows
      : NativeDevelopmentHost.linux;

  final NativeDevelopmentHost _host;
  final NativeProcessRunner _runProcess;
  final NativeProcessStarter _startProcess;
  final Future<String> Function() _runtimeDirResolver;
  final Future<String> Function(String runtimeDir) _preparePatchFile;
  final Future<String> Function(String runtimeDir) _prepareDshHome;
  final Map<String, String> _environment;
  final bool Function(String path) _fileExists;
  final String Function()? _abiResolver;
  final Duration _startTimeout;
  final Duration _checkUpdateTimeout;
  final bool _autoInstallPortableNode;
  final PortableNodeProvisioner? _portableNodeProvisioner;

  bool get _isWindows => _host == NativeDevelopmentHost.windows;

  final StreamController<DevelopmentRuntimeProgress> _progressController =
      StreamController<DevelopmentRuntimeProgress>.broadcast();

  NativeManagedProcess? _process;
  Future<String>? _starting;
  int _generation = 0;
  String? _launchUrl;
  NativeManagedProcess? _installProcess;
  bool _installCancelled = false;
  http.Client? _nodeDownload;

  @override
  DevelopmentRuntimeHostKind get hostKind => switch (_host) {
    NativeDevelopmentHost.windows => DevelopmentRuntimeHostKind.windowsNative,
    NativeDevelopmentHost.linux => DevelopmentRuntimeHostKind.linuxNative,
  };

  @override
  bool get supportsBackendSelection => false;

  @override
  String? get defaultWorkspacePath {
    for (final key
        in _isWindows ? const ['USERPROFILE', 'HOME'] : const ['HOME']) {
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

  static Future<NativeManagedProcess> _defaultStartProcess(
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
    return _RealNativeManagedProcess(process);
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
          await target.readAsString() == _webPatchYaml) {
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
    await temp.writeAsString(_webPatchYaml, flush: true);
    try {
      await temp.rename(patchPath);
    } on FileSystemException {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
      await target.writeAsString(_webPatchYaml, flush: true);
    }
    return patchPath;
  }

  static const _webPatchYaml = '''- id: directory-picker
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
        return _joinPlatformPath([path, 'development_runtime']);
      }
    } catch (_) {
      // 无 Flutter 绑定或平台目录不可用时回退到平台数据目录。
    }
    if (Platform.isWindows) {
      final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
      if (localAppData != null && localAppData.isNotEmpty) {
        return _joinWindowsPath([
          localAppData,
          'MissionBook',
          'development_runtime',
        ]);
      }
    } else {
      final home = Platform.environment['HOME']?.trim();
      if (home != null && home.isNotEmpty) {
        return _joinDiskPath([
          home,
          '.local',
          'share',
          'MissionBook',
          'development_runtime',
        ]);
      }
    }
    return _joinPlatformPath([Directory.systemTemp.path, 'missionbook_dsh']);
  }

  static String _joinPlatformPath(List<String> segments) =>
      Platform.isWindows ? _joinWindowsPath(segments) : _joinDiskPath(segments);

  String _joinPath(List<String> segments) =>
      _isWindows ? _joinWindowsPath(segments) : _joinPosixPath(segments);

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
    final managedPackageJson = _joinPath([runtimeDir, 'package.json']);
    final corrupt =
        !installed && dsh == null && _fileExists(managedPackageJson);
    final running = _process != null && _launchUrl != null;
    final runtimeVersion = installed
        ? '${_host.name}-dsh$dshVersion'
              '${nodeVersion == null || nodeVersion.isEmpty ? '' : '-node$nodeVersion'}'
        : null;
    return DevelopmentRuntimeStatus(
      abi: abi,
      backend: DevelopmentBackend.proot,
      installed: installed,
      corrupt: corrupt,
      runtimeVersion: runtimeVersion,
      dshVersion: dshVersion,
      nodeVersion: nodeVersion,
      toolchain: Map.unmodifiable(toolchain),
      nodeEngines: await _readNodeEngines(dsh?.binJsPath),
      isolatedNode: _isWindows && nodePath == _joinWindowsPath([runtimeDir, 'node', 'node.exe']),
      running: running,
      launchUrl: running ? _launchUrl : null,
      bundledAvailable: true,
      signature: 'verified',
    );
  }

  Future<String?> _readNodeEngines(String? binJsPath) async {
    if (binJsPath == null) return null;
    final manifest = File(binJsPath).parent.parent.uri.resolve('package.json');
    try {
      final json = jsonDecode(await File.fromUri(manifest).readAsString());
      if (json case {
        'name': '@deepseek-ai/dsh',
        'engines': {'node': final String range},
      }) {
        return range.trim();
      }
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
    return null;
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
    _emitProgress(phase: 'preparing', received: 0, total: 0);
    final runtimeDir = await _runtimeDirResolver();
    await Directory(runtimeDir).create(recursive: true);
    var nodePath = await _locateNode(runtimeDir: runtimeDir);
    var npmPath = await _locateNpm(runtimeDir: runtimeDir);
    if ((nodePath == null || npmPath == null) &&
        _isWindows &&
        _autoInstallPortableNode) {
      _throwIfInstallCancelled();
      final provisioner =
          _portableNodeProvisioner ?? _installPortableWindowsNode;
      final provisioned = await provisioner(
        runtimeDir: runtimeDir,
        onProgress: (phase, received, total) =>
            _emitProgress(phase: phase, received: received, total: total),
        isCancelled: () => _installCancelled,
      );
      nodePath = provisioned.nodePath;
      npmPath = provisioned.npmPath;
    }
    if (nodePath == null || npmPath == null) {
      throw PlatformException(
        code: 'runtime_node_missing',
        message: '未检测到 Node.js 或 npm，请先安装 Node.js（建议 24+）后重试。',
      );
    }

    _throwIfInstallCancelled();
    _emitProgress(phase: 'resolving', received: 0, total: 0);

    var packageSpec = '@deepseek-ai/dsh@next';
    try {
      final resolved = await _resolveRemoteDshTarget(
        npmPath,
        nodePath: nodePath,
      );
      if (resolved != null && resolved.isNotEmpty) {
        packageSpec = '@deepseek-ai/dsh@$resolved';
      }
    } catch (_) {
      // 无法提前解析 dist-tags 时回退到 next，确保拉取最新 3.0 通道。
    }

    _throwIfInstallCancelled();
    _emitProgress(phase: 'installing_npm', received: 0, total: 0);
    final command = _buildCommandInvocation(npmPath, [
      'install',
      '--loglevel=http',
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
      environment: _childEnvironment(nodePath: nodePath),
      workingDirectory: runtimeDir,
    );
    _installProcess = process;
    if (_installCancelled) {
      // 取消发生在进程启动前时，立即终止刚拉起的安装进程，避免继续安装。
      await _terminateProcessTree(process);
    }

    final stderrTail = <String>[];
    // npm 没有可靠的总量。只统计已返回的请求，不把地址或响应内容传给界面。
    final reportInterval = Stopwatch()..start();
    var fetches = 0;
    var fetchingArchives = false;
    final successfulFetch = RegExp(r'^npm http fetch GET (?:2\d\d|304) ');
    final stdoutSub = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((_) {});
    final stderrSub = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          final trimmed = line.trim();
          if (trimmed.startsWith('npm http ')) {
            if (successfulFetch.hasMatch(trimmed)) {
              fetches++;
              final firstArchive =
                  !fetchingArchives && trimmed.contains('.tgz');
              fetchingArchives |= firstArchive;
              if (fetches == 1 ||
                  firstArchive ||
                  reportInterval.elapsedMilliseconds >= 250) {
                reportInterval.reset();
                _emitProgress(
                  phase: fetchingArchives ? 'npm_archives' : 'npm_metadata',
                  received: 0,
                  total: 0,
                  npmRequests: fetches,
                );
              }
            }
            return;
          }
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
          code: 'runtime_install_failed',
          message: detail.isEmpty
              ? '安装 @deepseek-ai/dsh 失败（退出码 $exitCode）。'
              : '安装 @deepseek-ai/dsh 失败：$detail',
        );
      }
      _emitProgress(phase: 'verifying', received: 0, total: 0);
      final result = await status();
      if (!result.installed) {
        throw PlatformException(
          code: 'runtime_install_failed',
          message: 'npm 已结束，但未检测到可用的 DSH，请检查 Node.js 和安装目录。',
        );
      }
      _emitProgress(phase: 'installed', received: 1, total: 1);
      return result;
    } finally {
      _installProcess = null;
      await stdoutSub.cancel();
      await stderrSub.cancel();
    }
  }

  @override
  Future<void> cancelInstall() async {
    _installCancelled = true;
    _nodeDownload?.close();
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
    final nodePath = await _locateNode();
    final npmPath = await _locateNpm();
    if (npmPath == null) {
      throw PlatformException(
        code: 'runtime_node_missing',
        message: '未检测到 Node.js 或 npm，请先安装 Node.js（建议 24+）后重试。',
      );
    }
    final remote = await _resolveRemoteDshTarget(npmPath, nodePath: nodePath);
    if (remote == null || remote.isEmpty) {
      throw PlatformException(code: 'runtime_update_check_failed', message: '未获取到 DSH 发布版本，请检查 npm 网络后重试。');
    }
    final installed = current.dshVersion?.trim();
    final updateAvailable = installed == null ||
        installed.isEmpty || _compareSemverLike(remote, installed) > 0;
    return DevelopmentRuntimeUpdate(
      abi: current.abi,
      installedVersion: installed,
      remoteVersion: remote,
      updateAvailable: updateAvailable,
    );
  }

  /// 查询 `@deepseek-ai/dsh` 的 `dist-tags`，在 `latest` 与 `next` 之间取更高语义化版本；
  /// 若远端只返回纯版本号或失败则回退 `npm view @deepseek-ai/dsh version`。
  Future<String?> _resolveRemoteDshTarget(
    String npmPath, {
    String? nodePath,
  }) async {
    final env = _childEnvironment(nodePath: nodePath);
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
        environment: env,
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
      environment: env,
    ).timeout(_checkUpdateTimeout);
    if (result.exitCode != 0) {
      final stderr = '${result.stderr}'.trim();
      throw PlatformException(
        code: 'runtime_update_check_failed',
        message: stderr.isEmpty ? '检查 @deepseek-ai/dsh 更新失败。' : stderr,
      );
    }
    final remote = '${result.stdout}'.trim();
    return remote.isEmpty ? null : remote;
  }

  @override
  Future<String> start({
    DevelopmentBackend backend = DevelopmentBackend.proot,
  }) {
    final generation = _generation;
    return _starting ??= _start(generation).whenComplete(() {
      if (generation == _generation) _starting = null;
    });
  }

  Future<String> _start(int generation) async {
    void checkCurrent() {
      if (generation != _generation) {
        throw PlatformException(
          code: 'runtime_start_failed',
          message: '启动已取消。',
        );
      }
    }

    final existing = _launchUrl;
    if (_process != null && existing != null) {
      return existing;
    }
    final nodePath = await _locateNode();
    if (nodePath == null) {
      throw PlatformException(
        code: 'runtime_node_missing',
        message: '未检测到 Node.js，请先安装 Node.js（建议 24+）后重试。',
      );
    }
    final runtimeDir = await _runtimeDirResolver();
    final dsh = await _locateDsh(runtimeDir: runtimeDir, nodePath: nodePath);
    if (dsh == null) {
      throw PlatformException(
        code: 'runtime_dsh_missing',
        message: '本机尚未安装 @deepseek-ai/dsh，请先点击安装。',
      );
    }

    final patchPath = await _preparePatchFile(runtimeDir);
    final dshHome = await _prepareDshHome(runtimeDir);
    final launch = missionBookLaunch;
    final overlay = launch?.overlay;
    final overlayFile = overlay == null
        ? null
        : File(
            _joinDiskPath([
              dshHome,
              'missionbook-$pid-${DateTime.now().microsecondsSinceEpoch}.patch.yml',
            ]),
          );
    Directory? guideDir;
    try {
      if (overlayFile != null) {
        guideDir = await Directory(dshHome).createTemp('missionbook-skills-');
        for (final entry in launch!.guides.entries) {
          if (!RegExp(r'^missionbook-[a-z0-9-]+$').hasMatch(entry.key)) {
            throw ArgumentError('技能名称不合法');
          }
          await File(
            _joinDiskPath([guideDir.path, '${entry.key}.md']),
          ).writeAsString(entry.value, flush: true);
        }
        await overlayFile.writeAsString(
          overlay!.replaceAll(
            '__MISSIONBOOK_SKILLS__',
            jsonEncode(guideDir.path),
          ),
          flush: true,
        );
      }
      final command = dsh.binJsPath != null
          ? (
              executable: nodePath,
              arguments: [
                dsh.binJsPath!,
                'web',
                '--patch',
                patchPath,
                if (overlayFile != null) ...['--patch', overlayFile.path],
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
              if (overlayFile != null) ...['--patch', overlayFile.path],
              '--host',
              '127.0.0.1',
              '--port',
              '0',
              '--no-open',
            ]);

      final env = _childEnvironment(nodePath: nodePath);
      env['DSH_HOME'] = dshHome;
      env.putIfAbsent('NODE_OPTIONS', () => '--dns-result-order=ipv4first');

      checkCurrent();
      final process = await _startProcess(
        command.executable,
        command.arguments,
        environment: env,
        workingDirectory: defaultWorkspacePath,
      );

      // stop() 可能发生在 Process.start 尚未返回时，不能接管新一轮进程。
      if (generation != _generation) {
        await _terminateProcessTree(process);
        checkCurrent();
      }
      _process = process;
      final launchCompleter = Completer<String>();
      final messageLines = <String>[];
      final recentLines = <String>[];

      void handleLine(String line) {
        final trimmed = line.trim().replaceAll(
          RegExp(r'Bearer [A-Za-z0-9_=+-]+', caseSensitive: false),
          'Bearer ***',
        );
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
              code: 'runtime_start_failed',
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
        process.exitCode.then((code) async {
          if (identical(_process, process)) {
            _process = null;
            _launchUrl = null;
            onHostExit?.call();
          }
          if (guideDir != null) {
            await _removeGuide(guideDir, launch!.guides.keys);
          }
          if (!launchCompleter.isCompleted) {
            final lines = messageLines.isNotEmpty ? messageLines : recentLines;
            final detail = lines.join(' ').trim();
            launchCompleter.completeError(
              PlatformException(
                code: 'runtime_start_failed',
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
        checkCurrent();
        if (!identical(_process, process)) {
          throw PlatformException(
            code: 'runtime_start_failed',
            message: 'DSH 启动期间已退出。',
          );
        }
        _launchUrl = launchUrl;
        return launchUrl;
      } catch (error) {
        if (identical(_process, process)) {
          _process = null;
          await _terminateProcessTree(process);
        }
        await stdoutSub.cancel();
        await stderrSub.cancel();
        if (error is TimeoutException) {
          throw PlatformException(
            code: 'runtime_start_failed',
            message: '等待本机 DSH 启动超时，请重试。',
          );
        }
        rethrow;
      }
    } finally {
      if (guideDir != null && _launchUrl == null) {
        await _removeGuide(guideDir, launch!.guides.keys);
      }
      if (overlayFile != null) {
        try {
          await overlayFile.delete();
        } on FileSystemException {
          /* Revoked on stop. */
        }
      }
    }
  }

  Future<void> _removeGuide(Directory dir, Iterable<String> names) async {
    try {
      for (final name in names) {
        if (!RegExp(r'^missionbook-[a-z0-9-]+$').hasMatch(name)) continue;
        final file = File(_joinDiskPath([dir.path, '$name.md']));
        if (await file.exists()) await file.delete();
      }
      await dir.delete();
    } on FileSystemException {
      /* Host already exited. */
    }
  }

  @override
  Future<void> stop() async {
    _generation++;
    _starting = null;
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
    int npmRequests = 0,
  }) {
    if (_progressController.isClosed) return;
    _progressController.add(
      DevelopmentRuntimeProgress(
        phase: phase,
        npmRequests: npmRequests,
        received: received,
        total: total,
      ),
    );
  }

  String _detectAbi() {
    final override = _abiResolver;
    if (override != null) return override();
    if (_isWindows) {
      final raw =
          (_environment['PROCESSOR_ARCHITECTURE'] ??
                  _environment['PROCESSOR_ARCHITEW6432'] ??
                  '')
              .trim()
              .toUpperCase();
      return _normalizeWindowsAbi(raw);
    }
    return switch (Abi.current()) {
      Abi.linuxArm64 => 'arm64',
      Abi.linuxArm => 'arm',
      Abi.linuxX64 => 'x86_64',
      Abi.linuxIA32 => 'x86',
      Abi.linuxRiscv64 => 'riscv64',
      _ => 'unknown',
    };
  }

  static String _normalizeWindowsAbi(String raw) => switch (raw) {
    'AMD64' || 'X86_64' || 'X64' => 'x86_64',
    'ARM64' || 'AARCH64' => 'arm64',
    'X86' => 'x86',
    '' => 'x86_64',
    _ => raw.toLowerCase(),
  };

  Map<String, String> _childEnvironment({String? nodePath}) {
    final env = Map<String, String>.from(_environment);
    if (_isWindows && nodePath != null) {
      final dir = _windowsDirname(nodePath);
      if (dir != null) {
        // 只改变 DSH 及其子进程的 PATH，保证 npm 脚本和终端使用同一份 Node。
        final key = env.keys.where((key) => key.toUpperCase() == 'PATH').firstOrNull ?? 'PATH';
        final path = env[key] ?? Platform.environment['PATH'] ?? '';
        env[key] = [dir, ...path.split(';').where((part) =>
            part.isNotEmpty && part.toLowerCase() != dir.toLowerCase())].join(';');
      }
    } else if (nodePath != null) {
      final binDir = _posixDirname(nodePath);
      if (binDir != null) {
        final inheritedPath = env['PATH'] ?? Platform.environment['PATH'] ?? '';
        final parts = inheritedPath.split(':').where((part) => part.isNotEmpty);
        if (!parts.contains(binDir)) {
          env['PATH'] = inheritedPath.isEmpty
              ? binDir
              : '$binDir:$inheritedPath';
        }
      }
    }
    return env;
  }

  Future<Map<String, String>> _probeToolchain({
    required String? nodePath,
  }) async {
    final gitNames = _isWindows ? const ['git.exe', 'git'] : const ['git'];
    final pythonNames = _isWindows
        ? const ['python.exe', 'python3.exe', 'py.exe']
        : const ['python3', 'python'];
    final pnpmNames = _isWindows ? const ['pnpm.cmd', 'pnpm'] : const ['pnpm'];
    final curlNames = _isWindows ? const ['curl.exe', 'curl'] : const ['curl'];
    final rgNames = _isWindows ? const ['rg.exe', 'rg'] : const ['rg'];
    final results = await Future.wait([
      _probeToolVersion(
        key: 'git',
        names: gitNames,
        args: const ['--version'],
        parser: (out) => RegExp(
          r'git version\s+([0-9A-Za-z._-]+)',
        ).firstMatch(out)?.group(1),
      ),
      _probeToolVersion(
        key: 'python',
        names: pythonNames,
        args: const ['--version'],
        parser: (out) =>
            RegExp(r'Python\s+([0-9A-Za-z._-]+)').firstMatch(out)?.group(1),
      ),
      _probeToolVersion(
        key: 'npm',
        names: const [],
        executable: _locateNpm(),
        nodePath: nodePath,
        args: const ['--version'],
        parser: (out) => RegExp(
          r'([0-9]+\.[0-9]+\.[0-9A-Za-z._-]+)',
        ).firstMatch(out)?.group(1),
      ),
      _probeToolVersion(
        key: 'pnpm',
        names: pnpmNames,
        nodePath: nodePath,
        args: const ['--version'],
        parser: (out) => RegExp(
          r'([0-9]+\.[0-9]+\.[0-9A-Za-z._-]+)',
        ).firstMatch(out)?.group(1),
      ),
      _probeToolVersion(
        key: 'curl',
        names: curlNames,
        args: const ['--version'],
        parser: (out) =>
            RegExp(r'curl\s+([0-9A-Za-z._-]+)').firstMatch(out)?.group(1),
      ),
      _probeToolVersion(
        key: 'rg',
        names: rgNames,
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
    Future<String?>? executable,
    String? nodePath,
    required List<String> args,
    required String? Function(String output) parser,
  }) async {
    try {
      final path = await (executable ?? _whereFirst(names));
      if (path == null) return null;
      final cmd = _buildCommandInvocation(path, args);
      final result = await _runProcess(
        cmd.executable,
        cmd.arguments,
        environment: _childEnvironment(nodePath: nodePath),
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

  Future<String?> _locateNode({String? runtimeDir}) async {
    if (_isWindows) {
      final resolvedRuntimeDir = runtimeDir ?? await _safeRuntimeDir();
      if (resolvedRuntimeDir != null) {
        final isolated = _joinWindowsPath([
          resolvedRuntimeDir,
          'node',
          'node.exe',
        ]);
        if (_fileExists(isolated)) return isolated;
      }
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
    return _whichFirst('node');
  }

  Future<String?> _locateNpm({String? runtimeDir}) async {
    if (_isWindows) {
      final resolvedRuntimeDir = runtimeDir ?? await _safeRuntimeDir();
      if (resolvedRuntimeDir != null) {
        final isolated = _joinWindowsPath([
          resolvedRuntimeDir,
          'node',
          'npm.cmd',
        ]);
        if (_fileExists(isolated)) return isolated;
      }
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
    return _whichFirst('npm');
  }

  Future<String?> _safeRuntimeDir() async {
    try {
      return await _runtimeDirResolver();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<DevelopmentRuntimeStatus> repairNode() async {
    if (!_isWindows) return super.repairNode();
    if (_process != null || _starting != null || _installProcess != null ||
        _nodeDownload != null) {
      throw PlatformException(code: 'runtime_busy', message: '请等待环境停止后再升级 Node.js。');
    }
    _installCancelled = false;
    final previous = await status();
    _throwIfInstallCancelled();
    if (!previous.installed || previous.nodeCompatible != false) {
      throw PlatformException(code: 'runtime_node_changed', message: '环境状态已变化，请重新检测。');
    }
    final dir = await _runtimeDirResolver();
    await Directory(dir).create(recursive: true);
    await _installPortableWindowsNode(
      runtimeDir: dir,
      previous: previous,
      onProgress: (phase, received, total) =>
          _emitProgress(phase: phase, received: received, total: total),
      isCancelled: () => _installCancelled,
    );
    final result = await status();
    if (!result.installed || !result.isolatedNode || result.nodeCompatible != true) {
      throw PlatformException(code: 'runtime_node_verification_failed',
          message: '独立 Node.js 已安装，但未通过 DSH 复查。请重新检测工具版本。');
    }
    return result;
  }

  Future<({String nodePath, String npmPath})> _installPortableWindowsNode({
    required String runtimeDir,
    required void Function(String phase, int received, int total) onProgress,
    required bool Function() isCancelled,
    DevelopmentRuntimeStatus? previous,
  }) async {
    final source = _environment['MISSIONBOOK_NODE_DIST_BASE_URL'] ?? 'https://nodejs.org/dist';
    final base = Uri.parse('${source.replaceFirst(RegExp(r'/+$'), '')}/');
    if (!base.isScheme('https')) {
      throw PlatformException(code: 'runtime_node_source_invalid', message: 'Node.js 下载地址必须使用 HTTPS。');
    }
    final client = _nodeDownload = http.Client();
    try {
      return await installWindowsNode(
        runtimeDir: runtimeDir,
        arch: _detectAbi() == 'arm64' ? 'arm64' : 'x64',
        base: base,
        client: client,
        constraint: previous?.nodeConstraint,
        current: previous == null ? null : Version.parse(previous.nodeVersion!),
        onProgress: onProgress,
        checkCancelled: _throwIfInstallCancelled,
        validate: (node, npm, version) async {
          if (await _readNodeVersion(node) != version.toString()) return false;
          final probe = _buildCommandInvocation(npm, ['--version']);
          final result = await _runProcess(probe.executable, probe.arguments,
              environment: _childEnvironment(nodePath: node)).timeout(const Duration(seconds: 10));
          if (result.exitCode != 0 || '${result.stdout}'.trim().isEmpty) return false;
          if (previous == null) return true;
          final dsh = await _locateDsh(runtimeDir: runtimeDir, nodePath: node);
          return dsh != null && await _readDshVersion(dsh, nodePath: node) == previous.dshVersion;
        },
      );
    } on PlatformException {
      rethrow;
    } catch (error) {
      if (isCancelled()) _throwIfInstallCancelled();
      throw PlatformException(code: 'runtime_node_install_failed', message: switch (error) {
        FileSystemException() => '无法写入独立 Node.js。请检查磁盘空间及目录是否被占用。',
        FormatException() => 'Node.js 发布信息或安装包格式无效，请稍后重试。',
        _ => '下载或验证独立 Node.js 失败，请检查网络后重试。',
      });
    } finally {
      client.close();
      _nodeDownload = null;
    }
  }

  String? _whichFirst(String name) {
    final rawPath = _environment['PATH'] ?? Platform.environment['PATH'] ?? '';
    final home = _environment['HOME']?.trim();
    final dirs = <String>[
      ...rawPath.split(':'),
      if (home != null && home.isNotEmpty) '$home/.local/bin',
      '/usr/local/bin',
      '/usr/bin',
      '/bin',
    ];
    final seen = <String>{};
    for (final raw in dirs) {
      final dir = raw.trim();
      if (dir.isEmpty || !seen.add(dir)) continue;
      final candidate = dir == '/' ? '/$name' : '$dir/$name';
      if (_fileExists(candidate)) return candidate;
    }
    return null;
  }

  Future<String?> _whereFirst(List<String> names) async {
    if (!_isWindows) {
      for (final name in names) {
        final found = _whichFirst(name);
        if (found != null) return found;
      }
      return null;
    }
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
    final managedBinJs = _joinPath([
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
    if (_isWindows) {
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
    }

    final globalCommand = await _whereFirst(
      _isWindows ? ['dsh.cmd', 'dsh'] : ['dsh'],
    );
    if (globalCommand == null) return null;
    if (_isWindows) {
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
    } else {
      final resolved = _resolveSymlink(globalCommand);
      if (nodePath != null &&
          resolved != null &&
          resolved.toLowerCase().endsWith('.js') &&
          _fileExists(resolved)) {
        return (binJsPath: resolved, commandPath: globalCommand);
      }
    }
    return (binJsPath: null, commandPath: globalCommand);
  }

  static String? _resolveSymlink(String path) {
    try {
      final resolved = File(path).resolveSymbolicLinksSync();
      return resolved.isEmpty ? null : resolved;
    } on FileSystemException {
      return null;
    }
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
        environment: _childEnvironment(nodePath: nodePath),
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

  Future<void> _terminateProcessTree(NativeManagedProcess process) async {
    if (_isWindows) {
      try {
        await _runProcess(
          'taskkill',
          ['/PID', '${process.pid}', '/T', '/F'],
          environment: _childEnvironment(),
        ).timeout(const Duration(seconds: 3));
      } catch (_) {
        // 进程可能已退出或测试环境无 taskkill；继续尝试常规 kill。
      }
      try {
        process.kill();
      } catch (_) {}
      try {
        await process.exitCode.timeout(const Duration(seconds: 3));
      } catch (_) {}
      return;
    }
    try {
      process.kill(ProcessSignal.sigterm);
    } catch (_) {}
    try {
      await process.exitCode.timeout(const Duration(seconds: 3));
    } catch (_) {
      try {
        process.kill(ProcessSignal.sigkill);
      } catch (_) {}
      try {
        await process.exitCode.timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
  }

  ({String executable, List<String> arguments}) _buildCommandInvocation(
    String executable,
    List<String> arguments,
  ) {
    if (_isWindows) {
      final lower = executable.toLowerCase();
      if (lower.endsWith('.cmd') || lower.endsWith('.bat')) {
        return (
          executable: 'cmd.exe',
          arguments: ['/c', executable, ...arguments],
        );
      }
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

  /// 落盘 helper 的路径拼接：Windows 上保持反斜杠语义，
  /// 其他平台（Linux/macOS 单测）按平台分隔符拼接，保证返回值与真实目录一致。
  static String _joinDiskPath(List<String> segments) {
    return Platform.isWindows
        ? _joinWindowsPath(segments)
        : _joinPosixPath(segments);
  }

  static String _joinPosixPath(List<String> segments) {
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

  static String? _posixDirname(String path) {
    final index = path.lastIndexOf('/');
    if (index == 0) return '/';
    if (index < 0) return null;
    return path.substring(0, index);
  }

  static String? _windowsDirname(String path) {
    final normalized = path.replaceAll('/', '\\');
    final index = normalized.lastIndexOf('\\');
    if (index <= 0) return null;
    return normalized.substring(0, index);
  }
}

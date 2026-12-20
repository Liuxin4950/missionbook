import 'cloud_account_models.dart';
import 'mission_sync_task.dart';

class MissionSyncException implements Exception {
  const MissionSyncException(this.message);
  final String message;
}

class RemoteMissionSnapshot {
  const RemoteMissionSnapshot(this.id, this.revision, this.task);
  final String id;
  final int revision;
  // 空任务代表永久删除。
  final MissionSyncTask? task;
  String? get fingerprint => task?.fingerprint;
}

typedef MissionSyncPage = ({
  String account,
  List<RemoteMissionSnapshot> missions,
  String? nextAfter,
});

typedef MissionSyncBaseline = ({int revision, String? fingerprint});

typedef LocalMissionSyncState = ({
  bool exists,
  MissionSyncTask? task,
  MissionSyncBaseline? baseline,
  MissionSyncBaseline? pending,
});

typedef MissionSyncResult = ({
  int uploaded,
  int applied,
  int skipped,
  List<String> conflicts,
});

typedef AuthorizedCloudRunner =
    Future<T> Function<T>(Future<T> Function(String accessToken) action);

abstract interface class MissionSyncRemote {
  Future<MissionSyncPage> listMissions(String accessToken, {String? after});

  /// null 表示比较并写入时发生了版本冲突。
  Future<RemoteMissionSnapshot?> writeMission(
    String accessToken,
    String id,
    int baseRevision,
    MissionSyncTask? task,
  );
}

abstract interface class MissionSyncReplica {
  Future<void> bind(String account);
  Future<void> unbind();
  Future<Set<String>> localIds();
  Future<Map<String, LocalMissionSyncState>> readBatch(List<String> ids);
  Future<bool> markPending(
    String id,
    int baseRevision,
    LocalMissionSyncState expected,
  );
  Future<void> acknowledge(RemoteMissionSnapshot snapshot);
  Future<bool> apply(
    RemoteMissionSnapshot snapshot,
    LocalMissionSyncState expected,
  );
}

/// 任务多端同步编排服务：通过账号会话自动注入并刷新 Access Token，网络往返在本地事务外进行。
class MissionSyncService {
  MissionSyncService(
    this._remote,
    this._local, {
    AuthorizedCloudRunner? runAuthorized,
  }) : _runAuthorized = runAuthorized;

  final MissionSyncRemote _remote;
  final MissionSyncReplica _local;
  final AuthorizedCloudRunner? _runAuthorized;
  Future<MissionSyncResult>? _active;
  bool _closed = false;

  bool get busy => _active != null;

  /// 使用当前已登录账号会话执行同步（自动处理 Access Token 刷新）。
  Future<MissionSyncResult> sync() {
    final runner = _runAuthorized;
    if (runner == null) {
      throw const MissionSyncException('尚未配置账号认证会话，无法发起同步');
    }
    return _startSync(runner);
  }

  /// 使用显式 Access Token 执行同步（仅供单元测试或独立调试使用；生产路径统一走 [sync]）。
  Future<MissionSyncResult> syncWithToken(String accessToken) {
    final cleanToken = accessToken.trim();
    if (cleanToken.isEmpty) {
      throw const MissionSyncException('登录凭据不能为空');
    }
    return _startSync(<T>(action) => action(cleanToken));
  }

  /// 解除本机与旧同步账号的绑定并清空全部版本基线/未确认写入，下次同步按当前账号重新绑定。
  Future<void> resetBinding() async {
    if (_closed || busy) {
      throw const MissionSyncException('当前工作区无法重置同步绑定');
    }
    await _local.unbind();
  }

  Future<MissionSyncResult> _startSync(AuthorizedCloudRunner runner) async {
    if (_closed || busy) throw const MissionSyncException('当前工作区无法开始同步');
    final operation = _run(runner);
    _active = operation;
    try {
      return await operation;
    } on CloudApiException catch (error) {
      throw _translateCloudError(error);
    } finally {
      _active = null;
    }
  }

  Future<void> close() async {
    _closed = true;
    try {
      await _active;
    } catch (_) {
      // 进行中的操作由调用页面负责呈现错误。
    }
  }

  Future<MissionSyncResult> _run(AuthorizedCloudRunner runner) async {
    var page = await _runRemote(runner, (token) => _remote.listMissions(token));
    _ensureOpen();
    final account = page.account;
    await _local.bind(account);
    final remaining = await _local.localIds();
    var uploaded = 0;
    var applied = 0;
    var skipped = 0;
    final conflicts = <String>[];

    do {
      _ensureOpen();
      if (page.account != account) {
        throw const MissionSyncException('同步账号已变化');
      }
      final remote = {for (final cloud in page.missions) cloud.id: cloud};
      remaining.removeAll(remote.keys);
      await for (final entry in _states(remote.keys)) {
        final cloud = remote[entry.key]!;
        var local = entry.value;
        final pending = local.pending;
        // 已发出的请求可能在响应丢失前提交。先认领其版本，再比较此后的本机编辑或删除。
        if (pending != null &&
            cloud.revision > pending.revision &&
            cloud.fingerprint == pending.fingerprint) {
          await _local.acknowledge(cloud);
          local = (await _local.readBatch([cloud.id]))[cloud.id]!;
        }
        final task = local.task;
        final label = task?.title ?? cloud.task?.title ?? cloud.id;
        final base = local.baseline;
        if (local.exists && task == null) {
          // 执行、改归属等操作会使任务退出 v1 范围。退出范围不代表删除。
          skipped++;
        } else if (base != null && cloud.revision < base.revision) {
          conflicts.add(label);
        } else if (task?.fingerprint == cloud.fingerprint) {
          if ((task != null || base != null) &&
              base?.revision != cloud.revision) {
            await _local.acknowledge(cloud);
          }
        } else if (base?.revision == cloud.revision &&
            base?.fingerprint == cloud.fingerprint) {
          if (await _upload(runner, cloud.id, cloud.revision, local)) {
            uploaded++;
          } else {
            conflicts.add(label);
          }
        } else if ((task == null && base == null && local.pending == null) ||
            (base != null &&
                task?.fingerprint == base.fingerprint &&
                cloud.revision > base.revision)) {
          if (await _local.apply(cloud, local)) {
            applied++;
          } else {
            conflicts.add(label);
          }
        } else {
          conflicts.add(label);
        }
      }
      final next = page.nextAfter;
      if (next == null) break;
      page = await _runRemote(
        runner,
        (token) => _remote.listMissions(token, after: next),
      );
    } while (true);

    await for (final entry in _states(remaining)) {
      final id = entry.key;
      final local = entry.value;
      final task = local.task;
      if (task == null) {
        if (local.exists) skipped++;
        continue;
      }
      if (local.baseline != null) {
        conflicts.add(task.title);
        continue;
      }
      if (await _upload(runner, id, 0, local)) {
        uploaded++;
      } else {
        conflicts.add(task.title);
      }
    }
    return (
      uploaded: uploaded,
      applied: applied,
      skipped: skipped,
      conflicts: List<String>.unmodifiable(conflicts),
    );
  }

  // 只在读取一批本机快照时持有事务，网络往返期间允许用户继续编辑。
  Stream<MapEntry<String, LocalMissionSyncState>> _states(
    Iterable<String> ids,
  ) async* {
    final ordered = ids.toList(growable: false);
    for (var start = 0; start < ordered.length; start += 100) {
      _ensureOpen();
      final batch = ordered.sublist(
        start,
        (start + 100).clamp(0, ordered.length),
      );
      final states = await _local.readBatch(batch);
      for (final id in batch) {
        _ensureOpen();
        yield MapEntry(id, states[id]!);
      }
    }
  }

  Future<bool> _upload(
    AuthorizedCloudRunner runner,
    String id,
    int baseRevision,
    LocalMissionSyncState local,
  ) async {
    if (!await _local.markPending(id, baseRevision, local)) return false;
    _ensureOpen();
    final saved = await _runRemote(
      runner,
      (token) => _remote.writeMission(token, id, baseRevision, local.task),
    );
    if (saved == null) return false;
    await _local.acknowledge(saved);
    return true;
  }

  Future<T> _runRemote<T>(
    AuthorizedCloudRunner runner,
    Future<T> Function(String accessToken) call,
  ) async {
    try {
      return await runner(call);
    } on CloudApiException catch (error) {
      throw _translateCloudError(error);
    }
  }

  static MissionSyncException _translateCloudError(CloudApiException error) {
    if (error.isUnauthenticated) {
      return const MissionSyncException('请先登录，或重新登录后再同步');
    }
    if (error.code == 'ACCOUNT_DISABLED') {
      return const MissionSyncException('当前账号已被停用，无法同步');
    }
    if (error.code == 'SYNC_NOT_AUTHORIZED' || error.isForbidden) {
      return const MissionSyncException('当前设备尚未开启云端同步，请先开启本机同步授权');
    }
    return MissionSyncException(error.displayMessage);
  }

  void _ensureOpen() {
    if (_closed) throw const MissionSyncException('工作区已关闭');
  }
}

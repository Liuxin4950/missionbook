import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/cloud/cloud_account_models.dart';
import 'package:mission_book/application/cloud/model_config_sync_ports.dart';
import 'package:mission_book/application/cloud/model_config_sync_service.dart';
import 'package:mission_book/application/cloud/sync_apply_queue.dart';

const fresh = <String, Object?>{
  'catalog': 'fresh',
  'credentials': <String, String>{},
};
const original = <String, Object?>{
  'catalog': 'original',
  'credentials': <String, String>{'key': 'original-secret'},
};
const localEdit = <String, Object?>{
  'catalog': 'local',
  'credentials': <String, String>{'key': 'local-secret'},
};
const remoteEdit = <String, Object?>{
  'catalog': 'remote',
  'credentials': <String, String>{'key': 'remote-secret'},
};

class FakeLocal implements ModelConfigLocalStore {
  FakeLocal(this.current, {this.fresh = false});

  Map<String, Object?> current;
  bool fresh;
  String? baseline;
  int applyCount = 0;

  @override
  Future<Map<String, Object?>> capture() async => current;

  @override
  Future<void> apply(
    Map<String, Object?> payload,
    String expectedDigest,
  ) async {
    if (modelConfigDigest(current) != expectedDigest) {
      throw StateError('local changed');
    }
    current = payload;
    applyCount++;
  }

  @override
  bool isFresh(Map<String, Object?> payload) => fresh;

  @override
  Future<String?> readBaseline(String binding) async => baseline;

  @override
  Future<void> writeBaseline(String binding, String? digest) async {
    baseline = digest;
  }
}

class FakeRemote implements ModelConfigRemote {
  FakeRemote(this.state);

  ModelConfigRemoteState state;
  Completer<void>? getWait;
  int gets = 0;
  int puts = 0;
  bool rejectPut = false;

  @override
  Future<ModelConfigRemoteState> getModelConfig(String accessToken) async {
    gets++;
    await getWait?.future;
    return state;
  }

  @override
  Future<ModelConfigRemoteState> putModelConfig(
    String accessToken,
    int baseVersion,
    Map<String, Object?> payload,
  ) async {
    puts++;
    if (rejectPut || baseVersion != state.version) {
      throw const CloudApiException('conflict', statusCode: 409);
    }
    state = ModelConfigRemoteState(
      enabled: true,
      version: state.version + 1,
      payload: payload,
    );
    return state;
  }

  @override
  Future<ModelConfigRemoteState> setModelConfigEnabled(
    String accessToken,
    bool enabled,
  ) async {
    state = ModelConfigRemoteState(
      enabled: enabled,
      version: state.version + 1,
      payload: enabled ? state.payload : null,
    );
    return state;
  }
}

Future<T> authorize<T>(Future<T> Function(String token) action) =>
    action('token');

void main() {
  test('模型应用排在快照应用后，关闭等待队列中的模型应用', () async {
    final queue = SyncApplyQueue();
    final snapshotStarted = Completer<void>();
    final finishSnapshot = Completer<void>();
    final snapshot = queue.run(() async {
      snapshotStarted.complete();
      await finishSnapshot.future;
    });
    await snapshotStarted.future;
    final local = FakeLocal(fresh, fresh: true);
    final remote = FakeRemote(
      const ModelConfigRemoteState(
        enabled: true,
        version: 2,
        payload: original,
      ),
    );
    Future<T> guarded<T>(String account, Future<T> Function() action) =>
        queue.run(action);
    final service = ModelConfigSyncService(
      remote: remote,
      local: local,
      authorized: authorize,
      server: 'server',
      accountId: () => 'account',
      applyGuard: guarded,
    );
    final syncing = service.sync();
    await Future<void>.delayed(Duration.zero);
    expect(local.applyCount, 0);
    var closed = false;
    final closing = service.close().then((_) => closed = true);
    await Future<void>.delayed(Duration.zero);
    expect(closed, isFalse);
    expect(local.applyCount, 0);
    finishSnapshot.complete();
    await snapshot;
    await syncing;
    await closing;
    expect(local.applyCount, 1);
    expect(local.current, original);
    expect(closed, isTrue);
  });

  test('队列中的前一项失败后仍执行后续项', () async {
    final queue = SyncApplyQueue();
    final gate = Completer<void>();
    final failed = queue.run<void>(() async {
      await gate.future;
      throw StateError('failure');
    });
    final afterFailure = queue.run(() async => 'next');
    final expectedFailure = expectLater(failed, throwsStateError);
    gate.complete();
    await expectedFailure;
    expect(await afterFailure, 'next');
  });

  test('首次空设备拉取后先提交基线再通知重建', () async {
    final local = FakeLocal(fresh, fresh: true);
    final remote = FakeRemote(
      const ModelConfigRemoteState(
        enabled: true,
        version: 2,
        payload: original,
      ),
    );
    var reloaded = false;
    final service = ModelConfigSyncService(
      remote: remote,
      local: local,
      authorized: authorize,
      server: 'https://example.com',
      accountId: () => 'account',
      onApplied: () {
        expect(local.baseline, modelConfigDigest(original));
        reloaded = true;
      },
    );
    await service.sync();
    await Future<void>.delayed(Duration.zero);
    expect(local.current, original);
    expect(local.applyCount, 1);
    expect(remote.puts, 0);
    expect(service.conflict, isFalse);
    expect(reloaded, isTrue);
    await service.close();
  });

  test('双方相对基线均有修改时保留两端并要求选择', () async {
    final local = FakeLocal(localEdit)..baseline = modelConfigDigest(original);
    final remote = FakeRemote(
      const ModelConfigRemoteState(
        enabled: true,
        version: 2,
        payload: remoteEdit,
      ),
    );
    final service = ModelConfigSyncService(
      remote: remote,
      local: local,
      authorized: authorize,
      server: 'server',
      accountId: () => 'account',
    );
    await service.sync();
    expect(service.conflict, isTrue);
    expect(local.current, localEdit);
    expect(remote.state.payload, remoteEdit);
    expect(local.applyCount, 0);
    expect(remote.puts, 0);
    await service.close();
  });

  test('上传遭遇 409 时保留原基线和两端内容', () async {
    final local = FakeLocal(localEdit)..baseline = modelConfigDigest(original);
    final remote = FakeRemote(
      const ModelConfigRemoteState(
        enabled: true,
        version: 2,
        payload: original,
      ),
    )..rejectPut = true;
    final service = ModelConfigSyncService(
      remote: remote,
      local: local,
      authorized: authorize,
      server: 'server',
      accountId: () => 'account',
    );
    await service.sync();
    expect(service.error, isNotNull);
    expect(local.baseline, modelConfigDigest(original));
    expect(local.current, localEdit);
    expect(remote.state.payload, original);
    expect(remote.puts, 1);
    await service.close();
  });

  test('等待 token 时切换账号不会发送请求', () async {
    final tokenGate = Completer<void>();
    final local = FakeLocal(fresh);
    final remote = FakeRemote(
      const ModelConfigRemoteState(enabled: true, version: 1, payload: null),
    );
    var account = 'one';
    Future<T> delayedAuthorize<T>(Future<T> Function(String) action) async {
      await tokenGate.future;
      return action('token');
    }

    final service = ModelConfigSyncService(
      remote: remote,
      local: local,
      authorized: delayedAuthorize,
      server: 'server',
      accountId: () => account,
    );
    final syncing = service.sync();
    account = 'two';
    tokenGate.complete();
    await syncing;
    expect(remote.gets, 0);
    expect(remote.puts, 0);
    expect(service.error, isNotNull);
    await service.close();
  });

  test('关闭会等待在途操作结束', () async {
    final local = FakeLocal(fresh);
    final remote = FakeRemote(
      const ModelConfigRemoteState(enabled: false, version: 0, payload: null),
    )..getWait = Completer<void>();
    final service = ModelConfigSyncService(
      remote: remote,
      local: local,
      authorized: authorize,
      server: 'server',
      accountId: () => 'account',
    );
    final syncing = service.sync();
    var closed = false;
    final closing = service.close().then((_) => closed = true);
    await Future<void>.delayed(Duration.zero);
    expect(closed, isFalse);
    remote.getWait!.complete();
    await syncing;
    await closing;
    expect(closed, isTrue);
  });
}

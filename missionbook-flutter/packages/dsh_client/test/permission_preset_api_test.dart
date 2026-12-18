import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

/// Scripted Host recording unary calls; no streams are needed here.
class _RecordingCarrier extends DshCarrier {
  final List<(String, Map<String, Object?>)> calls = [];

  @override
  String get kind => 'memory';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    calls.add((endpoint, Map<String, Object?>.from(args)));
    return const RpcOk({'currentValue': 'danger-full-access'});
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) => throw UnsupportedError('no streams in this test');

  @override
  Future<void> close() async {}
}

void main() {
  test('setPermissionPreset writes the preset without a steering slash command', () async {
    final carrier = _RecordingCarrier();
    final client = DshClient.withCarrier(carrier);

    await client.setPermissionPreset('session-1', 'danger-full-access');

    expect(carrier.calls, hasLength(1));
    expect(carrier.calls.single.$1, 'permissionPresets/set');
    expect(carrier.calls.single.$2, {
      'request': {'sessionId': 'session-1', 'preset': 'danger-full-access'},
    });
  });

  test('setPermissionPreset surfaces host refusals', () async {
    final client = DshClient.withCarrier(_RefusingCarrier());

    await expectLater(
      client.setPermissionPreset('session-1', 'danger-full-access'),
      throwsA(isA<DshRemoteException>()),
    );
  });
}

class _RefusingCarrier extends DshCarrier {
  @override
  String get kind => 'memory';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async =>
      const RpcError(DshRemoteException('gateway/bad-request', 'permission: no live session'));

  @override
  Future<DshMuxLink> openLink(MuxOptions options) => throw UnsupportedError('no streams in this test');

  @override
  Future<void> close() async {}
}

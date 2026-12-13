import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/backup/backup_models.dart';

void main() {
  test('未连接时返回空会话列表并拒绝导出', () async {
    final adapter = DevelopmentSessionSourceAdapter(() => null);

    expect(adapter.connected, isFalse);
    expect(await adapter.listSessions(), isEmpty);
    await expectLater(adapter.exportSession('s1'), throwsStateError);
  });

  test('连接后转发当前客户端的会话列表与导出请求', () async {
    final client = _FakeClient([
      SessionSummary(
        sessionId: 's1',
        updatedAt: DateTime.utc(2026, 1, 1),
        running: false,
        blank: false,
        agentAvailable: true,
      ),
    ]);
    final adapter = DevelopmentSessionSourceAdapter(() => client);

    expect(adapter.connected, isTrue);
    final sessions = await adapter.listSessions();
    expect(sessions.map((session) => session.sessionId), ['s1']);
    // 会话导出走 HTTP 扩展；fake carrier 不支持下载路由，必须如实抛出。
    await expectLater(
      adapter.exportSession('s1'),
      throwsA(isA<DshRemoteException>()),
    );
  });
}

class _FakeCarrier extends DshCarrier {
  @override
  String get kind => 'fake';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(
    String endpoint,
    Map<String, Object?> args, {
    Duration? timeout,
  }) async => throw StateError('fake carrier cannot call $endpoint');

  @override
  Future<DshMuxLink> openLink(MuxOptions options) async =>
      throw StateError('fake carrier cannot open a link');

  @override
  Future<void> close() async {}
}

class _FakeClient extends DshClient {
  _FakeClient(this._sessions) : super.withCarrier(_FakeCarrier());

  final List<SessionSummary> _sessions;

  @override
  Future<List<SessionSummary>> listSessions() async => _sessions;
}
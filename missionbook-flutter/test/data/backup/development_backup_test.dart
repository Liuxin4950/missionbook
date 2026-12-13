import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/backup/backup_models.dart';
import 'package:mission_book/data/backup/development_backup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  tearDown(() => FlutterSecureStorage.setMockInitialValues({}));

  test('开发偏好只采集三个白名单键，设备相关键不导出', () async {
    FlutterSecureStorage.setMockInitialValues({
      'assistant_development_permission_preset': 'workspace-write',
      'assistant_development_backend': 'chroot',
      'assistant_development_model_selection': '{"profileId":"p"}',
      'assistant_development_last_session': 's1',
      'assistant_development_model_profile': 'p',
      'assistant_credential_DEEPSEEK_API_KEY': 'sk-secret',
    });
    final exporter = DevelopmentBackupExporter(
      storage: const FlutterSecureStorage(),
    );

    final settings = await exporter.collectSettings(
      const DevelopmentScope(includeSettings: true),
    );

    expect(settings.keys.toSet(), developmentSettingsKeys);
    expect(settings.containsKey('assistant_development_last_session'), isFalse);
  });

  test('未勾选开发会话时不产出任何开发条目', () async {
    final exporter = DevelopmentBackupExporter(
      storage: const FlutterSecureStorage(),
    );

    final result = await exporter.collect(const DevelopmentScope());

    expect(result.files, isEmpty);
    expect(result.archive.sessions, isEmpty);
    expect(result.archive.failed, isEmpty);
  });

  test('未连接时返回零归档并记录 warning', () async {
    final exporter = DevelopmentBackupExporter(
      storage: const FlutterSecureStorage(),
    );
    final source = _FakeSessionSource(connected: false);

    final result = await exporter.collect(
      const DevelopmentScope(includeSessionLogs: true),
      source,
    );

    expect(result.files, isEmpty);
    expect(result.archive.sessions, isEmpty);
    expect(result.warnings, isNotEmpty);
  });

  test('勾选时生成开发清单与 ZIP，单个失败进入 failed', () async {
    final source = _FakeSessionSource(
      summaries: [
        _summary('s1', cwd: '/root/ws'),
        _summary('s2', cwd: '/root/ws'),
      ],
      exportBytes: (sessionId) async {
        if (sessionId == 's2') throw StateError('导出失败');
        return Uint8List.fromList(utf8.encode('zip-$sessionId'));
      },
    );
    final exporter = DevelopmentBackupExporter(
      storage: const FlutterSecureStorage(),
      newBackupId: () => 'backup-1',
    );

    final result = await exporter.collect(
      const DevelopmentScope(includeSessionLogs: true),
      source,
    );

    expect(result.files.keys, contains(developmentManifestEntry));
    expect(result.files.keys, contains('development/sessions/s1.zip'));
    expect(result.files.keys, isNot(contains('development/sessions/s2.zip')));
    final session = result.archive.sessions.single;
    expect(session.sessionId, 's1');
    expect(session.bytes, utf8.encode('zip-s1').length);
    expect(session.sha256, sha256.convert(utf8.encode('zip-s1')).toString());
    expect(result.archive.failed.single, startsWith('s2:'));

    final manifest =
        jsonDecode(utf8.decode(result.files[developmentManifestEntry]!)) as Map;
    expect(manifest['version'], 1);
    expect(manifest['backupId'], 'backup-1');
    expect(manifest['sessions'], hasLength(1));
    expect(manifest['failed'], hasLength(1));
    expect(manifest['workspaces'], [
      {
        'path': '/root/ws',
        'sessionIds': ['s1'],
      },
    ]);
  });

  test('单会话超过体积上限时进入 failed 而不是写入半包', () async {
    final source = _FakeSessionSource(
      summaries: [_summary('s1')],
      exportBytes: (_) async => Uint8List.fromList([1, 2, 3, 4, 5]),
    );
    final exporter = DevelopmentBackupExporter(
      storage: const FlutterSecureStorage(),
      maxSessionBytes: 4,
    );

    final result = await exporter.collect(
      const DevelopmentScope(includeSessionLogs: true),
      source,
    );

    expect(result.archive.sessions, isEmpty);
    expect(result.files.keys, {developmentManifestEntry});
    expect(result.archive.failed.single, startsWith('s1:'));
  });

  test('全部会话失败时整个导出失败', () async {
    final source = _FakeSessionSource(
      summaries: [_summary('s1')],
      exportBytes: (_) async => throw StateError('全部失败'),
    );
    final exporter = DevelopmentBackupExporter(
      storage: const FlutterSecureStorage(),
    );

    expect(
      () => exporter.collect(
        const DevelopmentScope(includeSessionLogs: true),
        source,
      ),
      throwsA(isA<DevelopmentExportException>()),
    );
  });
}

SessionSummary _summary(String id, {String? cwd}) => SessionSummary(
  sessionId: id,
  updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
  running: false,
  blank: false,
  agentAvailable: false,
  cwd: cwd,
);

class _FakeSessionSource implements DevelopmentSessionSource {
  _FakeSessionSource({
    this.connected = true,
    this.summaries = const [],
    this.exportBytes,
  });

  @override
  final bool connected;
  final List<SessionSummary> summaries;
  final Future<Uint8List> Function(String sessionId)? exportBytes;

  @override
  Future<List<SessionSummary>> listSessions() async => summaries;

  @override
  Future<Uint8List> exportSession(String sessionId) {
    final exporter = exportBytes;
    if (exporter == null) throw StateError('未实现导出');
    return exporter(sessionId);
  }
}

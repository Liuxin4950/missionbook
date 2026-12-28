import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mission_book/application/cloud/cloud_account_models.dart';
import 'package:mission_book/application/cloud/snapshot_sync_ports.dart';
import 'package:mission_book/application/cloud/sync_preferences.dart';
import 'package:mission_book/application/cloud/sync_snapshot.dart';
import 'package:mission_book/application/settings/device_settings_ports.dart';
import 'package:mission_book/data/cloud/missionbook_api.dart';

void main() {
  final baseUri = Uri.parse('https://api.missionbook.example');
  final fixedNow = DateTime.utc(2026, 12, 20, 10, 0, 0);

  test('MissionBookApi 按后端契约完成注册、登录与字段校验错误解析', () async {
    final api = MissionBookApi(
      baseUri,
      channel: 'stable',
      clock: () => fixedNow,
      client: () => MockClient((request) async {
        if (request.method == 'POST' &&
            request.url.path == '/api/v1/auth/register') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (body['email'] == 'dup@example.com') {
            return http.Response(
              jsonEncode({'code': 'CONFLICT', 'message': '请求与当前资源状态冲突'}),
              409,
              headers: {'content-type': 'application/json'},
            );
          }
          if (body['email'] == 'bad') {
            return http.Response(
              jsonEncode({
                'code': 'VALIDATION_FAILED',
                'message': '请求参数校验失败',
                'fieldErrors': {'email': '邮箱格式不正确'},
              }),
              400,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({
              'id': '00000000-0000-0000-0000-000000000001',
              'email': body['email'],
              'nickname': body['nickname'],
              'role': 'USER',
              'status': 'ACTIVE',
              'createdAt': '2026-12-20T10:00:00Z',
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        }

        if (request.method == 'POST' &&
            request.url.path == '/api/v1/auth/login') {
          return http.Response(
            jsonEncode({
              'tokenType': 'Bearer',
              'accessToken': 'jwt.access.token',
              'accessTokenExpiresInSeconds': 900,
              'refreshToken': 'opaque-refresh-token',
              'refreshTokenExpiresInSeconds': 2592000,
              'user': {
                'id': '00000000-0000-0000-0000-000000000001',
                'email': 'alice@example.com',
                'nickname': 'Alice',
                'role': 'USER',
                'status': 'ACTIVE',
                'createdAt': '2026-12-20T10:00:00Z',
              },
              'device': {
                'id': '00000000-0000-0000-0000-000000000002',
                'deviceId': 'dev-1',
                'deviceName': 'Windows 电脑',
                'platform': 'windows',
                'syncEnabled': false,
                'currentDevice': true,
                'hasActiveSession': true,
                'lastActiveAt': '2026-12-20T10:00:00Z',
                'createdAt': '2026-12-20T10:00:00Z',
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        return http.Response('not found', 404);
      }),
    );

    final registered = await api.register(
      email: 'alice@example.com',
      password: 'Password123',
      nickname: 'Alice',
    );
    expect(registered.email, 'alice@example.com');

    await expectLater(
      api.register(email: 'dup@example.com', password: 'Password123'),
      throwsA(
        isA<CloudApiException>()
            .having((e) => e.isConflict, 'conflict', isTrue)
            .having((e) => e.displayMessage, 'message', contains('已注册')),
      ),
    );

    await expectLater(
      api.register(email: 'bad', password: 'Password123'),
      throwsA(
        isA<CloudApiException>()
            .having((e) => e.isValidationFailed, 'validation', isTrue)
            .having((e) => e.displayMessage, 'fieldError', '邮箱格式不正确'),
      ),
    );

    final session = await api.login(
      email: 'alice@example.com',
      password: 'Password123',
      device: const CloudDeviceIdentity(
        deviceId: 'dev-1',
        deviceName: 'Windows 电脑',
        platform: 'windows',
      ),
    );
    expect(session.accessToken, 'jwt.access.token');
    expect(session.accessTokenExpiresAt, fixedNow.add(const Duration(seconds: 900)));
    expect(session.device.syncEnabled, isFalse);
  });

  test('MissionBookApi v2 分域同步接口：空 head、409 返回 null、404 附件返回 false、403 保留异常', () async {
    final api = MissionBookApi(
      baseUri,
      channel: 'stable',
      client: () => MockClient((request) async {
        if (request.url.path == '/api/v2/sync/head' &&
            request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'domains': <String, Object?>{},
              'fileBytes': 0,
              'modelConfig': {'enabled': false, 'version': 0},
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v2/sync/commit' &&
            request.method == 'PUT') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['commitId'], 'commit-1');
          expect((body['domains'] as Map).keys, contains('tasks'));
          return http.Response(
            jsonEncode({'code': 'CONFLICT', 'message': '冲突'}),
            409,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.startsWith('/api/v2/sync/files/') &&
            request.method == 'HEAD') {
          return http.Response('', 404);
        }
        return http.Response(
          jsonEncode({'code': 'FORBIDDEN', 'message': '无权执行此操作'}),
          403,
          headers: {'content-type': 'application/json'},
        );
      }),
    );

    final head = await api.headDomains('jwt.access.token');
    expect(head.isEmpty, isTrue);
    expect(head.fileBytes, 0);
    expect(head.modelConfig.enabled, isFalse);

    final snapshot = SyncSnapshot(
      domain: 'tasks',
      schemaVersion: 21,
      schemaFingerprint: 'a' * 64,
      deviceId: 'dev-1',
      createdAt: DateTime.utc(2026, 12, 20),
      tables: const {},
      attachments: const [],
    );
    final payloadBytes = Uint8List.fromList([1, 2, 3]);
    expect(
      await api.commitDomains(
        'jwt.access.token',
        commitId: 'commit-1',
        deviceId: 'dev-1',
        schemaVersion: 21,
        schemaFingerprint: 'a' * 64,
        domains: {
          SyncScopeCategory.tasks: DomainCommitPayload(
            domain: SyncScopeCategory.tasks,
            baseVersion: 0,
            sha256: sha256Hex(payloadBytes),
            bytes: payloadBytes,
            snapshot: snapshot,
          ),
        },
      ),
      isNull,
    );
    expect(await api.hasFile('jwt.access.token', 'a' * 64), isFalse);
    await expectLater(
      api.downloadDomainSnapshot(
        'jwt.access.token',
        SyncScopeCategory.tasks,
        1,
      ),
      throwsA(
        isA<CloudApiException>().having((e) => e.isForbidden, '403', isTrue),
      ),
    );
  });

  test('MissionBookApi 仅允许 HTTPS 或本机回环 HTTP 服务地址', () {
    expect(
      () => MissionBookApi(Uri.parse('http://192.168.1.10:8080'), channel: 'stable'),
      throwsA(isA<FormatException>()),
    );
    expect(
      MissionBookApi(
        Uri.parse('http://127.0.0.1:8080'),
        channel: 'stable',
      ).baseUrl.host,
      '127.0.0.1',
    );
    expect(
      MissionBookApi(
        Uri.parse('http://localhost:8080'),
        channel: 'stable',
      ).baseUrl.host,
      'localhost',
    );
  });

  test('MissionBookApi 改密错误优先采用后端业务码消息', () async {
    final api = MissionBookApi(
      baseUri,
      channel: 'stable',
      client: () => MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        if (body['currentPassword'] == 'wrong') {
          return http.Response(
            jsonEncode({
              'code': 'INVALID_CURRENT_PASSWORD',
              'message': '当前密码不正确',
            }),
            403,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({
            'code': 'ACCOUNT_DISABLED',
            'message': '当前账号已被停用',
          }),
          403,
          headers: {'content-type': 'application/json'},
        );
      }),
    );

    await expectLater(
      api.changePassword(
        'jwt.access.token',
        currentPassword: 'wrong',
        newPassword: 'NewPassword456',
      ),
      throwsA(
        isA<CloudApiException>().having((e) => e.message, 'message', '当前密码不正确'),
      ),
    );
    await expectLater(
      api.changePassword(
        'jwt.access.token',
        currentPassword: 'right',
        newPassword: 'NewPassword456',
      ),
      throwsA(
        isA<CloudApiException>().having((e) => e.message, 'message', '当前账号已被停用'),
      ),
    );
  });

  test('MissionBookApi 分域 head 字段类型错误时抛出 FormatException 而非 TypeError', () async {
    final api = MissionBookApi(
      baseUri,
      channel: 'stable',
      client: () => MockClient(
        (request) async => http.Response(
          jsonEncode({
            'domains': {
              'tasks': {
                'version': '1',
                'sha256': 'a' * 64,
                'size': 100,
                'schemaVersion': 21,
                'schemaFingerprint': 'a' * 64,
                'deviceId': 'dev-1',
                'createdAt': '2026-12-20T10:00:00Z',
              },
            },
            'fileBytes': 0,
          }),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );

    await expectLater(
      api.headDomains('jwt.access.token'),
      throwsA(isA<FormatException>()),
    );
  });

  test('MissionBookApi 更新检查构建号类型错误时抛出 FormatException', () async {
    final api = MissionBookApi(
      baseUri,
      channel: 'stable',
      client: () => MockClient(
        (request) async => http.Response(
          jsonEncode({
            'updateAvailable': true,
            'release': {
              'platform': 'windows',
              'arch': 'x64',
              'channel': 'stable',
              'version': '4.1',
              'buildNumber': '21',
              'downloadUrl': 'https://example.test/app.exe',
              'sha256': 'a' * 64,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    const device = DeviceCapabilities(
      version: '4.0.0',
      platform: DevicePlatform.windows,
      architecture: 'x64',
      buildNumber: 20,
    );
    await expectLater(api.check(device), throwsA(isA<FormatException>()));
  });
}

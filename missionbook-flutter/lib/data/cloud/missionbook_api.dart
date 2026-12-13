import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../application/cloud/mission_sync_service.dart';
import '../../application/cloud/mission_sync_task.dart';
import '../../application/cloud/release_check.dart';
import '../../application/settings/device_settings_ports.dart';

class MissionBookApi implements ReleaseChecker, MissionSyncRemote {
  static final _validChannel = RegExp(r'^[a-z0-9][a-z0-9_-]{0,31}$');

  MissionBookApi(
    this.baseUrl, {
    required this.channel,
    http.Client Function()? client,
  }) : _client = client ?? (() => http.Client()) {
    if (!_validBase(baseUrl) || !_validChannel.hasMatch(channel)) {
      throw const FormatException('MissionBook 服务地址或发布渠道无效');
    }
  }

  static MissionBookApi? configured() {
    const address = String.fromEnvironment('MISSIONBOOK_API_BASE_URL');
    const channel = String.fromEnvironment(
      'MISSIONBOOK_RELEASE_CHANNEL',
      defaultValue: 'stable',
    );
    final uri = Uri.tryParse(address);
    if (uri == null || !_validBase(uri) || !_validChannel.hasMatch(channel)) {
      return null;
    }
    return MissionBookApi(uri, channel: channel);
  }

  static bool _validBase(Uri uri) =>
      uri.hasAuthority &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      (uri.scheme == 'https' ||
          !kReleaseMode &&
              uri.scheme == 'http' &&
              const {'localhost', '127.0.0.1', '::1'}.contains(uri.host));

  final Uri baseUrl;
  final String channel;
  final http.Client Function() _client;

  Uri _uri(List<String> path, [Map<String, String>? query]) => baseUrl.replace(
    pathSegments: [
      ...baseUrl.pathSegments.where((part) => part.isNotEmpty),
      'api',
      'v1',
      ...path,
    ],
    queryParameters: query,
  );

  @override
  Future<ReleaseCheckResult> check(DeviceCapabilities device) async {
    final build = device.buildNumber;
    final arch = device.architecture;
    if (build == null ||
        build < 1 ||
        arch == null ||
        device.platform == DevicePlatform.other) {
      throw const MissionSyncException('当前客户端缺少可比较的版本信息');
    }
    final platform = device.platform.name;
    final response = (await _request(
      'GET',
      _uri(
        ['releases', 'check'],
        {
          'platform': platform,
          'arch': arch,
          'channel': channel,
          'buildNumber': '$build',
        },
      ),
      maxBytes: 128 * 1024,
    ))!;
    final release = response['release'];
    if (release == null && response['updateAvailable'] == false) {
      return (update: null, published: false);
    }
    if (release is! Map<String, dynamic> ||
        release['platform'] != platform ||
        release['arch'] != arch ||
        release['channel'] != channel) {
      throw const FormatException('发布清单与当前平台不匹配');
    }
    final number = release['buildNumber'] as int;
    final hasUpdate = number > build;
    if (number < 1 || response['updateAvailable'] != hasUpdate) {
      throw const FormatException('更新检查返回的构建号无效');
    }
    final uri = Uri.parse(release['downloadUrl'] as String);
    final sha = release['sha256'] as String?;
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (sha == null
            ? platform != 'web'
            : !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha))) {
      throw const FormatException('更新下载信息无效');
    }
    return (
      update: hasUpdate
          ? AvailableRelease(
              version: release['version'] as String,
              buildNumber: number,
              downloadUrl: uri,
              notes: release['notes'] as String?,
              sha256: sha,
            )
          : null,
      published: true,
    );
  }

  @override
  Future<MissionSyncPage> listMissions(String token, {String? after}) async {
    final json = (await _request(
      'GET',
      _uri(['sync', 'missions'], {'after': ?after}),
      token: token,
    ))!;
    final account = json['account'] as String;
    final next = json['nextAfter'] as String?;
    final missions = (json['missions'] as List)
        .map(_snapshot)
        .toList(growable: false);
    var last = after ?? '';
    for (final mission in missions) {
      if (mission.id.compareTo(last) <= 0) {
        throw const FormatException('同步任务顺序无效');
      }
      last = mission.id;
    }
    if (!MissionSyncTask.validId(account) ||
        (next != null && (missions.isEmpty || next != last))) {
      throw const FormatException('同步分页格式无效');
    }
    return (account: account, missions: missions, nextAfter: next);
  }

  @override
  Future<RemoteMissionSnapshot?> writeMission(
    String token,
    String id,
    int baseRevision,
    MissionSyncTask? task,
  ) async {
    final json = await _request(
      'PUT',
      _uri(['sync', 'missions', id]),
      token: token,
      body: {'baseRevision': baseRevision, 'task': task?.toJson()},
    );
    if (json == null) return null;
    final snapshot = _snapshot(json);
    if (snapshot.id != id ||
        snapshot.revision < baseRevision ||
        snapshot.fingerprint != task?.fingerprint) {
      throw const FormatException('同步写入回执无效');
    }
    return snapshot;
  }

  RemoteMissionSnapshot _snapshot(Object? raw) {
    final json = raw as Map<String, dynamic>;
    final id = json['id'] as String;
    final revision = json['revision'] as int;
    if (!MissionSyncTask.validId(id) ||
        revision < 1 ||
        !json.containsKey('task')) {
      throw const FormatException('任务同步响应缺少必要字段');
    }
    final task = json['task'] as Map<String, dynamic>?;
    return RemoteMissionSnapshot(
      id,
      revision,
      task == null ? null : MissionSyncTask.fromJson(task),
    );
  }

  Future<Map<String, dynamic>?> _request(
    String method,
    Uri uri, {
    String? token,
    Map<String, Object?>? body,
    int maxBytes = 25 * 1024 * 1024,
  }) async {
    final client = _client();
    try {
      return await (() async {
        final request = http.Request(method, uri)..followRedirects = false;
        request.headers['Accept'] = 'application/json';
        if (token != null) request.headers['Authorization'] = 'Bearer $token';
        if (body != null) {
          request.headers['Content-Type'] = 'application/json; charset=utf-8';
          request.body = jsonEncode(body);
        }
        final response = await client.send(request);
        if (method == 'PUT' && response.statusCode == 409) return null;
        if (response.statusCode != 200) {
          throw MissionSyncException(switch (response.statusCode) {
            401 => '同步凭据无效或已停用',
            503 => '服务暂不可用，请稍后重试',
            400 || 413 => '服务未接受本次请求，请核对任务数据或客户端版本',
            _ => '服务返回异常，请稍后重试',
          });
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.stream) {
          if (bytes.length + chunk.length > maxBytes) {
            throw const FormatException('服务响应过大');
          }
          bytes.add(chunk);
        }
        return jsonDecode(utf8.decode(bytes.takeBytes()))
            as Map<String, dynamic>;
      })().timeout(const Duration(seconds: 18));
    } on TimeoutException {
      throw const MissionSyncException('连接服务超时，可以重试');
    } on http.ClientException {
      throw const MissionSyncException('无法连接服务，请检查网络或服务地址');
    } finally {
      client.close();
    }
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../application/cloud/cloud_account_models.dart';
import '../../application/cloud/cloud_account_ports.dart';
import '../../application/cloud/model_config_sync_ports.dart';
import '../../application/cloud/release_check.dart';
import '../../application/cloud/snapshot_sync_ports.dart';
import '../../application/cloud/sync_preferences.dart';
import '../../application/settings/device_settings_ports.dart';
import '../../core/config/app_config.dart';

/// MissionBook 远端服务统一 HTTP 客户端：实现更新检查、账号认证/设备管理与统一分域同步（`/api/v2/sync`）。
class MissionBookApi
    implements
        ReleaseSource,
        CloudAuthRemote,
        SnapshotSyncRemote,
        ModelConfigRemote {
  static final _validChannel = RegExp(r'^[a-z0-9][a-z0-9_-]{0,31}$');
  static const _timeout = AppRuntimeConfig.apiTimeout;
  static const _errorMaxBytes = 64 * 1024;

  MissionBookApi(
    this.baseUrl, {
    required this.channel,
    http.Client Function()? client,
    DateTime Function()? clock,
  }) : _client = client ?? (() => http.Client()),
       _clock = clock ?? (() => DateTime.now().toUtc()) {
    if (!_validBase(baseUrl) || !_validChannel.hasMatch(channel)) {
      throw const FormatException('MissionBook 服务地址或发布渠道无效');
    }
  }

  static MissionBookApi? configured() {
    const address = AppRuntimeConfig.apiBaseUrl;
    const channel = AppRuntimeConfig.releaseChannel;
    final uri = Uri.tryParse(address);
    if (uri == null || !_validBase(uri) || !_validChannel.hasMatch(channel)) {
      return null;
    }
    return MissionBookApi(uri, channel: channel);
  }

  static bool _validBase(Uri uri) => AppRuntimeConfig.isSecureEndpointUri(
    uri,
    allowLoopbackHttp: !kReleaseMode,
  );

  final Uri baseUrl;
  final String channel;
  final http.Client Function() _client;
  final DateTime Function() _clock;

  Uri _uri(List<String> path, [Map<String, String>? query]) => baseUrl.replace(
    pathSegments: [
      ...baseUrl.pathSegments.where((part) => part.isNotEmpty),
      'api',
      'v1',
      ...path,
    ],
    queryParameters: query,
  );

  Uri _v2Uri(List<String> path, [Map<String, String>? query]) => baseUrl.replace(
    pathSegments: [
      ...baseUrl.pathSegments.where((part) => part.isNotEmpty),
      'api',
      'v2',
      ...path,
    ],
    queryParameters: query,
  );

  // ---------------------------------------------------------------------------
  // 1. 软件更新检查
  // ---------------------------------------------------------------------------

  @override
  Future<ReleaseCheckResult> check(DeviceCapabilities device) async {
    final build = device.buildNumber;
    final arch = device.architecture;
    if (build == null ||
        build < 1 ||
        arch == null ||
        device.platform == DevicePlatform.other) {
      throw const CloudServiceException('当前客户端缺少可比较的版本信息');
    }
    final platform = device.platform.name;
    final response = await _requestJsonObject(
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
      wrapAsSyncException: true,
    );
    final release = response['release'];
    if (release == null && response['updateAvailable'] == false) {
      return (update: null, published: false);
    }
    final parsed = _parseRelease(release, device);
    final hasUpdate = parsed.buildNumber > build;
    if (response['updateAvailable'] != hasUpdate) {
      throw const FormatException('更新检查返回的构建号无效');
    }
    return (update: hasUpdate ? parsed : null, published: true);
  }

  @override
  Future<List<AvailableRelease>> history(DeviceCapabilities device) async {
    final raw = await _requestJson(
      'GET',
      _uri(
        ['releases', 'history'],
        {
          'platform': device.platform.name,
          'arch': device.architecture ?? '',
          'channel': channel,
        },
      ),
    );
    if (raw is! List) throw const FormatException('更新日志格式无效');
    return raw.map((row) => _parseRelease(row, device)).toList();
  }

  AvailableRelease _parseRelease(Object? release, DeviceCapabilities device) {
    final platform = device.platform.name;
    final arch = device.architecture;
    if (release is! Map<String, dynamic> ||
        release['platform'] != platform ||
        release['arch'] != arch ||
        release['channel'] != channel) {
      throw const FormatException('发布清单与当前平台不匹配');
    }
    final number = release['buildNumber'];
    final minimum = release['minimumBuild'];
    final version = release['version'];
    final downloadUrl = release['downloadUrl'];
    final sha = release['sha256'];
    final notes = release['notes'];
    final publishedAt = release['publishedAt'];
    if (number is! int ||
        minimum is! int? ||
        version is! String ||
        downloadUrl is! String ||
        sha is! String? ||
        notes is! String? ||
        publishedAt is! String?) {
      throw const FormatException('更新检查返回字段类型无效');
    }
    if (number < 1 || (minimum != null && (minimum < 1 || minimum > number))) {
      throw const FormatException('更新检查返回的构建号无效');
    }
    final uri = Uri.parse(downloadUrl);
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (sha == null
            ? platform != 'web'
            : !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha))) {
      throw const FormatException('更新下载信息无效');
    }
    return AvailableRelease(
      mandatory: minimum != null && (device.buildNumber ?? 0) < minimum,
      publishedAt: DateTime.tryParse(publishedAt ?? '')?.toLocal(),
      version: version,
      buildNumber: number,
      downloadUrl: uri,
      notes: notes,
      sha256: sha,
    );
  }

  // ---------------------------------------------------------------------------
  // 2. 账号认证、资料与设备授权（CloudAuthRemote）
  // ---------------------------------------------------------------------------

  @override
  Future<CloudUserProfile> register({
    required String email,
    required String password,
    String? nickname,
  }) async {
    final json = await _requestJsonObject(
      'POST',
      _uri(['auth', 'register']),
      expectedStatuses: const {201},
      body: {'email': email, 'password': password, 'nickname': ?nickname},
      conflictMessage: '该邮箱已注册，请直接登录',
    );
    return CloudUserProfile.fromJson(json);
  }

  @override
  Future<CloudAuthSession> login({
    required String email,
    required String password,
    required CloudDeviceIdentity device,
  }) async {
    final issuedAt = _clock();
    final json = await _requestJsonObject(
      'POST',
      _uri(['auth', 'login']),
      body: {
        'email': email,
        'password': password,
        'deviceId': device.deviceId,
        'deviceName': device.deviceName,
        'platform': device.platform,
      },
      unauthorizedMessage: '邮箱或密码错误',
      forbiddenMessage: '当前账号已被停用，无法登录',
    );
    return CloudAuthSession.fromAuthResponse(json, issuedAt: issuedAt);
  }

  @override
  Future<CloudAuthSession> refresh({
    required String refreshToken,
    required String deviceId,
  }) async {
    final issuedAt = _clock();
    final json = await _requestJsonObject(
      'POST',
      _uri(['auth', 'refresh']),
      body: {'refreshToken': refreshToken, 'deviceId': deviceId},
      unauthorizedMessage: '登录状态已失效，请重新登录',
      forbiddenMessage: '当前账号已被停用',
    );
    return CloudAuthSession.fromAuthResponse(json, issuedAt: issuedAt);
  }

  @override
  Future<void> logout(String accessToken) =>
      _requestNoContent('POST', _uri(['auth', 'logout']), token: accessToken);

  @override
  Future<void> logoutAll(String accessToken) => _requestNoContent(
    'POST',
    _uri(['auth', 'logout-all']),
    token: accessToken,
  );

  @override
  Future<CloudUserProfile> getProfile(String accessToken) async {
    final json = await _requestJsonObject(
      'GET',
      _uri(['users', 'me']),
      token: accessToken,
    );
    return CloudUserProfile.fromJson(json);
  }

  @override
  Future<CloudUserProfile> updateProfile(
    String accessToken, {
    required String? nickname,
  }) async {
    final json = await _requestJsonObject(
      'PATCH',
      _uri(['users', 'me']),
      token: accessToken,
      body: {'nickname': nickname},
    );
    return CloudUserProfile.fromJson(json);
  }

  @override
  Future<void> changePassword(
    String accessToken, {
    required String currentPassword,
    required String newPassword,
  }) => _requestNoContent(
    'PUT',
    _uri(['users', 'me', 'password']),
    token: accessToken,
    body: {'currentPassword': currentPassword, 'newPassword': newPassword},
  );

  @override
  Future<List<CloudDevice>> listDevices(String accessToken) async {
    final raw = await _requestJson(
      'GET',
      _uri(['users', 'me', 'devices']),
      token: accessToken,
    );
    if (raw is! List) {
      throw const FormatException('设备列表响应格式无效');
    }
    final devices = <CloudDevice>[];
    for (final item in raw) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException('设备列表响应格式无效');
      }
      devices.add(CloudDevice.fromJson(item));
    }
    return devices;
  }

  @override
  Future<CloudDevice> updateDeviceSync(
    String accessToken,
    String deviceId, {
    required bool syncEnabled,
  }) async {
    final json = await _requestJsonObject(
      'PATCH',
      _uri(['users', 'me', 'devices', deviceId, 'sync']),
      token: accessToken,
      body: {'syncEnabled': syncEnabled},
      notFoundMessage: '未找到对应的设备记录',
    );
    return CloudDevice.fromJson(json);
  }

  @override
  Future<void> revokeDevice(String accessToken, String deviceId) =>
      _requestNoContent(
        'POST',
        _uri(['users', 'me', 'devices', deviceId, 'revoke']),
        token: accessToken,
        notFoundMessage: '未找到对应的设备记录',
      );

  // ---------------------------------------------------------------------------
  // 3. 统一分域同步与内容寻址附件（/api/v2/sync）
  // ---------------------------------------------------------------------------

  static const _binaryTimeout = AppRuntimeConfig.binaryTransferTimeout;
  static const _maxDomainSnapshotBytes = 32 * 1024 * 1024;
  static const _maxFileBytes = 20 * 1024 * 1024;

  @override
  Future<RemoteSyncHead> headDomains(String accessToken) async {
    final bytes = await _binaryRequest(
      'GET',
      _v2Uri(['sync', 'head']),
      token: accessToken,
      maxBytes: 256 * 1024,
    );
    if (bytes == null || bytes.isEmpty) {
      throw const FormatException('同步头视图响应为空');
    }
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('同步头视图格式无效');
    }
    return _parseSyncHead(decoded);
  }

  @override
  Future<Uint8List> downloadDomainSnapshot(
    String accessToken,
    SyncScopeCategory domain,
    int version,
  ) async {
    final bytes = await _binaryRequest(
      'GET',
      _v2Uri(['sync', 'domains', domain.name, 'snapshots', '$version']),
      token: accessToken,
      maxBytes: _maxDomainSnapshotBytes,
      timeout: _binaryTimeout,
    );
    if (bytes == null) throw const FormatException('分域快照响应为空');
    return bytes;
  }

  @override
  Future<DomainCommitResult?> commitDomains(
    String accessToken, {
    required String commitId,
    required String deviceId,
    required int schemaVersion,
    required String schemaFingerprint,
    Map<SyncScopeCategory, DomainCommitPayload> domains = const {},
    Map<SyncScopeCategory, int> pruneDomains = const {},
    bool cleanup = false,
  }) async {
    final payload = <String, Object?>{
      'commitId': commitId,
      'deviceId': deviceId,
      'schemaVersion': schemaVersion,
      'schemaFingerprint': schemaFingerprint,
      'cleanup': cleanup,
      if (domains.isNotEmpty)
        'domains': {
          for (final entry in domains.entries)
            entry.key.name: {
              'baseVersion': entry.value.baseVersion,
              'sha256': entry.value.sha256,
              'gzipBase64': base64Encode(entry.value.bytes),
            },
        },
      if (pruneDomains.isNotEmpty)
        'pruneDomains': {
          for (final entry in pruneDomains.entries) entry.key.name: entry.value,
        },
    };
    final response = await _binaryRequest(
      'PUT',
      _v2Uri(['sync', 'commit']),
      token: accessToken,
      headers: {'Content-Type': 'application/json; charset=utf-8'},
      body: utf8.encode(jsonEncode(payload)),
      conflictAsNull: true,
      maxBytes: 512 * 1024,
      timeout: _binaryTimeout,
    );
    if (response == null) return null;
    if (response.isEmpty) throw const FormatException('分域提交回执为空');
    final decoded = jsonDecode(utf8.decode(response));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('分域提交回执格式无效');
    }
    final rawCommitted = decoded['committed'];
    final rawHead = decoded['head'];
    if (rawCommitted is! Map<String, dynamic> ||
        rawHead is! Map<String, dynamic>) {
      throw const FormatException('分域提交回执字段无效');
    }
    return DomainCommitResult(
      committed: _parseDomainMap(rawCommitted),
      head: _parseSyncHead(rawHead),
    );
  }

  @override
  Future<bool> hasFile(String accessToken, String sha256) async {
    final bytes = await _binaryRequest(
      'HEAD',
      _v2Uri(['sync', 'files', sha256]),
      token: accessToken,
      notFoundAsNull: true,
      maxBytes: 1024,
    );
    return bytes != null;
  }

  @override
  Future<Uint8List> downloadFile(String accessToken, String sha256) async {
    final bytes = await _binaryRequest(
      'GET',
      _v2Uri(['sync', 'files', sha256]),
      token: accessToken,
      maxBytes: _maxFileBytes,
      timeout: _binaryTimeout,
    );
    if (bytes == null) throw const FormatException('附件响应为空');
    return bytes;
  }

  @override
  Future<void> uploadFile(
    String accessToken,
    String sha256,
    Uint8List bytes,
  ) async {
    await _binaryRequest(
      'PUT',
      _v2Uri(['sync', 'files', sha256]),
      token: accessToken,
      headers: {'Content-Type': 'application/octet-stream'},
      body: bytes,
      maxBytes: 256 * 1024,
      timeout: _binaryTimeout,
    );
  }

  RemoteSyncHead _parseSyncHead(Map<String, dynamic> json) {
    final rawDomains = json['domains'];
    final fileBytes = json['fileBytes'];
    final rawModel = json['modelConfig'];
    if (rawDomains is! Map<String, dynamic> ||
        fileBytes is! int ||
        fileBytes < 0) {
      throw const FormatException('同步头视图字段无效');
    }
    var modelConfig = RemoteModelConfigSummary.empty;
    if (rawModel != null) {
      if (rawModel is! Map<String, dynamic> ||
          rawModel['enabled'] is! bool ||
          rawModel['version'] is! int ||
          (rawModel['version'] as int) < 0) {
        throw const FormatException('模型配置摘要字段无效');
      }
      modelConfig = RemoteModelConfigSummary(
        enabled: rawModel['enabled'] as bool,
        version: rawModel['version'] as int,
      );
    }
    return RemoteSyncHead(
      domains: _parseDomainMap(rawDomains),
      fileBytes: fileBytes,
      modelConfig: modelConfig,
    );
  }

  Map<SyncScopeCategory, RemoteDomainHead> _parseDomainMap(
    Map<String, dynamic> raw,
  ) {
    final result = <SyncScopeCategory, RemoteDomainHead>{};
    for (final entry in raw.entries) {
      final domain = SyncScopeCategory.tryParse(entry.key);
      final value = entry.value;
      if (domain == null || value is! Map<String, dynamic>) {
        throw const FormatException('分域元数据格式无效');
      }
      result[domain] = _parseDomainHead(domain, value);
    }
    return result;
  }

  RemoteDomainHead _parseDomainHead(
    SyncScopeCategory domain,
    Map<String, dynamic> json,
  ) {
    final version = json['version'];
    final sha = json['sha256'];
    final size = json['size'];
    final schemaVersion = json['schemaVersion'];
    final schemaFingerprint = json['schemaFingerprint'];
    final deviceId = json['deviceId'];
    final createdAtRaw = json['createdAt'];
    final historyCount = json['historyCount'];
    final historyBytes = json['historyBytes'];
    final createdAt = createdAtRaw is String
        ? DateTime.tryParse(createdAtRaw)?.toUtc()
        : null;
    if (version is! int ||
        version < 1 ||
        sha is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha) ||
        size is! int ||
        size < 1 ||
        schemaVersion is! int ||
        schemaVersion < 1 ||
        schemaFingerprint is! String ||
        schemaFingerprint.isEmpty ||
        deviceId is! String ||
        deviceId.isEmpty ||
        createdAt == null ||
        (historyCount != null && (historyCount is! int || historyCount < 1)) ||
        (historyBytes != null && (historyBytes is! int || historyBytes < size))) {
      throw const FormatException('分域快照元数据字段无效');
    }
    return RemoteDomainHead(
      domain: domain,
      version: version,
      sha256: sha,
      size: size,
      schemaVersion: schemaVersion,
      schemaFingerprint: schemaFingerprint,
      deviceId: deviceId,
      createdAt: createdAt,
      historyCount: (historyCount as int?) ?? 1,
      historyBytes: (historyBytes as int?) ?? size,
    );
  }

  @override
  Future<ModelConfigRemoteState> getModelConfig(String accessToken) =>
      _modelConfigRequest('GET', ['sync', 'model-config'], accessToken);

  @override
  Future<ModelConfigRemoteState> setModelConfigEnabled(
    String accessToken,
    bool enabled,
  ) => _modelConfigRequest(
    'PATCH',
    ['sync', 'model-config', 'settings'],
    accessToken,
    body: {'enabled': enabled},
  );

  @override
  Future<ModelConfigRemoteState> putModelConfig(
    String accessToken,
    int baseVersion,
    Map<String, Object?> payload,
  ) => _modelConfigRequest(
    'PUT',
    ['sync', 'model-config'],
    accessToken,
    body: {'baseVersion': baseVersion, 'payload': payload},
  );

  Future<ModelConfigRemoteState> _modelConfigRequest(
    String method,
    List<String> path,
    String token, {
    Map<String, Object?>? body,
  }) async {
    try {
      final json = await _requestJsonObject(
        method,
        _v2Uri(path),
        token: token,
        body: body,
        maxBytes: 2 * 1024 * 1024,
      );
      final enabled = json['enabled'];
      final version = json['version'];
      final payload = json['payload'];
      if (enabled is! bool ||
          version is! int ||
          version < 0 ||
          (payload != null && payload is! Map<String, dynamic>) ||
          (!enabled && payload != null)) {
        throw const FormatException('模型配置响应格式无效');
      }
      return ModelConfigRemoteState(
        enabled: enabled,
        version: version,
        payload: payload == null
            ? null
            : Map<String, Object?>.from(payload as Map<String, dynamic>),
      );
    } on CloudApiException catch (error) {
      // 不能透传服务端错误正文，错误信息可能回显包含 API Key 的请求体。
      throw CloudApiException(
        switch (error.statusCode) {
          401 => '请先登录，或重新登录后再同步模型配置',
          403 => '当前设备无权同步模型配置，或云端已关闭模型配置同步',
          409 => '云端模型配置已变化，请重新获取后处理冲突',
          413 => '模型配置过大，无法同步',
          _ => '模型配置同步失败，请稍后重试',
        },
        statusCode: error.statusCode,
        code:
            const {
              'UNAUTHENTICATED',
              'SYNC_NOT_AUTHORIZED',
              'FORBIDDEN',
              'CONFLICT',
              'PAYLOAD_TOO_LARGE',
            }.contains(error.code)
            ? error.code
            : null,
      );
    } on FormatException {
      // jsonDecode 的异常可能附带原始响应，避免把凭据带入日志。
      throw const FormatException('模型配置响应格式无效');
    }
  }

  Future<Uint8List?> _binaryRequest(
    String method,
    Uri uri, {
    required String token,
    Map<String, String> headers = const {},
    List<int>? body,
    Set<int> expectedStatuses = const {200},
    bool emptyOn204 = false,
    bool conflictAsNull = false,
    bool notFoundAsNull = false,
    int maxBytes = 2 * 1024 * 1024,
    Duration timeout = _timeout,
  }) async {
    final client = _client();
    try {
      return await (() async {
        final request = http.Request(method, uri)..followRedirects = false;
        request.headers['Accept'] = 'application/json';
        request.headers['Authorization'] = 'Bearer $token';
        request.headers.addAll(headers);
        if (body != null) request.bodyBytes = body;
        final response = await client.send(request);
        if (response.statusCode == 204 && emptyOn204) return null;
        if (conflictAsNull && response.statusCode == 409) return null;
        if (notFoundAsNull && response.statusCode == 404) return null;
        if (!expectedStatuses.contains(response.statusCode)) {
          throw await _decodeApiError(response);
        }
        final builder = BytesBuilder(copy: false);
        await for (final chunk in response.stream) {
          if (builder.length + chunk.length > maxBytes) {
            throw const FormatException('服务响应过大');
          }
          builder.add(chunk);
        }
        return builder.takeBytes();
      })().timeout(timeout);
    } on TimeoutException {
      throw const CloudApiException('连接服务超时，请稍后重试');
    } on http.ClientException {
      throw const CloudApiException('无法连接服务，请检查网络或服务地址');
    } finally {
      client.close();
    }
  }

  // ---------------------------------------------------------------------------
  // 4. 统一底层 HTTP 发送与错误契约解析
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> _requestJsonObject(
    String method,
    Uri uri, {
    String? token,
    Map<String, Object?>? body,
    Set<int> expectedStatuses = const {200},
    int maxBytes = 2 * 1024 * 1024,
    bool wrapAsSyncException = false,
    String? unauthorizedMessage,
    String? forbiddenMessage,
    String? conflictMessage,
    String? notFoundMessage,
  }) async {
    final raw = await _requestJson(
      method,
      uri,
      token: token,
      body: body,
      expectedStatuses: expectedStatuses,
      maxBytes: maxBytes,
      wrapAsSyncException: wrapAsSyncException,
      unauthorizedMessage: unauthorizedMessage,
      forbiddenMessage: forbiddenMessage,
      conflictMessage: conflictMessage,
      notFoundMessage: notFoundMessage,
    );
    if (raw is! Map<String, dynamic>) {
      throw const FormatException('服务返回了非预期响应结构');
    }
    return raw;
  }

  Future<void> _requestNoContent(
    String method,
    Uri uri, {
    String? token,
    Map<String, Object?>? body,
    String? unauthorizedMessage,
    String? forbiddenMessage,
    String? notFoundMessage,
  }) async {
    await _requestJson(
      method,
      uri,
      token: token,
      body: body,
      expectedStatuses: const {204, 200},
      expectEmptyBody: true,
      unauthorizedMessage: unauthorizedMessage,
      forbiddenMessage: forbiddenMessage,
      notFoundMessage: notFoundMessage,
    );
  }

  Future<Object?> _requestJson(
    String method,
    Uri uri, {
    String? token,
    Map<String, Object?>? body,
    Set<int> expectedStatuses = const {200},
    int maxBytes = 2 * 1024 * 1024,
    bool allowConflictAsNull = false,
    bool expectEmptyBody = false,
    bool wrapAsSyncException = false,
    String? unauthorizedMessage,
    String? forbiddenMessage,
    String? conflictMessage,
    String? notFoundMessage,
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
        if (allowConflictAsNull && response.statusCode == 409) {
          return null;
        }
        if (!expectedStatuses.contains(response.statusCode)) {
          final error = await _decodeApiError(
            response,
            unauthorizedMessage: unauthorizedMessage,
            forbiddenMessage: forbiddenMessage,
            conflictMessage: conflictMessage,
            notFoundMessage: notFoundMessage,
          );
          if (wrapAsSyncException) {
            throw CloudServiceException(error.displayMessage);
          }
          throw error;
        }
        if (expectEmptyBody || response.statusCode == 204) {
          return null;
        }
        final bytes = await _readBytesCapped(response.stream, maxBytes);
        return jsonDecode(utf8.decode(bytes));
      })().timeout(_timeout);
    } on TimeoutException {
      if (wrapAsSyncException) {
        throw const CloudServiceException('连接服务超时，可以重试');
      }
      throw const CloudApiException('连接服务超时，请稍后重试');
    } on http.ClientException {
      if (wrapAsSyncException) {
        throw const CloudServiceException('无法连接服务，请检查网络或服务地址');
      }
      throw const CloudApiException('无法连接服务，请检查网络或服务地址');
    } finally {
      client.close();
    }
  }

  Future<CloudApiException> _decodeApiError(
    http.StreamedResponse response, {
    String? unauthorizedMessage,
    String? forbiddenMessage,
    String? conflictMessage,
    String? notFoundMessage,
  }) async {
    String? code;
    String? serverMessage;
    Map<String, String> fieldErrors = const {};
    try {
      final bytes = await _readBytesCapped(response.stream, _errorMaxBytes);
      if (bytes.isNotEmpty) {
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is Map<String, dynamic>) {
          code = decoded['code'] as String?;
          serverMessage = decoded['message'] as String?;
          final rawFields = decoded['fieldErrors'];
          if (rawFields is Map) {
            fieldErrors = {
              for (final entry in rawFields.entries)
                if (entry.key is String && entry.value is String)
                  entry.key as String: entry.value as String,
            };
          }
        }
      }
    } catch (_) {
      // 忽略非 JSON 错误体，退回状态码默认文案。
    }

    final status = response.statusCode;
    final message = switch (status) {
      401 => unauthorizedMessage ?? serverMessage ?? '登录状态无效或已过期，请重新登录',
      403 => forbiddenMessage ?? serverMessage ?? '无权执行此操作',
      404 => notFoundMessage ?? serverMessage ?? '请求的资源不存在',
      409 => conflictMessage ?? serverMessage ?? '请求与当前数据状态冲突',
      400 || 413 =>
        fieldErrors.isNotEmpty
            ? fieldErrors.values.first
            : (serverMessage ?? '请求参数无效，请核对后重试'),
      503 => '服务暂不可用，请稍后重试',
      _ => serverMessage ?? '服务返回异常，请稍后重试',
    };

    return CloudApiException(
      message,
      statusCode: status,
      code: code,
      fieldErrors: fieldErrors,
    );
  }

  Future<Uint8List> _readBytesCapped(
    http.ByteStream stream,
    int maxBytes,
  ) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      if (bytes.length + chunk.length > maxBytes) {
        throw const FormatException('服务响应过大');
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }
}

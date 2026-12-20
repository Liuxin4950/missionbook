import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import '../../application/cloud/cloud_account_models.dart';
import '../../application/cloud/cloud_account_ports.dart';

/// 基于 FlutterSecureStorage 的云端会话与稳定设备标识存储（按服务地址隔离，独立于备份数据库）。
class SecureCloudSessionStore implements CloudSessionStore {
  SecureCloudSessionStore({
    required Uri serverBaseUrl,
    FlutterSecureStorage? storage,
  }) : _storage =
           storage ??
           const FlutterSecureStorage(
             aOptions: AndroidOptions(encryptedSharedPreferences: true),
           ),
       _scope = sha256
           .convert(utf8.encode(serverBaseUrl.toString()))
           .toString()
           .substring(0, 16);

  static const _uuid = Uuid();
  static const _deviceIdKey = 'missionbook.cloud.device_id.v1';

  final FlutterSecureStorage _storage;
  final String _scope;

  String get _sessionKey => 'missionbook.cloud.session.v1.$_scope';

  @override
  Future<CloudAuthSession?> readSession() async {
    final raw = await _storage.read(key: _sessionKey);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        await clearSession();
        return null;
      }
      return CloudAuthSession.fromJson(decoded);
    } catch (_) {
      await clearSession();
      return null;
    }
  }

  @override
  Future<void> saveSession(CloudAuthSession session) =>
      _storage.write(key: _sessionKey, value: jsonEncode(session.toJson()));

  @override
  Future<void> clearSession() => _storage.delete(key: _sessionKey);

  @override
  Future<CloudDeviceIdentity> readOrCreateDeviceIdentity() async {
    var deviceId = (await _storage.read(key: _deviceIdKey))?.trim();
    if (deviceId == null || deviceId.isEmpty) {
      deviceId = _uuid.v4();
      await _storage.write(key: _deviceIdKey, value: deviceId);
    }
    return CloudDeviceIdentity(
      deviceId: deviceId,
      deviceName: _defaultDeviceName(),
      platform: _currentPlatform(),
    );
  }

  static String _currentPlatform() {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      TargetPlatform.windows => 'windows',
      TargetPlatform.macOS => 'macos',
      TargetPlatform.linux => 'linux',
      TargetPlatform.fuchsia => 'android',
    };
  }

  static String _defaultDeviceName() {
    if (kIsWeb) return 'MissionBook Web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'Android 设备',
      TargetPlatform.iOS => 'iOS 设备',
      TargetPlatform.windows => 'Windows 电脑',
      TargetPlatform.macOS => 'macOS 电脑',
      TargetPlatform.linux => 'Linux 设备',
      TargetPlatform.fuchsia => 'MissionBook 设备',
    };
  }
}

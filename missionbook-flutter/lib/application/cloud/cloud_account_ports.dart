import 'cloud_account_models.dart';

/// 云端账号、会话与设备管理远端接口契约（应用层端口，具体 HTTP 实现位于 data 层）。
abstract interface class CloudAuthRemote {
  Future<CloudUserProfile> register({
    required String email,
    required String password,
    String? nickname,
  });

  Future<CloudAuthSession> login({
    required String email,
    required String password,
    required CloudDeviceIdentity device,
  });

  Future<CloudAuthSession> refresh({
    required String refreshToken,
    required String deviceId,
  });

  Future<void> logout(String accessToken);

  Future<void> logoutAll(String accessToken);

  Future<CloudUserProfile> getProfile(String accessToken);

  Future<CloudUserProfile> updateProfile(
    String accessToken, {
    required String? nickname,
  });

  Future<void> changePassword(
    String accessToken, {
    required String currentPassword,
    required String newPassword,
  });

  Future<List<CloudDevice>> listDevices(String accessToken);

  Future<CloudDevice> updateDeviceSync(
    String accessToken,
    String deviceId, {
    required bool syncEnabled,
  });

  Future<void> revokeDevice(String accessToken, String deviceId);
}

/// 本地安全会话与设备标识持久化契约（独立于业务 SQLite，避免被备份文件误导出）。
abstract interface class CloudSessionStore {
  Future<CloudAuthSession?> readSession();

  Future<void> saveSession(CloudAuthSession session);

  Future<void> clearSession();

  Future<CloudDeviceIdentity> readOrCreateDeviceIdentity();
}

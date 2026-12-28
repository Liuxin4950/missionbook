import 'package:web/web.dart' as web;

import '../../application/settings/appearance_settings.dart';
import '../../application/settings/device_settings_ports.dart';
import '../../core/config/app_config.dart';

ThemeSettings createThemeSettings() => ThemeSettings(
  read: () async => web.window.localStorage.getItem(AppStorageKeys.webThemeKey),
  write: (value) async =>
      web.window.localStorage.setItem(AppStorageKeys.webThemeKey, value),
);

MotionSettings createMotionSettings() => MotionSettings(
  read: () async =>
      web.window.localStorage.getItem(AppStorageKeys.webMotionKey),
  write: (value) async =>
      web.window.localStorage.setItem(AppStorageKeys.webMotionKey, value),
);

UiScaleSettings createUiScaleSettings() => UiScaleSettings(
  read: () async =>
      web.window.localStorage.getItem(AppStorageKeys.webUiScaleKey),
  write: (value) async =>
      web.window.localStorage.setItem(AppStorageKeys.webUiScaleKey, value),
);

OnboardingStore createOnboardingStore() => _WebOnboardingStore();

class _WebOnboardingStore implements OnboardingStore {
  static const _key = AppStorageKeys.webOnboardingCompletedKey;
  static const _permissionPendingKey =
      AppStorageKeys.webOnboardingPermissionPendingKey;

  @override
  Future<bool> readCompleted() async =>
      web.window.localStorage.getItem(_key) == 'completed';

  @override
  Future<bool> readPermissionSetupPending() async =>
      web.window.localStorage.getItem(_permissionPendingKey) == 'pending';

  @override
  Future<void> markPermissionSetupPending() async {
    web.window.localStorage.setItem(_permissionPendingKey, 'pending');
  }

  @override
  Future<void> clearPermissionSetupPending() async {
    web.window.localStorage.removeItem(_permissionPendingKey);
  }

  @override
  Future<void> markCompleted() async {
    web.window.localStorage.setItem(_key, 'completed');
    try {
      await clearPermissionSetupPending();
    } catch (_) {
      // The completion marker is authoritative, so stale pending progress is ignored.
    }
  }
}

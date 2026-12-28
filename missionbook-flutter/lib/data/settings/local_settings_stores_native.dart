import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../application/settings/appearance_settings.dart';
import '../../application/settings/device_settings_ports.dart';
import '../../core/config/app_config.dart';

Future<File> _supportFile(String name) async =>
    File('${(await getApplicationSupportDirectory()).path}/$name');

Future<String?> _readTextFile(File file) async =>
    await file.exists() ? file.readAsString() : null;

Future<void> _writeTextFile(File file, String value) async {
  await file.parent.create(recursive: true);
  final temporary = File('${file.path}.tmp');
  await temporary.writeAsString(value, flush: true);
  await temporary.rename(file.path);
}

ThemeSettings createThemeSettings({File? preferencesFile}) {
  Future<File> file() async =>
      preferencesFile ?? await _supportFile(AppStorageKeys.themeFile);
  return ThemeSettings(
    read: () async => _readTextFile(await file()),
    write: (value) async => _writeTextFile(await file(), value),
  );
}

MotionSettings createMotionSettings({File? preferencesFile}) {
  Future<File> file() async =>
      preferencesFile ?? await _supportFile(AppStorageKeys.motionFile);
  return MotionSettings(
    read: () async => _readTextFile(await file()),
    write: (value) async => _writeTextFile(await file(), value),
  );
}

UiScaleSettings createUiScaleSettings({File? preferencesFile}) {
  Future<File> file() async =>
      preferencesFile ?? await _supportFile(AppStorageKeys.uiScaleFile);
  return UiScaleSettings(
    read: () async => _readTextFile(await file()),
    write: (value) async => _writeTextFile(await file(), value),
  );
}

OnboardingStore createOnboardingStore() => _NativeOnboardingStore();

class _NativeOnboardingStore implements OnboardingStore {
  @override
  Future<bool> readCompleted() async {
    final text = await _readTextFile(
      await _supportFile(AppStorageKeys.onboardingCompletedFile),
    );
    return text?.trim() == 'completed';
  }

  @override
  Future<bool> readPermissionSetupPending() async {
    final text = await _readTextFile(
      await _supportFile(AppStorageKeys.onboardingPermissionPendingFile),
    );
    return text?.trim() == 'pending';
  }

  @override
  Future<void> markPermissionSetupPending() async {
    await _writeTextFile(
      await _supportFile(AppStorageKeys.onboardingPermissionPendingFile),
      'pending\n',
    );
  }

  @override
  Future<void> clearPermissionSetupPending() async {
    final file = await _supportFile(
      AppStorageKeys.onboardingPermissionPendingFile,
    );
    if (await file.exists()) await file.delete();
  }

  @override
  Future<void> markCompleted() async {
    await _writeTextFile(
      await _supportFile(AppStorageKeys.onboardingCompletedFile),
      'completed\n',
    );
    try {
      await clearPermissionSetupPending();
    } catch (_) {
      // The completion marker is authoritative, so stale pending progress is ignored.
    }
  }
}

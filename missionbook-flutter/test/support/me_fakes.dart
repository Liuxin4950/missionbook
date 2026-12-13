import 'dart:typed_data';

import 'package:mission_book/application/backup/backup_models.dart';
import 'package:mission_book/application/backup/backup_service.dart';
import 'package:mission_book/application/settings/device_settings_ports.dart';

class TestBackup implements BackupExporter {
  @override
  Future<Uint8List> create({
    Set<BackupResource> resources = defaultBackupResources,
  }) async => Uint8List(0);

  @override
  Future<Uint8List> createScoped(BackupScope scope) async => Uint8List(0);

  @override
  Future<String?> exportToDevice(
    BackupScope scope,
    AppDevice device,
    String fileName,
  ) async => null;
}

class TestAppDevice implements AppDevice {
  LocalProfile profile = const LocalProfile();
  @override
  Future<LocalProfile> readProfile() async => profile;
  @override
  Future<void> saveProfile(LocalProfile value) async {
    profile = value.cleaned();
  }

  @override
  Future<DeviceCapabilities> capabilities() async => const DeviceCapabilities(
    version: '0.2.2 (4)',
    notifications: false,
    exactAlarms: true,
    platform: DevicePlatform.android,
  );
  @override
  Future<void> openSettings({required bool exactAlarms}) async {}
  @override
  Future<String?> saveBackup(Uint8List bytes, String fileName) async => null;
  @override
  Future<String?> saveBackupFile(Object file, String fileName) async => null;
}
import '../settings/device_settings_ports.dart';

class AvailableRelease {
  const AvailableRelease({
    required this.version,
    required this.buildNumber,
    required this.downloadUrl,
    required this.notes,
    required this.sha256,
  });

  final String version;
  final int buildNumber;
  final Uri downloadUrl;
  final String? notes;
  final String? sha256;
}

typedef ReleaseCheckResult = ({AvailableRelease? update, bool published});

abstract interface class ReleaseChecker {
  Future<ReleaseCheckResult> check(DeviceCapabilities device);
}

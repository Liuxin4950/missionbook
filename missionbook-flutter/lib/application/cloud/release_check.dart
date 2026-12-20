import '../settings/device_settings_ports.dart';

class AvailableRelease {
  const AvailableRelease({
    required this.version,
    required this.buildNumber,
    required this.downloadUrl,
    required this.notes,
    required this.sha256,
    this.publishedAt,
    this.mandatory = false,
  });

  final String version;
  final int buildNumber;
  final Uri downloadUrl;
  final String? notes;
  final String? sha256;
  final DateTime? publishedAt;
  final bool mandatory;

  bool get isArchive => downloadUrl.path.toLowerCase().endsWith('.zip');
  bool get isInstaller => downloadUrl.path.toLowerCase().endsWith('.exe');
}

typedef ReleaseCheckResult = ({AvailableRelease? update, bool published});

abstract interface class ReleaseChecker {
  Future<ReleaseCheckResult> check(DeviceCapabilities device);
}

abstract interface class ReleaseSource implements ReleaseChecker {
  Future<List<AvailableRelease>> history(DeviceCapabilities device);
}

typedef TransferProgress = void Function(int received, int? total);

abstract interface class ReleaseStore {
  Future<bool> ignored(AvailableRelease release);
  Future<void> ignore(AvailableRelease release);
  Future<void> download(AvailableRelease release, TransferProgress progress);
  void cancel();
  Future<void> install(AvailableRelease release);
}

class UpdateFailure implements Exception {
  const UpdateFailure(this.message, {this.retryDownload = false});
  final bool retryDownload;
  final String message;
}

/// The startup check and the settings page share one request and one dialog.
class ReleaseManager implements ReleaseSource {
  ReleaseManager(this.source, this.store);
  final ReleaseSource source;
  final ReleaseStore? store;
  Future<ReleaseCheckResult>? _pending;
  bool _checked = false;
  bool _presenting = false;
  bool _installing = false;
  bool get installing => _installing;

  Future<void> install(AvailableRelease release) async {
    if (_installing) return;
    _installing = true;
    try {
      await store!.install(release);
    } finally {
      _installing = false;
    }
  }

  @override
  Future<ReleaseCheckResult> check(DeviceCapabilities device) =>
      _pending ??= source.check(device).whenComplete(() => _pending = null);

  @override
  Future<List<AvailableRelease>> history(DeviceCapabilities device) =>
      source.history(device);

  Future<AvailableRelease?> startup(AppDevice device) async {
    if (_checked || store == null) return null;
    _checked = true;
    try {
      final update = (await check(await device.capabilities())).update;
      if (update == null || update.mandatory) return update;
      return await store!.ignored(update) ? null : update;
    } catch (_) {
      // Offline startup stays usable. Manual checks surface failures.
      return null;
    }
  }

  Future<void> present(Future<void> Function() show) async {
    if (_presenting) return;
    _presenting = true;
    try {
      await show();
    } finally {
      _presenting = false;
    }
  }
}

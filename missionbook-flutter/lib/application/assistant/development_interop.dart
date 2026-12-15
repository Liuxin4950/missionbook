import 'dart:async';
import 'development_runtime.dart';
import 'missionbook_bridge.dart';

/// One opt-in lease per managed DSH process. Switching views or sessions
/// doesn't start another server. Disabling revokes the endpoint immediately.
class DevelopmentInterop {
  DevelopmentInterop(this.runtime, this.bridge, {required this.onChanged});
  final LocalDevelopmentRuntime runtime;
  final MissionBookBridge? bridge;
  final void Function() onChanged;
  bool _enabled = false;
  bool get enabled => _enabled;
  bool fullAccess = false;
  int _generation = 0;
  Timer? _hostCheck;
  bool _disposed = false;

  Future<void> setEnabled(bool value) async {
    if (_disposed || bridge == null || (_enabled == value && value)) return;
    _enabled = value;
    if (!value) {
      fullAccess = false;
      _cancel();
      await bridge!.close();
    }
    if (!_disposed) onChanged();
  }

  Future<String> start(DevelopmentBackend backend) async {
    final link = bridge;
    if (!_enabled || link == null) return runtime.start(backend: backend);
    final generation = _generation;
    bool current() => !_disposed && generation == _generation;
    void revoke() {
      if (current()) unawaited(setEnabled(false));
    }

    try {
      final overlay = await link.open(fullAccess: fullAccess);
      final guides = {
        for (final s in link.skills.skills)
          s.name: await link.skills.read(s.name),
      };
      if (!current()) throw StateError('启动已取消');
      runtime.missionBookLaunch = (overlay: overlay, guides: guides);
      final url = await runtime.start(backend: backend);
      if (current()) {
        if (runtime.hostKind != DevelopmentRuntimeHostKind.androidLinux) {
          runtime.onHostExit = revoke;
        } else {
          _hostCheck?.cancel();
          _hostCheck = Timer.periodic(const Duration(seconds: 15), (
            timer,
          ) async {
            try {
              if (!await runtime.isHostRunning(backend) && timer.isActive) {
                revoke();
              }
            } catch (_) {
              if (timer.isActive) revoke();
            }
          });
        }
      }
      return url;
    } catch (_) {
      if (current()) await setEnabled(false);
      rethrow;
    } finally {
      if (current()) runtime.missionBookLaunch = null;
    }
  }

  void _cancel() {
    _generation++;
    _hostCheck?.cancel();
    runtime.onHostExit = null;
    runtime.missionBookLaunch = null;
  }

  void dispose() {
    _disposed = true;
    _cancel();
    bridge?.dispose();
  }
}

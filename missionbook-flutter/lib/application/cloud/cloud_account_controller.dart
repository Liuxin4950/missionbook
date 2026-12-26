import 'dart:async';

import 'package:flutter/foundation.dart';

import 'cloud_account_models.dart';
import 'cloud_account_ports.dart';

/// 持有当前工作区云端账号会话、自动单飞刷新与设备同步授权状态的唯一权威控制器。
class CloudAccountController extends ChangeNotifier {
  CloudAccountController({
    required CloudAuthRemote remote,
    required CloudSessionStore store,
    DateTime Function()? clock,
  }) : _remote = remote,
       _store = store,
       _clock = clock ?? (() => DateTime.now().toUtc());

  final CloudAuthRemote _remote;
  final CloudSessionStore _store;
  final DateTime Function() _clock;

  CloudAuthSession? _session;
  List<CloudDevice> _devices = const [];
  bool _initialized = false;
  bool _busy = false;
  bool _disposed = false;
  String? _error;
  Future<void>? _initFuture;
  Future<CloudAuthSession>? _refreshFuture;
  int _sessionEpoch = 0;
  Completer<void>? _stableSession;

  bool get initialized => _initialized;
  bool get busy => _busy;
  CloudAuthSession? get session => _session;
  bool get isSignedIn => _session != null;
  CloudUserProfile? get currentUser => _session?.user;
  CloudDevice? get currentDevice => _session?.device;
  bool get syncEnabledForCurrentDevice => _session?.device.syncEnabled ?? false;
  List<CloudDevice> get devices => List.unmodifiable(_devices);
  String? get error => _error;

  /// 从安全存储恢复既有会话；不发起阻塞网络请求，保证离线启动体验。
  Future<void> initialize() => _initFuture ??= _loadInitialSession();

  Future<void> _loadInitialSession() async {
    try {
      final restored = await _store.readSession();
      if (_disposed) return;
      _session = restored;
      if (restored != null) _sessionEpoch++;
      if (restored != null) {
        _devices = [restored.device];
      }
      _error = null;
    } catch (_) {
      if (_disposed) return;
      _session = null;
      _devices = const [];
      _error = '本地登录状态读取失败，请重新登录';
    } finally {
      _initialized = true;
      _notify();
    }
  }

  /// 携带有效 Access Token 执行受保护远端调用：
  /// - 临近过期（60s 内）主动单飞刷新；
  /// - 若远端仍返回 401，单飞刷新后自动重试一次；
  /// - 刷新令牌失效或账号被禁用时清空本地会话并给出明确提示。
  Future<T> withValidAccessToken<T>(
    Future<T> Function(String accessToken) action,
  ) async {
    await initialize();
    var current = _session;
    if (current == null) {
      throw const CloudApiException(
        '请先登录 MissionBook 账号',
        statusCode: 401,
        code: 'UNAUTHENTICATED',
      );
    }

    final epoch = _sessionEpoch;
    void requireSameSession() {
      if (_sessionEpoch != epoch) {
        throw const CloudApiException(
          '登录状态已变化，请重新操作',
          statusCode: 401,
          code: 'UNAUTHENTICATED',
        );
      }
    }

    if (current.isAccessTokenExpiringSoon(_clock())) {
      current = await _refreshSessionSingleFlight();
    }

    try {
      requireSameSession();
      final result = await action(current.accessToken);
      requireSameSession();
      return result;
    } on CloudApiException catch (error) {
      if (!error.isUnauthenticated) rethrow;
      requireSameSession();
      final refreshed = await _refreshSessionSingleFlight();
      requireSameSession();
      final result = await action(refreshed.accessToken);
      requireSameSession();
      return result;
    }
  }

  /// 同步应用期间禁止切换会话，令牌刷新等到本机写入结束后再更新会话。
  Future<T> withStableSession<T>(
    String accountId,
    Future<T> Function() action,
  ) async {
    if (_busy || _stableSession != null || _session?.user.id != accountId) {
      throw const CloudApiException('账号状态正在变化，请稍后重试');
    }
    final guard = Completer<void>();
    _stableSession = guard;
    try {
      return await action();
    } finally {
      _stableSession = null;
      guard.complete();
    }
  }

  Future<CloudAuthSession> _refreshSessionSingleFlight() {
    final existing = _refreshFuture;
    if (existing != null) return existing;
    late final Future<CloudAuthSession> future;
    future = _performRefresh().whenComplete(() {
      if (identical(_refreshFuture, future)) {
        _refreshFuture = null;
      }
    });
    _refreshFuture = future;
    return future;
  }

  Future<CloudAuthSession> _performRefresh() async {
    final current = _session;
    if (current == null) {
      throw const CloudApiException(
        '请先登录 MissionBook 账号',
        statusCode: 401,
        code: 'UNAUTHENTICATED',
      );
    }
    final CloudAuthSession refreshed;
    try {
      refreshed = await _remote.refresh(
        refreshToken: current.refreshToken,
        deviceId: current.device.deviceId,
      );
    } on CloudApiException catch (error) {
      if (error.isUnauthenticated || error.isForbidden) {
        // 仅当会话仍是发起刷新时的那个会话才清理，避免旧刷新失败误删刚登录的新账号。
        if (identical(_session, current)) {
          await _clearLocalSession(expected: current);
        }
        throw CloudApiException(
          error.isForbidden ? '当前账号已被停用，请联系管理员' : '登录状态已失效，请重新登录',
          statusCode: error.statusCode,
          code: error.code,
        );
      }
      rethrow;
    }
    if (!identical(_session, current)) {
      // 刷新在途期间用户已登出或切换账号，旧刷新结果必须丢弃，不能覆盖当前会话。
      throw const CloudApiException(
        '登录状态已变化，请重新登录',
        statusCode: 401,
        code: 'UNAUTHENTICATED',
      );
    }
    await _persistSession(refreshed, expected: current);
    return refreshed;
  }

  Future<void> register({
    required String email,
    required String password,
    String? nickname,
    bool autoLogin = true,
  }) => _runBusy(() async {
    await initialize();
    await _remote.register(
      email: email,
      password: password,
      nickname: nickname,
    );
    if (autoLogin) {
      final identity = await _store.readOrCreateDeviceIdentity();
      final created = await _remote.login(
        email: email,
        password: password,
        device: identity,
      );
      _refreshFuture = null;
      await _persistSession(created, newSession: true);
      _devices = [created.device];
      _notify();
    }
  });

  Future<void> login({required String email, required String password}) =>
      _runBusy(() async {
        await initialize();
        final identity = await _store.readOrCreateDeviceIdentity();
        final created = await _remote.login(
          email: email,
          password: password,
          device: identity,
        );
        _refreshFuture = null;
        await _persistSession(created, newSession: true);
        _devices = [created.device];
        _notify();
        try {
          final allDevices = await _remote.listDevices(created.accessToken);
          if (!_disposed && _session?.user.id == created.user.id) {
            _devices = allDevices;
            _notify();
          }
        } catch (_) {
          // 设备列表刷新失败不影响登录成功。
        }
      });

  Future<void> refreshAccountState() => _runBusy(() async {
    final (profile, deviceList) = await withValidAccessToken((token) async {
      final results = await Future.wait<Object>([
        _remote.getProfile(token),
        _remote.listDevices(token),
      ]);
      return (results[0] as CloudUserProfile, results[1] as List<CloudDevice>);
    });
    if (_disposed) return;
    _devices = deviceList;
    await _updateSession((current) {
      CloudDevice updatedCurrentDevice = current.device;
      for (final item in deviceList) {
        if (item.deviceId == current.device.deviceId) {
          updatedCurrentDevice = item;
          break;
        }
      }
      return current.copyWith(user: profile, device: updatedCurrentDevice);
    });
    _notify();
  });

  Future<void> updateNickname(String? nickname) => _runBusy(() async {
    final updated = await withValidAccessToken(
      (token) => _remote.updateProfile(token, nickname: nickname),
    );
    if (_disposed) return;
    await _updateSession((current) => current.copyWith(user: updated));
    _notify();
  });

  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) => _runBusy(() async {
    await withValidAccessToken(
      (token) => _remote.changePassword(
        token,
        currentPassword: currentPassword,
        newPassword: newPassword,
      ),
    );
    if (_disposed) return;
    // 改密会吊销其他设备会话，顺手刷新设备在线状态。
    try {
      final deviceList = await withValidAccessToken(_remote.listDevices);
      if (!_disposed) {
        _devices = deviceList;
      }
    } catch (_) {
      // 忽略次要刷新异常。
    }
    _notify();
  });

  Future<CloudDevice> setDeviceSyncEnabled(String deviceId, bool enabled) =>
      _runBusy(() async {
        final updated = await withValidAccessToken(
          (token) =>
              _remote.updateDeviceSync(token, deviceId, syncEnabled: enabled),
        );
        if (_disposed) return updated;
        _devices = [
          for (final device in _devices)
            if (device.deviceId == updated.deviceId) updated else device,
        ];
        if (!_devices.any((d) => d.deviceId == updated.deviceId)) {
          _devices = [..._devices, updated];
        }
        await _updateSession(
          (current) => current.device.deviceId == updated.deviceId
              ? current.copyWith(device: updated)
              : null,
        );
        _notify();
        return updated;
      });

  Future<void> revokeDevice(String deviceId) => _runBusy(() async {
    await withValidAccessToken(
      (token) => _remote.revokeDevice(token, deviceId),
    );
    if (_disposed) return;
    if (_session?.device.deviceId == deviceId) {
      await _clearLocalSession();
      return;
    }
    _devices = [
      for (final device in _devices)
        if (device.deviceId == deviceId)
          device.copyWith(hasActiveSession: false)
        else
          device,
    ];
    _notify();
  });

  Future<void> logoutCurrentDevice() => _runBusy(() async {
    final current = _session;
    if (current != null) {
      try {
        await withValidAccessToken(_remote.logout);
      } catch (_) {
        // 即使网络异常或令牌已过期，仍应清理本地登录状态。
      }
    }
    await _clearLocalSession();
  });

  Future<void> logoutAllDevices() => _runBusy(() async {
    final current = _session;
    if (current != null) {
      try {
        await withValidAccessToken(_remote.logoutAll);
      } catch (_) {
        // 即使网络异常或令牌已过期，仍应清理本地登录状态。
      }
    }
    await _clearLocalSession();
  });

  Future<T> _runBusy<T>(Future<T> Function() action) async {
    if (_busy || _stableSession != null) {
      throw const CloudApiException('正在处理上一项账号操作，请稍候');
    }
    _busy = true;
    _error = null;
    _notify();
    try {
      return await action();
    } on CloudApiException catch (error) {
      _error = error.displayMessage;
      _notify();
      rethrow;
    } catch (_) {
      _error = '账号操作暂时失败，请稍后重试';
      _notify();
      throw const CloudApiException('账号操作暂时失败，请稍后重试');
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<void> _persistSession(
    CloudAuthSession next, {
    CloudAuthSession? expected,
    bool newSession = false,
  }) async {
    while (_stableSession != null) {
      await _stableSession!.future;
    }
    if (expected != null && !identical(_session, expected)) {
      throw const CloudApiException(
        '登录状态已变化，请重新登录',
        statusCode: 401,
        code: 'UNAUTHENTICATED',
      );
    }
    if (newSession || _session?.user.id != next.user.id) _sessionEpoch++;
    _session = next;
    await _store.saveSession(next);
  }

  /// 在最新会话上应用一次同步变换（保留可能已刷新的双 Token）；[update] 返回 null 表示跳过保存。
  Future<void> _updateSession(
    CloudAuthSession? Function(CloudAuthSession current) update,
  ) async {
    final current = _session;
    if (current == null) return;
    final next = update(current);
    if (next == null) return;
    await _persistSession(next);
  }

  Future<void> _clearLocalSession({CloudAuthSession? expected}) async {
    while (_stableSession != null) {
      await _stableSession!.future;
    }
    if (expected != null && !identical(_session, expected)) return;
    _sessionEpoch++;
    _session = null;
    _devices = const [];
    _error = null;
    _refreshFuture = null;
    await _store.clearSession();
    _notify();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

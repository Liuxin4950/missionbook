import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'model_config_sync_ports.dart';

typedef ModelConfigAuthorizedRunner =
    Future<T> Function<T>(Future<T> Function(String accessToken) action);
typedef ModelConfigApplyGuard =
    Future<T> Function<T>(String accountId, Future<T> Function() action);

/// 模型配置和凭据只存在安全存储、内存和此独立远端资源中。
abstract interface class ModelConfigLocalStore {
  Future<Map<String, Object?>> capture();
  Future<void> apply(Map<String, Object?> payload, String expectedDigest);
  Future<String?> readBaseline(String binding);
  Future<void> writeBaseline(String binding, String? digest);
  bool isFresh(Map<String, Object?> payload);
}

Object? _canonical(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return {for (final key in keys) key: _canonical(value[key])};
  }
  if (value is List) return value.map(_canonical).toList();
  return value;
}

String modelConfigDigest(Map<String, Object?> payload) =>
    sha256.convert(utf8.encode(jsonEncode(_canonical(payload)))).toString();

/// 模型目录作为整体比较，双方同时改变时必须由用户选择；从不展示密钥。
class ModelConfigSyncService extends ChangeNotifier {
  ModelConfigSyncService({
    required this.remote,
    required this.local,
    required this.authorized,
    required this.server,
    required this.accountId,
    this.applyGuard,
    this.onApplied,
  });

  final ModelConfigRemote remote;
  final ModelConfigLocalStore local;
  final ModelConfigAuthorizedRunner authorized;
  final String server;
  final String? Function() accountId;
  final ModelConfigApplyGuard? applyGuard;
  final void Function()? onApplied;
  bool enabled = false;
  bool busy = false;
  bool loaded = false;
  bool conflict = false;
  String? error;
  int? _conflictVersion;
  String? _conflictLocalDigest;
  String? _loadedAccount;
  bool _disposed = false;
  bool _needsReload = false;
  bool _closed = false;
  Future<void>? _active;

  bool loadedFor(String? id) => loaded && id != null && _loadedAccount == id;

  String _account() {
    final id = accountId();
    if (id == null || id.isEmpty) throw StateError('请先登录并授权本机同步');
    return id;
  }

  String _binding(String id) =>
      sha256.convert(utf8.encode('$server\n$id')).toString();

  void _checkAccount(String id) {
    if (accountId() != id) throw StateError('账号已变化，请重新同步');
  }

  Future<T> _call<T>(String id, Future<T> Function(String token) action) =>
      authorized((token) {
        // token 获取和刷新都可能等待；只使用当前仍绑定的账号。
        _checkAccount(id);
        return action(token);
      });

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _perform(Future<void> Function(String id) action) {
    if (_closed || _active != null) return Future.value();
    final active = _execute(action);
    _active = active;
    return active.whenComplete(() {
      _active = null;
      if (_needsReload && !_closed) {
        _needsReload = false;
        // 先结束在途操作，再重建工作区，避免关闭工作区时互相等待。
        Future<void>.microtask(() {
          if (!_closed) onApplied?.call();
        });
      }
    });
  }

  Future<void> _execute(Future<void> Function(String id) action) async {
    busy = true;
    error = null;
    _notify();
    try {
      await action(_account());
    } catch (_) {
      // 异常可能携带服务端响应或本机凭据，界面和日志只显示固定文案。
      error = '模型配置同步未完成，请检查账号授权和网络后重试';
    } finally {
      busy = false;
      _notify();
    }
  }

  Future<void> refresh() async {
    await _active;
    if (_closed) return;
    await _perform((id) async {
      final state = await _call(id, remote.getModelConfig);
      _checkAccount(id);
      if (_loadedAccount != id) conflict = false;
      _loadedAccount = id;
      loaded = true;
      enabled = state.enabled;
    });
  }

  Future<void> setEnabled(bool value) => _perform((id) async {
    final state = await _call(
      id,
      (token) => remote.setModelConfigEnabled(token, value),
    );
    _checkAccount(id);
    enabled = state.enabled;
    loaded = true;
    _loadedAccount = id;
    conflict = false;
    await local.writeBaseline(_binding(id), null);
    if (enabled) await _sync(id, state);
  });

  Future<void> sync() => _perform((id) async {
    final state = await _call(id, remote.getModelConfig);
    _checkAccount(id);
    enabled = state.enabled;
    loaded = true;
    _loadedAccount = id;
    if (enabled) await _sync(id, state);
  });

  Future<void> _sync(String id, ModelConfigRemoteState state) async {
    final current = await local.capture();
    final localDigest = modelConfigDigest(current);
    final base = await local.readBaseline(_binding(id));
    final remotePayload = state.payload;
    final remoteDigest = remotePayload == null
        ? null
        : modelConfigDigest(remotePayload);
    _checkAccount(id);
    if (remoteDigest == localDigest) {
      await local.writeBaseline(_binding(id), localDigest);
      conflict = false;
    } else if (remotePayload == null && base == null ||
        remoteDigest == base && base != null) {
      final saved = await _call(
        id,
        (token) => remote.putModelConfig(token, state.version, current),
      );
      _checkAccount(id);
      if (!saved.enabled) throw StateError('云端已关闭模型同步');
      await local.writeBaseline(_binding(id), localDigest);
      conflict = false;
    } else if (remotePayload != null &&
        (localDigest == base || base == null && local.isFresh(current))) {
      await _apply(id, remotePayload, localDigest);
      _checkAccount(id);
      await local.writeBaseline(_binding(id), remoteDigest);
      conflict = false;
    } else {
      conflict = true;
      _conflictVersion = state.version;
      _conflictLocalDigest = localDigest;
    }
  }

  Future<void> resolve(bool useRemote) => _perform((id) async {
    final state = await _call(id, remote.getModelConfig);
    _checkAccount(id);
    final current = await local.capture();
    final digest = modelConfigDigest(current);
    if (!state.enabled ||
        state.version != _conflictVersion ||
        digest != _conflictLocalDigest) {
      enabled = state.enabled;
      if (state.enabled) await _sync(id, state);
      return;
    }
    if (useRemote) {
      final payload = state.payload;
      if (payload == null) throw StateError('云端模型配置已删除');
      await _apply(id, payload, digest);
      _checkAccount(id);
      await local.writeBaseline(_binding(id), modelConfigDigest(payload));
    } else {
      await _call(
        id,
        (token) => remote.putModelConfig(token, state.version, current),
      );
      _checkAccount(id);
      await local.writeBaseline(_binding(id), digest);
    }
    conflict = false;
  });

  Future<void> _apply(
    String id,
    Map<String, Object?> payload,
    String digest,
  ) async {
    final guard = applyGuard;
    if (guard == null) {
      _checkAccount(id);
      await local.apply(payload, digest);
      _needsReload = true;
      return;
    }
    var attempted = false;
    try {
      await guard(id, () async {
        attempted = true;
        _checkAccount(id);
        await local.apply(payload, digest);
      });
    } finally {
      // 后台服务已停止时，无论写入是否成功均重建工作区。
      if (attempted) _needsReload = true;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _closed = true;
    super.dispose();
  }

  Future<void> close() async {
    if (_disposed) return;
    _closed = true;
    await _active;
    if (!_disposed) dispose();
  }
}

import 'dart:async';

/// 云端同步设置键：指定当前账号唯一负责主动跟进的主设备编号。
const proactivePrimaryDeviceSettingKey = 'proactive.primaryDeviceId';

/// 当前设备在主动跟进与自主改期中的执行权状态。
enum ProactiveDeviceAuthority {
  /// 确认由本机负责主动跟进（单机离线模式，或云同步已确认本机为主设备且无目标冲突）。
  primaryConfirmed,

  /// 云同步已启用，但当前离线、同步状态未确认或存在未决冲突：仅允许保留本地草案，禁止主动外发和自动改期。
  primaryUnconfirmed,

  /// 云同步已启用，且明确指定了其他设备作为主设备：本机照常对话与记录，不执行后台主动跟进与自动改期。
  secondaryDevice,
}

/// 主设备归属持久化端口；具体实现落在 data 层（读写同步域 `app_settings`）。
abstract interface class ProactiveDeviceOwnershipStore {
  Future<String?> readPrimaryDeviceId();
  Future<void> writePrimaryDeviceId(String deviceId, {required int now});
}

/// 单设备主动跟进归属服务：首版每个账号只允许一台设备执行主动外发与自动改期。
class ProactiveDeviceOwnershipService {
  ProactiveDeviceOwnershipService({
    required ProactiveDeviceOwnershipStore store,
    required String Function() currentDeviceId,
    required bool Function() isSyncEnabled,
    required bool Function() isSyncConfirmed,
    this.confirmPrimary,
    DateTime Function()? clock,
  }) : _store = store,
       _currentDeviceId = currentDeviceId,
       _isSyncEnabled = isSyncEnabled,
       _isSyncConfirmed = isSyncConfirmed,
       _clock = clock ?? DateTime.now;

  final ProactiveDeviceOwnershipStore _store;
  final String Function() _currentDeviceId;
  final bool Function() _isSyncEnabled;
  final bool Function() _isSyncConfirmed;
  final Future<bool> Function(String deviceId)? confirmPrimary;
  final DateTime Function() _clock;

  final _changes = StreamController<void>.broadcast();
  bool _closed = false;

  Stream<void> get changes => _changes.stream;

  String get currentDeviceId => _currentDeviceId().trim();
  bool get isSyncEnabled => _isSyncEnabled();
  bool get isSyncConfirmed => _isSyncConfirmed();

  Future<String?> readPrimaryDeviceId() => _store.readPrimaryDeviceId();

  /// 将本机设为唯一主动跟进主设备；同步后旧设备自动失去执行权。
  Future<void> claimPrimaryDevice() async {
    final id = currentDeviceId;
    if (id.isEmpty) {
      throw StateError('当前设备标识未就绪，无法指定主动跟进主设备');
    }
    await _store.writePrimaryDeviceId(
      id,
      now: _clock().toUtc().millisecondsSinceEpoch,
    );
    if (!_closed) _changes.add(null);
  }

  /// 外部同步状态变化（如同步完成、切换账号或同步范围变化）后通知监听方重新评估主设备归属。
  void notifyChanged() {
    if (!_closed && !_changes.isClosed) _changes.add(null);
  }

  /// 扫描队列时只检查本地归属，避免每次唤醒都发起网络请求。
  Future<bool> isSecondaryDevice() async {
    if (!_isSyncEnabled()) return false;
    final id = await readPrimaryDeviceId();
    return id != null && id.isNotEmpty && id != currentDeviceId;
  }

  /// 评估当前设备是否拥有主动跟进/外发/自动改期权限。
  Future<ProactiveDeviceAuthority> evaluateAuthority() async {
    if (!_isSyncEnabled()) {
      return ProactiveDeviceAuthority.primaryConfirmed;
    }
    final localId = currentDeviceId;
    final primaryId = (await _store.readPrimaryDeviceId())?.trim();
    if (primaryId != null && primaryId.isNotEmpty && primaryId != localId) {
      return ProactiveDeviceAuthority.secondaryDevice;
    }
    if (!_isSyncConfirmed()) {
      return ProactiveDeviceAuthority.primaryUnconfirmed;
    }
    // 开启同步但尚未显式指定主设备时，首次确认状态下也保守按本地草案处理，直到明确指定或本机认领。
    if (primaryId == null ||
        primaryId.isEmpty ||
        (confirmPrimary != null && !await confirmPrimary!(localId)) ||
        _closed ||
        !_isSyncConfirmed() ||
        currentDeviceId != localId ||
        await readPrimaryDeviceId() != localId) {
      return ProactiveDeviceAuthority.primaryUnconfirmed;
    }
    return ProactiveDeviceAuthority.primaryConfirmed;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _changes.close();
  }
}

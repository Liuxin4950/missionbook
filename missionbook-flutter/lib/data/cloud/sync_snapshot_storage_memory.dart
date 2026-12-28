import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;

import '../../core/config/app_config.dart';

import '../../application/cloud/data_management.dart';
import '../../application/cloud/snapshot_sync_ports.dart';
import '../../application/cloud/sync_preferences.dart';
import '../../application/cloud/sync_snapshot.dart';
import 'sync_snapshot_storage_base.dart';

/// 浏览器端将各域同步基线持久化到 localStorage（配额异常时自动退回内存）；
/// 体积较大的同步前快照保留在内存以避免撑爆浏览器配额。
class WebSnapshotSyncFileStorage implements SnapshotSyncFileStorage {
  WebSnapshotSyncFileStorage({
    required this.readItem,
    required this.writeItem,
    required this.removeItem,
    DateTime Function()? clock,
  }) : _clock = clock ?? (() => DateTime.now().toUtc());

  final String? Function(String) readItem;
  final void Function(String, String) writeItem;
  final void Function(String) removeItem;
  String _key(SyncScopeCategory domain) =>
      '${AppStorageKeys.webSyncBaselinePrefix}${domain.name}';
  final DateTime Function() _clock;
  final Map<SyncScopeCategory, StoredDomainBaseline> _baselines = {};
  final Map<String, Uint8List> _preSync = {};
  bool _loadedFromStorage = false;
  int _sequence = 0;
  static final _preSyncName = RegExp(r'^presync-(\d+)(?:-(\d+))?\.json\.gz$');

  void _ensureLoaded() {
    if (_loadedFromStorage) return;
    for (final domain in SyncScopeCategory.values) {
      try {
        final raw = readItem(_key(domain));
        if (raw == null || raw.isEmpty) continue;
        final baseline = decodeDomainBaselineFile(base64Decode(raw));
        if (baseline.domain == domain) _baselines[domain] = baseline;
      } catch (error) {
        // 无存储权限或本域损坏时按缺少基线重新拉取，不影响后续域。
        debugPrint('无法读取${domain.label}同步基线（${error.runtimeType}）');
      }
    }
    _loadedFromStorage = true;
  }

  @override
  Future<Map<SyncScopeCategory, StoredDomainBaseline>>
  readDomainBaselines() async {
    _ensureLoaded();
    return Map.unmodifiable(_baselines);
  }

  @override
  Future<void> saveDomainBaseline(StoredDomainBaseline baseline) async {
    _ensureLoaded();
    _baselines[baseline.domain] = baseline;
    final key = _key(baseline.domain);
    final encoded = base64Encode(encodeDomainBaselineFile(baseline));
    try {
      writeItem(key, encoded);
    } catch (error) {
      // 超配额时只保留本次内存基线，避免刷新后把旧版本当成合并依据。
      _removePersisted(key);
      debugPrint('同步基线仅保存到内存（${error.runtimeType}）');
    }
  }

  void _removePersisted(String key) {
    try {
      removeItem(key);
    } catch (error) {
      debugPrint('无法清除浏览器同步基线（${error.runtimeType}）');
    }
  }

  @override
  Future<void> clearDomainBaseline(SyncScopeCategory domain) async {
    _ensureLoaded();
    _baselines.remove(domain);
    _removePersisted(_key(domain));
  }

  @override
  Future<void> clearAllBaselines() async {
    _loadedFromStorage = true;
    _baselines.clear();
    for (final domain in SyncScopeCategory.values) {
      _removePersisted(_key(domain));
    }
  }

  @override
  Future<List<PreSyncSnapshotInfo>> listPreSyncSnapshots() async {
    final entries = <({PreSyncSnapshotInfo info, int sequence})>[];
    for (final name in _preSync.keys) {
      final match = _preSyncName.firstMatch(name);
      if (match == null) continue;
      final millis = int.tryParse(match.group(1)!);
      if (millis == null) continue;
      entries.add((
        info: PreSyncSnapshotInfo(
          name: name,
          savedAt: DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true),
        ),
        sequence: int.tryParse(match.group(2) ?? '0') ?? 0,
      ));
    }
    entries.sort((a, b) {
      final byTime = b.info.savedAt.compareTo(a.info.savedAt);
      return byTime != 0 ? byTime : b.sequence.compareTo(a.sequence);
    });
    return [for (final entry in entries) entry.info];
  }

  @override
  Future<SyncSnapshot> readPreSyncSnapshot(String name) async {
    if (!_preSyncName.hasMatch(name)) {
      throw const FormatException('同步前快照名称无效');
    }
    final bytes = _preSync[name];
    if (bytes == null) throw StateError('同步前快照不存在');
    return decodePreSyncFile(bytes);
  }

  @override
  Future<String> savePreSyncSnapshot(SyncSnapshot snapshot) async {
    String? savedName;
    var millis = _clock().toUtc().millisecondsSinceEpoch;
    while (true) {
      final name = 'presync-$millis-${_sequence++}.json.gz';
      if (!_preSync.containsKey(name)) {
        _preSync[name] = encodePreSyncFile(snapshot);
        savedName = name;
        break;
      }
      millis++;
    }
    final infos = await listPreSyncSnapshots();
    for (final old in infos.skip(5)) {
      _preSync.remove(old.name);
    }
    return savedName;
  }

  @override
  Future<LocalDiskUsage> diskUsage() async {
    _ensureLoaded();
    var baselineBytes = 0;
    for (final baseline in _baselines.values) {
      baselineBytes += encodeDomainBaselineFile(baseline).length;
    }
    return (
      total: null,
      historyBytes:
          _preSync.values.fold<int>(0, (n, b) => n + b.length) + baselineBytes,
      historyCount: _preSync.length + _baselines.length,
    );
  }

  @override
  Future<void> clearHistory() async {
    _preSync.clear();
    await clearAllBaselines();
  }

  @override
  Future<Set<String>> preSyncAttachmentKeys() async {
    final keys = <String>{};
    for (final bytes in _preSync.values) {
      try {
        keys.addAll(decodePreSyncFile(bytes).attachments.map((a) => a.key));
      } catch (_) {
        // 损坏条目不影响清理。
      }
    }
    return keys;
  }
}

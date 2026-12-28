import 'dart:typed_data';

import '../../application/cloud/data_management.dart';
import '../../application/cloud/snapshot_sync_ports.dart';
import '../../application/cloud/sync_preferences.dart';
import '../../application/cloud/sync_snapshot.dart';
import 'sync_snapshot_storage_base.dart';

SnapshotSyncFileStorage createSnapshotSyncFileStorage() =>
    WebSnapshotSyncFileStorage();

/// 浏览器端无应用支持目录，在内存中按域保存基线与同步前快照（刷新后需重新同步）。
class WebSnapshotSyncFileStorage implements SnapshotSyncFileStorage {
  WebSnapshotSyncFileStorage({DateTime Function()? clock})
    : _clock = clock ?? (() => DateTime.now().toUtc());

  final DateTime Function() _clock;
  final Map<SyncScopeCategory, StoredDomainBaseline> _baselines = {};
  final Map<String, Uint8List> _preSync = {};
  int _sequence = 0;
  static final _preSyncName = RegExp(
    r'^presync-(\d+)(?:-(\d+))?\.json\.gz$',
  );

  @override
  Future<Map<SyncScopeCategory, StoredDomainBaseline>>
  readDomainBaselines() async => Map.unmodifiable(_baselines);

  @override
  Future<void> saveDomainBaseline(StoredDomainBaseline baseline) async {
    _baselines[baseline.domain] = baseline;
  }

  @override
  Future<void> clearDomainBaseline(SyncScopeCategory domain) async {
    _baselines.remove(domain);
  }

  @override
  Future<void> clearAllBaselines() async {
    _baselines.clear();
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

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import 'sync_catalog.dart';

const snapshotFormatName = 'mission-book-snapshot';
const snapshotFormatVersion = 1;
const domainSnapshotFormatName = 'mission-book-domain-snapshot';
const domainSnapshotFormatVersion = 2;
const maxSnapshotCompressedBytes = 64 * 1024 * 1024;
const maxSnapshotUncompressedBytes = 256 * 1024 * 1024;

/// 快照中引用的单个正式附件（按内容寻址，键保持稳定）。
class SnapshotAttachment {
  const SnapshotAttachment({
    required this.key,
    required this.bytes,
    required this.sha256,
  });

  final String key;
  final int bytes;
  final String sha256;

  Map<String, Object?> toJson() => {
    'key': key,
    'bytes': bytes,
    'sha256': sha256,
  };

  factory SnapshotAttachment.fromJson(Map<String, Object?> json) {
    final key = json['key'];
    final bytes = json['bytes'];
    final sha256 = json['sha256'];
    if (key is! String ||
        key.isEmpty ||
        bytes is! int ||
        bytes < 0 ||
        sha256 is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256)) {
      throw const FormatException('快照附件信息无效');
    }
    return SnapshotAttachment(key: key, bytes: bytes, sha256: sha256);
  }
}

/// 快照：既支持本机整库同步前快照（v1，`domain == null`），
/// 也支持云端分域快照（v2，`domain != null`），gzip 后传输与落盘。
class SyncSnapshot {
  SyncSnapshot({
    String? format,
    int? formatVersion,
    this.domain,
    required this.schemaVersion,
    required this.schemaFingerprint,
    required this.deviceId,
    required this.createdAt,
    required Map<String, List<Map<String, Object?>>> tables,
    required List<SnapshotAttachment> attachments,
  }) : format =
           format ??
           (domain == null ? snapshotFormatName : domainSnapshotFormatName),
       formatVersion =
           formatVersion ??
           (domain == null
               ? snapshotFormatVersion
               : domainSnapshotFormatVersion),
       tables = {
         for (final entry in tables.entries)
           entry.key: [
             for (final row in entry.value) Map<String, Object?>.of(row),
           ],
       },
       attachments = List.unmodifiable(attachments);

  final String format;
  final int formatVersion;

  /// 云端分域快照对应的域标识（如 `tasks`/`sessions`）；整库同步前快照为 `null`。
  final String? domain;
  final int schemaVersion;
  final String schemaFingerprint;
  final String deviceId;
  final DateTime createdAt;
  final Map<String, List<Map<String, Object?>>> tables;
  final List<SnapshotAttachment> attachments;

  bool get isDomainSnapshot => domain != null;

  Map<String, Object?> toJson() => {
    'format': format,
    'formatVersion': formatVersion,
    if (domain != null) 'domain': domain,
    'schemaVersion': schemaVersion,
    'schemaFingerprint': schemaFingerprint,
    'deviceId': deviceId,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'tables': {
      for (final table in tables.keys.toList()..sort())
        table: [
          for (final row in tables[table]!) _normalizeMap(row),
        ],
    },
    'attachments': [
      for (final attachment in attachments) attachment.toJson(),
    ],
  };

  factory SyncSnapshot.fromJson(Map<String, Object?> json) {
    final format = json['format'];
    final formatVersion = json['formatVersion'];
    final rawDomain = json['domain'];
    final bool isFull =
        format == snapshotFormatName && formatVersion == snapshotFormatVersion;
    final bool isDomain =
        format == domainSnapshotFormatName &&
        formatVersion == domainSnapshotFormatVersion;
    if (!isFull && !isDomain) {
      throw const FormatException('快照格式不受支持');
    }
    if (isFull && rawDomain != null) {
      throw const FormatException('整库快照不应包含 domain 字段');
    }
    if (isDomain && (rawDomain is! String || rawDomain.isEmpty)) {
      throw const FormatException('分域快照缺少有效的 domain 字段');
    }
    final domain = isDomain ? rawDomain as String : null;
    final schemaVersion = json['schemaVersion'];
    final schemaFingerprint = json['schemaFingerprint'];
    final deviceId = json['deviceId'];
    final createdAt = DateTime.tryParse(json['createdAt']?.toString() ?? '');
    final rawTables = json['tables'];
    final rawAttachments = json['attachments'];
    if (schemaVersion is! int ||
        schemaVersion < 1 ||
        schemaFingerprint is! String ||
        schemaFingerprint.isEmpty ||
        deviceId is! String ||
        deviceId.isEmpty ||
        createdAt == null ||
        rawTables is! Map ||
        rawAttachments is! List) {
      throw const FormatException('快照内容无效');
    }
    final tables = <String, List<Map<String, Object?>>>{};
    for (final entry in rawTables.entries) {
      final name = entry.key;
      final rows = entry.value;
      if (name is! String || rows is! List) {
        throw const FormatException('快照表数据无效');
      }
      final parsed = <Map<String, Object?>>[];
      for (final row in rows) {
        if (row is! Map) throw const FormatException('快照行数据无效');
        final values = <String, Object?>{};
        for (final field in row.entries) {
          final value = field.value;
          if (field.key is! String ||
              !(value == null ||
                  value is num ||
                  value is String ||
                  value is bool)) {
            throw const FormatException('快照行包含不支持的列或值');
          }
          values[field.key as String] = value;
        }
        parsed.add(values);
      }
      tables[name] = parsed;
    }
    final attachments = <SnapshotAttachment>[];
    final keys = <String>{};
    for (final raw in rawAttachments) {
      if (raw is! Map) throw const FormatException('快照附件清单无效');
      final attachment = SnapshotAttachment.fromJson(
        Map<String, Object?>.from(raw),
      );
      if (!keys.add(attachment.key)) {
        throw const FormatException('快照附件重复');
      }
      attachments.add(attachment);
    }
    return SyncSnapshot(
      format: format as String,
      formatVersion: formatVersion as int,
      domain: domain,
      schemaVersion: schemaVersion,
      schemaFingerprint: schemaFingerprint,
      deviceId: deviceId,
      createdAt: createdAt.toUtc(),
      tables: tables,
      attachments: attachments,
    );
  }

  Uint8List encodeGzip() {
    final raw = utf8.encode(canonicalJson(toJson()));
    return GZipEncoder().encodeBytes(raw);
  }

  static SyncSnapshot decodeGzip(Uint8List bytes) {
    if (bytes.length > maxSnapshotCompressedBytes) {
      throw const FormatException('快照压缩体积超过上限');
    }
    try {
      final raw = GZipDecoder().decodeBytes(bytes);
      if (raw.length > maxSnapshotUncompressedBytes) {
        throw const FormatException('快照解压体积超过上限');
      }
      final decoded = jsonDecode(utf8.decode(raw));
      if (decoded is! Map) throw const FormatException('快照不是有效对象');
      return SyncSnapshot.fromJson(Map<String, Object?>.from(decoded));
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('快照不是有效的压缩 JSON');
    }
  }

  SyncSnapshot copyWith({
    String? domain,
    int? schemaVersion,
    String? schemaFingerprint,
    String? deviceId,
    DateTime? createdAt,
    Map<String, List<Map<String, Object?>>>? tables,
    List<SnapshotAttachment>? attachments,
  }) => SyncSnapshot(
    domain: domain ?? this.domain,
    schemaVersion: schemaVersion ?? this.schemaVersion,
    schemaFingerprint: schemaFingerprint ?? this.schemaFingerprint,
    deviceId: deviceId ?? this.deviceId,
    createdAt: createdAt ?? this.createdAt,
    tables: tables ?? this.tables,
    attachments: attachments ?? this.attachments,
  );
}

Map<String, Object?> _normalizeMap(Map<String, Object?> value) => {
  for (final key in value.keys.toList()..sort()) key: value[key],
};

/// 规范化 JSON：对象键排序、数组保持顺序，用于跨设备一致的摘要与比较。
String canonicalJson(Object? value) {
  final normalized = _canonicalize(value);
  return jsonEncode(normalized);
}

Object? _canonicalize(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((key) => key.toString()).toList()..sort();
    return {
      for (final key in keys) key: _canonicalize(value[key]),
    };
  }
  if (value is List) {
    return [for (final item in value) _canonicalize(item)];
  }
  if (value is double && value == value.roundToDouble()) {
    return value.toInt();
  }
  return value;
}

bool jsonValuesEqual(Object? a, Object? b) => canonicalJson(a) == canonicalJson(b);

String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

String sha256String(String value) => sha256Hex(utf8.encode(value));

/// 把快照行表转换为内存数据集（表 -> rowKey -> 行）。
class SyncDataset {
  SyncDataset(Map<String, Map<String, Map<String, Object?>>> tables)
    : tables = {
        for (final entry in tables.entries)
          entry.key: {
            for (final row in entry.value.entries)
              row.key: Map<String, Object?>.of(row.value),
          },
      };

  const SyncDataset.empty() : tables = const {};

  final Map<String, Map<String, Map<String, Object?>>> tables;

  factory SyncDataset.fromRows(
    SyncCatalog catalog,
    Map<String, List<Map<String, Object?>>> rows,
  ) {
    final result = <String, Map<String, Map<String, Object?>>>{};
    for (final spec in catalog.tables.values) {
      final tableRows = rows[spec.table];
      final map = <String, Map<String, Object?>>{};
      if (tableRows != null) {
        for (final row in tableRows) {
          final key = spec.rowKey(row);
          if (map.containsKey(key)) {
            throw FormatException('快照表 ${spec.table} 存在重复主键');
          }
          map[key] = Map<String, Object?>.of(row);
        }
      }
      result[spec.table] = map;
    }
    return SyncDataset(result);
  }

  factory SyncDataset.fromSnapshot(SyncCatalog catalog, SyncSnapshot snapshot) =>
      SyncDataset.fromRows(catalog, snapshot.tables);

  Map<String, List<Map<String, Object?>>> toRows() => {
    for (final entry in tables.entries)
      entry.key: [
        for (final key in entry.value.keys.toList()..sort())
          _normalizeMap(entry.value[key]!),
      ],
  };

  /// 忽略未登记表，仅保留目录中的同步表。
  SyncDataset retainCatalog(SyncCatalog catalog) => SyncDataset({
    for (final table in catalog.tables.keys)
      table: tables[table] ?? const {},
  });

  /// 把多个互不重叠的分域数据集拼合为一份完整目录数据集。
  factory SyncDataset.unionAll(
    SyncCatalog catalog,
    Iterable<SyncDataset> datasets,
  ) {
    final combined = <String, Map<String, Map<String, Object?>>>{
      for (final table in catalog.tables.keys) table: {},
    };
    for (final dataset in datasets) {
      for (final entry in dataset.tables.entries) {
        final target = combined[entry.key];
        if (target == null) continue;
        for (final row in entry.value.entries) {
          target[row.key] = Map<String, Object?>.of(row.value);
        }
      }
    }
    return SyncDataset(combined);
  }
}

/// 从行快照中提取正式引用的附件键（与备份/恢复的附件闭包口径一致）。
Set<String> referencedAttachmentKeys(SyncDataset dataset) {
  final keys = <String>{};
  final tables = dataset.tables;
  void addKey(Object? value) {
    if (value is String && value.isNotEmpty) keys.add(value);
  }

  for (final row
      in tables['records']?.values ?? const <Map<String, Object?>>[]) {
    addKey(row['attachment_storage_key']);
  }
  for (final row
      in tables['evidence_records']?.values ??
          const <Map<String, Object?>>[]) {
    addKey(row['attachment_storage_key']);
  }
  for (final row
      in tables['operation_receipts']?.values ??
          const <Map<String, Object?>>[]) {
    if (row['kind'] != 'missionExecutionArchive') continue;
    final raw = row['result_json'];
    if (raw is! String) continue;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        for (final item in decoded['evidence_records'] as List? ?? const []) {
          if (item is Map) addKey(item['attachment_storage_key']);
        }
      }
    } catch (_) {
      // 非法 JSON 由隔离校验拒绝。
    }
  }
  for (final row
      in tables['assistant_session_records']?.values ??
          const <Map<String, Object?>>[]) {
    final raw = row['data'];
    if (raw is! String) continue;
    if (!raw.contains('"attachment_storage_key"') && !raw.contains(r'\u')) {
      continue;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) addKey(decoded['attachment_storage_key']);
    } catch (_) {
      // 非法 JSON 由隔离校验拒绝。
    }
  }
  return keys;
}

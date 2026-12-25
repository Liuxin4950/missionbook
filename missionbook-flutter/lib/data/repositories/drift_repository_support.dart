import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import '../../domain/entities/record_entities.dart';
import '../local/app_database.dart';

/// 数据层共用的有界 SQL、写锁和幂等回执；不决定业务阶段或对象归属。
class DriftRepositorySupport {
  DriftRepositorySupport(this.db, {DateTime Function()? clock})
    : clock = clock ?? DateTime.now;
  final AppDatabase db;
  final DateTime Function() clock;

  /// 本项目有界 SQL 的绑定参数只接受 int、String 和 null。
  /// 时间、枚举和布尔值由调用者转换为 UTC 毫秒、稳定文本和 SQLite 的 0/1；
  /// 若新增小数等查询，使用 Drift 的显式 Variable 类型，不在这里隐式转换。
  Future<List<Map<String, Object?>>> rows(
    String sql, [
    List<Object?> args = const [],
  ]) async =>
      (await db
              .customSelect(
                sql,
                variables: args
                    .map<Variable>(
                      (v) => switch (v) {
                        int n => Variable.withInt(n),
                        String text => Variable.withString(text),
                        null => const Variable<String>(null),
                        _ => throw ArgumentError('无效查询参数'),
                      },
                    )
                    .toList(),
              )
              .get())
          .map((r) => r.data)
          .toList();

  Future<void> lock() => db.customStatement(
    'UPDATE analysis_jobs SET source_version=source_version WHERE 0',
  );

  Future<void> command(
    String? operationId,
    String kind,
    String entityId,
    Map<String, Object?> input,
    Map<String, Object?> result,
    Future<void> Function() write,
  ) async {
    if (operationId == null) return write();
    await commandResult(operationId, kind, entityId, input, () async {
      await write();
      return result;
    });
  }

  static String _fingerprint(Map<String, Object?> input) =>
      sha256.convert(utf8.encode(jsonEncode(input))).toString();

  Future<OperationReceipt?> _findReceipt(String id) => (db.select(
    db.operationReceipts,
  )..where((t) => t.id.equals(id))).getSingleOrNull();

  Map<String, Object?> _receiptResult(
    OperationReceipt saved,
    String kind,
    String fingerprint,
    String entityId,
  ) {
    if (saved.kind != kind ||
        saved.fingerprint != fingerprint ||
        saved.entityId != entityId) {
      throw const EvidenceConflict('操作编号已用于不同请求');
    }
    return Map<String, Object?>.from(jsonDecode(saved.resultJson) as Map);
  }

  Future<void> _insertReceipt({
    required String id,
    required String kind,
    required String fingerprint,
    required String entityId,
    required String resultJson,
  }) => db
      .into(db.operationReceipts)
      .insert(
        OperationReceiptsCompanion.insert(
          id: id,
          kind: kind,
          fingerprint: fingerprint,
          entityId: entityId,
          resultJson: resultJson,
          createdAt: clock().millisecondsSinceEpoch,
        ),
      );

  /// 在同一事务中保存真实执行结果，重试时返回原回执。
  Future<Map<String, Object?>> commandResult(
    String? operationId,
    String kind,
    String entityId,
    Map<String, Object?> input,
    Future<Map<String, Object?>> Function() write, [
    bool includeResultId = false,
  ]) async {
    final fingerprint = _fingerprint(input);
    return db.transaction(() async {
      await lock();
      if (operationId != null) {
        final saved = await _findReceipt(operationId);
        if (saved != null) {
          return _receiptResult(saved, kind, fingerprint, entityId);
        }
      }
      final written = await write();
      final result = includeResultId
          ? {
              ...written,
              'resultId': written['resultId'] ?? written['id'] ?? entityId,
            }
          : written;
      if (operationId != null) {
        await _insertReceipt(
          id: operationId,
          kind: kind,
          fingerprint: fingerprint,
          entityId: entityId,
          resultJson: jsonEncode(result),
        );
      }
      return result;
    });
  }

  /// 只读命令先读取结果，再用短事务写入幂等回执，避免查询期间占用 SQLite 写锁。
  Future<Map<String, Object?>> readCommandResult(
    String operationId,
    String kind,
    String entityId,
    Map<String, Object?> input,
    Future<Map<String, Object?>> Function() read,
  ) async {
    final fingerprint = _fingerprint(input);
    final saved = await _findReceipt(operationId);
    if (saved != null) {
      return _receiptResult(saved, kind, fingerprint, entityId);
    }
    final result = await read();
    final raced = await db.transaction<OperationReceipt?>(() async {
      await lock();
      final existing = await _findReceipt(operationId);
      if (existing != null) return existing;
      await _insertReceipt(
        id: operationId,
        kind: kind,
        fingerprint: fingerprint,
        entityId: entityId,
        resultJson: jsonEncode(result),
      );
      return null;
    });
    return raced == null
        ? result
        : _receiptResult(raced, kind, fingerprint, entityId);
  }

  static Map<String, Object?> page(
    List<Map<String, Object?>> items,
    int total,
    int offset,
  ) => {
    'items': items,
    'total': total,
    'offset': offset,
    'nextOffset': offset + items.length < total ? offset + items.length : null,
    'truncated': offset + items.length < total,
  };
}

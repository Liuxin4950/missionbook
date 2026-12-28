import 'dart:convert';


import '../../core/config/app_config.dart';
import '../../domain/entities/pending_request.dart';
import '../local/app_database.dart';

/// 用现有 `AppSettings` 键值表保存待处理请求的头部快照。
///
/// 只持久化身份、状态、摘要与动作等头部投影，不含问题正文、附件或工具参数；
/// 启动恢复时据此判断请求是否仍有效，正文由实时来源重新提供。
final class DriftPendingRequestStore implements PendingRequestStore {
  DriftPendingRequestStore(this.database);

  final AppDatabase database;

  static const storageKey = AppStorageKeys.pendingRequests;

  /// 容量上限：超出时按 `updatedAt` 保留最新，避免设置表无限膨胀。
  static const _maxEntries = 100;

  @override
  Future<List<PendingRequestSnapshot>> loadAll() async {
    final row = await (database.select(
      database.appSettings,
    )..where((t) => t.key.equals(storageKey))).getSingleOrNull();
    if (row == null) return const [];

    Object? decoded;
    try {
      decoded = jsonDecode(row.value);
    } on Object {
      // 整值损坏不能让启动恢复失败，按空快照处理。
      return const [];
    }
    if (decoded is! List) return const [];

    final snapshots = <PendingRequestSnapshot>[];
    for (final raw in decoded) {
      final snapshot = PendingRequestSnapshot.fromJson(raw);
      // 单个坏条目跳过，继续读取其余有效快照。
      if (snapshot != null) snapshots.add(snapshot);
    }
    return snapshots;
  }

  @override
  Future<void> replaceAll(Iterable<PendingRequestSnapshot> snapshots) async {
    final ordered = snapshots.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final kept = ordered.take(_maxEntries).toList();

    await database.transaction(() async {
      await (database.delete(
        database.appSettings,
      )..where((t) => t.key.equals(storageKey))).go();
      if (kept.isEmpty) return;
      await database
          .into(database.appSettings)
          .insert(
            AppSettingsCompanion.insert(
              key: storageKey,
              value: jsonEncode([for (final item in kept) item.toJson()]),
              updatedAt: DateTime.now().toUtc().millisecondsSinceEpoch,
            ),
          );
    });
  }

  @override
  Future<void> close() async {
    // 数据库连接由工作区统一持有与释放，这里只满足存储契约。
  }
}
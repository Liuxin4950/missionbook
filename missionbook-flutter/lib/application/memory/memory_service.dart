import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/repositories/repositories.dart';

/// 记忆抽取开关；与自动总结分层独立，读取失败时由调用方回退为开启。
abstract interface class MemorySettingsStore {
  Future<bool> extractionEnabled();
  Future<void> saveExtractionEnabled(bool enabled);
}

/// 注入与召回计数：节流后 best-effort 写入，失败只记录调试信息，不阻断发送。
class MemoryUsageRecorder {
  MemoryUsageRecorder(
    this.memory, {
    this.throttle = const Duration(seconds: 30),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;
  final MemoryService memory;
  final Duration throttle;
  final DateTime Function() _clock;
  final _recent = <String, DateTime>{};
  final _pending = <Future<void>>{};

  /// 资源关闭前等待已提交的统计；发送路径不等待此方法。
  Future<void> drain() async {
    while (_pending.isNotEmpty) {
      await Future.wait(_pending.toList());
    }
  }

  void record(List<String> ids, {required bool injected}) {
    final now = _clock();
    _recent.removeWhere((_, last) => now.difference(last) >= throttle);
    final fresh = <String>[];
    for (final id in ids.toSet()) {
      final key = '$id:${injected ? 'i' : 'r'}';
      final last = _recent[key];
      if (last != null && now.difference(last) < throttle) continue;
      _recent[key] = now;
      fresh.add(id);
    }
    if (fresh.isEmpty) return;
    // 延后调用也隔离同步异常，统计不占用发送的同步调用栈。
    late final Future<void> pending;
    pending = Future<void>(() async {
      try {
        await memory.recordUsage(ids: fresh, injected: injected);
      } catch (_) {
        debugPrint('记忆使用计数失败，已跳过本次统计');
      }
    }).whenComplete(() => _pending.remove(pending));
    _pending.add(pending);
  }
}

/// 结构化记忆的应用入口；与记录、任务事实分开，不维护目标进度。
class MemoryService {
  MemoryService(this.repository);
  final MemoryRepository repository;
  Future<String> contextRevision() => repository.contextRevision();
  Future<Map<String, Object?>> query({
    String? goalId,
    String? search,
    int offset = 0,
    int limit = 20,
    bool includeExpired = false,
    String? layer,
    String? certainty,
    int? candidateLimit,
  }) => repository.queryMemory(
    goalId: goalId,
    search: search,
    offset: offset,
    limit: limit,
    includeExpired: includeExpired,
    includeSourceText: candidateLimit == null,
    layer: layer,
    certainty: certainty,
    candidateLimit: candidateLimit,
  );
  Future<Map<String, Object?>> save(
    Map<String, Object?> entry, {
    bool userEdited = false,
    bool explicitCorrection = false,
    String? operationId,
  }) => repository.saveMemory(
    entry,
    userEdited: userEdited,
    explicitCorrection: explicitCorrection,
    operationId: operationId,
  );
  Future<void> forget(String id, {String? operationId}) =>
      repository.forgetMemory(id, operationId: operationId);
  Future<Map<String, Object?>> select({
    required String sessionId,
    required String selectionId,
    String? goalId,
    String? search,
    int offset = 0,
    int limit = 20,
    bool fullContent = false,
    String? layer,
  }) => repository.selectMemory(
    sessionId: sessionId,
    selectionId: selectionId,
    goalId: goalId,
    search: search,
    offset: offset,
    limit: limit,
    fullContent: fullContent,
    layer: layer,
  );
  Future<Map<String, Object?>> previewForget({
    required String sessionId,
    required String selectionId,
    required List<String> itemIds,
  }) => repository.previewForget(
    sessionId: sessionId,
    selectionId: selectionId,
    itemIds: itemIds,
  );
  Future<Map<String, Object?>?> selectionItemVersion({
    required String sessionId,
    required String selectionId,
    required String itemId,
  }) => repository.selectionItemVersion(
    sessionId: sessionId,
    selectionId: selectionId,
    itemId: itemId,
  );
  Future<Map<String, Object?>> forgetSelection({
    required String sessionId,
    required String sourceMessageId,
    required String selectionId,
    required List<String> itemIds,
    required String operationId,
  }) => repository.forgetSelection(
    sessionId: sessionId,
    sourceMessageId: sourceMessageId,
    selectionId: selectionId,
    itemIds: itemIds,
    operationId: operationId,
  );
  Future<Map<String, Object?>> operation({
    required String sessionId,
    required String operationId,
    int offset = 0,
  }) => repository.memoryOperation(
    sessionId: sessionId,
    operationId: operationId,
    offset: offset,
  );
  Future<Map<String, Object?>> reflectionInput() =>
      repository.reflectionInput();
  Future<Map<String, Object?>> applyReflection(
    List<Map<String, Object?>> actions, {
    String? operationId,
  }) => repository.applyReflection(actions, operationId: operationId);
  Future<void> recordUsage({
    required List<String> ids,
    required bool injected,
  }) => repository.recordUsage(ids: ids, injected: injected);
  Future<List<Map<String, Object?>>> episodes({
    String? goalId,
    String? search,
    int limit = 20,
  }) => repository.memoryEpisodes(goalId: goalId, search: search, limit: limit);
  Future<List<Map<String, Object?>>> procedures({
    String? goalId,
    String? search,
    int limit = 20,
  }) =>
      repository.memoryProcedures(goalId: goalId, search: search, limit: limit);
}

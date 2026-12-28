import 'dart:async';

import 'package:agent_core/agent_core.dart';
import 'package:uuid/uuid.dart';

import 'assistant_media.dart';

/// 排队消息的触发时机。
///
/// 有正在推进的持续目标（Goal）时默认选择 [afterGoal]，用户可随时切换为 [afterTurn]。
enum PlanningQueueTiming {
  afterGoal('等目标完成后'),
  afterTurn('本轮结束后');

  const PlanningQueueTiming(this.label);
  final String label;
}

/// 一条待注入（引导）或待执行（排队）的规划消息。
class PlanningQueuedMessage {
  PlanningQueuedMessage({
    String? id,
    required this.sessionKey,
    required this.text,
    List<AssistantAttachment> attachments = const [],
    this.timing = PlanningQueueTiming.afterTurn,
    DateTime? createdAt,
  }) : id = id ?? const Uuid().v4(),
       attachments = List.unmodifiable(attachments),
       createdAt = createdAt ?? DateTime.now();

  final String id;
  final String sessionKey;
  final String text;
  final List<AssistantAttachment> attachments;
  final PlanningQueueTiming timing;
  final DateTime createdAt;

  String get previewText {
    final trimmed = text.trim();
    if (trimmed.isNotEmpty) return trimmed;
    if (attachments.length == 1) return '[附件] ${attachments.single.name}';
    return '[${attachments.length} 个附件]';
  }

  UserMessage toUserMessage() {
    final blocks = <ContentBlock>[
      if (text.trim().isNotEmpty) TextBlock(text: text.trim()),
      for (final file in attachments) file.block,
    ];
    if (blocks.isEmpty) {
      throw ArgumentError('排队消息内容不能为空');
    }
    return UserMessage.withContent(content: blocks);
  }

  PlanningQueuedMessage copyWith({
    String? sessionKey,
    String? text,
    List<AssistantAttachment>? attachments,
    PlanningQueueTiming? timing,
  }) => PlanningQueuedMessage(
    id: id,
    sessionKey: sessionKey ?? this.sessionKey,
    text: text ?? this.text,
    attachments: attachments ?? this.attachments,
    timing: timing ?? this.timing,
    createdAt: createdAt,
  );
}

/// 规划模式的会话级双队列（`steering` 引导队列 + `followup` 排队队列）。
class PlanningMessageQueue {
  final Map<String, List<PlanningQueuedMessage>> _steering = {};
  final Map<String, List<PlanningQueuedMessage>> _queued = {};
  final _steeringChanges = StreamController<String>.broadcast(sync: true);

  Stream<void> steeringChangesFor(String sessionKey) => _steeringChanges.stream
      .where((changedSessionKey) => changedSessionKey == sessionKey)
      .map((_) {});

  List<PlanningQueuedMessage> steeringFor(String sessionKey) =>
      List.unmodifiable(_steering[sessionKey] ?? const []);

  List<PlanningQueuedMessage> queuedFor(String sessionKey) =>
      List.unmodifiable(_queued[sessionKey] ?? const []);

  int pendingCountFor(String sessionKey) =>
      (_steering[sessionKey]?.length ?? 0) + (_queued[sessionKey]?.length ?? 0);

  PlanningQueuedMessage addSteering({
    required String sessionKey,
    required String text,
    List<AssistantAttachment> attachments = const [],
  }) {
    final item = PlanningQueuedMessage(
      sessionKey: sessionKey,
      text: text,
      attachments: attachments,
      timing: PlanningQueueTiming.afterTurn,
    );
    (_steering[sessionKey] ??= []).add(item);
    _steeringChanges.add(sessionKey);
    return item;
  }

  List<PlanningQueuedMessage> claimSteering(String sessionKey) {
    final list = _steering.remove(sessionKey);
    if (list == null || list.isEmpty) return const [];
    return List.unmodifiable(list);
  }

  /// 仅弹出队首一条引导消息，保留其余待发条目防止静默丢失。
  PlanningQueuedMessage? popNextSteering(String sessionKey) {
    final list = _steering[sessionKey];
    if (list == null || list.isEmpty) return null;
    final first = list.removeAt(0);
    if (list.isEmpty) _steering.remove(sessionKey);
    return first;
  }

  /// 新会话创建后迁移原草稿键下的待发引导与排队消息，避免变成孤儿。
  void migrateSession(String fromKey, String toKey) {
    if (fromKey == toKey) return;
    final movedSteering = _steering.remove(fromKey);
    if (movedSteering != null && movedSteering.isNotEmpty) {
      (_steering[toKey] ??= []).insertAll(
        0,
        movedSteering.map((item) => item.copyWith(sessionKey: toKey)),
      );
      _steeringChanges.add(toKey);
    }
    final movedQueue = _queued.remove(fromKey);
    if (movedQueue != null && movedQueue.isNotEmpty) {
      (_queued[toKey] ??= []).insertAll(
        0,
        movedQueue.map((item) => item.copyWith(sessionKey: toKey)),
      );
    }
  }

  bool hasPendingFor(String sessionKey) => pendingCountFor(sessionKey) > 0;

  PlanningQueuedMessage enqueue({
    required String sessionKey,
    required String text,
    List<AssistantAttachment> attachments = const [],
    required PlanningQueueTiming timing,
  }) {
    final item = PlanningQueuedMessage(
      sessionKey: sessionKey,
      text: text,
      attachments: attachments,
      timing: timing,
    );
    (_queued[sessionKey] ??= []).add(item);
    return item;
  }

  bool edit(String sessionKey, String id, String nextText) {
    final trimmed = nextText.trim();
    if (trimmed.isEmpty) return false;
    for (final bucket in [_steering[sessionKey], _queued[sessionKey]]) {
      if (bucket == null) continue;
      final index = bucket.indexWhere((item) => item.id == id);
      if (index >= 0) {
        bucket[index] = bucket[index].copyWith(text: trimmed);
        return true;
      }
    }
    return false;
  }

  bool remove(String sessionKey, String id) {
    var removed = false;
    final steer = _steering[sessionKey];
    if (steer != null) {
      final before = steer.length;
      steer.removeWhere((item) => item.id == id);
      if (steer.length != before) removed = true;
      if (steer.isEmpty) _steering.remove(sessionKey);
    }
    final queue = _queued[sessionKey];
    if (queue != null) {
      final before = queue.length;
      queue.removeWhere((item) => item.id == id);
      if (queue.length != before) removed = true;
      if (queue.isEmpty) _queued.remove(sessionKey);
    }
    return removed;
  }

  bool reorder(String sessionKey, int oldIndex, int newIndex) {
    final queue = _queued[sessionKey];
    if (queue == null) return false;
    if (oldIndex < 0 ||
        oldIndex >= queue.length ||
        newIndex < 0 ||
        newIndex >= queue.length ||
        oldIndex == newIndex) {
      return false;
    }
    final item = queue.removeAt(oldIndex);
    queue.insert(newIndex, item);
    return true;
  }

  bool toggleTiming(String sessionKey, String id) {
    final queue = _queued[sessionKey];
    if (queue == null) return false;
    final index = queue.indexWhere((item) => item.id == id);
    if (index < 0) return false;
    final current = queue[index];
    final next = current.timing == PlanningQueueTiming.afterGoal
        ? PlanningQueueTiming.afterTurn
        : PlanningQueueTiming.afterGoal;
    queue[index] = current.copyWith(timing: next);
    return true;
  }

  PlanningQueuedMessage? promoteToSteer(String sessionKey, String id) {
    final queue = _queued[sessionKey];
    if (queue == null) return null;
    final index = queue.indexWhere((item) => item.id == id);
    if (index < 0) return null;
    final item = queue.removeAt(index);
    if (queue.isEmpty) _queued.remove(sessionKey);
    final promoted = item.copyWith(timing: PlanningQueueTiming.afterTurn);
    (_steering[sessionKey] ??= []).add(promoted);
    _steeringChanges.add(sessionKey);
    return promoted;
  }

  /// 取出下一条满足执行条件的排队消息：
  /// - 优先满足 [PlanningQueueTiming.afterTurn]；
  /// - 若当前无活跃推进中的 Goal，则按队首顺序取出任意条目（含 [PlanningQueueTiming.afterGoal]）。
  PlanningQueuedMessage? popNextReady(
    String sessionKey, {
    required bool goalActive,
  }) {
    final queue = _queued[sessionKey];
    if (queue == null || queue.isEmpty) return null;
    final index = goalActive
        ? queue.indexWhere(
            (item) => item.timing == PlanningQueueTiming.afterTurn,
          )
        : 0;
    if (index < 0) return null;
    final item = queue.removeAt(index);
    if (queue.isEmpty) _queued.remove(sessionKey);
    return item;
  }

  void clearSession(String sessionKey) {
    _steering.remove(sessionKey);
    _queued.remove(sessionKey);
  }

  Future<void> close() => _steeringChanges.close();
}

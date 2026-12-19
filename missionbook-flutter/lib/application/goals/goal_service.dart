import 'dart:async';
import 'package:uuid/uuid.dart';

import '../../domain/entities/goal_entities.dart';
import '../../domain/repositories/repositories.dart';
import 'goal_file_picker.dart';
import 'goal_package_import_service.dart';
import '../missions/mission_service.dart';

/// 组织目标的创建和查询；页面不直接调用数据库仓储。
class GoalService {
  GoalService(
    this._repository, {
    required GoalFilePicker filePicker,
    required this.packages,
  }) : _filePicker = filePicker;
  GoalReader get reader => _repository;
  final GoalRepository _repository; // 只依赖接口，App 决定传入哪种存储实现。
  final GoalFilePicker _filePicker;
  final GoalPackageImportService packages;
  void refreshAfterExternalCommit() => _notify();

  Future<GoalImportSource?> pickImportSource() => _filePicker.pickSource();

  final _uuid = const Uuid();
  final _changes =
      StreamController<void>.broadcast(); // 创建允许多个页面同时监听的控制器，服务通过它发送事件。
  Stream<void> get changes => _changes.stream; // 定义一个公开的只读属性，让页面拿到这个控制器提供的事件流。

  /// 把表单文字整理成一次固定的创建请求，此时还没有写入数据库。
  Goal prepareCreation({
    required String title,
    String? description,
    String? why,
    int? desireLevel,
    String? requestId,
  }) {
    final now = DateTime.fromMillisecondsSinceEpoch(
      DateTime.now().millisecondsSinceEpoch,
      isUtc: true,
    ); // 与数据库一样保留到毫秒，失败重试时不会因精度不同误判为另一份内容。
    final goal = Goal(
      id: requestId == null
          ? _uuid.v4()
          : _uuid.v5(Namespace.url.value, '$requestId:goal'),
      title: title.trim(),
      description: _optionalText(description),
      why: _optionalText(why),
      desireLevel: desireLevel,
      status: GoalStatus.active,
      createdAt: now,
      updatedAt: now,
    );
    goal.validateForCreation();
    return goal; // 页面保留这个对象；重试沿用编号、时间及原内容。
  }

  /// 保存固定请求，成功提交之后再让列表重新查询。
  Future<void> create(Goal goal) async {
    goal.validateForCreation();
    await _repository.create(goal); // 失败会把异常传回页面，此时不发送成功通知。
    _notify();
  }

  /// 修改目标文字；页面传入开始编辑时读到的版本，仓储在写事务内再比较。
  Future<void> updateGoal(
    Goal expected, {
    required String title,
    String? description,
    String? why,
    int? desireLevel,
    bool updateDesire = false,
    String? operationId,
  }) async {
    final cleanedTitle = title.trim();
    final cleanedDescription = _optionalText(description);
    final cleanedWhy = _optionalText(why);
    if (cleanedTitle.isEmpty) throw ArgumentError('请填写目标名称');
    await _repository.updateGoal(
      expected,
      title: cleanedTitle,
      description: cleanedDescription,
      why: cleanedWhy,
      desireLevel: desireLevel,
      updateDesire: updateDesire,
      operationId: operationId,
    );
    _notify();
  }

  Future<void> deleteGoal(Goal expected) async {
    await _repository.deleteGoal(expected);
    _notify();
  }

  Future<GoalMaintenanceProposal> prepareMaintenance(
    String id,
    GoalMaintenanceAction action,
    DateTime now,
  ) => _repository.prepareGoalMaintenance(id, action, now);

  Future<Map<String, Object?>> applyMaintenance(
    GoalMaintenanceProposal proposal,
    MissionService missions, {
    String? operationId,
    Future<void> Function()? syncNotifications,
  }) => missions.attachments.synchronized(() async {
    final result = await _repository.applyGoalMaintenance(
      proposal,
      operationId ?? _uuid.v4(),
      missions.currentTime,
    );
    _notify();
    missions.refreshAfterExternalCommit();
    var output = Map<String, Object?>.from(result.result);
    if (syncNotifications != null) {
      try {
        await syncNotifications();
      } catch (_) {
        output['notificationCleanupPending'] = true;
      }
    }
    try {
      await missions.attachments.removeDeletedReferences(result.attachmentKeys);
    } catch (_) {
      output['attachmentCleanupPending'] = true;
    }
    return output;
  });

  /// 状态由用户明确选择；节点完成数量不触发这项操作。
  Future<void> setGoalStatus(Goal expected, GoalStatus status) async {
    await _repository.setGoalStatus(expected, status);
    _notify();
  }

  /// 把已校验预览转成固定编号的目标与节点树；尚未写入数据库。
  GoalOutlineCreation prepareOutlineImport(
    GoalOutlineImport outline, {
    String? requestId,
  }) {
    final goal = prepareCreation(
      title: outline.title,
      description: outline.description,
      why: outline.why,
      requestId: requestId,
    );
    final nodes = <GoalNode>[];
    final outlineKeys = <String, ({String key, String? parentKey})>{};
    void append(
      List<GoalImportNode> siblings,
      String? parentId,
      String? parentKey,
    ) {
      for (final (index, item) in siblings.indexed) {
        final id = requestId == null
            ? _uuid.v4()
            : _uuid.v5(Namespace.url.value, '$requestId:outline:${item.key}');
        final node = GoalNode(
          id: id,
          goalId: goal.id,
          parentNodeId: parentId,
          title: item.title,
          description: item.description,
          orderIndex: index,
          createdAt: goal.createdAt,
          updatedAt: goal.createdAt,
        );
        node.validate();
        nodes.add(node);
        outlineKeys[id] = (key: item.key, parentKey: parentKey);
        append(item.children, id, item.key);
      }
    }

    append(outline.nodes, null, null);
    return GoalOutlineCreation(
      goal: goal,
      nodes: List.unmodifiable(nodes),
      outlineKeysByNodeId: Map.unmodifiable(outlineKeys),
    );
  }

  /// 把已校验的大纲节点树追加到已有目标下（可选 parentNodeId）；尚未写入数据库。
  Future<GoalOutlineCreation> prepareOutlineAppend({
    required String goalId,
    required GoalOutlineImport outline,
    String? parentNodeId,
    String? requestId,
  }) async {
    final goal = await _repository.findById(goalId);
    if (goal == null || goal.status == GoalStatus.archived) {
      throw StateError('目标不存在或已归档，无法导入大纲');
    }
    final existingNodes = await _repository.findNodes(goalId);
    final byId = {for (final node in existingNodes) node.id: node};
    int baseDepth = 0;
    if (parentNodeId != null) {
      var cursor = parentNodeId;
      while (true) {
        final node = byId[cursor];
        if (node == null || node.archivedAt != null) {
          throw ArgumentError('指定的父节点不存在或已归档');
        }
        baseDepth++;
        if (baseDepth >= maxGoalNodeDepth) {
          throw ArgumentError('目标大纲最多 $maxGoalNodeDepth 层，无法在该节点下继续添加');
        }
        final next = node.parentNodeId;
        if (next == null) break;
        cursor = next;
      }
    }
    final siblingCounts = <String?, int>{};
    for (final node in existingNodes) {
      siblingCounts[node.parentNodeId] =
          (siblingCounts[node.parentNodeId] ?? 0) + 1;
    }
    final now = DateTime.fromMillisecondsSinceEpoch(
      DateTime.now().millisecondsSinceEpoch,
      isUtc: true,
    );
    final nodes = <GoalNode>[];
    final outlineKeys = <String, ({String key, String? parentKey})>{};
    void append(
      List<GoalImportNode> siblings,
      String? parentId,
      String? parentKey,
      int depth,
    ) {
      if (depth > maxGoalNodeDepth) {
        throw ArgumentError('目标大纲不能超过 $maxGoalNodeDepth 层');
      }
      final startIndex = siblingCounts[parentId] ?? 0;
      for (final (index, item) in siblings.indexed) {
        final id = requestId == null
            ? _uuid.v4()
            : _uuid.v5(Namespace.url.value, '$requestId:outline:${item.key}');
        final node = GoalNode(
          id: id,
          goalId: goal.id,
          parentNodeId: parentId,
          title: item.title,
          description: item.description,
          orderIndex: startIndex + index,
          createdAt: now,
          updatedAt: now,
        );
        node.validate();
        nodes.add(node);
        outlineKeys[id] = (key: item.key, parentKey: parentKey);
        append(item.children, id, item.key, depth + 1);
      }
    }

    append(outline.nodes, parentNodeId, null, baseDepth + 1);
    return GoalOutlineCreation(
      goal: goal,
      nodes: List.unmodifiable(nodes),
      outlineKeysByNodeId: Map.unmodifiable(outlineKeys),
      existingGoal: true,
    );
  }

  /// 一次导入只有一个提交边界；成功后通知列表重读。
  Future<void> importOutline(GoalOutlineCreation request) async {
    await _repository.importOutline(request);
    _notify();
  }

  /// 把节点编辑框的输入整理成固定请求，交回页面保留，尚未保存到数据库。
  GoalNodeCreation prepareNodeCreation({
    required String goalId,
    required String title,
    String? parentNodeId,
    String? description,
    String? requestId,
  }) {
    final request = GoalNodeCreation(
      id: requestId == null
          ? _uuid.v4()
          : _uuid.v5(Namespace.url.value, '$requestId:node'), // 固定请求可按编号核对。
      goalId: goalId,
      parentNodeId: parentNodeId,
      title: title.trim(),
      description: _optionalText(description),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        DateTime.now().millisecondsSinceEpoch,
        isUtc: true,
      ),
    );
    request.validate();
    return request;
  }

  Future<void> createNode(GoalNodeCreation request) async {
    await _repository.createNode(request); // await 等仓储提交成功，失败则直接把异常交回编辑框。
    _notify(); // 成功后向已监听 changes 的页面发送事件，让它们重新查询。
  }

  Future<void> updateNode(
    GoalNode expected, {
    required String title,
    String? description,
    String? operationId,
  }) async {
    await _repository.updateNode(
      expected, // 页面原先读到的节点，用于检查文字是否已被别处修改。
      title: title.trim(),
      description: _optionalText(description),
      operationId: operationId,
    );
    _notify();
  }

  /// 根据页面读到的全部同级节点，把所选节点与前一个或后一个有效节点交换。
  Future<void> moveNode(
    GoalNode node, {
    required List<GoalNode> siblings,
    required bool upward,
  }) async {
    final ordered = List<GoalNode>.of(siblings)
      ..sort((left, right) => left.orderIndex.compareTo(right.orderIndex));
    if (ordered.any(
      (sibling) =>
          sibling.goalId != node.goalId ||
          sibling.parentNodeId != node.parentNodeId,
    )) {
      throw ArgumentError('只能调整同一目标下的同级节点');
    }
    final from = ordered.indexWhere((item) => item.id == node.id);
    if (from < 0 || ordered[from].archivedAt != null) {
      throw StateError('节点已变化，请刷新后重新操作');
    }
    final step = upward ? -1 : 1;
    var to = from + step;
    while (to >= 0 && to < ordered.length && ordered[to].archivedAt != null) {
      to += step; // 归档项占有存储位置，但不会成为界面上的上移/下移目标。
    }
    if (to < 0 || to >= ordered.length) return;
    final expectedIds = [for (final item in ordered) item.id];
    ordered[from] = ordered[to];
    ordered[to] = node;
    await _repository.reorderNodes(
      goalId: node.goalId,
      parentNodeId: node.parentNodeId,
      expectedIds: expectedIds,
      orderedIds: [for (final item in ordered) item.id],
    ); // 仓储将整组新顺序保存，页面不逐条拼接数据库更新。
    _notify();
  }

  Future<void> archiveNode(String id) async {
    await _repository.setNodeArchived(id, archived: true);
    _notify();
  }

  Future<void> restoreNode(String id) async {
    await _repository.setNodeArchived(id, archived: false);
    _notify();
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null); // 控制器仍开放时，向它添加一次无内容的事件。
  }

  Future<void> dispose() => _changes.close(); // 由创建服务的 App 统一释放。

  String? _optionalText(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }
}

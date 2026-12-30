import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../domain/entities/goal_entities.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/repositories/repositories.dart';
import '../local/app_database.dart';
import 'drift_mappers.dart';
import 'drift_mission_repository.dart';

part 'goal_maintenance.dart';

/// 将业务对象与数据库行相互转换，执行目标的真实读写。
class DriftGoalRepository implements GoalRepository {
  DriftGoalRepository(this.database); // App 传入与任务仓储共用的数据库连接。
  final AppDatabase database;

  @override
  Future<GoalMaintenanceProposal> prepareGoalMaintenance(
    String goalId,
    GoalMaintenanceAction action,
    DateTime now,
  ) => database.transaction(
    () async => (await _maintenance(goalId, action, now)).proposal,
  );

  @override
  Future<MaintenanceCommit> applyGoalMaintenance(
    GoalMaintenanceProposal proposal,
    String operationId,
    DateTime now,
  ) => _applyGoalMaintenance(proposal, operationId, now);

  @override
  Future<void> create(Goal goal) async {
    goal.validateForCreation();
    await database.transaction(() async {
      await _lockGoals();
      final existing = await findById(goal.id);
      if (existing == null) {
        await database.into(database.goals).insert(newGoalRow(goal));
      } else if (!existing.matchesCreation(goal)) {
        throw StateError('这个目标编号已经用于其他内容，请重新打开创建页面');
      }
    });
  }

  @override
  Future<List<Goal>> findGoals({GoalFilter filter = GoalFilter.current}) async {
    final query = database.select(database.goals);
    if (filter == GoalFilter.current || filter == GoalFilter.dropped) {
      query.where((row) {
        final dropped = row.status.equals('DROPPED');
        return filter == GoalFilter.dropped ? dropped : dropped.not();
      });
    }
    query.orderBy([
      if (filter == GoalFilter.all)
        (row) => OrderingTerm.asc(row.status.equals('DROPPED')),
      (row) => OrderingTerm.desc(switch (filter) {
        GoalFilter.current => row.createdAt,
        GoalFilter.dropped => row.updatedAt,
        GoalFilter.archived => row.updatedAt,
        GoalFilter.all => row.status.caseMatch(
          when: {const Constant('DROPPED'): row.updatedAt},
          orElse: row.createdAt,
        ),
      }),
      (row) => OrderingTerm.asc(row.id),
    ]);
    final archived = await _archivedGoals();
    return [
      for (final row in await query.get())
        if (filter == GoalFilter.all ||
            (filter == GoalFilter.archived) == archived.contains(row.id))
          _fromRow(row, archived: archived.contains(row.id)),
    ];
  }

  @override
  Future<void> updateGoal(
    Goal expected, {
    required String title,
    String? description,
    String? why,
    int? desireLevel,
    bool updateDesire = false,
    String? operationId,
  }) => _withReceipt(
    operationId,
    'updateGoal',
    expected.id,
    {
      'version': expected.updatedAt.toIso8601String(),
      'title': title,
      'description': description,
      'why': why,
      'desireLevel': desireLevel,
      'updateDesire': updateDesire,
    },
    () => _updateGoal(
      expected,
      title: title,
      description: description,
      why: why,
      desireLevel: updateDesire ? desireLevel : expected.desireLevel,
    ),
  );

  @override
  Future<void> updateNode(
    GoalNode expected, {
    required String title,
    String? description,
    String? operationId,
  }) => _withReceipt(operationId, 'updateGoalNode', expected.id, {
    'version': expected.updatedAt.toIso8601String(),
    'title': title,
    'description': description,
  }, () => _updateNode(expected, title: title, description: description));

  Future<void> _withReceipt(
    String? id,
    String kind,
    String entityId,
    Map<String, Object?> input,
    Future<void> Function() write,
  ) async {
    if (id == null) {
      await write();
      return;
    }
    final fingerprint = sha256
        .convert(
          utf8.encode(jsonEncode({'kind': kind, 'id': entityId, ...input})),
        )
        .toString();
    await database.transaction(() async {
      await _lockGoals();
      final saved = await (database.select(
        database.operationReceipts,
      )..where((row) => row.id.equals(id))).getSingleOrNull();
      if (saved != null) {
        if (saved.kind != kind ||
            saved.entityId != entityId ||
            saved.fingerprint != fingerprint) {
          throw StateError('同一操作编号已用于其他内容');
        }
        return;
      }
      await write();
      final node = kind == 'updateGoalNode'
          ? await findNodeById(entityId)
          : null;
      final goal = kind == 'updateGoal' ? await findById(entityId) : null;
      await database
          .into(database.operationReceipts)
          .insert(
            OperationReceiptsCompanion.insert(
              id: id,
              kind: kind,
              fingerprint: fingerprint,
              entityId: entityId,
              resultJson: jsonEncode({
                'ok': true,
                'operation': kind,
                'goalId': goal?.id ?? node?.goalId,
                if (node != null) 'nodeId': node.id,
                'title': goal?.title ?? node?.title,
                'description': goal?.description ?? node?.description,
                if (goal != null) ...{
                  'why': goal.why,
                  'desireLevel': goal.desireLevel,
                  'status': goal.status.name,
                },
              }),
              createdAt: DateTime.now().toUtc().millisecondsSinceEpoch,
            ),
          );
    });
  }

  Future<void> _updateGoal(
    Goal expected, {
    required String title,
    String? description,
    String? why,
    int? desireLevel,
  }) async {
    if (desireLevel != null && (desireLevel < 1 || desireLevel > 5)) {
      throw ArgumentError('希望程度为1～5');
    }
    if (title.isEmpty ||
        title != title.trim() ||
        (description != null &&
            (description.isEmpty || description != description.trim())) ||
        (why != null && (why.isEmpty || why != why.trim()))) {
      throw ArgumentError('目标文字必须完整填写并去除首尾空白');
    }
    await database.transaction(() async {
      await _lockGoals();
      final current = await findById(expected.id);
      if (current == null) throw StateError('目标不存在，请返回列表刷新');
      if (current.matchesContent(
            title: title,
            description: description,
            why: why,
            desireLevel: desireLevel,
          ) &&
          current.status == expected.status) {
        return; // 上次保存成功但回复丢失时，重试同一内容不会再覆盖或改写时间。
      }
      if (!current.sameVersion(expected)) {
        throw StateError('目标已在其他入口修改，请读取最新内容后再编辑');
      }
      await (database.update(
        database.goals,
      )..where((row) => row.id.equals(expected.id))).write(
        GoalsCompanion(
          title: Value(title),
          description: Value(description),
          why: Value(why),
          desireLevel: Value(desireLevel),
          updatedAt: Value(_nextGoalEditTime(current)),
        ),
      );
    });
  }

  @override
  Future<void> deleteGoal(Goal expected) => database.transaction(() async {
    await _lockGoals();
    final preview = await _maintenance(
      expected.id,
      GoalMaintenanceAction.detach,
      DateTime.now(),
    );
    if (!preview.proposal.goal.sameVersion(expected)) {
      throw StateError('目标已变化，请重新查询');
    }
    await _removeGoal(expected.id);
  });

  Future<void> _removeGoal(String id) async {
    for (final sql in [
      'UPDATE missions SET goal_id=NULL, goal_node_id=NULL WHERE goal_id=?',
      'UPDATE records SET goal_id=NULL, goal_node_id=NULL WHERE goal_id=?',
      'DELETE FROM assistant_notes WHERE goal_id=?',
      'DELETE FROM assistant_skills WHERE goal_id=?',
      'UPDATE assistant_skill_applications SET goal_id=NULL WHERE goal_id=?',
      'UPDATE assistant_sessions SET goal_id=NULL, node_id=NULL WHERE goal_id=?',
      'DELETE FROM import_receipts WHERE goal_id=?',
      'DELETE FROM proactive_inbox WHERE goal_id=?',
    ]) {
      await database.customStatement(sql, [id]);
    }
    await _clearArchive(id);
    final targets = [id, ...(await findNodes(id)).map((n) => n.id)];
    for (final target in targets) {
      await (database.delete(database.analysisJobs)..where(
            (r) =>
                r.targetId.equals(target) &
                r.scope.equals(target == id ? 'goal' : 'node'),
          ))
          .go();
      await (database.delete(database.analysisVersions)..where(
            (r) =>
                r.targetId.equals(target) &
                r.scope.equals(target == id ? 'goal' : 'node'),
          ))
          .go();
    }
    await (database.delete(
      database.goalNodes,
    )..where((r) => r.goalId.equals(id))).go();
    await (database.delete(database.goals)..where((r) => r.id.equals(id))).go();
  }

  @override
  Future<void> setGoalStatus(Goal expected, GoalStatus status) async {
    await database.transaction(() async {
      await _lockGoals();
      final current = await findById(expected.id);
      if (current == null) throw StateError('目标不存在，请返回列表刷新');
      if (current.status == GoalStatus.archived ||
          status == GoalStatus.archived) {
        throw StateError('请使用归档或恢复操作');
      }
      if (current.status == status &&
          current.title == expected.title &&
          current.description == expected.description &&
          current.why == expected.why) {
        return; // 同一状态命令可以安全重试；不修改已有任务或节点。
      }
      if (!current.sameVersion(expected, includeDesire: false)) {
        throw StateError('目标状态已变化，请刷新后重新选择');
      }
      await (database.update(
        database.goals,
      )..where((row) => row.id.equals(expected.id))).write(
        GoalsCompanion(
          status: Value(_statusText(status)),
          updatedAt: Value(_nextGoalEditTime(current)),
        ),
      );
    });
  }

  /// 重建助手请求时，以实际落库的目标创建时刻核对同一事务导入的节点。
  @override
  Future<bool> matchesOutline(GoalOutlineCreation request) =>
      database.transaction(() async {
        final saved = await findById(request.goal.id);
        if (saved == null) return false;
        if (request.existingGoal) {
          return request.matchesNodes(await findNodes(saved.id), saved.createdAt);
        }
        return saved.matchesRequest(request.goal) &&
            request.matchesNodes(await findNodes(saved.id), saved.createdAt);
      });

  @override
  Future<void> importOutline(GoalOutlineCreation request) async {
    final goal = request.goal;
    if (request.nodes.length > GoalImportLimits.nodes) {
      throw ArgumentError('目标大纲最多包含 ${GoalImportLimits.nodes} 个节点');
    }
    if (request.existingGoal) {
      await _importOutlineAppend(request);
      return;
    }
    goal.validateForCreation();
    final ids = <String>{goal.id}; // 导入请求内目标与节点都使用不重复的全局编号。
    final depths = <String, int>{};
    final nextOrder = <String?, int>{};
    for (final node in request.nodes) {
      node.validate();
      if (node.goalId != goal.id ||
          !ids.add(node.id) ||
          (node.parentNodeId != null &&
              !depths.containsKey(node.parentNodeId)) ||
          node.orderIndex != (nextOrder[node.parentNodeId] ?? 0) ||
          node.archivedAt != null ||
          node.createdAt != goal.createdAt ||
          node.updatedAt != goal.createdAt) {
        throw ArgumentError('导入节点的归属、顺序或时间不合法');
      }
      final depth = node.parentNodeId == null
          ? 1
          : depths[node.parentNodeId]! + 1;
      if (depth > maxGoalNodeDepth) {
        throw ArgumentError('目标大纲不能超过 $maxGoalNodeDepth 层');
      }
      depths[node.id] = depth;
      nextOrder[node.parentNodeId] = node.orderIndex + 1;
    }
    await database.transaction(() async {
      await _lockGoals();
      final existing = await findById(goal.id);
      if (existing != null) {
        if (existing.matchesCreation(goal) &&
            request.matchesNodes(await findNodes(goal.id), goal.createdAt)) {
          return; // 成功响应丢失时，原请求重复确认不会再创建。
        }
        throw StateError('这次导入编号已有不同内容，请先确认目标列表');
      }
      await database.into(database.goals).insert(newGoalRow(goal));
      await database.batch(
        (batch) => batch.insertAll(database.goalNodes, [
          for (final node in request.nodes) newNodeRow(node, node.orderIndex),
        ]),
      );
    });
  }

  Future<void> _importOutlineAppend(GoalOutlineCreation request) async {
    final goal = request.goal;
    final incomingIds = <String>{};
    for (final node in request.nodes) {
      node.validate();
      if (node.goalId != goal.id ||
          !incomingIds.add(node.id) ||
          node.archivedAt != null) {
        throw ArgumentError('追加节点的归属或状态不合法');
      }
    }
    await database.transaction(() async {
      await _lockNodes();
      await _requireGoal(goal.id);
      final existingNodes = await _readNodes(goal.id);
      if (request.matchesNodes(existingNodes, goal.createdAt)) {
        return; // 幂等重放：节点已全部落库。
      }
      final existingById = {for (final node in existingNodes) node.id: node};
      for (final node in request.nodes) {
        if (existingById.containsKey(node.id)) {
          throw StateError('这次大纲追加编号已有不同内容，请先核对目标节点');
        }
      }
      final depths = <String, int>{};
      int depthOfExisting(String id) {
        final cached = depths[id];
        if (cached != null) return cached;
        final node = existingById[id];
        if (node == null) throw ArgumentError('父节点不存在');
        final depth = node.parentNodeId == null
            ? 1
            : depthOfExisting(node.parentNodeId!) + 1;
        depths[id] = depth;
        return depth;
      }

      final nextOrder = <String?, int>{};
      for (final node in existingNodes) {
        nextOrder[node.parentNodeId] = (nextOrder[node.parentNodeId] ?? 0) + 1;
      }
      final rows = <GoalNodesCompanion>[];
      for (final node in request.nodes) {
        final parentId = node.parentNodeId;
        final int depth;
        if (parentId == null) {
          depth = 1;
        } else if (depths.containsKey(parentId)) {
          depth = depths[parentId]! + 1;
        } else {
          _requireActiveParent(parentId, existingNodes);
          depth = depthOfExisting(parentId) + 1;
        }
        if (depth > maxGoalNodeDepth) {
          throw ArgumentError('目标大纲不能超过 $maxGoalNodeDepth 层');
        }
        depths[node.id] = depth;
        final order = nextOrder[parentId] ?? 0;
        nextOrder[parentId] = order + 1;
        rows.add(newNodeRow(node, order));
      }
      await database.batch(
        (batch) => batch.insertAll(database.goalNodes, rows),
      );
    });
  }

  Future<void> _lockGoals() =>
      database.customStatement('UPDATE goals SET id = id WHERE 0');

  int _nextGoalEditTime(Goal current) {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final later = current.updatedAt.millisecondsSinceEpoch + 1;
    return now > later ? now : later;
  }

  String _statusText(GoalStatus status) => switch (status) {
    GoalStatus.active => 'ACTIVE',
    GoalStatus.paused => 'PAUSED',
    GoalStatus.achieved => 'ACHIEVED',
    GoalStatus.dropped => 'DROPPED',
    GoalStatus.archived => throw ArgumentError('请使用归档操作'),
  };

  @override
  Future<Goal?> findById(String id) async {
    final row = await (database.select(
      database.goals,
    )..where((row) => row.id.equals(id))).getSingleOrNull();
    return row == null ? null : _fromRow(row, archived: await _isArchived(id));
  }

  @override
  Future<List<GoalNode>> findNodes(String goalId) => _readNodes(goalId);

  @override
  Future<GoalNode?> findNodeById(String id) async {
    final row = await (database.select(
      database.goalNodes,
    )..where((row) => row.id.equals(id))).getSingleOrNull();
    return row == null ? null : _nodeFromRow(row);
  }

  @override
  Future<void> createNode(GoalNodeCreation request) async {
    request.validate();
    await database.transaction(() async {
      await _lockNodes(); // 先取得写权限，再读取同级节点和分配顺序。
      final existing = await findNodeById(request.id);
      if (existing != null) {
        if (existing.matchesRequest(request) &&
            existing.createdAt == request.createdAt) {
          return; // 同一创建请求已经落库，重试不会追加或恢复已归档的节点。
        }
        throw StateError('这个节点编号已经用于其他内容，请重新确认保存结果');
      }
      await _requireGoal(request.goalId);
      final nodes = await _readNodes(request.goalId);
      _requireActiveParent(request.parentNodeId, nodes);
      // 全树深度与导入同一上限；不能经单节点入口绕过大纲层数限制。
      var depth = 1;
      var parentId = request.parentNodeId;
      final byId = {for (final node in nodes) node.id: node};
      while (parentId != null) {
        depth++;
        if (depth > maxGoalNodeDepth) {
          throw ArgumentError('目标大纲最多 $maxGoalNodeDepth 层，请改用更浅的层级');
        }
        parentId = byId[parentId]?.parentNodeId;
      }
      final siblings = nodes.where(
        (node) => node.parentNodeId == request.parentNodeId,
      ); // 同级归档项也算在内，所以新节点总是追加到真实存储顺序末尾。
      await database
          .into(database.goalNodes)
          .insert(newNodeRow(request, siblings.length));
    });
  }

  Future<void> _updateNode(
    GoalNode expected, {
    required String title,
    String? description,
  }) async {
    validateGoalNodeText(title, description);
    await database.transaction(() async {
      await _lockNodes();
      final current = await _requireNode(expected.id);
      if (current.goalId != expected.goalId ||
          current.parentNodeId != expected.parentNodeId) {
        throw StateError('节点归属发生变化，请重新打开后编辑');
      }
      if (current.title == title && current.description == description) {
        return; // 保存成功但响应丢失时，原请求再次提交仍可确认成功。
      }
      if (current.archivedAt != null) throw StateError('请先恢复节点，再编辑内容');
      if (current.title != expected.title ||
          current.description != expected.description) {
        throw StateError('节点已在其他入口修改，请确认最新内容后再保存');
      }
      await (database.update(
        database.goalNodes,
      )..where((row) => row.id.equals(current.id))).write(
        GoalNodesCompanion(
          title: Value(title),
          description: Value(description),
          updatedAt: Value(_editTime([current])),
        ),
      ); // 只更新文字与编辑时刻，不用页面旧对象覆盖排序或归档信息。
    });
  }

  @override
  Future<void> reorderNodes({
    required String goalId,
    required String? parentNodeId,
    required List<String> expectedIds,
    required List<String> orderedIds,
  }) async {
    // 先复制调用者传入的列表，防止等待数据库期间列表又被页面改动。
    final expected = List<String>.of(expectedIds);
    final requested = List<String>.of(orderedIds);
    if (expected.toSet().length != expected.length ||
        requested.toSet().length != requested.length ||
        expected.length != requested.length ||
        !expected.toSet().containsAll(requested)) {
      throw ArgumentError('调序必须包含同一组不重复的同级节点');
    }
    await database.transaction(() async {
      await _lockNodes();
      await _requireGoal(goalId);
      final nodes = await _readNodes(goalId);
      _requireActiveParent(parentNodeId, nodes);
      final siblings = nodes
          .where((node) => node.parentNodeId == parentNodeId)
          .toList();
      final currentIds = siblings.map((node) => node.id).toList();
      if (_sameIds(currentIds, requested)) return; // 同一份目标顺序重复保存不再移动一次。
      if (!_sameIds(currentIds, expected)) {
        throw StateError('同级节点已变化，请按最新顺序重新操作');
      }
      final editedAt = _editTime(siblings);
      for (var index = 0; index < requested.length; index++) {
        await (database.update(
          database.goalNodes,
        )..where((row) => row.id.equals(requested[index]))).write(
          GoalNodesCompanion(
            orderIndex: Value(index),
            updatedAt: Value(editedAt),
          ),
        ); // 整组顺序在同一事务里写入，中途失败会全部回滚。
      }
    });
  }

  @override
  Future<void> setNodeArchived(String id, {required bool archived}) async {
    await database.transaction(() async {
      await _lockNodes();
      final root = await _requireNode(id);
      final nodes = await _readNodes(root.goalId);
      if (!archived) _requireActiveParent(root.parentNodeId, nodes);
      final children = <String?, List<GoalNode>>{};
      for (final node in nodes) {
        (children[node.parentNodeId] ??= []).add(node);
      }
      final subtree = <GoalNode>[];
      final pending = <GoalNode>[root];
      while (pending.isNotEmpty) {
        final node = pending.removeLast();
        subtree.add(node);
        pending.addAll(children[node.id] ?? const []);
      } // 从所选节点往下收集后代；不用递归调用，深层大纲也不会耗尽调用栈。
      final editedAt = _editTime(subtree);
      for (final node in subtree) {
        if ((node.archivedAt != null) == archived) continue;
        await (database.update(
          database.goalNodes,
        )..where((row) => row.id.equals(node.id))).write(
          GoalNodesCompanion(
            archivedAt: Value(archived ? editedAt : null),
            updatedAt: Value(editedAt),
          ),
        ); // 归档和恢复只改节点，保留原顺序，不删除或修改任何任务历史。
      }
    });
  }

  /// 取得 SQLite 写权限，让并发新增、调序和归档逐次校验最新记录。
  Future<void> _lockNodes() =>
      database.customStatement('UPDATE goal_nodes SET id = id WHERE 0');

  Future<void> _requireGoal(String id) async {
    if (await findById(id) == null) throw StateError('目标不存在，请返回目标列表确认');
  }

  Future<GoalNode> _requireNode(String id) async {
    final node = await findNodeById(id);
    if (node == null) throw StateError('节点不存在，请刷新目标路径');
    return node;
  }

  /// 查询一个目标的全部节点，按同级顺序排列，再检查是否能组成有效的树。
  Future<List<GoalNode>> _readNodes(String goalId) async {
    final rows =
        await (database.select(database.goalNodes)
              ..where((row) => row.goalId.equals(goalId))
              ..orderBy([
                (row) => OrderingTerm.asc(row.orderIndex),
                (row) => OrderingTerm.asc(row.id),
              ]))
            .get();
    final nodes = [for (final row in rows) _nodeFromRow(row)];
    _validateNodes(nodes);
    return nodes;
  }

  /// 新建任务只列活跃目标。读取已有归属时按指定编号保留暂停、放弃和归档路径。
  Future<Map<String, MissionGoalChoices>> missionChoices({
    Set<String>? ids,
  }) async {
    if (ids != null && ids.isEmpty) return {};
    final goals = database.goals;
    final nodes = database.goalNodes;
    final query =
        database.select(goals).join([
            leftOuterJoin(nodes, nodes.goalId.equalsExp(goals.id)),
          ])
          ..where(
            ids == null ? goals.status.equals('ACTIVE') : goals.id.isIn(ids),
          )
          ..orderBy([
            OrderingTerm.desc(goals.createdAt),
            OrderingTerm.asc(goals.id),
            OrderingTerm.asc(nodes.orderIndex),
            OrderingTerm.asc(nodes.id),
          ]);
    final choices = <String, MissionGoalChoices>{};
    final archived = await _archivedGoals();
    for (final row in await query.get()) {
      final goal = row.readTable(goals);
      if (ids == null && archived.contains(goal.id)) continue;
      final choice = choices.putIfAbsent(
        goal.id,
        () => MissionGoalChoices(
          goal: _fromRow(goal, archived: archived.contains(goal.id)),
          nodes: [],
        ),
      );
      final node = row.readTableOrNull(nodes);
      if (node != null) choice.nodes.add(_nodeFromRow(node));
    }
    for (final choice in choices.values) {
      _validateNodes(choice.nodes);
    }
    return choices;
  }

  void _validateNodes(List<GoalNode> nodes) {
    final byId = {for (final node in nodes) node.id: node};
    final siblings = <String?, List<GoalNode>>{};
    for (final node in nodes) {
      (siblings[node.parentNodeId] ??= []).add(node);
      final visited = <String>{node.id};
      var parentId = node.parentNodeId;
      while (parentId != null) {
        final parent = byId[parentId];
        if (parent == null || !visited.add(parentId)) {
          throw StateError('节点关系异常，无法安全读取目标路径');
        }
        if (node.archivedAt == null && parent.archivedAt != null) {
          throw StateError('节点归档关系异常，无法安全读取目标路径');
        }
        parentId = parent.parentNodeId;
      }
    }
    for (final group in siblings.values) {
      for (var index = 0; index < group.length; index++) {
        if (group[index].orderIndex != index) {
          throw StateError('节点顺序异常，无法安全读取目标路径');
        }
      }
    }
  }

  /// 从当前目标的节点里查找父节点，拒绝跨目标引用或挂到归档节点下面。
  void _requireActiveParent(String? parentId, List<GoalNode> nodes) {
    if (parentId == null) return;
    for (final node in nodes) {
      if (node.id == parentId) {
        if (node.archivedAt != null) throw StateError('请先恢复父节点，再进行此操作');
        return;
      }
    }
    throw StateError('父节点不存在或属于其他目标，请重新选择');
  }

  int _editTime(Iterable<GoalNode> nodes) {
    var time = DateTime.now().millisecondsSinceEpoch;
    for (final node in nodes) {
      if (node.updatedAt.millisecondsSinceEpoch > time) {
        time = node.updatedAt.millisecondsSinceEpoch;
      }
    }
    return time; // 系统时钟回拨时不把最近编辑时间写到已有编辑时间之前。
  }

  bool _sameIds(List<String> left, List<String> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  GoalNode _nodeFromRow(GoalNodeRow row) => GoalNode(
    id: row.id,
    goalId: row.goalId,
    parentNodeId: row.parentNodeId,
    title: row.title,
    description: row.description,
    orderIndex: row.orderIndex,
    archivedAt: row.archivedAt == null ? null : _utc(row.archivedAt!),
    createdAt: _utc(row.createdAt),
    updatedAt: _utc(row.updatedAt),
  ); // 将数据库中的整数时刻还原为业务对象使用的 DateTime。

  DateTime _utc(int milliseconds) =>
      DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true);

  /// 数据库行进入业务层前，还原枚举与 UTC 时间；页面无需自行转换。
  Goal _fromRow(GoalRow row, {bool archived = false}) => Goal(
    id: row.id,
    title: row.title,
    description: row.description,
    why: row.why,
    desireLevel: row.desireLevel,
    status: archived
        ? GoalStatus.archived
        : switch (row.status) {
            'ACTIVE' => GoalStatus.active,
            'PAUSED' => GoalStatus.paused,
            'ACHIEVED' => GoalStatus.achieved,
            'DROPPED' => GoalStatus.dropped,
            _ => throw FormatException('无法识别目标状态：${row.status}'),
          },
    createdAt: DateTime.fromMillisecondsSinceEpoch(row.createdAt, isUtc: true),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(row.updatedAt, isUtc: true),
  );
}

import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../application/cloud/mission_sync_service.dart';
import '../../application/cloud/mission_sync_task.dart';
import '../../domain/entities/execution_entities.dart';
import '../../domain/entities/mission_entities.dart';
import '../local/app_database.dart';
import '../repositories/drift_mission_repository.dart';
import '../repositories/drift_repository_support.dart';

/// 写入远端版本时，将本地基线与任务领域命令一起提交。
class DriftMissionSyncReplica implements MissionSyncReplica {
  DriftMissionSyncReplica(
    this._repository, {
    required this.server,
    required this.onCommitted,
  }) : _support = DriftRepositorySupport(_repository.database);

  final DriftMissionRepository _repository;
  final DriftRepositorySupport _support;
  final Uri server;
  final void Function() onCommitted;
  AppDatabase get _db => _repository.database;
  static const _uuid = Uuid();
  static const _prefix = 'cloud.missionSync.v1.';
  static const _bindingKey = '${_prefix}account';
  static String _taskKey(String id) => '${_prefix}mission.$id';
  static bool isLocalSetting(Object? key) =>
      key is String && key.startsWith(_prefix);

  @override
  Future<void> bind(String account) => _db.transaction(() async {
    await _support.lock();
    final binding = jsonEncode([server.toString(), account]);
    final previous = await _setting(_bindingKey);
    if (previous == null) {
      await _save(_bindingKey, binding);
    } else if (previous != binding) {
      throw const MissionSyncException(
        '此工作区已关联其他同步账号，请在「云端账号与设备」中重置本机同步绑定后重试',
      );
    }
  });

  @override
  Future<void> unbind() => _db.transaction(() async {
    await _support.lock();
    await (_db.delete(_db.appSettings)
          ..where((row) => row.key.like('$_prefix%')))
        .go();
  });

  @override
  Future<Set<String>> localIds() async {
    final id = _db.missions.id;
    final rows = await (_db.selectOnly(_db.missions)..addColumns([id])).get();
    return {for (final row in rows) row.read(id)!};
  }

  @override
  Future<Map<String, LocalMissionSyncState>> readBatch(List<String> ids) =>
      _db.transaction(() async {
        // 已执行和关联目标的任务仍然存在。跳过详情装配，绝不能当成本机删除。
        final rows = await _support.rows('''
          SELECT m.id, m.goal_id IS NULL AND NOT EXISTS (
            SELECT 1 FROM execution_events e WHERE e.mission_id = m.id
          ) AS candidate
          FROM missions m WHERE m.id IN (${List.filled(ids.length, '?').join(',')})
        ''', ids);
        final existing = {for (final row in rows) row['id'] as String};
        final candidates = [
          for (final row in rows)
            if (row['candidate'] == 1) row['id'] as String,
        ];
        final details = {
          for (final detail in await _repository.findDetailsByIds(candidates))
            detail.mission.id: detail,
        };
        final settings = await (_db.select(
          _db.appSettings,
        )..where((row) => row.key.isIn(ids.map(_taskKey)))).get();
        final progress = {for (final row in settings) row.key: row.value};
        return {
          for (final id in ids)
            id: _state(
              details[id],
              progress[_taskKey(id)],
              exists: existing.contains(id),
            ),
        };
      });

  static ({MissionSyncBaseline? baseline, MissionSyncBaseline? pending})
  _progress(String? progress) {
    final saved = progress == null
        ? null
        : jsonDecode(progress) as Map<String, dynamic>;

    MissionSyncBaseline? decode(String key) {
      final data = saved?[key] as Map<String, dynamic>?;
      return data == null
          ? null
          : (
              revision: data['revision'] as int,
              fingerprint: data['fingerprint'] as String?,
            );
    }

    return (baseline: decode('baseline'), pending: decode('pending'));
  }

  static LocalMissionSyncState _state(
    MissionDetail? detail,
    String? saved, {
    bool? exists,
  }) {
    final progress = _progress(saved);
    return (
      exists: exists ?? (detail != null),
      task: detail == null ? null : MissionSyncTask.tryFromDetail(detail),
      baseline: progress.baseline,
      pending: progress.pending,
    );
  }

  @override
  Future<bool> markPending(
    String id,
    int baseRevision,
    LocalMissionSyncState expected,
  ) => _db.transaction(() async {
    await _support.lock();
    final current = _state(
      await _repository.findDetail(id),
      await _setting(_taskKey(id)),
    );
    if (!_sameState(expected, current)) return false;
    await _saveProgress(id, current.baseline, (
      revision: baseRevision,
      fingerprint: current.task?.fingerprint,
    ));
    return true;
  });

  @override
  Future<void> acknowledge(RemoteMissionSnapshot snapshot) =>
      _db.transaction(() async {
        await _support.lock();
        final current = _progress(await _setting(_taskKey(snapshot.id)));
        if ((current.baseline?.revision ?? 0) > snapshot.revision) return;
        final pending = current.pending;
        // 保留同工作区另一条还未确认的写入意图。
        await _saveProgress(
          snapshot.id,
          _baseline(snapshot),
          pending != null && pending.fingerprint != snapshot.fingerprint
              ? pending
              : null,
        );
      });

  @override
  Future<bool> apply(
    RemoteMissionSnapshot snapshot,
    LocalMissionSyncState expected,
  ) async {
    var changed = false;
    final applied = await _db.transaction(() async {
      await _support.lock();
      final id = snapshot.id;
      final original = await _repository.findDetail(id);
      final current = _state(original, await _setting(_taskKey(id)));
      if (!_sameState(expected, current)) return false;
      if ((current.baseline?.revision ?? 0) > snapshot.revision) return false;
      if (current.baseline?.revision == snapshot.revision) {
        return current.baseline == _baseline(snapshot) &&
            current.task?.fingerprint == snapshot.fingerprint;
      }
      if (current.exists && current.task == null) return false;
      final task = snapshot.task;
      if (task == null) {
        if (current.exists) {
          if (await _hasLocalDependencies(id)) return false;
          final proposal = await _repository.prepareMaintenance(
            action: MissionMaintenanceAction.delete,
            ids: [id],
          );
          await _repository.applyMaintenance(proposal, _uuid.v4());
        }
      } else {
        final created = _utc(task.createdAt);

        if (original != null &&
            (original.mission.createdAt != created ||
                original.schedule.timeZone != task.timeZone ||
                (original.mission.cancelledAt != null &&
                    current.task?.fingerprint != task.fingerprint))) {
          return false;
        }
        if (original == null) {
          await _repository.create(
            MissionCreation(
              mission: Mission(
                id: id,
                title: task.title,
                description: task.description,
                location: task.location,
                why: task.why,
                verificationPolicy: task.verificationPolicy,
                createdAt: created,
                updatedAt: created,
              ),
              scheduleId: _uuid.v4(),
              planId: _uuid.v4(),
              scheduledDate: task.scheduledDate,
              timeZone: task.timeZone,
              plannedDurationMinutes: task.plannedDurationMinutes,
              objective: task.objective,
              steps: task.steps,
              notes: task.notes,
              verificationCriteria: task.verificationCriteria,
            ),
          );
        } else if (original.mission.cancelledAt == null) {
          await _repository.edit(
            original: original,
            input: MissionEditInput(
              title: task.title,
              objective: task.objective,
              scheduledDate: task.scheduledDate,
              plannedDurationMinutes: task.plannedDurationMinutes,
              timePolicy: TimePolicy.flexible,
              content: ExecutionPlanContent(
                steps: task.steps,
                notes: task.notes,
              ),
              verificationPolicy: task.verificationPolicy,
              verificationCriteria: EditValue.replace(
                task.verificationCriteria,
              ),
              description: EditValue.replace(task.description),
              location: EditValue.replace(task.location),
              why: EditValue.replace(task.why),
              operationId: 'sync:$id:${snapshot.revision}',
            ),
          );
        }
        if (task.cancelledAt case final cancelled?) {
          await _repository.applySyncedCancellation(id, _utc(cancelled));
        }
      }
      await _saveProgress(id, _baseline(snapshot), null);
      changed = true;
      return true;
    });
    if (changed) onCommitted();
    return applied;
  }

  Future<bool> _hasLocalDependencies(String id) async {
    final rows = await _support.rows(
      '''
      SELECT 1 FROM missions WHERE source_mission_id = ?
      UNION ALL SELECT 1 FROM assistant_sessions WHERE mission_id = ?
      UNION ALL SELECT 1 FROM operation_receipts
        WHERE entity_id = ? AND kind = 'missionExecutionArchive'
      LIMIT 1
    ''',
      [id, id, id],
    );
    return rows.isNotEmpty;
  }

  static DateTime _utc(int millis) =>
      DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);

  static MissionSyncBaseline _baseline(RemoteMissionSnapshot snapshot) =>
      (revision: snapshot.revision, fingerprint: snapshot.fingerprint);

  static bool _sameState(LocalMissionSyncState a, LocalMissionSyncState b) =>
      a.exists == b.exists &&
      a.task?.fingerprint == b.task?.fingerprint &&
      a.baseline == b.baseline &&
      a.pending == b.pending;

  Future<String?> _setting(String key) async => (await (_db.select(
    _db.appSettings,
  )..where((row) => row.key.equals(key))).getSingleOrNull())?.value;

  Future<void> _saveProgress(
    String id,
    MissionSyncBaseline? baseline,
    MissionSyncBaseline? pending,
  ) {
    Map<String, Object?>? encode(MissionSyncBaseline? value) => value == null
        ? null
        : {'revision': value.revision, 'fingerprint': value.fingerprint};
    return _save(
      _taskKey(id),
      jsonEncode({'baseline': encode(baseline), 'pending': encode(pending)}),
    );
  }

  Future<void> _save(String key, String value) async {
    await _db
        .into(_db.appSettings)
        .insertOnConflictUpdate(
          AppSettingsCompanion.insert(
            key: key,
            value: value,
            updatedAt: _repository.clock().millisecondsSinceEpoch,
          ),
        );
  }
}

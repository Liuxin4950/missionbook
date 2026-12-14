import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/cloud/mission_sync_service.dart';
import 'package:mission_book/application/cloud/mission_sync_task.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/cloud/drift_mission_sync_replica.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';

/// 独立真实库中的一条带备注任务；备注三态是这条回归的观测对象。
Future<void> seedNotesMission(DriftMissionRepository repository) {
  final now = DateTime.utc(2026, 10, 20);
  return repository.create(
    MissionCreation(
      mission: Mission(
        id: 'a',
        title: '整理会议纪要',
        verificationPolicy: VerificationPolicy.optionalEvidence,
        createdAt: now,
        updatedAt: now,
      ),
      schedule: MissionScheduleRevision(
        id: 'a-1',
        missionId: 'a',
        revisionNumber: 1,
        scheduledDate: '2026-10-23',
        timeZone: 'Asia/Shanghai',
        plannedDurationMinutes: 20,
        changedAt: now,
      ),
      plan: ExecutionPlan(
        id: 'a-plan',
        missionId: 'a',
        objective: '原方案不会丢失',
        steps: const ['第一步', '第二步'],
        notes: '原备注',
        createdAt: now,
        updatedAt: now,
      ),
    ),
  );
}

void main() {
  group('任务备注三态编辑真实仓储', () {
    late AppDatabase database;
    late DriftMissionRepository repository;
    late MissionService service;
    late MissionDetail original;

    setUp(() async {
      database = AppDatabase(executor: NativeDatabase.memory());
      repository = DriftMissionRepository(database);
      service = MissionService(repository);
      await seedNotesMission(repository);
      original = (await repository.findDetail('a'))!;
    });
    tearDown(() => database.close());

    Future<MissionDetail> current() async =>
        (await repository.findDetail('a'))!;

    // content 为 null 表示保留原执行方案，其余字段保持快照值避免无关冲突。
    MissionEditInput input({
      ExecutionPlanContent? content,
      String? title,
      String? operationId,
    }) => MissionEditInput(
      title: title ?? original.mission.title,
      objective: original.executionPlan.objective,
      scheduledDate: original.schedule.scheduledDate,
      plannedDurationMinutes: original.schedule.plannedDurationMinutes,
      timePolicy: original.schedule.timePolicy,
      content: content,
      operationId: operationId,
    );

    ExecutionPlanContent content(List<String> steps, String? notes) =>
        ExecutionPlanContent(steps: steps, notes: notes);

    test('未提交 content 时保留原备注', () async {
      await repository.edit(
        original: original,
        input: input(title: '整理会议纪要（保留备注）'),
      );

      final saved = await current();
      expect(saved.mission.title, '整理会议纪要（保留备注）');
      expect(saved.executionPlan.notes, '原备注');
    });

    test('提交 content.notes=null 时清空原备注', () async {
      await repository.edit(
        original: original,
        input: input(content: content(original.executionPlan.steps, null)),
      );

      expect((await current()).executionPlan.notes, isNull);
    });

    test('提交 content.notes 时写入新备注', () async {
      await repository.edit(
        original: original,
        input: input(content: content(original.executionPlan.steps, '新备注')),
      );

      expect((await current()).executionPlan.notes, '新备注');
    });

    test('只改步骤时备注保持原值', () async {
      await repository.edit(
        original: original,
        input: input(content: content(const ['第一步', '第二步', '补充第三步'], '原备注')),
      );

      final saved = await current();
      expect(saved.executionPlan.steps, const ['第一步', '第二步', '补充第三步']);
      expect(saved.executionPlan.notes, '原备注');
    });

    test('同时改步骤并清空备注时两者一起生效', () async {
      await repository.edit(
        original: original,
        input: input(content: content(const ['只保留新步骤'], null)),
      );

      final saved = await current();
      expect(saved.executionPlan.steps, const ['只保留新步骤']);
      expect(saved.executionPlan.notes, isNull);
    });

    test('清空备注经应用服务后落库为空', () async {
      await service.edit(
        original: original,
        input: input(
          content: content(original.executionPlan.steps, null),
          operationId: 'assistant-clear-notes',
        ),
      );

      expect((await current()).executionPlan.notes, isNull);
      final receipt = await repository.findOperationReceipt(
        'assistant-clear-notes',
      );
      expect(receipt?.kind, 'mission_edit');
      expect(receipt?.entityId, 'a');
    });

    test('保留备注与清空备注的幂等指纹不同', () async {
      // 两次都基于同一快照：第一次不产生内容改动，只写回执。
      await repository.edit(
        original: original,
        input: input(operationId: 'keep-notes'),
      );
      await repository.edit(
        original: original,
        input: input(
          content: content(original.executionPlan.steps, null),
          operationId: 'clear-notes',
        ),
      );

      final keep = await repository.findOperationReceipt('keep-notes');
      final clear = await repository.findOperationReceipt('clear-notes');
      expect(keep?.fingerprint, isNotEmpty);
      expect(clear?.fingerprint, isNotEmpty);
      expect(keep?.fingerprint, isNot(clear?.fingerprint));
      expect((await current()).executionPlan.notes, isNull);
    });

    test('同步副本写回 notes=null 时清空本地备注', () async {
      final replica = DriftMissionSyncReplica(
        repository,
        server: Uri.parse('https://missionbook.example.test'),
        onCommitted: () {},
      );
      final state = await replica.read('a');
      final task = MissionSyncTask.tryFromDetail(original);
      expect(task, isNotNull);
      final json = task!.toJson()..['notes'] = null;
      final applied = await replica.apply(
        RemoteMissionSnapshot(
          'a',
          1,
          MissionSyncTask.fromJson(Map<String, dynamic>.from(json)),
        ),
        state,
      );

      expect(applied, isTrue);
      final saved = await current();
      expect(saved.executionPlan.notes, isNull);
      expect(saved.executionPlan.steps, original.executionPlan.steps);
    });

    test('仓储收到空串备注时落库为 null，重复保存不新增排期版本', () async {
      await repository.edit(
        original: original,
        input: input(content: content(original.executionPlan.steps, '')),
      );

      final saved = await current();
      expect(saved.executionPlan.notes, isNull);
      expect(saved.schedule.revisionNumber, 1);
      final notes = await database
          .customSelect(
            'SELECT notes FROM execution_plans WHERE mission_id = ?',
            variables: [Variable.withString('a')],
          )
          .get();
      expect(notes.single.data['notes'], isNull);

      // 同一份空串内容再次保存是幂等空操作，不追加排期版本。
      await repository.edit(
        original: saved,
        input: input(content: content(saved.executionPlan.steps, '')),
      );
      expect((await current()).executionPlan.notes, isNull);
      expect(
        await database.select(database.missionScheduleRevisions).get(),
        hasLength(1),
      );
    });
  });

  test('清空备注后关闭并重开 SQLite 文件仍是空备注', () async {
    final directory = await Directory.systemTemp.createTemp('mission-notes-');
    final file = File('${directory.path}/mission.sqlite');
    try {
      final first = AppDatabase(executor: NativeDatabase(file));
      try {
        final repository = DriftMissionRepository(first);
        await seedNotesMission(repository);
        final original = (await repository.findDetail('a'))!;
        await MissionService(repository).edit(
          original: original,
          input: MissionEditInput(
            title: '重开后的任务',
            objective: original.executionPlan.objective,
            scheduledDate: original.schedule.scheduledDate,
            plannedDurationMinutes: original.schedule.plannedDurationMinutes,
            timePolicy: original.schedule.timePolicy,
            content: ExecutionPlanContent(
              steps: original.executionPlan.steps,
              notes: null,
            ),
          ),
        );
      } finally {
        await first.close();
      }

      final second = AppDatabase(executor: NativeDatabase(file));
      try {
        final detail = (await DriftMissionRepository(second).findDetail('a'))!;
        expect(detail.mission.title, '重开后的任务');
        expect(detail.executionPlan.notes, isNull);
        // 空备注必须是真的落库结果，而不是读回时用默认值补出来。
        final rows = await second
            .customSelect(
              'SELECT notes FROM execution_plans WHERE mission_id = ?',
              variables: [Variable.withString('a')],
            )
            .get();
        expect(rows.single.data['notes'], isNull);
      } finally {
        await second.close();
      }
    } finally {
      await directory.delete(recursive: true);
    }
  });
}

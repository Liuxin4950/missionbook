import 'package:mission_book/domain/entities/record_entities.dart';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/rules/execution_event_rules.dart';

class _ReadTrackingRepository extends DriftMissionRepository {
  _ReadTrackingRepository(super.database, {required super.clock});
  final detailReads = <String>[];
  @override
  Future<MissionDetail?> findDetail(String missionId) {
    detailReads.add(missionId);
    return super.findDetail(missionId);
  }
}

void main() {
  late AppDatabase database;
  late _ReadTrackingRepository repository;
  late MissionService service;
  late DateTime now;
  late DateTime deadline;
  setUp(() {
    now = DateTime.utc(2026, 10, 24);
    deadline = now.add(const Duration(hours: 1));
    database = AppDatabase(executor: NativeDatabase.memory());
    repository = _ReadTrackingRepository(database, clock: () => now);
    service = MissionService(repository, clock: () => now);
  });
  tearDown(() async {
    await service.dispose();
    await database.close();
  });

  Future<void> seed(String id, VerificationPolicy policy) => repository.create(
    MissionCreation(
      mission: Mission(
        id: id,
        title: '材料任务 $id',
        verificationPolicy: policy,
        createdAt: now,
        updatedAt: now,
      ),
      scheduleId: '$id-schedule',
      planId: '$id-plan',
      scheduledDate: '2026-10-24',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 20,
      evidenceDeadlineAt: policy == VerificationPolicy.requiredEvidence
          ? deadline
          : null,
      objective: '理解事务并给出运行结果',
      steps: const [],
      verificationCriteria: policy == VerificationPolicy.requiredEvidence
          ? '提交运行截图或文本解释'
          : null,
    ),
  );

  Future<MissionDetail> detail(String id) async =>
      (await repository.findDetail(id))!;

  Future<ExecutionEvent> act(
    String id,
    ExecutionEventType type, {
    UserReportedResult? report,
    bool? submitOptionalEvidence,
  }) async {
    final current = await detail(id);
    return service.execute(
      service.prepareExecution(
        detail: current,
        type: type,
        report: report,
        submitOptionalEvidence: submitOptionalEvidence,
      ),
    );
  }

  Future<void> finish(
    String id, {
    UserReportedResult report = UserReportedResult.completed,
    bool? submitOptionalEvidence,
  }) async {
    await act(id, ExecutionEventType.start);
    now = now.add(const Duration(minutes: 10));
    await act(id, ExecutionEventType.pause);
    now = now.add(const Duration(minutes: 1));
    await act(
      id,
      ExecutionEventType.end,
      report: report,
      submitOptionalEvidence: submitOptionalEvidence,
    );
  }

  EvidenceDraft text(String id, [String content = '第二次写入失败，两次写入一起回滚。']) =>
      EvidenceDraft(
        id: id,
        type: ContentType.text,
        source: ContentSource.user,
        content: content,
      );

  EvidenceSubmission batch(
    String missionId, {
    String id = 'batch-a',
    List<EvidenceDraft>? items,
  }) => EvidenceSubmission(
    id: id,
    missionId: missionId,
    items: items ?? [text('text-a')],
  );

  test('纯验证策略切换保留排期版本，连带修改截止才追加版本', () async {
    await seed('switch-policy', VerificationPolicy.selfReport);
    final original = await detail('switch-policy');
    Future<void> changePolicy(
      VerificationPolicy policy,
      DateTime? cutoff,
    ) async {
      final current = await detail('switch-policy');
      await service.edit(
        original: current,
        input: MissionEditInput(
          title: current.mission.title,
          objective: current.executionPlan.objective,
          scheduledDate: current.schedule.scheduledDate,
          plannedDurationMinutes: current.schedule.plannedDurationMinutes,
          timePolicy: current.schedule.timePolicy,
          verificationPolicy: policy,
          verificationCriteria: policy == VerificationPolicy.requiredEvidence
              ? const SetValue<String>('提交运行结果')
              : const ClearValue<String>(),
          evidenceDeadlineAt: cutoff == null
              ? const ClearValue<DateTime>()
              : SetValue<DateTime>(cutoff),
        ),
      );
    }

    await changePolicy(VerificationPolicy.optionalEvidence, null);
    final optional = await detail('switch-policy');
    expect(
      optional.mission.verificationPolicy,
      VerificationPolicy.optionalEvidence,
    );
    expect(optional.schedule.id, original.schedule.id);
    expect(optional.schedule.revisionNumber, 1);
    await changePolicy(VerificationPolicy.requiredEvidence, deadline);
    final required = await detail('switch-policy');
    expect(required.schedule.revisionNumber, 2);
    expect(required.schedule.evidenceDeadlineAt, deadline);
    await changePolicy(VerificationPolicy.optionalEvidence, null);
    final cleared = await detail('switch-policy');
    expect(cleared.schedule.revisionNumber, 3);
    expect(cleared.schedule.evidenceDeadlineAt, isNull);
    expect(
      await database.select(database.missionScheduleRevisions).get(),
      hasLength(3),
    );
  });

  test('可选材料直接结束不欠交，关闭后可补充且不重开', () async {
    await seed('optional', VerificationPolicy.optionalEvidence);
    await finish('optional', submitOptionalEvidence: false);
    final saved = await detail('optional');
    expect(saved.phase, MissionPhase.closed);
    expect(saved.evidence, isEmpty);
    expect(saved.mission.evidenceWaivedAt, isNull);
    expect(saved.events.last.submitOptionalEvidence, isFalse);
    expect(await repository.findPendingEvidence(), isEmpty);
    await expectLater(
      repository.submitEvidence(batch('optional')),
      completion(EvidenceSubmissionResult.noDeadline),
    );
  });

  test('选择稍后提交才待补；放弃成功重试保留首次时刻，不改END', () async {
    await seed('optional', VerificationPolicy.optionalEvidence);
    await finish('optional', submitOptionalEvidence: true);
    final before = await detail('optional');
    expect(before.phase, MissionPhase.evidencePending);
    expect(
      (await repository.findPendingEvidence()).single.mission.id,
      'optional',
    );
    now = now.add(const Duration(minutes: 5));
    await repository.skipOptionalEvidence('optional');
    final waived = (await detail('optional')).mission.evidenceWaivedAt;
    now = now.add(const Duration(days: 3));
    await repository.skipOptionalEvidence('optional');
    final after = await detail('optional');
    expect(after.phase, MissionPhase.closed);
    expect(after.mission.evidenceWaivedAt, waived);
    expect(
      after.events.map((event) => event.id),
      before.events.map((event) => event.id),
    );
    expect(after.events.last.occurredAt, before.events.last.occurredAt);
    expect(after.evidence, isEmpty);
  });

  test('文本与图片引用同批原子保存，图片说明可空，END和Focus保持冻结', () async {
    await seed('optional', VerificationPolicy.optionalEvidence);
    await finish('optional', submitOptionalEvidence: true);
    final before = await detail('optional');
    final oldTimes = calculateExecutionTimes(before.events, now);
    now = now.add(const Duration(days: 2));
    final submission = batch(
      'optional',
      items: [
        text('explanation'),
        const EvidenceDraft(
          id: 'screenshot',
          type: ContentType.image,
          source: ContentSource.fileSystem,
          attachmentStorageKey: 'attachments/optional/screenshot.png',
          attachmentFileName: '事务运行结果.png',
          attachmentMimeType: 'image/png',
        ),
      ],
    );
    expect(
      await repository.submitEvidence(submission),
      EvidenceSubmissionResult.noDeadline,
    );
    final after = await detail('optional');
    expect(after.phase, MissionPhase.closed);
    expect(after.evidence, hasLength(2));
    expect(after.evidence.map((item) => item.submissionId).toSet(), {
      'batch-a',
    });
    expect(after.evidence.map((item) => item.submittedAt).toSet(), {now});
    expect(
      after.evidence
          .singleWhere((item) => item.type == ContentType.image)
          .content,
      isNull,
    );
    expect(await repository.referencedAttachmentKeys(), {
      'attachments/optional/screenshot.png',
    });
    expect(
      after.events.map((event) => event.id),
      before.events.map((event) => event.id),
    );
    expect(after.events.last.occurredAt, before.events.last.occurredAt);
    final times = calculateExecutionTimes(after.events, now);
    expect(times.focus, oldTimes.focus);
    expect(times.elapsed, oldTimes.elapsed);
  });

  test('五类材料同批保存；同类修正留旧记录、拒绝分叉，截止后仍可修正', () async {
    await seed('material-types', VerificationPolicy.requiredEvidence);
    await finish('material-types');
    final endId = (await detail('material-types')).events.last.id;
    final first = EvidenceSubmission(
      id: 'first-batch',
      missionId: 'material-types',
      items: [
        text('plain'),
        const EvidenceDraft(
          id: 'code',
          type: ContentType.code,
          source: ContentSource.user,
          content: 'print(1)',
        ),
        const EvidenceDraft(
          id: 'manual',
          type: ContentType.manualRecord,
          source: ContentSource.user,
          content: '手动完成十次练习',
        ),
        const EvidenceDraft(
          id: 'image',
          type: ContentType.image,
          source: ContentSource.camera,
          attachmentStorageKey: 'attachments/material-types/camera.jpg',
          attachmentFileName: '现场照片.jpg',
        ),
        const EvidenceDraft(
          id: 'file',
          type: ContentType.file,
          source: ContentSource.fileSystem,
          attachmentStorageKey: 'attachments/material-types/report.pdf',
          attachmentFileName: '报告.pdf',
        ),
      ],
    );
    expect(
      await repository.submitEvidence(first),
      EvidenceSubmissionResult.submitted,
    );
    final before = await detail('material-types');
    expect(before.effectiveEvidence, hasLength(5));
    final firstAt = before.evidence.first.submittedAt;
    now = deadline.add(const Duration(days: 1));
    const correction = EvidenceCorrection(
      missionId: 'material-types',
      item: EvidenceDraft(
        id: 'code-fixed',
        type: ContentType.code,
        source: ContentSource.user,
        content: 'print(2)',
        supersedesEvidenceId: 'code',
      ),
    );
    final saved = await repository.correctEvidence(correction);
    expect(saved.supersedesEvidenceId, 'code');
    final retried = await repository.correctEvidence(correction);
    expect(retried.id, saved.id);
    expect(retried.submittedAt, saved.submittedAt);
    final after = await detail('material-types');
    expect(after.phase, MissionPhase.closed);
    expect(after.evidence, hasLength(6));
    expect(after.effectiveEvidence, hasLength(5));
    expect(after.effectiveEvidence.any((item) => item.id == 'code'), isFalse);
    expect(
      after.effectiveEvidence.any((item) => item.id == 'code-fixed'),
      isTrue,
    );
    expect(after.evidence.first.submittedAt, firstAt);
    expect(after.events.last.id, endId);
    await expectLater(
      repository.correctEvidence(
        const EvidenceCorrection(
          missionId: 'material-types',
          item: EvidenceDraft(
            id: 'fork',
            type: ContentType.code,
            source: ContentSource.user,
            content: 'print(3)',
            supersedesEvidenceId: 'code',
          ),
        ),
      ),
      throwsA(isA<EvidenceConflict>()),
    );
  });

  test('第二条写入失败时首条也回滚，原稳定批次可重试', () async {
    await seed('optional', VerificationPolicy.optionalEvidence);
    await finish('optional', submitOptionalEvidence: true);
    final submission = batch(
      'optional',
      items: [text('first'), text('second')],
    );
    await database.customStatement(
      "CREATE TRIGGER fail_second_evidence BEFORE INSERT ON evidence_records WHEN NEW.id = 'second' BEGIN SELECT RAISE(ABORT, '模拟第二条保存失败'); END",
    );
    await expectLater(
      repository.submitEvidence(submission),
      throwsA(isA<SqliteException>()),
    );
    expect((await detail('optional')).phase, MissionPhase.evidencePending);
    expect(await database.select(database.evidenceRecords).get(), isEmpty);
    await database.customStatement('DROP TRIGGER fail_second_evidence');
    expect(
      await repository.submitEvidence(submission),
      EvidenceSubmissionResult.noDeadline,
    );
    expect((await detail('optional')).evidence, hasLength(2));
  });

  test('成功响应丢失后的重试不重复、不改时刻；同编号换内容拒绝', () async {
    await seed('optional', VerificationPolicy.optionalEvidence);
    await finish('optional', submitOptionalEvidence: true);
    final submission = batch('optional');
    await repository.submitEvidence(submission);
    final submittedAt = (await detail('optional')).evidence.single.submittedAt;
    now = now.add(const Duration(days: 10));
    expect(
      await repository.submitEvidence(submission),
      EvidenceSubmissionResult.noDeadline,
    );
    final saved = (await detail('optional')).evidence;
    expect(saved, hasLength(1));
    expect(saved.single.submittedAt, submittedAt);
    await expectLater(
      repository.submitEvidence(
        batch('optional', items: [text('text-a', '同编号不同内容')]),
      ),
      throwsA(isA<EvidenceConflict>()),
    );
    expect(
      (await detail('optional')).evidence.single.content,
      submission.items.single.content,
    );
  });

  test('同一批次编号不能挪到另一任务', () async {
    await seed('a', VerificationPolicy.optionalEvidence);
    await finish('a', submitOptionalEvidence: true);
    await seed('b', VerificationPolicy.optionalEvidence);
    await finish('b', submitOptionalEvidence: true);
    await repository.submitEvidence(batch('a'));
    await expectLater(
      repository.submitEvidence(batch('b', items: [text('text-b')])),
      throwsA(isA<EvidenceConflict>()),
    );
    expect((await detail('b')).phase, MissionPhase.evidencePending);
    expect((await detail('b')).evidence, isEmpty);
  });

  test('提交与放弃并发按先后关闭，放弃后材料作为补充保留', () async {
    for (final submitFirst in [true, false]) {
      final id = submitFirst ? 'submit-first' : 'skip-first';
      await seed(id, VerificationPolicy.optionalEvidence);
      await finish(id, submitOptionalEvidence: true);
      final actions = <Future<void> Function()>[
        () async {
          await repository.submitEvidence(
            batch(id, id: 'batch-$id', items: [text('text-$id')]),
          );
        },
        () => repository.skipOptionalEvidence(id),
      ];
      final outcomes = await Future.wait([
        for (final action in submitFirst ? actions : actions.reversed)
          action().then(
            (_) => true,
            onError: (Object error) {
              expect(error, isA<EvidenceConflict>());
              return false;
            },
          ),
      ]);
      expect(
        outcomes.where((success) => success).length,
        inInclusiveRange(1, 2),
      );
      final saved = await detail(id);
      expect(saved.phase, MissionPhase.closed);
      expect(saved.evidence, isNotEmpty);
    }
  });

  test('两个独立SQLite连接竞争提交和放弃，材料保留且关闭结果一致', () async {
    await seed('race', VerificationPolicy.optionalEvidence);
    final source = await detail('race');
    final directory = await Directory.systemTemp.createTemp(
      'mission_evidence_race_',
    );
    final file = File('${directory.path}/race.sqlite');
    final first = AppDatabase(
      executor: NativeDatabase.createInBackground(file),
    );
    final second = AppDatabase(
      executor: NativeDatabase.createInBackground(file),
    );
    final firstRepository = DriftMissionRepository(first, clock: () => now);
    final secondRepository = DriftMissionRepository(second, clock: () => now);
    try {
      await firstRepository.create(
        MissionCreation(
          mission: source.mission,
          scheduleId: source.schedule.id,
          planId: source.executionPlan.id,
          scheduledDate: source.schedule.scheduledDate,
          timeZone: source.schedule.timeZone,
          plannedDurationMinutes: source.schedule.plannedDurationMinutes,
          timePolicy: source.schedule.timePolicy,
          fixedStartAt: source.schedule.fixedStartAt,
          evidenceDeadlineAt: source.schedule.evidenceDeadlineAt,
          objective: source.executionPlan.objective,
          steps: source.executionPlan.steps,
          verificationCriteria: source.executionPlan.verificationCriteria,
          notes: source.executionPlan.notes,
        ),
      );
      await first.customStatement('PRAGMA busy_timeout = 5000');
      await second.customStatement('PRAGMA busy_timeout = 5000');
      Future<void> localAct(
        ExecutionEventType type, {
        UserReportedResult? report,
        bool? evidence,
      }) async {
        final current = (await firstRepository.findDetail('race'))!;
        await firstRepository.execute(
          service.prepareExecution(
            detail: current,
            type: type,
            report: report,
            submitOptionalEvidence: evidence,
          ),
        );
      }

      await localAct(ExecutionEventType.start);
      await localAct(
        ExecutionEventType.end,
        report: UserReportedResult.completed,
        evidence: true,
      );
      Future<bool> result(Future<Object?> operation) async {
        try {
          await operation;
          return true;
        } on EvidenceConflict {
          return false;
        }
      }

      final outcomes = await Future.wait([
        result(firstRepository.submitEvidence(batch('race'))),
        result(secondRepository.skipOptionalEvidence('race')),
      ]);
      expect(
        outcomes.where((success) => success).length,
        inInclusiveRange(1, 2),
      );
      final saved = (await firstRepository.findDetail('race'))!;
      expect(saved.phase, MissionPhase.closed);
      expect(saved.evidence, isNotEmpty);
    } finally {
      await first.close();
      await second.close();
      await directory.delete(recursive: true);
    }
  });

  test('强制材料截止前可提交，之后补算不再产生超时', () async {
    await seed('required', VerificationPolicy.requiredEvidence);
    await finish('required');
    now = deadline.subtract(const Duration(milliseconds: 1));
    expect(
      await repository.submitEvidence(batch('required')),
      EvidenceSubmissionResult.submitted,
    );
    now = deadline.add(const Duration(days: 1));
    expect(await repository.reconcileEvidenceDeadlines(), 0);
    final saved = await detail('required');
    expect(saved.phase, MissionPhase.closed);
    expect(saved.failures, isEmpty);
    expect(
      saved.evidence.single.submittedAt,
      deadline.subtract(const Duration(milliseconds: 1)),
    );
    expect(await repository.findPendingEvidence(), isEmpty);
  });

  test('恰等于截止时保留超时并保存补充材料，重复提交和补算不重复', () async {
    await seed('required', VerificationPolicy.requiredEvidence);
    await finish('required');
    now = deadline;
    expect(
      await repository.submitEvidence(batch('required')),
      EvidenceSubmissionResult.deadlineMissed,
    );
    final first = await detail('required');
    expect(first.phase, MissionPhase.closed);
    expect(first.evidence, hasLength(1));
    expect(first.events.last.userReportedResult, UserReportedResult.completed);
    expect(first.failures.single.trigger, 'EVIDENCE_DEADLINE_MISSED');
    expect(first.failures.single.occurredAt, deadline);
    expect(first.failures.single.createdAt, deadline);
    expect(await repository.findPendingEvidence(), isEmpty);
    now = now.add(const Duration(days: 1));
    expect(
      await repository.submitEvidence(batch('required')),
      EvidenceSubmissionResult.deadlineMissed,
    );
    expect(await repository.reconcileEvidenceDeadlines(), 0);
    expect((await detail('required')).failures.single.createdAt, deadline);
  });

  test('晚于截止的END与超时同事务，失败整体回滚，原结束命令能重试', () async {
    await seed('required', VerificationPolicy.requiredEvidence);
    await act('required', ExecutionEventType.start);
    await act('required', ExecutionEventType.pause);
    now = deadline.add(const Duration(minutes: 5));
    final command = service.prepareExecution(
      detail: await detail('required'),
      type: ExecutionEventType.end,
      report: UserReportedResult.completed,
    );
    await database.customStatement(
      "CREATE TRIGGER fail_deadline BEFORE INSERT ON failure_records WHEN NEW.\"trigger\" = 'EVIDENCE_DEADLINE_MISSED' BEGIN SELECT RAISE(ABORT, '模拟超时记录写入失败'); END",
    );
    await expectLater(
      repository.execute(command),
      throwsA(isA<SqliteException>()),
    );
    expect((await detail('required')).phase, MissionPhase.paused);
    expect((await detail('required')).events, hasLength(2));
    expect(await database.select(database.failureRecords).get(), isEmpty);
    await database.customStatement('DROP TRIGGER fail_deadline');
    final end = await repository.execute(command);
    final saved = await detail('required');
    expect(saved.phase, MissionPhase.closed);
    expect(saved.events.last.userReportedResult, UserReportedResult.completed);
    expect(saved.failures.single.occurredAt, end.occurredAt);
    expect(saved.failures.single.createdAt, now);
  });

  test('补算只处理已完成且待补的强制任务，不碰未开始/暂停/未完成', () async {
    await seed('not-started', VerificationPolicy.requiredEvidence);
    await seed('paused', VerificationPolicy.requiredEvidence);
    await act('paused', ExecutionEventType.start);
    await act('paused', ExecutionEventType.pause);
    await seed('not-completed', VerificationPolicy.requiredEvidence);
    await finish('not-completed', report: UserReportedResult.notCompleted);
    await seed('pending', VerificationPolicy.requiredEvidence);
    await finish('pending');
    await seed('running', VerificationPolicy.requiredEvidence);
    await act('running', ExecutionEventType.start);
    now = deadline.add(const Duration(hours: 2));
    repository.detailReads.clear();
    expect(await repository.reconcileEvidenceDeadlines(), 1);
    expect(repository.detailReads, ['pending']);
    repository.detailReads.clear();
    expect(await repository.reconcileEvidenceDeadlines(), 0);
    // 终态历史与仍在执行的任务不再每次补算都重建详情。
    expect(repository.detailReads, isEmpty);
    expect((await detail('not-started')).phase, MissionPhase.notStarted);
    expect((await detail('not-started')).failures, isEmpty);
    expect((await detail('paused')).phase, MissionPhase.paused);
    expect((await detail('paused')).failures, isEmpty);
    expect((await detail('running')).phase, MissionPhase.running);
    expect((await detail('running')).failures, isEmpty);
    expect(
      (await detail('not-completed')).failures.single.trigger,
      'USER_MARKED_NOT_COMPLETED',
    );
    final timedOut = await detail('pending');
    expect(timedOut.failures.single.occurredAt, deadline);
    expect(timedOut.failures.single.createdAt, now);
    expect(timedOut.phase, MissionPhase.closed);
  });

  test('强制材料不提供跳过；任意策略未完成均保留失败且允许补充', () async {
    for (final policy in VerificationPolicy.values) {
      final id = policy.name;
      await seed(id, policy);
      await finish(id, report: UserReportedResult.notCompleted);
      final saved = await detail(id);
      expect(saved.phase, MissionPhase.closed);
      expect(saved.failures.single.trigger, 'USER_MARKED_NOT_COMPLETED');
      expect(saved.events.last.submitOptionalEvidence, isNull);
      await expectLater(
        repository.submitEvidence(
          batch(id, id: 'batch-$id', items: [text('text-$id')]),
        ),
        completion(
          policy == VerificationPolicy.requiredEvidence
              ? EvidenceSubmissionResult.submitted
              : EvidenceSubmissionResult.noDeadline,
        ),
      );
      await expectLater(
        repository.skipOptionalEvidence(id),
        throwsA(isA<EvidenceConflict>()),
      );
    }
  });

  test('可选材料的END重试保留选择，同编号更改选择冲突', () async {
    await seed('optional', VerificationPolicy.optionalEvidence);
    await act('optional', ExecutionEventType.start);
    final current = await detail('optional');
    final command = service.prepareExecution(
      detail: current,
      type: ExecutionEventType.end,
      report: UserReportedResult.completed,
      submitOptionalEvidence: true,
    );
    final first = await repository.execute(command);
    now = now.add(const Duration(hours: 2));
    expect((await repository.execute(command)).occurredAt, first.occurredAt);
    expect((await detail('optional')).phase, MissionPhase.evidencePending);
    await expectLater(
      repository.execute(
        ExecutionCommand(
          id: command.id,
          missionId: command.missionId,
          expectedSequence: command.expectedSequence,
          type: command.type,
          userReportedResult: command.userReportedResult,
          submitOptionalEvidence: false,
        ),
      ),
      throwsA(isA<ExecutionConflict>()),
    );
  });
  test('普通查询不落超时事实，显式维护查询才结算', () async {
    await seed('pure-reads', VerificationPolicy.requiredEvidence);
    await finish('pure-reads');
    now = deadline.add(const Duration(minutes: 1));
    expect(
      (await service.findDetail(missionId: 'pure-reads'))!.phase,
      MissionPhase.evidencePending,
    );
    await service.reader.findFinishedPage();
    await service.reader.findAllDetails();
    await service.findScheduledOn(scheduledDate: '2026-10-24');
    expect(await database.select(database.failureRecords).get(), isEmpty);
    expect(
      (await service.findDetailAndReconcile(missionId: 'pure-reads'))!.phase,
      MissionPhase.closed,
    );
    expect(await database.select(database.failureRecords).get(), hasLength(1));
  });

  test('截止后提交和同批重试都返回超时回执，先补算也不丢失结果', () async {
    for (final reconcileFirst in [false, true]) {
      final id = 'late-sticky-$reconcileFirst';
      now = deadline.subtract(const Duration(hours: 1));
      await seed(id, VerificationPolicy.requiredEvidence);
      await finish(id);
      now = deadline.add(const Duration(minutes: 1));
      if (reconcileFirst) await service.reconcileEvidenceDeadlines();
      final submission = EvidenceSubmission(
        id: '$id-batch',
        missionId: id,
        items: [text('$id-text')],
      );
      expect(
        await repository.submitEvidence(submission),
        EvidenceSubmissionResult.deadlineMissed,
      );
      expect(
        await repository.submitEvidence(submission),
        EvidenceSubmissionResult.deadlineMissed,
      );
      final saved = await detail(id);
      expect(saved.evidence, hasLength(1));
      expect(saved.failures, hasLength(1));
    }
  });

  test('系统回拨不能伪造新材料，执行前材料和已成功批次仍可重试', () async {
    await seed('clock-rollback', VerificationPolicy.requiredEvidence);
    final beforeStart = batch(
      'clock-rollback',
      id: 'batch-before-start',
      items: [text('before-start')],
    );
    now = now.subtract(const Duration(seconds: 1));
    expect(
      await repository.submitEvidence(beforeStart),
      EvidenceSubmissionResult.submitted,
    );

    final startedAt = (await act(
      'clock-rollback',
      ExecutionEventType.start,
    )).occurredAt;
    final duringExecution = batch(
      'clock-rollback',
      id: 'batch-during-execution',
      items: [text('during-execution')],
    );
    now = startedAt.subtract(const Duration(seconds: 1));
    await expectLater(
      repository.submitEvidence(duringExecution),
      throwsA(isA<EvidenceConflict>()),
    );
    expect((await detail('clock-rollback')).evidence, hasLength(1));

    now = startedAt;
    expect(
      await repository.submitEvidence(duringExecution),
      EvidenceSubmissionResult.submitted,
    );
    expect(
      await repository.submitEvidence(duringExecution),
      EvidenceSubmissionResult.submitted,
    );

    final endedAt = (await act(
      'clock-rollback',
      ExecutionEventType.end,
      report: UserReportedResult.completed,
    )).occurredAt;
    final afterEnd = batch(
      'clock-rollback',
      id: 'batch-after-end',
      items: [text('after-end')],
    );
    now = endedAt.subtract(const Duration(seconds: 1));
    await expectLater(
      repository.submitEvidence(afterEnd),
      throwsA(isA<EvidenceConflict>()),
    );
    expect((await detail('clock-rollback')).evidence, hasLength(2));

    now = endedAt;
    expect(
      await repository.submitEvidence(afterEnd),
      EvidenceSubmissionResult.submitted,
    );
    final saved = await detail('clock-rollback');
    expect(saved.evidence, hasLength(3));
    expect(saved.phase, MissionPhase.closed);
    expect(saved.failures, isEmpty);
  });

  test('附件材料只改说明沿用原件，换文件才新建来源记录', () async {
    await seed('attach-fix', VerificationPolicy.optionalEvidence);
    await finish('attach-fix', submitOptionalEvidence: true);
    const key = 'attachments/attach-fix/photo.jpg';
    await repository.submitEvidence(
      EvidenceSubmission(
        id: 'batch-attach',
        missionId: 'attach-fix',
        items: const [
          EvidenceDraft(
            id: 'image-a',
            type: ContentType.image,
            source: ContentSource.fileSystem,
            attachmentStorageKey: key,
            attachmentFileName: '照片.jpg',
            attachmentMimeType: 'image/jpeg',
            content: '原说明',
          ),
        ],
      ),
    );
    expect(await database.select(database.records).get(), hasLength(1));

    now = now.add(const Duration(minutes: 5));
    const captionOnly = EvidenceCorrection(
      missionId: 'attach-fix',
      item: EvidenceDraft(
        id: 'image-b',
        type: ContentType.image,
        source: ContentSource.fileSystem,
        attachmentStorageKey: key,
        attachmentFileName: '照片.jpg',
        attachmentMimeType: 'image/jpeg',
        content: '只改说明',
        supersedesEvidenceId: 'image-a',
      ),
    );
    final saved = await repository.correctEvidence(captionOnly);
    expect(saved.supersedesEvidenceId, 'image-a');
    expect((await repository.correctEvidence(captionOnly)).id, 'image-b');

    final afterCaption = await detail('attach-fix');
    expect(afterCaption.evidence, hasLength(2));
    expect(afterCaption.effectiveEvidence.single.id, 'image-b');
    expect(afterCaption.effectiveEvidence.single.content, '只改说明');
    expect(afterCaption.evidence.last.sourceRecordId, isNull);
    expect(afterCaption.phase, MissionPhase.closed);
    // 沿用原件不产生新的来源记录，原记录仍持有同一附件键。
    final records = await database.select(database.records).get();
    expect(records, hasLength(1));
    expect(records.single.attachmentStorageKey, key);

    now = now.add(const Duration(minutes: 5));
    final replaced = await repository.correctEvidence(
      const EvidenceCorrection(
        missionId: 'attach-fix',
        item: EvidenceDraft(
          id: 'image-c',
          type: ContentType.image,
          source: ContentSource.fileSystem,
          attachmentStorageKey: 'attachments/attach-fix/other.jpg',
          attachmentFileName: '新照片.jpg',
          attachmentMimeType: 'image/jpeg',
          supersedesEvidenceId: 'image-b',
        ),
      ),
    );
    expect(replaced.attachmentStorageKey, 'attachments/attach-fix/other.jpg');
    final afterReplace = await detail('attach-fix');
    expect(afterReplace.evidence, hasLength(3));
    expect(afterReplace.effectiveEvidence.single.id, 'image-c');
    expect(await database.select(database.records).get(), hasLength(2));
  });
}

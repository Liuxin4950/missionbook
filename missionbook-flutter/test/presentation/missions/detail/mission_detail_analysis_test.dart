import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'package:mission_book/application/analysis/analysis_service.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/records/record_service.dart';
import 'package:mission_book/core/theme/app_tokens.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/analysis/drift_analysis_store.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/data/repositories/drift_record_repository.dart';
import 'package:mission_book/domain/entities/record_entities.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/presentation/missions/detail/mission_detail_content.dart';
import 'package:mission_book/presentation/missions/detail/mission_detail_page.dart';
import 'package:mission_book/presentation/missions/execution/mission_execution_page.dart';
import 'package:mission_book/presentation/records/analysis/analysis_panel.dart';
import 'package:mission_book/presentation/records/shared/record_shared.dart';
import 'package:mission_book/presentation/widgets/app_chrome.dart';

import '../../../support/service_fixtures.dart';

void main() {
  setUpAll(tzdata.initializeTimeZones);

  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  late RecordService records;
  late AnalysisService analysis;
  late DateTime now;
  late String missionId;
  late String date;

  setUp(() async {
    now = DateTime.utc(2030, 1, 1, 6);
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(database, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(database));
    records = RecordService(
      DriftRecordRepository(database, clock: () => now),
      missions,
    );
    analysis = AnalysisService(
      store: DriftAnalysisStore(database),
      mainBusy: () => false,
      model: (prompt, {imageKey, mime, json = false}) async {
        const summary = '根据执行报告生成的任务评价';
        if (!json) return summary;
        final ids =
            jsonDecode(
                  RegExp(
                    r'"availableRefIds":(\[[^\]]+\])',
                  ).firstMatch(prompt)!.group(1)!,
                )
                as List;
        final material = ids
            .where((id) => id != 'report' && id != 'criteria')
            .firstOrNull;
        final refs = [material ?? 'report'];
        return jsonEncode({
          'summary': summary,
          'evidenceStatus': material == null
              ? 'self_report_accepted'
              : 'evidence_backed',
          'criteriaChecks': [
            {
              'criterion': '完成练习',
              'basis': '已提交',
              'status': 'supported',
              'refIds': refs,
            },
          ],
          'missingInfo': <String>[],
          'refIds': refs,
        });
      },
    );
    final local = tz.TZDateTime.from(now, tz.getLocation('Asia/Shanghai'));
    date =
        '${local.year}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
    await createMissionForTest(
      missions,
      title: '评价任务',
      scheduledDate: date,
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 20,
    );
    missionId = (await missions.findScheduledOn(
      scheduledDate: date,
    )).single.mission.id;
  });

  tearDown(() async {
    await analysis.dispose();
    await goals.dispose();
    await missions.dispose();
    await database.close();
  });

  Future<void> closeMission() async {
    final detail = (await missions.findDetail(missionId: missionId))!;
    await missions.execute(
      missions.prepareExecution(detail: detail, type: ExecutionEventType.start),
    );
    final started = (await missions.findDetail(missionId: missionId))!;
    await missions.execute(
      missions.prepareExecution(
        detail: started,
        type: ExecutionEventType.end,
        report: UserReportedResult.completed,
      ),
    );
  }

  Widget app(Widget child, {bool withRecords = false}) => MaterialApp(
    theme: AppTheme.light,
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: withRecords
        ? (_, navigator) => RecordScope(
            service: records,
            analysis: analysis,
            child: navigator!,
          )
        : null,
    home: child,
  );

  void useLargeSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('内容插槽在材料区之后按段间距渲染', (tester) async {
    useLargeSurface(tester);
    final detail = (await missions.findDetail(missionId: missionId))!;
    await tester.pumpWidget(
      app(
        MissionDetailContent(
          detail: detail,
          actionFeedback: const SizedBox.shrink(),
          materialSection: const SizedBox(key: Key('materials'), height: 80),
          analysisSection: const SizedBox(key: Key('analysis'), height: 80),
          footer: null,
          isCancelling: false,
        ),
      ),
    );

    expect(find.byKey(const Key('analysis')), findsOneWidget);
    final gap =
        tester.getTopLeft(find.byKey(const Key('analysis'))).dy -
        tester.getBottomLeft(find.byKey(const Key('materials'))).dy;
    expect(gap, AppMetrics.sectionGap);
  });

  testWidgets('没有插槽时不渲染评价区', (tester) async {
    useLargeSurface(tester);
    final detail = (await missions.findDetail(missionId: missionId))!;
    await tester.pumpWidget(
      app(
        MissionDetailContent(
          detail: detail,
          actionFeedback: const SizedBox.shrink(),
          footer: null,
          isCancelling: false,
        ),
      ),
    );

    expect(find.byType(AnalysisPanel), findsNothing);
    expect(find.byKey(const Key('analysis')), findsNothing);
  });

  testWidgets('已结束且记录服务可用时内联任务评价；助手缺失只隐藏调整按钮', (tester) async {
    await closeMission();
    useLargeSurface(tester);
    await tester.pumpWidget(
      app(
        RecordScope(
          service: records,
          analysis: analysis,
          child: MissionDetailPage(
            missionId: missionId,
            missionService: missions,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      (await missions.findDetail(missionId: missionId))!.phase,
      MissionPhase.closed,
    );
    final panel = tester.widget<AnalysisPanel>(find.byType(AnalysisPanel));
    expect(panel.scope, AnalysisScope.mission);
    expect(panel.id, missionId);
    expect(panel.initiallyExpanded, isTrue);
    expect(find.text('按这次评价调整后续计划'), findsNothing);
    expect(find.byKey(const Key('mission-analysis-replan')), findsNothing);
  });

  testWidgets('没有记录服务时已结束详情不渲染评价区', (tester) async {
    await closeMission();
    useLargeSurface(tester);
    await tester.pumpWidget(
      app(MissionDetailPage(missionId: missionId, missionService: missions)),
    );
    await tester.pumpAndSettle();

    expect(
      (await missions.findDetail(missionId: missionId))!.phase,
      MissionPhase.closed,
    );
    expect(find.byType(AnalysisPanel), findsNothing);
    expect(find.byKey(const Key('mission-analysis-replan')), findsNothing);
  });

  for (final policy in [
    VerificationPolicy.selfReport,
    VerificationPolicy.requiredEvidence,
  ]) {
    testWidgets('提交完成报告后在 ${policy.name} 结果页直接更新任务评价', (tester) async {
      useLargeSurface(tester);
      if (policy == VerificationPolicy.requiredEvidence) {
        await createMissionForTest(
          missions,
          title: '需提交材料的任务',
          scheduledDate: date,
          timeZone: 'Asia/Shanghai',
          plannedDurationMinutes: 20,
          verificationPolicy: policy,
          verificationCriteria: '提交练习结果',
          evidenceDeadlineAt: now.add(const Duration(hours: 1)),
        );
        missionId = (await missions.findScheduledOn(scheduledDate: date))
            .singleWhere(
              (detail) => detail.mission.verificationPolicy == policy,
            )
            .mission
            .id;
      }

      final detail = (await missions.findDetail(missionId: missionId))!;
      await missions.execute(
        missions.prepareExecution(
          detail: detail,
          type: ExecutionEventType.start,
        ),
      );
      final started = (await missions.findDetail(missionId: missionId))!;
      await tester.pumpWidget(
        app(
          MissionExecutionPage(
            detail: started,
            service: missions,
            clock: () => now,
          ),
          withRecords: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AnalysisPanel), findsNothing);
      for (final key in [
        'execution-end',
        'report-completed',
        'report-confirm',
      ]) {
        final button = find.byKey(Key(key));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      final needsEvidence = policy == VerificationPolicy.requiredEvidence;
      expect(
        (await missions.findDetail(missionId: missionId))!.phase,
        needsEvidence ? MissionPhase.evidencePending : MissionPhase.closed,
      );
      final result = find.byKey(
        Key(
          needsEvidence ? 'mission-evidence-workspace' : 'mission-record-page',
        ),
      );
      final panel = find.descendant(
        of: result,
        matching: find.byType(AnalysisPanel),
      );
      expect(panel, findsOneWidget);
      expect(tester.widget<AnalysisPanel>(panel).id, missionId);
      if (needsEvidence) {
        expect(find.text('等待材料 · 提交后自动验收'), findsOneWidget);
        await analysis.drain();
        await tester.pumpAndSettle();
        expect(find.text('根据执行报告生成的任务评价'), findsNothing);
        await records.save(
          const RecordDraft(
            id: 'required-material-1',
            type: ContentType.text,
            source: ContentSource.user,
            content: '练习结果已完成提交',
          ),
          missionId: missionId,
        );
        await tester.pumpAndSettle();
      } else {
        expect(find.text('自动总结 · 已排队'), findsOneWidget);
      }

      try {
        await analysis.drain();
        await tester.pumpAndSettle();
        expect(find.text('根据执行报告生成的任务评价'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(analysis.dispose);
      }
    });
  }

  testWidgets('评价失败时提示与按钮不再贴在一起，卡片底部不堆空白', (tester) async {
    final failing = AnalysisService(
      store: DriftAnalysisStore(database),
      mainBusy: () => false,
      model: (prompt, {imageKey, mime, json = false}) async =>
          throw StateError('模拟模型不可用'),
    );
    addTearDown(failing.dispose);
    await closeMission();
    useLargeSurface(tester);
    await tester.pumpWidget(
      app(
        RecordScope(
          service: records,
          analysis: failing,
          child: MissionDetailPage(
            missionId: missionId,
            missionService: missions,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final button = find.byKey(Key('generate-summary-mission-$missionId'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    try {
      await failing.drain();
      await tester.pumpAndSettle();
      final notice = find.byKey(const Key('analysis-error-notice'));
      expect(notice, findsOneWidget);
      expect(find.text('网络或模型配置异常'), findsOneWidget);
      final card = find
          .ancestor(
            of: find.byType(AnalysisPanel),
            matching: find.byType(AppSectionCard),
          )
          .first;
      // 提示与按钮之间留一档间距，不再贴在一起。
      expect(
        tester.getTopLeft(button).dy - tester.getBottomLeft(notice).dy,
        greaterThanOrEqualTo(AppMetrics.spaceSm),
      );
      // 按钮下方的留白不超过卡片内边距加一档间距。
      expect(
        tester.getBottomLeft(card).dy - tester.getBottomLeft(button).dy,
        lessThanOrEqualTo(AppMetrics.spaceLg),
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(failing.dispose);
    }
  });
}

import 'package:mission_book/application/attachments/attachment_coordinator.dart';
import 'package:mission_book/domain/entities/record_entities.dart';
import 'package:mission_book/presentation/missions/evidence/formal_evidence_section.dart';
import '../../../support/me_fakes.dart';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/attachments/attachment_file_service.dart';
import 'package:mission_book/application/analysis/analysis_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/records/record_service.dart';
import 'package:mission_book/data/analysis/drift_analysis_store.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_record_repository.dart';
import 'package:mission_book/presentation/shell/app_shell.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/presentation/missions/detail/mission_detail_page.dart';
import 'package:mission_book/presentation/missions/evidence/mission_evidence_section.dart';
import 'package:mission_book/presentation/attachments/attachment_image_widgets.dart';
import 'package:mission_book/presentation/missions/execution/mission_execution_page.dart';
import 'package:mission_book/presentation/missions/history/mission_history_page.dart';
import 'package:mission_book/presentation/missions/record/mission_record_workspace.dart';
import 'package:mission_book/presentation/records/shared/record_shared.dart';
import 'package:mission_book/presentation/today/today_page.dart';
import 'package:mission_book/presentation/widgets/detail_pane.dart';

import '../../../support/service_fixtures.dart';

late Uint8List _png;

class _Images implements AttachmentStore, ImageAttachmentPicker {
  final files = <String, Uint8List>{};
  bool cancel = false;
  bool failRead = false;
  int reads = 0;
  @override
  Future<SelectedAttachment?> pick() async => cancel
      ? null
      : SelectedAttachment(
          fileName: '运行结果.png',
          byteLength: _png.length,
          readBytes: () async => _png,
        );
  @override
  Future<void> writeNew(String key, Uint8List bytes) async =>
      files[key] = Uint8List.fromList(bytes);
  @override
  Future<Uint8List> read(String key) async {
    reads++;
    if (failRead) throw StateError('测试文件暂时不可读');
    return files[key]!;
  }

  @override
  Future<void> delete(String key) async {
    files.remove(key);
  }

  @override
  Future<Set<String>> listKeys() async => files.keys.toSet();
}

class _LostReply extends DriftMissionRepository {
  _LostReply(super.database, {required super.clock});
  bool lose = false;
  bool failReads = false;
  final submissions = <String>[];
  @override
  Future<MissionDetail?> findDetail(String missionId) {
    if (failReads) return Future.error(StateError('模拟记录读取失败'));
    return super.findDetail(missionId);
  }

  @override
  Future<EvidenceSubmissionResult> submitEvidence(
    EvidenceSubmission command,
  ) async {
    submissions.add(command.id);
    final result = await super.submitEvidence(command);
    if (lose) {
      lose = false;
      throw StateError('测试保存成功但响应丢失');
    }
    return result;
  }
}

// UI 测试把系统选择/解码作为边界替身；真实图片解码和磁盘副本由附件测试覆盖。
class _PreparedImages extends AttachmentFileService {
  _PreparedImages(this.images) : super(store: images, picker: images);
  final _Images images;
  // 默认与真实选择器一致；需要超长文件名的用例可覆盖。
  String imageFileName = '运行结果.png';
  @override
  Future<PreparedAttachment?> pickAndPrepare(String missionId) async {
    if (images.cancel) return null;
    final key = 'attachments/$missionId/ui-test-${images.files.length}.png';
    await images.writeNew(key, _png);
    return PreparedAttachment(
      storageKey: key,
      fileName: imageFileName,
      mimeType: 'image/png',
    );
  }

  @override
  Future<PreparedAttachment?> pickFileAndPrepare(String missionId) async {
    if (images.cancel) return null;
    final key = 'attachments/$missionId/ui-file-${images.files.length}.pdf';
    await images.writeNew(key, _png);
    return PreparedAttachment(
      storageKey: key,
      fileName: '练习报告.pdf',
      mimeType: 'application/pdf',
    );
  }
}

class _Routes extends NavigatorObserver {
  int pushes = 0;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushes++;
  }
}

void main() {
  setUpAll(() async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xff244d3d), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(2, 2);
    _png = (await image.toByteData(
      format: ui.ImageByteFormat.png,
    ))!.buffer.asUint8List();
    image.dispose();
    picture.dispose();
  });
  late AppDatabase database;
  late _LostReply repository;
  late MissionService service;
  late GoalService goals;
  late _Images images;
  late _PreparedImages preparedImages;
  late DateTime now;
  setUp(() {
    now = DateTime.utc(2030, 1, 1, 6);
    database = AppDatabase(executor: NativeDatabase.memory());
    goals = goalServiceForTest(DriftGoalRepository(database));
    repository = _LostReply(database, clock: () => now);
    images = _Images();
    preparedImages = _PreparedImages(images);
    service = MissionService(
      repository,
      attachments: AttachmentCoordinator(
        files: preparedImages,
        referencedKeys: repository.referencedAttachmentKeys,
      ),
      clock: () => now,
    );
  });
  tearDown(() async {
    await goals.dispose();
    await service.dispose();
    await database.close();
  });

  Future<MissionDetail> create({
    VerificationPolicy policy = VerificationPolicy.optionalEvidence,
    bool pending = false,
    String date = '2030-01-01',
  }) async {
    await createMissionForTest(
      service,
      title: '验证数据库事务',
      scheduledDate: date,
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 20,
      verificationPolicy: policy,
      verificationCriteria: policy == VerificationPolicy.requiredEvidence
          ? '提交真实运行结果'
          : null,
      evidenceDeadlineAt: policy == VerificationPolicy.requiredEvidence
          ? now.add(const Duration(hours: 2))
          : null,
    );
    final id = (await repository.findScheduledOn(date)).last.mission.id;
    var detail = (await repository.findDetail(id))!;
    if (pending) {
      await service.execute(
        service.prepareExecution(
          detail: detail,
          type: ExecutionEventType.start,
        ),
      );
      detail = (await repository.findDetail(id))!;
      now = now.add(const Duration(minutes: 3));
      await service.execute(
        service.prepareExecution(
          detail: detail,
          type: ExecutionEventType.end,
          report: UserReportedResult.completed,
          submitOptionalEvidence: policy == VerificationPolicy.optionalEvidence
              ? true
              : null,
        ),
      );
      detail = (await repository.findDetail(id))!;
    }
    return detail;
  }

  Widget app(Widget home, {List<NavigatorObserver> observers = const []}) =>
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: home,
        navigatorObservers: observers,
      );
  Future<void> tap(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  // 今天页先查当天任务、再查待补列表，两段异步查询都完成后才重建出待补入口；
  // 记录页收到事实通知后也要等重读完成才显示新状态。pumpAndSettle 只等已排期
  // 的帧，所以这里显式等待目标出现，再断言或点击。
  Future<void> pumpUntilFound(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 50 && finder.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
  }

  /// 预览框要等图片解码拿到宽高比才收紧；显式等到图片出现再量尺寸或点击。
  Future<void> pumpUntilImage(WidgetTester tester, Finder preview) async {
    final image = find.descendant(of: preview, matching: find.byType(Image));
    await tester.runAsync(() async {
      for (var i = 0; i < 100 && image.evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
  }

  testWidgets('记录页停留到材料截止会主动补算，刷新保留正在输入的草稿', (tester) async {
    final detail = await create(
      policy: VerificationPolicy.requiredEvidence,
      pending: true,
    );
    await tester.pumpWidget(
      app(MissionRecordWorkspace(detail: detail, service: service)),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'evidence-open-${detail.mission.id}');
    await tap(tester, 'evidence-add-text');
    await tester.enterText(find.byType(TextField).last, '到期后也要保留的草稿');
    now = now.add(const Duration(hours: 3));
    // 不从其他页面调用补算，也不制造广播：只让可见记录页的截止检查触发。
    await tester.pump(const Duration(seconds: 30));
    await pumpUntilFound(tester, find.text('材料超时'));
    expect(find.text('材料超时'), findsOneWidget);
    expect(find.text('到期后也要保留的草稿'), findsOneWidget);
    expect(
      find.byKey(const Key('evidence-submit')),
      findsOneWidget,
    ); // 超时仍可追加补充材料。
    expect(
      (await repository.findDetail(detail.mission.id))!.failures,
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('到期后补充材料仍保存，并明确提示超时而不是把草稿说成未提交', (tester) async {
    final detail = await create(
      policy: VerificationPolicy.requiredEvidence,
      pending: true,
    );
    await tester.pumpWidget(
      app(MissionRecordWorkspace(detail: detail, service: service)),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'evidence-open-${detail.mission.id}');
    await tap(tester, 'evidence-add-text');
    await tester.enterText(find.byType(TextField).last, '截止后补交的材料');
    now = now.add(const Duration(hours: 3));
    await tester.pump(const Duration(seconds: 30));
    await pumpUntilFound(tester, find.text('材料超时'));
    await tap(tester, 'evidence-submit');
    await pumpUntilFound(tester, find.textContaining('材料已保存，但已超过提交期限'));
    final saved = (await repository.findDetail(detail.mission.id))!;
    expect(saved.evidence.single.content, '截止后补交的材料');
    expect(saved.failures, hasLength(1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('记录页恢复前台立即重读截止事实', (tester) async {
    final detail = await create(
      policy: VerificationPolicy.requiredEvidence,
      pending: true,
    );
    await tester.pumpWidget(
      app(MissionRecordWorkspace(detail: detail, service: service)),
    );
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(hours: 3));
    await tester.pump(const Duration(minutes: 1));
    expect((await repository.findDetail(detail.mission.id))!.failures, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpUntilFound(tester, find.text('材料超时'));
    expect(find.text('材料超时'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('记录刷新失败保留快照并可重试，不产生未处理异常', (tester) async {
    final detail = await create(pending: true);
    repository.failReads = true;
    await tester.pumpWidget(
      app(MissionRecordWorkspace(detail: detail, service: service)),
    );
    await pumpUntilFound(tester, find.byKey(const Key('record-refresh-retry')));
    expect(find.byKey(const Key('record-refresh-retry')), findsOneWidget);
    expect(find.text('执行已结束 · 待提交材料'), findsOneWidget);
    expect(tester.takeException(), isNull);
    repository.failReads = false;
    await tap(tester, 'record-refresh-retry');
    expect(find.byKey(const Key('record-refresh-retry')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('可选任务明确不交材料即可结束，不留下待补提示', (tester) async {
    final detail = await create();
    await tester.pumpWidget(
      app(
        MissionDetailPage(
          missionId: detail.mission.id,
          missionService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'execution-start');
    await tap(tester, 'execution-end');
    await tap(tester, 'report-completed');
    expect(find.byKey(const Key('report-evidence-skip')), findsOneWidget);
    await tap(tester, 'report-confirm');
    final saved = (await repository.findDetail(detail.mission.id))!;
    expect(saved.phase, MissionPhase.closed);
    expect(saved.events.last.submitOptionalEvidence, false);
    expect(find.text('执行已结束 · 待提交材料'), findsNothing);
  });

  testWidgets('报告页内联添加材料草稿，确认结束后随报告一起保存', (tester) async {
    final detail = await create();
    await tester.pumpWidget(
      app(
        MissionDetailPage(
          missionId: detail.mission.id,
          missionService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'execution-start');
    await tap(tester, 'execution-end');
    // 可选材料选择提交后，报告页内联编辑草稿；确认结束先保存材料再写入 END。
    await tap(tester, 'report-evidence-submit');
    await tap(tester, 'evidence-add-text');
    await tester.enterText(find.byType(TextField).last, '报告页整理的文字材料');
    await tap(tester, 'report-confirm');
    final saved = (await repository.findDetail(detail.mission.id))!;
    // 报告页草稿已随 END 一起提交，可选材料任务无需再进入待补阶段。
    expect(saved.phase, MissionPhase.closed);
    expect(saved.evidence.single.content, '报告页整理的文字材料');
    expect(saved.events.last.type, ExecutionEventType.end);
    expect(saved.events.last.submitOptionalEvidence, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('执行中不内联材料区，只留跳转记录页入口；报告页仍提供材料区', (tester) async {
    final created = await create(policy: VerificationPolicy.selfReport);
    await service.execute(
      service.prepareExecution(detail: created, type: ExecutionEventType.start),
    );
    final running = (await repository.findDetail(created.mission.id))!;
    final records = RecordService(DriftRecordRepository(database), service);
    final analysis = AnalysisService(
      store: DriftAnalysisStore(database),
      mainBusy: () => false,
      model: (prompt, {imageKey, mime, json = false}) async => '',
    );
    addTearDown(analysis.dispose);
    await tester.pumpWidget(
      app(
        RecordScope(
          service: records,
          analysis: analysis,
          child: MissionExecutionPage(
            detail: running,
            service: service,
            clock: () => now,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // 执行中不再堆一长串材料区，只保留跳转记录页新增记录或附件的入口。
    expect(find.text('添加记录或附件'), findsOneWidget);
    expect(find.byKey(const Key('evidence-add-image')), findsNothing);
    expect(find.text('任务材料'), findsNothing);
    // 结束报告页仍内联材料区。
    await tap(tester, 'execution-end');
    expect(find.byKey(const Key('report-confirm')), findsOneWidget);
    expect(find.text('任务材料'), findsOneWidget);
    expect(find.byKey(const Key('evidence-add-image')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('材料区展开后可以收起，草稿保留并可继续编辑', (tester) async {
    final detail = await create();
    await tester.pumpWidget(
      app(
        Scaffold(
          body: SingleChildScrollView(
            child: MissionEvidenceSection(detail: detail, service: service),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'evidence-open-${detail.mission.id}');
    await tap(tester, 'evidence-add-text');
    expect(find.byKey(const Key('evidence-collapse')), findsOneWidget);
    await tap(tester, 'evidence-collapse');
    // 收起后回到入口行，草稿仍在并给出提示。
    expect(find.byKey(Key('evidence-open-${detail.mission.id}')), findsOneWidget);
    expect(find.text('有未提交的草稿'), findsOneWidget);
    expect(find.byKey(const Key('evidence-add-text')), findsNothing);
    // 再展开还能继续编辑。
    await tap(tester, 'evidence-open-${detail.mission.id}');
    expect(find.byKey(const Key('evidence-add-text')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('强制任务END后在原工作区提交文本，正式提交不再追加END', (tester) async {
    final detail = await create(policy: VerificationPolicy.requiredEvidence);
    await tester.pumpWidget(
      app(
        MissionDetailPage(
          missionId: detail.mission.id,
          missionService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'execution-start');
    await tap(tester, 'execution-end');
    await tap(tester, 'report-completed');
    await tap(tester, 'report-confirm');
    expect(find.byKey(const Key('mission-evidence-workspace')), findsOneWidget);
    expect(find.text('执行已结束 · 待提交材料'), findsOneWidget);
    expect(
      (await repository.findDetail(detail.mission.id))!.phase,
      MissionPhase.evidencePending,
    );
    await tap(tester, 'evidence-add-text');
    await tester.enterText(find.byType(TextField).last, '第二次插入失败后，两次写入一起回滚。');
    await tap(tester, 'evidence-submit');
    final saved = (await repository.findDetail(detail.mission.id))!;
    expect(saved.phase, MissionPhase.closed);
    expect(saved.evidence.single.content, contains('一起回滚'));
    expect(
      saved.events.where((item) => item.type == ExecutionEventType.end),
      hasLength(1),
    );
    expect(find.text('任务材料 · 1 份'), findsOneWidget);
  });

  testWidgets('代码、手动记录与文件可同批提交；结果页单条修正留历史', (tester) async {
    final detail = await create(pending: true);
    await tester.pumpWidget(
      app(
        Scaffold(
          body: SingleChildScrollView(
            child: MissionEvidenceSection(
              detail: detail,
              service: service,
              initiallyExpanded: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'evidence-add-code');
    await tester.enterText(find.byType(TextField).last, 'print(1)');
    await tap(tester, 'evidence-add-manual');
    await tester.enterText(find.byType(TextField).last, '完成了十次练习');
    await tap(tester, 'evidence-add-file');
    await tap(tester, 'evidence-submit');
    final saved = (await repository.findDetail(detail.mission.id))!;
    expect(saved.phase, MissionPhase.closed);
    expect(saved.evidence.map((item) => item.type).toSet(), {
      ContentType.code,
      ContentType.manualRecord,
      ContentType.file,
    });
    final code = saved.evidence.singleWhere(
      (item) => item.type == ContentType.code,
    );
    await tap(tester, 'evidence-correct-${code.id}');
    await tester.enterText(
      find.byKey(const Key('evidence-correction-content')),
      'print(2)',
    );
    await tap(tester, 'evidence-correction-save');
    final corrected = (await repository.findDetail(detail.mission.id))!;
    expect(corrected.evidence, hasLength(4));
    expect(corrected.effectiveEvidence, hasLength(3));
    expect(
      corrected.evidence.singleWhere((item) => item.id == code.id).content,
      'print(1)',
    );
    expect(
      corrected.effectiveEvidence
          .singleWhere((item) => item.type == ContentType.code)
          .content,
      'print(2)',
    );
    expect(corrected.phase, MissionPhase.closed);
    expect(
      find.byKey(const Key('evidence-correction-history')),
      findsOneWidget,
    );
  });

  testWidgets('单独图片可无说明提交，选择取消保留原草稿', (tester) async {
    final detail = await create(pending: true);
    await tester.pumpWidget(
      app(
        Scaffold(
          body: SingleChildScrollView(
            child: MissionEvidenceSection(
              detail: detail,
              service: service,
              initiallyExpanded: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'evidence-add-image');
    expect(images.files, hasLength(1));
    images.cancel = true;
    await tap(tester, 'evidence-add-image');
    expect(images.files, hasLength(1));
    await tap(tester, 'evidence-submit');
    final saved = (await repository.findDetail(detail.mission.id))!;
    expect(saved.evidence.single.type, ContentType.image);
    expect(saved.evidence.single.content, isNull);
    expect(images.files, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('图片材料可只改说明沿用原件，也可更换图片', (tester) async {
    final detail = await create(pending: true);
    await tester.pumpWidget(
      app(
        Scaffold(
          body: SingleChildScrollView(
            child: MissionEvidenceSection(
              detail: detail,
              service: service,
              initiallyExpanded: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'evidence-add-image');
    await tap(tester, 'evidence-submit');
    final saved = (await repository.findDetail(detail.mission.id))!;
    final image = saved.evidence.single;
    final originalKey = image.attachmentStorageKey!;
    expect(images.files.keys, [originalKey]);

    // 只改说明不再强制重选文件，草稿直接沿用原件。
    await tap(tester, 'evidence-correct-${image.id}');
    expect(
      find.byKey(const Key('evidence-correction-replace')),
      findsOneWidget,
    );
    expect(images.files.keys, [originalKey]);
    await tester.enterText(
      find.byKey(const Key('evidence-correction-content')),
      '补充说明',
    );
    await tap(tester, 'evidence-correction-save');
    final corrected = (await repository.findDetail(detail.mission.id))!;
    expect(corrected.evidence, hasLength(2));
    final effective = corrected.effectiveEvidence.single;
    expect(effective.content, '补充说明');
    expect(effective.attachmentStorageKey, originalKey);
    expect(corrected.phase, MissionPhase.closed);
    // 原件仍被已提交材料引用，没有被当作草稿清理。
    expect(images.files.keys, [originalKey]);

    // 更换图片后新附件有自己的原件，旧原件仍被上一版材料引用。
    await tap(tester, 'evidence-correct-${effective.id}');
    await tap(tester, 'evidence-correction-replace');
    await tap(tester, 'evidence-correction-save');
    final replaced = (await repository.findDetail(detail.mission.id))!;
    expect(replaced.evidence, hasLength(3));
    expect(
      replaced.effectiveEvidence.single.attachmentStorageKey,
      isNot(originalKey),
    );
    expect(images.files, hasLength(2));
    expect(images.files.containsKey(originalKey), isTrue);
    expect(tester.takeException(), isNull);
  });

  for (final inHistory in [true, false]) {
    testWidgets('${inHistory ? '历史小图' : '记录双列'}直接点击放大，关闭后材料和执行事实保留', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 850);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 20);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);
      final detail = await create(pending: true);
      final first = (await service.pickEvidence(
        detail.mission.id,
        file: false,
      ))!;
      final second = (await service.pickEvidence(
        detail.mission.id,
        file: false,
      ))!;
      await service.submitEvidence(
        service.prepareEvidenceSubmission(
          detail: detail,
          items: [first.copyWithContent('数据库测试结果'), second],
        ),
      );
      final saved = (await service.findDetail(missionId: detail.mission.id))!;
      await tester.pumpWidget(
        app(
          inHistory
              ? MissionHistoryPage(service: service)
              : MissionExecutionPage(detail: saved, service: service),
        ),
      );
      await tester.pumpAndSettle();
      final previews = find.byType(AttachmentImagePreview);
      expect(previews, findsNWidgets(2));
      await pumpUntilImage(tester, previews.first);
      expect(tester.getSize(previews.first).height, inHistory ? 88 : 180);
      if (inHistory) {
        expect(tester.getSize(previews.first).width, lessThanOrEqualTo(104));
      }
      if (inHistory) {
        // 时间线让材料阅读区变窄，小图自然换行；两张图仍可逐一打开。
        expect(
          tester.getTopLeft(previews.last).dy,
          greaterThanOrEqualTo(tester.getTopLeft(previews.first).dy),
        );
      } else {
        expect(
          tester.getTopLeft(previews.last).dy,
          greaterThan(tester.getBottomLeft(previews.first).dy),
        );
      }
      expect(find.text('展开图片，可缩放查看'), findsNothing);
      await tester.ensureVisible(previews.first);
      // 预览框按图片宽高比收紧后，可点区域就是图片本身。
      await tester.tap(
        find.descendant(of: previews.first, matching: find.byType(Image)).first,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('evidence-image-viewer')), findsOneWidget);
      // 背景覆盖系统安全区；内容仍由查看层内的 SafeArea 避让。
      expect(
        tester.getSize(find.byKey(const Key('evidence-image-viewer'))),
        const Size(400, 850),
      );
      expect(
        tester.getTopLeft(find.byKey(const Key('evidence-image-viewer'))),
        Offset.zero,
      );
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.tap(find.byTooltip('关闭图片'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('evidence-image-viewer')), findsNothing);
      expect(images.files, hasLength(2));
      final reread = (await service.findDetail(missionId: detail.mission.id))!;
      expect(
        reread.events.map((item) => item.id),
        saved.events.map((item) => item.id),
      );
      expect(reread.evidence, hasLength(2));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('保存响应丢失后原批次重试或重读确认，不重复材料', (tester) async {
    final detail = await create(pending: true);
    repository.lose = true;
    await tester.pumpWidget(
      app(
        Scaffold(
          body: SingleChildScrollView(
            child: MissionEvidenceSection(
              detail: detail,
              service: service,
              initiallyExpanded: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'evidence-add-text');
    await tester.enterText(find.byType(TextField).last, '保留同一份输入');
    await tap(tester, 'evidence-submit');
    expect(find.textContaining('保存结果未确认'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).last).enabled,
      false,
    );
    await tap(tester, 'evidence-submit');
    expect(repository.submissions, hasLength(2));
    expect(repository.submissions.first, repository.submissions.last);
    expect(
      (await repository.findDetail(detail.mission.id))!.evidence,
      hasLength(1),
    );
    expect(find.text('任务材料 · 1 份'), findsOneWidget);
  });

  testWidgets('普通保存失败保留原批次和文字，解除故障后可重试', (tester) async {
    final detail = await create(pending: true);
    await database.customStatement(
      "CREATE TRIGGER reject_evidence BEFORE INSERT ON evidence_records BEGIN SELECT RAISE(ABORT, '模拟保存失败'); END",
    );
    await tester.pumpWidget(
      app(
        Scaffold(
          body: SingleChildScrollView(
            child: MissionEvidenceSection(
              detail: detail,
              service: service,
              initiallyExpanded: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'evidence-add-text');
    await tester.enterText(find.byType(TextField).last, '失败后要保留这段文字');
    await tap(tester, 'evidence-submit');
    expect(find.text('失败后要保留这段文字'), findsOneWidget);
    expect((await repository.findDetail(detail.mission.id))!.evidence, isEmpty);
    await database.customStatement('DROP TRIGGER reject_evidence');
    await tap(tester, 'evidence-submit');
    expect(repository.submissions, hasLength(2));
    expect(repository.submissions.first, repository.submissions.last);
    expect(
      (await repository.findDetail(detail.mission.id))!.evidence.single.content,
      '失败后要保留这段文字',
    );
  });

  testWidgets('材料输入拥有独立语义标签，辅助输入能写入正式正文', (tester) async {
    final semantics = tester.ensureSemantics();
    final detail = await create(pending: true);
    await tester.pumpWidget(
      app(
        Scaffold(
          body: SingleChildScrollView(
            child: MissionEvidenceSection(
              detail: detail,
              service: service,
              initiallyExpanded: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'evidence-add-text');
    final field = find.byType(EditableText).last;
    await tester.tap(field);
    await tester.pumpAndSettle();
    final node = tester.getSemantics(field);
    expect(node.getSemanticsData().label, '文本内容');
    expect(
      node.getSemanticsData().hasAction(ui.SemanticsAction.setText),
      isTrue,
    );
    node.owner!.performAction(
      node.id,
      ui.SemanticsAction.setText,
      '通过辅助输入保存正文',
    );
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(field).controller.text, '通过辅助输入保存正文');
    await tap(tester, 'evidence-submit');
    expect(
      (await repository.findDetail(detail.mission.id))!.evidence.single.content,
      '通过辅助输入保存正文',
    );
    semantics.dispose();
  });

  testWidgets('可选待补可一次确认放弃，保留END并记录真实放弃时刻', (tester) async {
    final detail = await create(pending: true);
    await tester.pumpWidget(
      app(
        Scaffold(
          body: SingleChildScrollView(
            child: MissionEvidenceSection(
              detail: detail,
              service: service,
              initiallyExpanded: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'evidence-add-text');
    await tester.enterText(find.byType(TextField).last, '最后决定不交');
    await tap(tester, 'evidence-skip');
    expect(find.text('放弃提交并结束？'), findsOneWidget);
    await tester.tap(find.text('放弃提交'));
    await tester.pumpAndSettle();
    final saved = (await repository.findDetail(detail.mission.id))!;
    expect(saved.phase, MissionPhase.closed);
    expect(saved.mission.evidenceWaivedAt, isNotNull);
    expect(saved.evidence, isEmpty);
    expect(saved.events.last.id, detail.events.last.id);
    expect(find.text('最后决定不交'), findsNothing);
  });

  testWidgets('320宽双倍字号可编辑并提交，材料按钮和文字没有溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final detail = await create(pending: true);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: MissionEvidenceSection(
              detail: detail,
              service: service,
              initiallyExpanded: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'evidence-add-text');
    await tester.enterText(find.byType(TextField).last, '窄屏提交材料');
    await tap(tester, 'evidence-submit');
    expect(
      (await repository.findDetail(detail.mission.id))!.evidence.single.content,
      '窄屏提交材料',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('历史行经记录页提交保留草稿，今天跨日仍能找到待补入口', (tester) async {
    final detail = await create(pending: true);
    await tester.pumpWidget(app(MissionHistoryPage(service: service)));
    await tester.pumpAndSettle();
    expect(find.text('待补材料'), findsOneWidget);
    expect(find.text('执行已结束 · 待提交材料'), findsNothing);
    // 历史列表不内嵌材料工作区（界面与交互 §历史页）；
    // 从“整理材料”进入执行记录页，材料整理统一在记录页进行。
    final entry = find.text('整理材料');
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    await tap(tester, 'evidence-open-${detail.mission.id}');
    await tap(tester, 'evidence-add-text');
    await tester.enterText(find.byType(TextField).last, '记录页里的待补材料');
    // 另一个入口提交事实后广播刷新，记录页正在输入的草稿不能随等待态消失。
    await createMissionForTest(
      service,
      title: '触发其他入口广播',
      scheduledDate: '2030-01-02',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 10,
    );
    await tester.pumpAndSettle();
    expect(find.text('记录页里的待补材料'), findsOneWidget);
    // 先清空页面树再进入今天页：直接 pumpWidget 复用 MaterialApp 时，
    // 导航栈里压着的记录页路由会把今天页挡在舞台外（查找器默认跳过舞台外节点）。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      app(
        Scaffold(
          body: TodayPage(
            missionService: service,
            initialDate: DateTime(2030, 1, 2),
            clock: () => now.add(const Duration(days: 1)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // 跨日待补材料在原计划日期之外仍有一个清晰直达入口。
    final pendingAction = find.byKey(const Key('today-next-action'));
    expect(pendingAction, findsOneWidget);
    expect(
      find.descendant(
        of: pendingAction,
        matching: find.text(detail.mission.title),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Today超时刷新保留正在输入的草稿，真实状态切为材料超时', (tester) async {
    final detail = await create(
      policy: VerificationPolicy.requiredEvidence,
      pending: true,
    );
    await tester.pumpWidget(
      app(
        Scaffold(
          body: TodayPage(
            missionService: service,
            initialDate: DateTime(2030, 1, 2),
            clock: () => now,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // 跨日待补入口点击进入执行记录页，材料整理统一在记录页进行。
    await pumpUntilFound(tester, find.byKey(const Key('today-next-action')));
    await tap(tester, 'today-next-action');
    await tap(tester, 'evidence-open-${detail.mission.id}');
    await tap(tester, 'evidence-add-text');
    await tester.enterText(find.byType(TextField).last, '超时也不能直接丢掉的草稿');
    now = now.add(const Duration(hours: 3));
    await service.reconcileEvidenceDeadlines();
    // 超时事实写入后记录页随通知重读；等“材料超时”状态出现再断言。
    await pumpUntilFound(tester, find.text('材料超时'));
    expect(find.text('超时也不能直接丢掉的草稿'), findsOneWidget);
    expect(find.text('材料超时'), findsOneWidget);
    expect(
      find.byKey(const Key('evidence-submit')),
      findsOneWidget,
    ); // 超时仍可追加补充材料。
    expect((await repository.findDetail(detail.mission.id))!.evidence, isEmpty);
  });

  testWidgets('离开有草稿的任务区先确认，继续整理保留输入，明确丢弃后返回', (tester) async {
    final detail = await create(pending: true);
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => Scaffold(
                  appBar: AppBar(title: const Text('材料区')),
                  body: SingleChildScrollView(
                    child: MissionEvidenceSection(
                      detail: detail,
                      service: service,
                      initiallyExpanded: true,
                    ),
                  ),
                ),
              ),
            ),
            child: const Text('打开材料区'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开材料区'));
    await tester.pumpAndSettle();
    await tap(tester, 'evidence-add-text');
    await tester.enterText(find.byType(TextField).last, '保留我的草稿');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('离开并丢弃材料草稿？'), findsOneWidget);
    await tester.tap(find.text('继续整理'));
    await tester.pumpAndSettle();
    expect(find.text('保留我的草稿'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('丢弃草稿').last);
    await tester.pumpAndSettle();
    expect(find.text('打开材料区'), findsOneWidget);
    expect(
      (await repository.findDetail(detail.mission.id))!.phase,
      MissionPhase.evidencePending,
    );
  });

  testWidgets('今天列表进入独立执行页并在该页完成报告与交图', (tester) async {
    final detail = await create();
    final routes = _Routes();
    await tester.pumpWidget(
      app(
        AppShell(
          backupService: TestBackup(),
          device: TestAppDevice(),
          missionService: service,
          goalService: goals,
          clock: () => now,
        ),
        observers: [routes],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('历史').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('今天').last);
    await tester.pumpAndSettle();
    await tap(tester, 'mission-${detail.mission.id}');
    await tap(tester, 'execution-start');
    expect(find.byKey(const Key('mission-execution-page')), findsOneWidget);
    final executionState = tester.state(find.byType(MissionExecutionPage));
    expect(find.text('计划日程'), findsNothing);
    await tap(tester, 'execution-end');
    await tap(tester, 'report-completed');
    await tap(tester, 'report-evidence-submit');
    await tap(tester, 'report-confirm');
    await tap(tester, 'evidence-add-image');
    await tap(tester, 'evidence-submit');
    final saved = (await repository.findDetail(detail.mission.id))!;
    expect(saved.phase, MissionPhase.closed);
    expect(saved.evidence.single.type, ContentType.image);
    // 独立任务路由现在属于右栏Navigator，根路由只保留外壳。
    final pane = tester.widget<DetailPaneHost>(find.byType(DetailPaneHost));
    expect(routes.pushes, 1);
    expect(pane.controller.entries, hasLength(1));
    // END 和交材料都留在原工作区，不应强行替换页面或丢掉材料状态。
    expect(
      tester.state(find.byType(MissionExecutionPage)),
      same(executionState),
    );
    expect(
      Navigator.of(
        tester.element(find.byKey(const Key('mission-evidence-workspace'))),
      ),
      same(pane.controller.navigatorKey.currentState),
    );
    expect(find.byKey(const Key('mission-evidence-workspace')), findsOneWidget);
    // 用户明确查看完整记录时才入栈，返回后仍是原工作区。
    await tester.scrollUntilVisible(
      find.text('查看完整执行记录'),
      180,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('mission-evidence-workspace-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.text('查看完整执行记录'));
    await tester.pumpAndSettle();
    expect(find.byType(MissionRecordWorkspace), findsOneWidget);
    expect(pane.controller.entries, hasLength(2));
    expect(pane.controller.entries.last.label, '执行记录');
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(pane.controller.entries, hasLength(1));
    expect(
      tester.state(find.byType(MissionExecutionPage)),
      same(executionState),
    );
    expect(find.byKey(const Key('mission-evidence-workspace')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('撤销执行后同一材料组件接受减少的事实，不再显示已归档内容', (tester) async {
    final detail = await create(pending: true);
    await service.submitEvidence(
      EvidenceSubmission(
        id: 'before-reset',
        missionId: detail.mission.id,
        items: [service.createTextEvidence('只应在撤销历史出现的材料')],
      ),
    );
    final key = GlobalKey<FormalEvidenceSectionState>();
    Widget view(MissionDetail value) => app(
      Scaffold(
        body: SingleChildScrollView(
          child: FormalEvidenceSection(
            key: key,
            detail: value,
            service: service,
          ),
        ),
      ),
    );
    await tester.pumpWidget(
      view((await repository.findDetail(detail.mission.id))!),
    );
    await tester.pumpAndSettle();
    expect(find.text('只应在撤销历史出现的材料'), findsOneWidget);
    final state = key.currentState;
    final proposal = await service.reader.prepareMaintenance(
      action: MissionMaintenanceAction.reset,
      ids: [detail.mission.id],
    );
    await service.applyMaintenance(proposal);
    await tester.pumpWidget(
      view((await repository.findDetail(detail.mission.id))!),
    );
    await tester.pumpAndSettle();
    expect(key.currentState, same(state));
    expect(find.text('只应在撤销历史出现的材料'), findsNothing);
    expect(find.text('任务材料 · 0 份'), findsOneWidget);
    expect(
      await service.reader.executionArchives(detail.mission.id),
      hasLength(1),
    );
  });

  testWidgets('正式文件读取失败后可重试，原材料引用保持不变', (tester) async {
    final detail = await create(pending: true);
    final draft = (await service.pickEvidence(detail.mission.id, file: true))!;
    await service.submitEvidence(
      EvidenceSubmission(
        id: 'file-retry',
        missionId: detail.mission.id,
        items: [draft],
      ),
    );
    final saved = (await service.findDetail(missionId: detail.mission.id))!;
    images.failRead = true;
    images.reads = 0;
    await tester.pumpWidget(
      app(
        Scaffold(
          body: SingleChildScrollView(
            child: FormalEvidenceSection(detail: saved, service: service),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('文件无法读取，正式记录仍保留'), findsOneWidget);
    expect(images.reads, 1);
    images.failRead = false;
    await tester.tap(find.byTooltip('重新读取文件'));
    await tester.pumpAndSettle();
    expect(images.reads, 2);
    expect(find.textContaining('KiB · 已保存在应用内'), findsOneWidget);
    expect(
      (await repository.findDetail(detail.mission.id))!.evidence.single.id,
      saved.evidence.single.id,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('超长文件名只占一行，草稿卡片不被撑高', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final detail = await create(pending: true);
    final longName = 'a' * 180;
    preparedImages.imageFileName = longName;
    await tester.pumpWidget(
      app(
        Scaffold(
          body: SingleChildScrollView(
            child: MissionEvidenceSection(
              detail: detail,
              service: service,
              initiallyExpanded: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'evidence-add-image');
    final title = find.text(longName);
    expect(title, findsOneWidget);
    // 单行标题约 20 高；不截断时 180 个字符会换行成五六行，把预览挤下去。
    expect(tester.getSize(title).height, lessThan(32));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('宽屏下草稿按瀑布流并排，不再一条占一整行', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final detail = await create(pending: true);
    await tester.pumpWidget(
      app(
        Scaffold(
          body: SingleChildScrollView(
            child: MissionEvidenceSection(
              detail: detail,
              service: service,
              initiallyExpanded: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await tap(tester, 'evidence-add-image');
    }
    final previews = find.byType(AttachmentImagePreview);
    expect(previews, findsNWidgets(3));
    await pumpUntilImage(tester, previews.first);
    final section = tester.getSize(
      find.byKey(Key('evidence-section-${detail.mission.id}')),
    );
    final tops = [
      for (var i = 0; i < 3; i++) tester.getTopLeft(previews.at(i)),
    ];
    // 三份草稿各占一列、顶对齐，宽度都远小于整行。
    expect(tops[1].dx, greaterThan(tops[0].dx));
    expect(tops[2].dx, greaterThan(tops[1].dx));
    for (final top in tops) {
      expect(top.dy, closeTo(tops.first.dy, 1));
    }
    expect(tester.getSize(previews.first).width, lessThan(section.width * 0.4));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('图片材料卡片只留图片和图标动作，不再堆无意义文案', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final detail = await create(pending: true);
    final draft = (await service.pickEvidence(detail.mission.id, file: false))!;
    await service.submitEvidence(
      service.prepareEvidenceSubmission(
        detail: detail,
        items: [draft.copyWithContent('图片说明文字')],
      ),
    );
    final saved = (await repository.findDetail(detail.mission.id))!;
    final id = saved.evidence.single.id;
    await tester.pumpWidget(
      app(
        Scaffold(
          body: SingleChildScrollView(
            child: FormalEvidenceSection(detail: saved, service: service),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final preview = find.byType(AttachmentImagePreview);
    final note = find.text('图片说明文字');
    final correct = find.byKey(Key('evidence-correct-$id'));
    expect(preview, findsOneWidget);
    expect(note, findsOneWidget);
    await pumpUntilImage(tester, preview);
    // 类型文字、提交时间、来源长文案都不再出现。
    expect(find.text('图片'), findsNothing);
    expect(find.textContaining('提交于'), findsNothing);
    expect(find.textContaining('查看来源记录'), findsNothing);
    // 修正动作是图标按钮，叠加在图片右上角，不额外占一行。
    expect(correct, findsOneWidget);
    expect(
      tester.getTopLeft(correct).dy,
      greaterThanOrEqualTo(tester.getTopLeft(preview).dy),
    );
    expect(
      tester.getTopLeft(correct).dy,
      lessThan(tester.getBottomLeft(preview).dy),
    );
    // 卡片高度只有图片加说明，没有多余文案行。
    expect(
      tester.getSize(find.byKey(Key('formal-evidence-$id'))).height,
      lessThanOrEqualTo(
        tester.getSize(preview).height + tester.getSize(note).height + 56,
      ),
    );
    // 预览框按图片宽高比收紧，不再横跨整张卡片留出大片空白。
    final card = tester.getSize(find.byKey(Key('formal-evidence-$id')));
    final image = find
        .descendant(of: preview, matching: find.byType(Image))
        .first;
    expect(tester.getSize(image).width, lessThan(card.width * 0.5));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

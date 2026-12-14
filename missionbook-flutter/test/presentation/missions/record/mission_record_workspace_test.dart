import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/presentation/missions/record/mission_record_workspace.dart';
import 'package:timezone/timezone.dart' as tz;

void main() {
  late AppDatabase db;
  late MissionService service;
  late MissionDetail detail;

  setUp(() async {
    db = AppDatabase(executor: NativeDatabase.memory());
    service = MissionService(DriftMissionRepository(db));
    final now = DateTime.utc(2026, 3, 25, 2);
    final local = tz.TZDateTime.from(now, tz.getLocation('Asia/Shanghai'));
    final date =
        '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
    final request = service.prepareCreation(
      title: '空时间线记录',
      scheduledDate: date,
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 20,
    );
    await service.createPrepared(request);
    final id = (await service.findScheduledOn(
      scheduledDate: date,
    )).single.mission.id;
    detail = (await service.findDetail(missionId: id))!;
  });

  tearDown(() async {
    await service.dispose();
    await db.close();
  });

  testWidgets('events 为空时记录页正常构建并显示补记状态', (tester) async {
    expect(detail.events, isEmpty);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: MissionRecordWorkspace(detail: detail, service: service),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('mission-record-page')), findsOneWidget);
    expect(find.text('本次为用户补记，无应用计时'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

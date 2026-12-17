import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import 'package:mission_book/core/layout/app_layout.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/presentation/missions/detail/mission_detail_content.dart';
import 'package:mission_book/presentation/widgets/app_top_bar.dart';

// 临时验证用例：真实字体渲染任务详情页并导出 PNG，用于人眼核对布局修复效果。
// 不修改任何业务源码；仅在显式运行本文件时被收集。
const String _outDir = r'E:\working\missionbook\.screenshots';

// 测试环境默认字体是方块（Ahem），必须注入真实中文字体才能目视核对。
Future<void> _loadFont() async {
  final bytes = File(r'C:\Windows\Fonts\Deng.ttf').readAsBytesSync();
  final loader = FontLoader('Noto Sans CJK SC')
    ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  await loader.load();
}

MissionDetail _detail() {
  final now = DateTime.utc(2026, 10, 23, 1);
  return MissionDetail(
    mission: Mission(
      id: 'layout-a',
      title: '整理季度复盘材料',
      description: '把本季度关键项目的进展、数据指标与待改进项汇总成一份可复用的复盘材料，供团队复盘会议使用。',
      why: '复盘能沉淀方法论，避免同类问题重复发生，也便于新成员快速了解项目背景与决策脉络。',
      verificationPolicy: VerificationPolicy.requiredEvidence,
      createdAt: now,
      updatedAt: now,
    ),
    schedule: MissionScheduleRevision(
      id: 'schedule-layout',
      missionId: 'layout-a',
      revisionNumber: 1,
      scheduledDate: '2026-10-23',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
      changedAt: now,
    ),
    executionPlan: ExecutionPlan(
      id: 'plan-layout',
      missionId: 'layout-a',
      objective: '产出结构清晰、数据准确的季度复盘材料。',
      steps: const [
        '梳理本季度里程碑与关键数据',
        '整理问题清单与改进建议',
        '撰写复盘文档并归档到团队空间',
      ],
      notes: '如遇数据缺失，先记录缺口，会后向对应负责人补齐，避免阻塞整体复盘进度。',
      verificationCriteria: '提交复盘文档截图或文件链接，需包含数据表与改进项。',
      createdAt: now,
      updatedAt: now,
    ),
  );
}

Widget _app({required ThemeData theme}) {
  // 测试环境 defaultTargetPlatform 非 linux，AppTheme._build 不会应用中文字体；
  // 显式把正文/标题/顶栏字体指向已通过 FontLoader 注入的字体，避免方块字影响目视核对。
  final fixedTheme = theme.copyWith(
    textTheme: theme.textTheme.apply(fontFamily: 'Noto Sans CJK SC'),
    primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: 'Noto Sans CJK SC'),
    appBarTheme: theme.appBarTheme.copyWith(
      titleTextStyle: theme.appBarTheme.titleTextStyle?.copyWith(
        fontFamily: 'Noto Sans CJK SC',
      ),
    ),
  );
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: fixedTheme,
    home: Scaffold(
      appBar: const AppTopBar(
        title: '任务详情',
        maxContentWidth: AppLayout.formMaxWidth,
        canGoBack: true,
      ),
      body: MissionDetailContent(
        detail: _detail(),
        actionFeedback: const SizedBox.shrink(),
        footer: Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () {},
                child: const Text(
                  '稍后再说',
                  style: TextStyle(fontFamily: 'Noto Sans CJK SC'),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: FilledButton(
                onPressed: () {},
                child: const Text(
                  '开始执行',
                  style: TextStyle(fontFamily: 'Noto Sans CJK SC'),
                ),
              ),
            ),
          ],
        ),
        isCancelling: false,
      ),
    ),
  );
}

Future<void> _pump(
  WidgetTester tester, {
  required Size size,
  required ThemeData theme,
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  await tester.pumpWidget(
    RepaintBoundary(key: const Key('shot'), child: _app(theme: theme)),
  );
  await tester.pumpAndSettle();
}

Future<void> _capture(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key('shot')),
  );
  Directory(_outDir).createSync(recursive: true);
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.0);
    final ByteData? data = await image.toByteData(
      format: ui.ImageByteFormat.png,
    );
    final path = '$_outDir\\$name';
    File(path).writeAsBytesSync(data!.buffer.asUint8List());
    // ignore: avoid_print
    print('SCREENSHOT_WRITTEN: $path (${image.width}x${image.height})');
  });
}

void main() {
  setUpAll(() async {
    tzdata.initializeTimeZones();
    await _loadFont();
  });

  testWidgets('宽屏 1200x900', (tester) async {
    await _pump(
      tester,
      size: const Size(1200, 900),
      theme: AppTheme.light,
    );
    await _capture(tester, 'mission_detail_wide_fixed.png');
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏 390x1200', (tester) async {
    await _pump(
      tester,
      size: const Size(390, 1200),
      theme: AppTheme.light,
    );
    await _capture(tester, 'mission_detail_narrow_fixed.png');
    expect(tester.takeException(), isNull);
  });

  testWidgets('深色模式 1200x900', (tester) async {
    await _pump(
      tester,
      size: const Size(1200, 900),
      theme: AppTheme.dark,
    );
    await _capture(tester, 'mission_detail_dark_fixed.png');
    expect(tester.takeException(), isNull);
  });

  testWidgets('大字号 textScale 1.5 1200x900', (tester) async {
    await _pump(
      tester,
      size: const Size(1200, 900),
      theme: AppTheme.light,
      textScale: 1.5,
    );
    await _capture(tester, 'mission_detail_largefont_fixed.png');
    expect(tester.takeException(), isNull);
  });
}
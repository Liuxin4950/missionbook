import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/analysis/analysis_service.dart';
import 'package:mission_book/application/assistant/planning_library.dart';
import 'package:mission_book/application/records/record_service.dart';
import 'package:mission_book/domain/entities/record_entities.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/core/theme/app_tokens.dart';
import 'package:mission_book/presentation/me/planning_backup_card.dart';
import 'package:mission_book/presentation/records/list/records_page.dart';
import 'package:mission_book/presentation/records/shared/record_shared.dart';
import 'package:mission_book/presentation/widgets/app_chrome.dart';
import 'package:mission_book/presentation/widgets/app_date_picker.dart';
import 'package:mission_book/presentation/widgets/app_inputs.dart';
import 'package:mission_book/presentation/widgets/app_sheets.dart';

import '../support/me_fakes.dart';

class _FakeBackup extends Fake implements PlanningLibraryBackup {}

class _FakeRecordService extends Fake implements RecordService {}

class _FakeAnalysisService extends Fake implements AnalysisService {}

Rect _surfaceRect(WidgetTester tester, Finder button) => tester.getRect(
  find.descendant(of: button, matching: find.byType(Material)).first,
);

double _surfaceRadius(WidgetTester tester, Finder button) {
  final material = tester.widget<Material>(
    find.descendant(of: button, matching: find.byType(Material)).first,
  );
  final shape = material.shape! as RoundedRectangleBorder;
  return shape.borderRadius.resolve(TextDirection.ltr).topLeft.x;
}

void main() {
  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    for (final textScale in [1.0, 1.5]) {
      testWidgets(
        '所有常规按钮在 Wrap 与 Row 中完全居中对齐且共用 8dp 圆角 ($platform, scale=$textScale)',
        (tester) async {
          debugDefaultTargetPlatformOverride = platform;
          try {
            Widget group(String prefix, bool useWrap) {
              final children = <Widget>[
                FilledButton(
                  key: Key('$prefix-filled'),
                  onPressed: () {},
                  child: const Text('确定'),
                ),
                FilledButton.tonal(
                  key: Key('$prefix-tonal'),
                  onPressed: () {},
                  child: const Text('次主'),
                ),
                OutlinedButton(
                  key: Key('$prefix-outlined'),
                  onPressed: () {},
                  child: const Text('今天'),
                ),
                TextButton(
                  key: Key('$prefix-text'),
                  onPressed: () {},
                  child: const Text('取消'),
                ),
                FilledButton.icon(
                  key: Key('$prefix-filled-icon'),
                  onPressed: () {},
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('保存'),
                ),
                OutlinedButton.icon(
                  key: Key('$prefix-outlined-icon'),
                  onPressed: () {},
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('刷新'),
                ),
                TextButton.icon(
                  key: Key('$prefix-text-icon'),
                  onPressed: () {},
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('输入日期'),
                ),
              ];
              return useWrap
                  ? Wrap(
                      spacing: AppMetrics.spaceSm,
                      runSpacing: AppMetrics.spaceXs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: children,
                    )
                  : Row(children: children);
            }

            await tester.pumpWidget(
              MaterialApp(
                theme: AppTheme.light,
                home: MediaQuery(
                  data: MediaQueryData(
                    size: const Size(1400, 900),
                    textScaler: TextScaler.linear(textScale),
                  ),
                  child: Scaffold(
                    body: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        group('wrap', true),
                        const SizedBox(height: AppMetrics.spaceLg),
                        group('row', false),
                      ],
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            const names = [
              'filled',
              'tonal',
              'outlined',
              'text',
              'filled-icon',
              'outlined-icon',
              'text-icon',
            ];
            for (final prefix in ['wrap', 'row']) {
              final refButton = find.byKey(Key('$prefix-filled'));
              final refOuter = tester.getRect(refButton);
              final refSurface = _surfaceRect(tester, refButton);
              expect(
                refOuter.height,
                greaterThanOrEqualTo(AppMetrics.touchTargetMin),
                reason: '$prefix outer height',
              );
              if (textScale == 1.0) {
                expect(
                  refSurface.height,
                  AppMetrics.controlSurfaceMinHeight,
                  reason: '$prefix surface height',
                );
              }
              for (final name in names) {
                final button = find.byKey(Key('$prefix-$name'));
                final outer = tester.getRect(button);
                final surface = _surfaceRect(tester, button);
                expect(outer.top, refOuter.top, reason: '$prefix-$name top');
                expect(
                  outer.bottom,
                  refOuter.bottom,
                  reason: '$prefix-$name bottom',
                );
                expect(
                  outer.center.dy,
                  refOuter.center.dy,
                  reason: '$prefix-$name center.dy',
                );
                expect(
                  surface.top,
                  refSurface.top,
                  reason: '$prefix-$name surface.top',
                );
                expect(
                  surface.bottom,
                  refSurface.bottom,
                  reason: '$prefix-$name surface.bottom',
                );
                expect(
                  surface.height,
                  refSurface.height,
                  reason: '$prefix-$name surface.height',
                );
                expect(
                  _surfaceRadius(tester, button),
                  AppMetrics.radiusSm,
                  reason: '$prefix-$name radius',
                );
              }
            }
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        },
      );
    }

    testWidgets('AppDatePicker 与 AlertDialog 按钮对齐且使用 8dp 圆角 ($platform)', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    TextButton(
                      key: const Key('open-date'),
                      onPressed: () => showAppDatePicker(
                        context: context,
                        initialDate: DateTime(2026, 12, 29),
                        currentDate: DateTime(2026, 12, 29),
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2030),
                        title: '选择计划日期',
                      ),
                      child: const Text('日期'),
                    ),
                    TextButton(
                      key: const Key('open-alert'),
                      onPressed: () => showAppDialog<void>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('提示'),
                          content: const Text('内容'),
                          actions: [
                            TextButton(
                              key: const Key('alert-cancel'),
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('取消'),
                            ),
                            FilledButton(
                              key: const Key('alert-ok'),
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('确定'),
                            ),
                          ],
                        ),
                      ),
                      child: const Text('弹窗'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open-date')));
        await tester.pumpAndSettle();

        final today = find.byKey(const Key('app-date-today'));
        final tomorrow = find.byKey(const Key('app-date-tomorrow'));
        final inputToggle = find.byKey(const Key('app-date-input-toggle'));
        for (final button in [tomorrow, inputToggle]) {
          expect(
            tester.getRect(button).center.dy,
            tester.getRect(today).center.dy,
          );
          expect(_surfaceRect(tester, button).top, _surfaceRect(tester, today).top);
          expect(
            _surfaceRect(tester, button).bottom,
            _surfaceRect(tester, today).bottom,
          );
          expect(
            _surfaceRect(tester, button).height,
            AppMetrics.controlSurfaceMinHeight,
          );
          expect(_surfaceRadius(tester, button), AppMetrics.radiusSm);
        }
        expect(_surfaceRadius(tester, today), AppMetrics.radiusSm);

        final dateCancel = find.widgetWithText(TextButton, '取消');
        final dateOk = find.byKey(const Key('app-date-confirm'));
        expect(
          tester.getRect(dateCancel).center.dy,
          tester.getRect(dateOk).center.dy,
        );
        expect(
          _surfaceRect(tester, dateCancel).top,
          _surfaceRect(tester, dateOk).top,
        );
        expect(
          _surfaceRect(tester, dateCancel).bottom,
          _surfaceRect(tester, dateOk).bottom,
        );
        expect(
          _surfaceRect(tester, dateOk).height,
          AppMetrics.controlSurfaceMinHeight,
        );
        expect(
          _surfaceRect(tester, dateCancel).width,
          closeTo(_surfaceRect(tester, dateOk).width, 1.0),
        );
        expect(_surfaceRadius(tester, dateCancel), AppMetrics.radiusSm);
        expect(_surfaceRadius(tester, dateOk), AppMetrics.radiusSm);

        await tester.tap(dateCancel);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('open-alert')));
        await tester.pumpAndSettle();
        final alertCancel = find.byKey(const Key('alert-cancel'));
        final alertOk = find.byKey(const Key('alert-ok'));
        expect(
          _surfaceRect(tester, alertCancel).top,
          _surfaceRect(tester, alertOk).top,
        );
        expect(
          _surfaceRect(tester, alertCancel).bottom,
          _surfaceRect(tester, alertOk).bottom,
        );
        expect(
          _surfaceRect(tester, alertOk).height,
          AppMetrics.controlSurfaceMinHeight,
        );
        expect(
          _surfaceRect(tester, alertCancel).width,
          closeTo(_surfaceRect(tester, alertOk).width, 1.0),
        );
        expect(_surfaceRadius(tester, alertCancel), AppMetrics.radiusSm);
        expect(_surfaceRadius(tester, alertOk), AppMetrics.radiusSm);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  testWidgets('AppConfirmDialog 与 primaryActionStyle 使用 12dp 圆角及标准高度', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                FilledButton(
                  key: const Key('primary-cta'),
                  style: AppTheme.primaryActionStyle(context),
                  onPressed: () {},
                  child: const Text('保存修改'),
                ),
                TextButton(
                  key: const Key('open-confirm'),
                  onPressed: () => AppConfirmDialog.show(
                    context: context,
                    title: '确认操作',
                    message: '说明文字',
                  ),
                  child: const Text('确认框'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final cta = find.byKey(const Key('primary-cta'));
    expect(tester.getSize(cta).height, AppMetrics.actionMinHeight);
    expect(_surfaceRadius(tester, cta), AppMetrics.radiusMd);
    expect(
      DefaultTextStyle.of(tester.element(find.text('保存修改'))).style.fontSize,
      AppTheme.light.textTheme.labelLarge?.fontSize,
    );

    await tester.tap(find.byKey(const Key('open-confirm')));
    await tester.pumpAndSettle();
    final confirmCancel = find.descendant(
      of: find.byType(AppConfirmDialog),
      matching: find.byType(FilledButton),
    );
    final confirmOk = find.descendant(
      of: find.byType(AppConfirmDialog),
      matching: find.byType(OutlinedButton),
    );
    expect(_surfaceRect(tester, confirmCancel).top, _surfaceRect(tester, confirmOk).top);
    expect(
      _surfaceRect(tester, confirmCancel).bottom,
      _surfaceRect(tester, confirmOk).bottom,
    );
    expect(
      _surfaceRect(tester, confirmCancel).height,
      greaterThanOrEqualTo(AppMetrics.touchTargetMin),
    );
    expect(_surfaceRadius(tester, confirmCancel), AppMetrics.radiusMd);
    expect(_surfaceRadius(tester, confirmOk), AppMetrics.radiusMd);
  });

  testWidgets('AppCalendar 悬停无超大矩形与双层圆，年份网格使用 8dp 圆角', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      DateTime? picked;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 420,
                child: AppCalendar(
                  initialDate: DateTime(2026, 12, 29),
                  currentDate: DateTime(2026, 12, 29),
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2030),
                  onDateChanged: (d) => picked = d,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      final toggle = find.byKey(const Key('app-calendar-mode-toggle'));
      await mouse.moveTo(tester.getCenter(toggle));
      await tester.pumpAndSettle();
      expect(tester.getSize(toggle).width, lessThan(160));
      expect(
        _surfaceRect(tester, toggle).height,
        AppMetrics.controlSurfaceMinHeight,
      );
      expect(_surfaceRadius(tester, toggle), AppMetrics.radiusSm);

      for (final key in ['app-calendar-prev', 'app-calendar-next']) {
        final button = find.byKey(Key(key));
        await mouse.moveTo(tester.getCenter(button));
        await tester.pumpAndSettle();
        expect(
          tester.getSize(button),
          const Size.square(AppMetrics.touchTargetMin),
          reason: key,
        );
        final surface = find
            .descendant(of: button, matching: find.byType(Material))
            .first;
        expect(
          tester.getSize(surface),
          const Size.square(AppMetrics.iconButtonSurface),
          reason: key,
        );
        expect(
          tester.getSize(find.descendant(of: button, matching: find.byType(Icon))),
          const Size.square(AppMetrics.iconMd),
          reason: key,
        );
        expect(
          find.descendant(of: button, matching: find.byType(AnimatedContainer)),
          findsNothing,
        );
        final ink = tester.widget<InkWell>(
          find.descendant(of: button, matching: find.byType(InkWell)),
        );
        expect(
          ink.overlayColor?.resolve({WidgetState.hovered})?.a ?? 0,
          greaterThan(0),
        );
      }

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final yearText = find.text('2025');
      expect(yearText, findsOneWidget);
      final yearMaterial = tester.widget<Material>(
        find.ancestor(of: yearText, matching: find.byType(Material)).first,
      );
      expect(
        (yearMaterial.shape! as RoundedRectangleBorder).borderRadius
            .resolve(TextDirection.ltr)
            .topLeft
            .x,
        AppMetrics.radiusSm,
      );
      await tester.tap(yearText);
      await tester.pumpAndSettle();
      expect(find.textContaining('2025年'), findsOneWidget);
      await tester.tap(find.text('15'));
      await tester.pumpAndSettle();
      expect(picked, DateTime(2025, 12, 15));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('PlanningBackupCard 标题、说明、选项文字与按钮左对齐且上下留白充足', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: SizedBox(
            width: 520,
            child: PlanningBackupCard(
              backup: _FakeBackup(),
              device: TestAppDevice(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final title = tester.getRect(find.text('个人资料库备份'));
    final subtitle = tester.getRect(find.text('独立 ZIP，默认包含目录、阅读进度和引用。'));
    final originals = tester.getRect(find.text('带上原件'));
    final results = tester.getRect(find.text('带上解析结果'));
    final exportBtn = tester.getRect(find.widgetWithText(FilledButton, '导出资料库'));
    final firstTile = tester.getRect(
      find.widgetWithText(CheckboxListTile, '带上原件'),
    );
    expect(subtitle.left, title.left);
    expect(originals.left, title.left);
    expect(results.left, title.left);
    expect(exportBtn.left, title.left);
    expect(
      firstTile.top - subtitle.bottom,
      greaterThanOrEqualTo(AppMetrics.spaceSm),
    );
    expect(
      originals.left - firstTile.left,
      greaterThanOrEqualTo(AppMetrics.rowHorizontalInset),
    );
  });

  testWidgets('RecordEditor 宽屏双栏对齐且统一使用 AppSelectorField / PageFooterBar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: RecordScope(
          service: _FakeRecordService(),
          analysis: _FakeAnalysisService(),
          child: const RecordEditor(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final cards = find.byType(AppSectionCard);
    expect(cards, findsNWidgets(2));
    final leftCard = tester.getRect(cards.at(0));
    final rightCard = tester.getRect(cards.at(1));
    expect(rightCard.left, greaterThan(leftCard.right));
    expect(rightCard.top, leftCard.top);
    expect(find.byType(AppSelectorField), findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byType(PageFooterBar),
        matching: find.text('保存记录'),
      ),
      findsOneWidget,
    );
    expect(
      tester.getSize(find.byType(AppSegmentedControl<ContentType>)).height,
      AppMetrics.touchTargetMin,
    );
  });
}

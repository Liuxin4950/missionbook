import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_provider_catalog.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/core/theme/app_tokens.dart';
import 'package:mission_book/presentation/assistant/settings/assistant_model_picker.dart';
import 'package:mission_book/presentation/widgets/app_date_picker.dart';
import 'package:mission_book/presentation/widgets/app_inputs.dart';
import 'package:mission_book/presentation/widgets/app_sheets.dart';

Rect _surfaceRect(WidgetTester tester, Finder button) => tester.getRect(
  find.descendant(of: button, matching: find.byType(Material)).first,
);

Widget _host(Widget child, {double textScale = 1.0}) => MaterialApp(
  theme: AppTheme.light,
  locale: const Locale('zh', 'CN'),
  supportedLocales: const [Locale('zh', 'CN')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  builder: (context, inner) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: inner!,
  ),
  home: Scaffold(body: child),
);

void main() {
  for (final hasClose in [false, true]) {
    testWidgets('AppDialog 留白契约与自适应高度 (onClose=$hasClose)', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _host(
          Builder(
            builder: (context) => TextButton(
              key: const Key('open-dialog'),
              onPressed: () => showAppDialog<void>(
                context: context,
                builder: (ctx) => AppDialog(
                  title: '提示标题',
                  onClose: hasClose ? () => Navigator.pop(ctx) : null,
                  content: const Text('短正文'),
                  actions: [
                    TextButton(
                      key: const Key('dialog-cancel'),
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      key: const Key('dialog-ok'),
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('确定'),
                    ),
                  ],
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('open-dialog')));
      await tester.pumpAndSettle();

      final dialogBox = find.descendant(
        of: find.byType(AppDialog),
        matching: find.byType(Material),
      ).first;
      final dialogRect = tester.getRect(dialogBox);
      final titleRect = tester.getRect(find.text('提示标题'));
      final contentRect = tester.getRect(find.text('短正文'));
      final okSurface = _surfaceRect(tester, find.byKey(const Key('dialog-ok')));

      expect(titleRect.top - dialogRect.top, AppMetrics.dialogTopPadding);
      expect(
        titleRect.left - dialogRect.left,
        AppMetrics.dialogHorizontalPadding,
      );
      expect(
        contentRect.left - dialogRect.left,
        AppMetrics.dialogHorizontalPadding,
      );
      expect(contentRect.top - titleRect.bottom, AppMetrics.dialogTitleGap);
      expect(okSurface.top - contentRect.bottom, AppMetrics.dialogActionsGap);
      expect(dialogRect.bottom - okSurface.bottom, AppMetrics.dialogBottomPadding);
      expect(
        dialogRect.right - okSurface.right,
        AppMetrics.dialogHorizontalPadding,
      );
      expect(dialogRect.height, lessThan(220));

      if (hasClose) {
        final closeButton = find.byTooltip('关闭');
        final closeRect = tester.getRect(closeButton);
        expect(closeRect.size, const Size.square(AppMetrics.touchTargetMin));
        expect(closeRect.center.dy, closeTo(titleRect.center.dy, 0.5));
        expect(
          dialogRect.right - closeRect.right,
          AppMetrics.dialogHorizontalPadding -
              AppMetrics.dialogHeaderButtonInset,
        );
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('AppDialog 多行标题配合放大字号与关闭按钮无溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => TextButton(
            key: const Key('open-multiline'),
            onPressed: () => showAppDialog<void>(
              context: context,
              builder: (ctx) => AppDialog(
                title: '这是一个在大字号窄屏下会自动折行的对话框标题',
                onClose: () => Navigator.pop(ctx),
                scrollable: true,
                content: const Text('正文内容保持清晰对齐。'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('确定'),
                  ),
                ],
              ),
            ),
            child: const Text('打开'),
          ),
        ),
        textScale: 1.5,
      ),
    );

    await tester.tap(find.byKey(const Key('open-multiline')));
    await tester.pumpAndSettle();

    final titleRect = tester.getRect(find.text('这是一个在大字号窄屏下会自动折行的对话框标题'));
    final closeRect = tester.getRect(find.byTooltip('关闭'));
    expect(closeRect.center.dy, closeTo(titleRect.center.dy, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('AssistantModelChoicePicker 标题、关闭按钮与搜索框留白对齐无溢出', (
    tester,
  ) async {
    final provider = ProviderConfig(
      providerId: 'p1',
      displayName: 'DeepSeek',
      protocol: ModelProtocol.chatCompletions,
      baseAddress: 'https://example.com',
      credentialRef: 'MISSIONBOOK_PROVIDER_TEST',
    );
    final model = ProviderModel(
      profileId: 'm1',
      providerId: 'p1',
      modelId: 'deepseek-chat',
      displayName: 'DeepSeek Chat',
      contextWindowTokens: 128000,
      maxOutputTokens: 8192,
      supportsImages: true,
    );

    for (final size in const [Size(360, 640), Size(1280, 800)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _host(
          Builder(
            builder: (context) => TextButton(
              key: const Key('open-model'),
              onPressed: () => showAppDialog<String>(
                context: context,
                builder: (_) => AssistantModelChoicePicker(
                  title: '新会话默认模型',
                  choices: [(provider: provider, model: model)],
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('open-model')));
      await tester.pumpAndSettle();

      final dialogBox = find.descendant(
        of: find.byType(AssistantModelChoicePicker),
        matching: find.byType(Material),
      ).first;
      final dialogRect = tester.getRect(dialogBox);
      final titleRect = tester.getRect(find.text('新会话默认模型'));
      final closeRect = tester.getRect(find.byTooltip('取消'));
      final searchRect = tester.getRect(find.byType(AppSearchField));

      expect(titleRect.top - dialogRect.top, AppMetrics.dialogTopPadding);
      expect(
        titleRect.left - dialogRect.left,
        AppMetrics.dialogHorizontalPadding,
      );
      expect(closeRect.center.dy, closeTo(titleRect.center.dy, 0.5));
      expect(
        dialogRect.right - closeRect.right,
        AppMetrics.dialogHorizontalPadding -
            AppMetrics.dialogHeaderButtonInset,
      );
      expect(searchRect.top - titleRect.bottom, AppMetrics.dialogTitleGap);
      expect(
        searchRect.left - dialogRect.left,
        AppMetrics.dialogHorizontalPadding,
      );
      expect(
        dialogRect.right - searchRect.right,
        AppMetrics.dialogHorizontalPadding,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('取消'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('AppCalendar 按月份实际周数自适应高度（4 周 < 5 周 < 6 周）', (tester) async {
    Future<double> measure(DateTime date) async {
      await tester.pumpWidget(
        _host(
          Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 360,
              child: AppCalendar(
                key: ValueKey(date),
                initialDate: date,
                currentDate: date,
                firstDate: DateTime(2020),
                lastDate: DateTime(2030),
                onDateChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.getSize(find.byType(AppCalendar)).height;
    }

    // zh_CN 周一为首日：2027-02 占 4 周，2026-12 占 5 周，2026-03 占 6 周。
    final fourWeeks = await measure(DateTime(2027, 2, 1));
    final fiveWeeks = await measure(DateTime(2026, 12, 30));
    final sixWeeks = await measure(DateTime(2026, 3, 1));

    expect(fourWeeks, lessThan(fiveWeeks));
    expect(fiveWeeks, lessThan(sixWeeks));
    expect(sixWeeks - fiveWeeks, closeTo(fiveWeeks - fourWeeks, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('showAppDatePicker 桌面布局紧凑、标题同行、快捷按钮统一为 OutlinedButton', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => TextButton(
            key: const Key('open-date'),
            onPressed: () => showAppDatePicker(
              context: context,
              initialDate: DateTime(2026, 12, 30),
              currentDate: DateTime(2026, 12, 30),
              firstDate: DateTime(2020),
              lastDate: DateTime(2030),
              title: '选择计划日期',
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('open-date')));
    await tester.pumpAndSettle();

    final titleRect = tester.getRect(find.text('选择计划日期'));
    final selectedRect = tester.getRect(find.byKey(const Key('app-date-selected')));
    expect(selectedRect.center.dy, closeTo(titleRect.center.dy, 1.0));
    expect(selectedRect.left, greaterThan(titleRect.right));

    for (final key in [
      'app-date-today',
      'app-date-tomorrow',
      'app-date-input-toggle',
    ]) {
      expect(
        find.descendant(
          of: find.byKey(Key(key)),
          matching: find.byType(OutlinedButton),
        ).evaluate().isEmpty &&
            tester.widget(find.byKey(Key(key))) is OutlinedButton,
        isTrue,
        reason: key,
      );
    }

    final dialogBox = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(Material),
    ).first;
    final dialogRect = tester.getRect(dialogBox);
    final lastDayCircle = tester.getRect(
      find.ancestor(
        of: find.text('31'),
        matching: find.byType(Material),
      ).first,
    );
    final okSurface = _surfaceRect(
      tester,
      find.byKey(const Key('app-date-confirm')),
    );

    expect(okSurface.top - lastDayCircle.bottom, lessThanOrEqualTo(24));
    expect(dialogRect.bottom - okSurface.bottom, AppMetrics.dialogBottomPadding);
    expect(dialogRect.height, lessThanOrEqualTo(430));
    expect(tester.takeException(), isNull);
  });
}

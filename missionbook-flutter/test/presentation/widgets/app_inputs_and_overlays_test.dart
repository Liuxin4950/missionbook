import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/layout/ui_scale_scope.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/core/theme/app_tokens.dart';
import 'package:mission_book/core/theme/colors.dart';
import 'package:mission_book/presentation/widgets/app_date_picker.dart';
import 'package:mission_book/presentation/widgets/app_inputs.dart';
import 'package:mission_book/presentation/widgets/app_sheets.dart';

void main() {
  test('AppTheme 浅深色均完整注册 AppColors、AppMotionSpec 与表单控件主题', () {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      expect(theme.extension<AppColors>(), isNotNull);
      expect(theme.extension<AppMotionSpec>(), AppMotionSpec.standard);
      expect(theme.switchTheme.thumbColor, isNotNull);
      expect(theme.checkboxTheme.shape, isA<RoundedRectangleBorder>());
      expect(theme.radioTheme.fillColor, isNotNull);
      expect(theme.sliderTheme.activeTrackColor, isNotNull);
      expect(theme.tabBarTheme.indicatorColor, isNotNull);
      expect(theme.datePickerTheme.shape, isA<RoundedRectangleBorder>());
      expect(theme.timePickerTheme.shape, isA<RoundedRectangleBorder>());
      expect(theme.progressIndicatorTheme.color, isNotNull);
    }
  });

  test('AppScaledTextScaler 叠加比例且保留非线性基准曲线', () {
    final base = _MockNonlinearTextScaler();
    final scaler = AppScaledTextScaler(base: base, factor: 1.1);
    expect(scaler.scale(14), closeTo(base.scale(14) * 1.1, 0.001));
    expect(scaler.scale(48), closeTo(base.scale(48) * 1.1, 0.001));
    expect(scaler.scale(48) / scaler.scale(14), lessThan(48 / 14));
  });

  testWidgets('统一输入框、下拉框、选择器与选项行正常工作', (tester) async {
    final controller = TextEditingController();
    final searchController = TextEditingController();
    addTearDown(controller.dispose);
    addTearDown(searchController.dispose);
    String? dropdownValue = 'a';
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(AppMetrics.spaceLg),
            child: StatefulBuilder(
              builder: (context, setState) => Column(
                children: [
                  AppTextField(
                    fieldKey: const Key('test-text'),
                    label: '密码',
                    hint: '输入密码',
                    controller: controller,
                    obscureText: true,
                    obscureToggle: true,
                  ),
                  const SizedBox(height: AppMetrics.spaceMd),
                  AppSearchField(
                    fieldKey: const Key('test-search'),
                    clearKey: const Key('test-search-clear'),
                    hintText: '搜索',
                    controller: searchController,
                    dense: false,
                  ),
                  const SizedBox(height: AppMetrics.spaceMd),
                  AppDropdownFormField<String>(
                    label: '分类',
                    initialValue: dropdownValue,
                    items: const [
                      DropdownMenuItem(value: 'a', child: Text('甲')),
                      DropdownMenuItem(value: 'b', child: Text('乙')),
                    ],
                    onChanged: (value) => setState(() => dropdownValue = value),
                  ),
                  const SizedBox(height: AppMetrics.spaceMd),
                  AppSelectorField(
                    label: '日期',
                    value: '',
                    placeholder: '请选择日期',
                    prefixIcon: Icons.calendar_today_outlined,
                    onTap: () => tapped = true,
                  ),
                  const SizedBox(height: AppMetrics.spaceMd),
                  AppSelectionTile(
                    label: '选项一',
                    icon: Icons.check_circle_outline,
                    selected: true,
                    enabled: true,
                    onTap: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byKey(const Key('test-search')), '你好');
    await tester.pump();
    expect(find.byKey(const Key('test-search-clear')), findsOneWidget);
    await tester.tap(find.byKey(const Key('test-search-clear')));
    await tester.pump();
    expect(searchController.text, isEmpty);
    await tester.tap(find.text('请选择日期'));
    expect(tapped, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('统一弹层入口遵循减少动效并支持危险确认与输入校验', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Builder(
            builder: (context) {
              ctx = context;
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      ),
    );

    final confirmFuture = AppConfirmDialog.show(
      context: ctx,
      title: '删除数据？',
      message: '确认后不可恢复。',
      confirmText: '确认删除',
      destructive: true,
      confirmKey: const Key('destructive-confirm'),
    );
    await tester.pumpAndSettle();
    final confirmRoute = ModalRoute.of(
      tester.element(find.byKey(const Key('destructive-confirm'))),
    )!;
    expect(confirmRoute.transitionDuration, Duration.zero);
    await tester.tap(find.byKey(const Key('destructive-confirm')));
    await tester.pumpAndSettle();
    expect(await confirmFuture, isTrue);

    final inputFuture = showAppTextInputDialog(
      context: ctx,
      title: '重命名',
      fieldKey: const Key('input-dialog-field'),
      confirmKey: const Key('input-dialog-confirm'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('input-dialog-confirm')));
    await tester.pump();
    expect(find.text('内容不能为空'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('input-dialog-field')), '新名称');
    await tester.tap(find.byKey(const Key('input-dialog-confirm')));
    await tester.pumpAndSettle();
    expect(await inputFuture, '新名称');

    final timeFuture = showAppTimePicker(
      context: ctx,
      initialTime: const TimeOfDay(hour: 9, minute: 0),
    );
    await tester.pumpAndSettle();
    final timeRoute = ModalRoute.of(tester.element(find.byType(TimePickerDialog)))!;
    expect(timeRoute.transitionDuration, Duration.zero);
    Navigator.of(ctx).pop(const TimeOfDay(hour: 10, minute: 30));
    await tester.pumpAndSettle();
    expect(await timeFuture, const TimeOfDay(hour: 10, minute: 30));

    final sheetFuture = showAppBottomSheet<void>(
      context: ctx,
      builder: (_) => const SizedBox(height: 80, child: Text('底部弹层')),
    );
    await tester.pumpAndSettle();
    expect(find.text('底部弹层'), findsOneWidget);
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();
    await sheetFuture;
    expect(tester.takeException(), isNull);
  });
}

class _MockNonlinearTextScaler extends TextScaler {
  @override
  double scale(double fontSize) => fontSize < 20 ? fontSize * 1.6 : fontSize * 1.2;

  @override
  double get textScaleFactor => 1.6;
}

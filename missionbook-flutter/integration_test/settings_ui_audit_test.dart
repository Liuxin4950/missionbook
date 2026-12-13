
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_speech.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/settings/appearance_settings.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/entry/assistant_scope.dart';
import 'package:mission_book/presentation/me/appearance_preferences_sheets.dart';
import 'package:mission_book/presentation/shell/app_shell.dart';
import 'package:mission_book/presentation/theme/app_settings_scopes.dart';

import '../test/support/me_fakes.dart';
import '../test/support/performance_audit_fixture.dart';

/// 设备端 UI 冒烟：用 tester.tap 驱动真实 AppShell，不依赖 adb shell input。
///
/// 两个用例都跑在 PerformanceAuditFixture 的隔离内存库和内存界面比例设置上，
/// 不打开应用文件、不读取凭据，也不接触用户数据。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('我的→设置→界面比例切换到高→返回后仍保持', (tester) async {
    final fixture = PerformanceAuditFixture();
    final voice = AssistantVoiceController(_NoopSpeech());
    final development = DevelopmentModeController(supported: false);
    final assistant = fixture.createAssistant();
    // 内存版界面比例设置：write 落到局部变量，重新读取仍得到保存值。
    String? savedScale;
    final uiScale = UiScaleSettings(
      read: () async => savedScale,
      write: (value) async => savedScale = value,
    );
    await uiScale.load();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      voice.dispose();
      development.dispose();
      uiScale.dispose();
      await fixture.dispose();
    });

    await tester.pumpWidget(
      _shellApp(
        fixture: fixture,
        uiScale: uiScale,
        assistant: assistant,
        development: development,
        voice: voice,
      ),
    );
    await tester.pumpAndSettle();

    // 我的 → 设置
    await tester.tap(find.byKey(const ValueKey('navigation-icon-3')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('me-settings')));
    await tester.pumpAndSettle();

    final scaleRow = find.byKey(const Key('app-ui-scale'));
    expect(scaleRow, findsOneWidget, reason: '设置页应出现「界面比例」入口');

    // 打开弹层
    await tester.tap(scaleRow);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('ui-scale-option-high')),
      findsOneWidget,
      reason: '点击「界面比例」应弹出小/中/高选项',
    );

    // 切换到「高」并核对已保存值
    await tester.tap(find.byKey(const ValueKey('ui-scale-option-high')));
    await tester.pumpAndSettle();
    expect(uiScale.preference, UiScalePreference.high);
    expect(savedScale, UiScalePreference.high.name);
    expect(uiScale.factor, closeTo(UiScalePreference.high.factor, 1e-9));

    // 返回：关闭弹层后设置页显示值等于保存值
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ui-scale-option-high')), findsNothing);
    expect(
      find.descendant(of: scaleRow, matching: find.text('高')),
      findsOneWidget,
      reason: '返回设置页后尾部应显示已保存的「高」',
    );

    // 重新进入：弹层仍选中「高」
    await tester.tap(scaleRow);
    await tester.pumpAndSettle();
    final highOption = tester.widget<MotionSettingsOption>(
      find.byKey(const ValueKey('ui-scale-option-high')),
    );
    expect(highOption.selected, isTrue, reason: '重新进入后应保持已保存的高档');

    expect(tester.takeException(), isNull);
  });

  testWidgets('助手设置→开发模式入口→环境状态', (tester) async {
    final fixture = PerformanceAuditFixture();
    await fixture.seedSession('settings-ui-dev', turns: 1, reply: '收到。');
    final voice = AssistantVoiceController(_NoopSpeech());
    final development = DevelopmentModeController(supported: false);
    final assistant = fixture.createAssistant();
    final uiScale = UiScaleSettings(read: () async => null, write: (_) async {});
    await uiScale.load();
    await assistant.initialize();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      voice.dispose();
      development.dispose();
      uiScale.dispose();
      await fixture.dispose();
    });

    await tester.pumpWidget(
      _shellApp(
        fixture: fixture,
        uiScale: uiScale,
        assistant: assistant,
        development: development,
        voice: voice,
      ),
    );
    await tester.pumpAndSettle();

    // 我的 → 设置
    await tester.tap(find.byKey(const ValueKey('navigation-icon-3')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('me-settings')));
    await tester.pumpAndSettle();

    // 助手设置入口存在且可点
    final assistantEntry = find.byKey(const Key('settings-assistant-entry'));
    expect(assistantEntry, findsOneWidget, reason: '设置页应出现 AI 助手设置入口');
    await tester.tap(assistantEntry);
    await tester.pumpAndSettle();

    // 开发模式入口由共享控制器暴露，supported:false 时也应存在且可点
    final developmentEntry = find.byKey(
      const Key('assistant-development-mode-settings'),
    );
    expect(developmentEntry, findsOneWidget, reason: '助手设置应出现开发模式入口');
    // 开发模式入口在表单底部，先滚动到可见再点击，避免设备尺寸不同时落在屏幕外。
    await tester.ensureVisible(developmentEntry);
    await tester.pumpAndSettle();
    await tester.tap(developmentEntry);
    await tester.pumpAndSettle();

    // 进入环境状态页：未安装 / 未启动是合法状态，不崩溃、不无限 loading
    expect(find.text('开发模式'), findsWidgets, reason: '应已进入开发模式环境设置页');
    expect(find.text('本机 Linux 运行环境'), findsWidgets);
    expect(
      find.textContaining('未安装'),
      findsWidgets,
      reason: '未安装环境应显示下载安装状态而不是空白或异常',
    );
    expect(tester.takeException(), isNull);
  });
}

/// 复用生产外观与作用域，注入隔离夹具，让 AppShell 走真实导航与设置页。
Widget _shellApp({
  required PerformanceAuditFixture fixture,
  required UiScaleSettings uiScale,
  required AssistantController assistant,
  required DevelopmentModeController development,
  required AssistantVoiceController voice,
}) => MaterialApp(
  theme: AppTheme.light,
  builder: (context, child) => UiScaleSettingsScope(
    settings: uiScale,
    child: AssistantScope(
      controller: assistant,
      development: development,
      voice: voice,
      missions: fixture.missions,
      goals: fixture.goals,
      backup: TestBackup(),
      device: TestAppDevice(),
      child: child!,
    ),
  ),
  home: AppShell(
    missionService: fixture.missions,
    goalService: fixture.goals,
    backupService: TestBackup(),
    device: TestAppDevice(),
    assistant: assistant,
  ),
);

/// 冒烟不进入聊天，语音实现只满足作用域装配，不做任何 IO。
class _NoopSpeech implements AssistantSpeech {
  @override
  Future<bool> start({
    required void Function(String) onText,
    required VoidCallback onDone,
    VoidCallback? onProcessing,
    required void Function(String) onError,
  }) async => false;

  @override
  Future<void> cancel() async {}

  @override
  Future<void> stop() async {}
}
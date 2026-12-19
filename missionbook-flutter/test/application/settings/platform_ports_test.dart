import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/platform/assistant_attachment_picker.dart';
import 'package:mission_book/application/platform/backup_file_picker.dart';
import 'package:mission_book/application/platform/desktop_input.dart';
import 'package:mission_book/application/platform/file_export.dart';
import 'package:mission_book/application/platform/file_source.dart';
import 'package:mission_book/application/platform/platform_ports.dart';
import 'package:mission_book/application/platform/speech_model_store.dart';
import 'package:mission_book/application/platform/today_widget_appearance.dart';
import 'package:mission_book/application/platform/usage_widget_appearance.dart';

/// 只用于装配断言，任何端口方法都不应在测试中被调用。
class _UnusedPorts
    implements
        AssistantAttachmentPicker,
        BackupFilePicker,
        SpeechModelStore,
        DesktopInputPort,
        PlatformFileSourcePort,
        PlatformFileExportPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 两个外观端口的同名方法参数类型不同，Dart 不允许同一个类同时实现，
/// 因此拆成两个互不相关的替身。
class _UnusedTodayWidgetAppearance implements TodayWidgetAppearanceStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnusedUsageWidgetAppearance implements UsageWidgetAppearanceStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final unused = _UnusedPorts();
  final todayWidgetAppearance = _UnusedTodayWidgetAppearance();
  final usageWidgetAppearance = _UnusedUsageWidgetAppearance();
  final ports = PlatformPorts(
    attachments: unused,
    backupFiles: unused,
    speechModels: unused,
    todayWidgetAppearance: todayWidgetAppearance,
    usageWidgetAppearance: usageWidgetAppearance,
    desktopInput: unused,
    fileSources: unused,
    fileExport: unused,
  );

  testWidgets('PlatformPortsScope 下发同一 ports 实例', (tester) async {
    late PlatformPorts resolved;
    await tester.pumpWidget(
      PlatformPortsScope(
        ports: ports,
        child: Builder(
          builder: (context) {
            resolved = PlatformPortsScope.of(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(identical(resolved, ports), isTrue);
  });

  testWidgets('未装配 PlatformPortsScope 时 of 抛 StateError', (tester) async {
    Object? thrown;
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          try {
            PlatformPortsScope.of(context);
          } catch (error) {
            thrown = error;
          }
          return const SizedBox.shrink();
        },
      ),
    );
    expect(thrown, isA<StateError>());
    expect((thrown! as StateError).message, 'PlatformPorts 未装配');
  });
}
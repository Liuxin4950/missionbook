import 'package:flutter/widgets.dart';

import '../assistant/planning_html_preview.dart';
import 'assistant_attachment_picker.dart';
import 'backup_file_picker.dart';
import 'desktop_input.dart';
import 'file_export.dart';
import 'file_source.dart';
import 'speech_model_store.dart';
import 'today_widget_appearance.dart';
import 'usage_widget_appearance.dart';

/// 平台端口的统一集合；具体实现在 `lib/app_services.dart` 构造并注入。
class PlatformPorts {
  const PlatformPorts({
    required this.attachments,
    required this.backupFiles,
    required this.speechModels,
    required this.todayWidgetAppearance,
    required this.usageWidgetAppearance,
    required this.desktopInput,
    required this.fileSources,
    required this.fileExport,
    this.htmlPreview = const UnsupportedHtmlPreviewPort(),
  });

  final AssistantAttachmentPicker attachments;
  final BackupFilePicker backupFiles;
  final SpeechModelStore speechModels;
  final TodayWidgetAppearanceStore todayWidgetAppearance;
  final UsageWidgetAppearanceStore usageWidgetAppearance;
  final DesktopInputPort desktopInput;
  final PlatformFileSourcePort fileSources;
  final PlatformFileExportPort fileExport;
  final PlanningHtmlPreviewPort htmlPreview;
}

class PlatformPortsScope extends InheritedWidget {
  const PlatformPortsScope({super.key, required this.ports, required super.child});

  final PlatformPorts ports;

  /// 未包裹 Scope 时的默认端口；仅由装配层或测试显式安装，页面不直接读写。
  static PlatformPorts? _fallback;

  /// 安装默认端口，供无 Scope 的独立页面（如组件测试）使用。
  static void installFallback(PlatformPorts ports) => _fallback = ports;

  /// 清除默认端口，避免测试之间相互影响。
  static void clearFallback() => _fallback = null;

  static PlatformPorts? maybeOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PlatformPortsScope>()
          ?.ports ??
      _fallback;

  static PlatformPorts of(BuildContext context) {
    final ports = maybeOf(context);
    if (ports == null) throw StateError('PlatformPorts 未装配');
    return ports;
  }

  @override
  bool updateShouldNotify(PlatformPortsScope oldWidget) =>
      !identical(ports, oldWidget.ports);
}
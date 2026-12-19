import 'package:mission_book/application/platform/platform_ports.dart';
import 'package:mission_book/data/assistant/assistant_attachment_picker.dart';
import 'package:mission_book/data/backup/backup_file_picker.dart';
import 'package:mission_book/data/platform/desktop_input_channel.dart';
import 'package:mission_book/data/platform/file_export.dart';
import 'package:mission_book/data/platform/file_picker.dart';
import 'package:mission_book/data/settings/today_widget_appearance.dart';
import 'package:mission_book/data/settings/usage_widget_appearance.dart';
import 'package:mission_book/data/speech/speech_model_store.dart';

/// 组件测试用真实端口：小组件外观走平台通道，其余用本机实现。
/// 供不渲染整个 App 的独立页面测试在 setUpAll 中安装为默认端口。
PlatformPorts buildTestPlatformPorts() => PlatformPorts(
  attachments: createAssistantAttachmentPicker(),
  backupFiles: createBackupFilePicker(),
  speechModels: createSpeechModelStore(),
  todayWidgetAppearance: const PlatformTodayWidgetAppearanceStore(),
  usageWidgetAppearance: const PlatformUsageWidgetAppearanceStore(),
  desktopInput: DesktopInputChannel(),
  fileSources: createPlatformFileSourcePort(),
  fileExport: createPlatformFileExportPort(),
);
import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_speech.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/platform/assistant_attachment_picker.dart';
import 'package:mission_book/application/platform/backup_file_picker.dart';
import 'package:mission_book/application/platform/desktop_input.dart';
import 'package:mission_book/application/platform/file_export.dart';
import 'package:mission_book/application/platform/file_source.dart';
import 'package:mission_book/application/platform/platform_ports.dart';
import 'package:mission_book/application/platform/speech_model_store.dart';
import 'package:mission_book/application/platform/today_widget_appearance.dart';
import 'package:mission_book/application/platform/usage_widget_appearance.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/presentation/assistant/chat/assistant_page.dart';
import 'package:mission_book/presentation/assistant/chat/planning_library_page.dart';
import 'package:mission_book/presentation/assistant/entry/assistant_scope.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

class _RecordingExport implements PlatformFileExportPort {
  final savedTexts = <({String fileName, String content})>[];

  @override
  Future<String?> saveText(String fileName, String content) async {
    savedTexts.add((fileName: fileName, content: content));
    return '已保存到 /tmp/$fileName';
  }

  @override
  Future<String?> saveFilePath(
    String sourcePath,
    String fileName, {
    String? mimeType,
  }) async => '已保存到 /tmp/$fileName';
}

class _UnusedPorts
    implements
        AssistantAttachmentPicker,
        BackupFilePicker,
        SpeechModelStore,
        DesktopInputPort,
        PlatformFileSourcePort {
  @override
  bool get supported => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnusedToday implements TodayWidgetAppearanceStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnusedUsage implements UsageWidgetAppearanceStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubSpeech implements AssistantSpeech {
  @override
  Future<bool> start({
    required void Function(String) onText,
    required VoidCallback onDone,
    VoidCallback? onProcessing,
    required void Function(String) onError,
  }) async => true;
  @override
  Future<void> stop() async {}
  @override
  Future<void> cancel() async {}
}

class _DeliveryLibrary implements PlanningLibrary {
  final exportedIds = <String>[];

  @override
  Future<Map<String, Object?>> saveTextFile(
    String name,
    String content, {
    bool overwrite = false,
    Map<String, Object?>? provenance,
  }) async => {
    'fileId': 'novel-1',
    'name': name,
    'kind': 'text',
    'extension': 'txt',
    'bytes': utf8.encode(content).length,
    'characters': content.runes.length,
    'lines': content.split('\n').length,
    'writable': true,
    'originalAvailable': true,
  };

  @override
  Future<Map<String, Object?>> appendTextFile(
    String id,
    String content, {
    bool ensureNewline = true,
  }) async => {
    'fileId': id,
    'name': '星海纪元.txt',
    'kind': 'text',
    'extension': 'txt',
    'bytes': 612000,
    'characters': 201000,
    'lines': 3420,
    'appendedChars': content.runes.length,
    'appendedLines': content.split('\n').length,
  };

  @override
  Future<Map<String, Object?>> describe(
    String id, {
    bool ensureIndex = false,
    CancellationToken? token,
  }) async => {
    'fileId': id,
    'name': '星海纪元.txt',
    'kind': 'text',
    'extension': 'txt',
    'bytes': 612000,
    'characters': 201000,
    'lines': 3420,
    'writable': true,
    'originalAvailable': true,
    'processedPages': const <String, Object?>{},
    'readPages': const <int>[],
    'failedPages': const <String, String>{},
  };

  @override
  Future<Map<String, Object?>> read(
    String id,
    int offset,
    String? query, {
    int? page,
    int? startLine,
    int? endLine,
    int? startChar,
    int? maxChars,
    int? maxResultBytes,
    int? limit,
    CancellationToken? token,
  }) async => {
    'fileId': id,
    'name': '星海纪元.txt',
    'kind': 'text',
    'text': '第一章 启航\n星舰驶入深空。',
    'startLine': 1,
    'endLine': 2,
    'totalLines': 2,
    'hasMore': false,
  };

  @override
  Future<String?> exportFile(String id) async {
    exportedIds.add(id);
    return '已保存到 /tmp/星海纪元.txt';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('对话中展示工作空间文件交付卡片并支持下载与普通气泡下载 txt/md', (tester) async {
    final db = AppDatabase(executor: NativeDatabase.memory());
    final repo = DriftMissionRepository(db);
    final missions = MissionService(repo);
    final goals = goalServiceForTest(DriftGoalRepository(db));
    final library = _DeliveryLibrary();
    final exporter = _RecordingExport();
    final settings = MemoryAssistantSettingsStore();
    var step = 0;
    final model = ScriptedModel([
      (_) {
        step++;
        return ModelResponse(
          message: AssistantMessage(
            content: [
              ToolCallBlock(
                id: 'c1',
                name: 'library',
                input: const {
                  'method': 'post',
                  'scope': 'create',
                  'name': '星海纪元.txt',
                  'content': '序章',
                },
              ),
            ],
            provider: 'test',
            model: 'test',
          ),
          stopReason: ModelStopReason.toolUse,
        );
      },
      (_) {
        step++;
        return ModelResponse(
          message: AssistantMessage(
            content: [
              ToolCallBlock(
                id: 'c2',
                name: 'library',
                input: const {
                  'method': 'update',
                  'scope': 'append',
                  'fileId': 'novel-1',
                  'content': '第一章 启航',
                },
              ),
            ],
            provider: 'test',
            model: 'test',
          ),
          stopReason: ModelStopReason.toolUse,
        );
      },
      (_) {
        step++;
        return textResponse(
          '# 星海纪元创作完成\n\n已写入 20.1 万字正文。\n\n[打开或下载小说正文](library://novel-1)',
        );
      },
    ]);
    final assistant = AssistantController(
      sessionStore: DriftSessionStore(db),
      settingsStore: settings,
      missions: missions,
      goals: goals,
      unifiedReader: DriftUnifiedReader(db),
      library: library,
      modelOverrides: {'deepseek-chat': model},
    );
    final development = DevelopmentModeController(supported: false);
    final voice = AssistantVoiceController(_StubSpeech());

    try {
      await assistant.initialize();
      await assistant.setPermissionMode(AssistantPermissionMode.full);

      final unused = _UnusedPorts();
      final ports = PlatformPorts(
        attachments: unused,
        backupFiles: unused,
        speechModels: unused,
        todayWidgetAppearance: _UnusedToday(),
        usageWidgetAppearance: _UnusedUsage(),
        desktopInput: unused,
        fileSources: unused,
        fileExport: exporter,
      );

      await tester.pumpWidget(
        PlatformPortsScope(
          ports: ports,
          child: MaterialApp(
            theme: AppTheme.light,
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: AssistantScope(
              controller: assistant,
              development: development,
              voice: voice,
              missions: missions,
              goals: goals,
              child: AssistantPage(controller: assistant, development: development),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.runAsync(() => assistant.send('帮我写小说'));
      await tester.pumpAndSettle();
      expect(step, 3);

      // 同轮多步工具调用合并为一个最外层「处理过程 · 2 项操作」。
      expect(find.textContaining('处理过程'), findsOneWidget);
      expect(find.textContaining('2 项操作'), findsOneWidget);
      expect(find.textContaining('1 项操作'), findsNothing);

      // 工作空间文件交付卡片（去重后展示最新统计 20.1 万字）。
      expect(find.byKey(const Key('library-delivery-card-novel-1')), findsOneWidget);
      expect(find.text('星海纪元.txt'), findsOneWidget);
      expect(find.textContaining('文本 · 20.1 万字 · 3420 行'), findsOneWidget);

      await tester.tap(find.byKey(const Key('library-delivery-download-novel-1')));
      await tester.pumpAndSettle();
      expect(library.exportedIds, ['novel-1']);

      // 长按正文文本同时展示「复制」和「下载」，点击「下载」导出选中文本。
      await tester.longPress(find.text('已写入 20.1 万字正文。'));
      await tester.pumpAndSettle();
      expect(find.text('复制'), findsOneWidget);
      expect(find.text('下载'), findsOneWidget);
      await tester.tap(find.text('下载'));
      await tester.pumpAndSettle();
      expect(exporter.savedTexts, hasLength(1));
      expect(exporter.savedTexts.first.fileName, endsWith('.txt'));

      // 打开消息操作单并选择下载为 Markdown (.md)。
      await tester.tap(find.byKey(const Key('assistant-message-actions')).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('assistant-download-md')));
      await tester.pumpAndSettle();
      expect(exporter.savedTexts, hasLength(2));
      expect(exporter.savedTexts.last.fileName, '星海纪元创作完成.md');
      expect(exporter.savedTexts.last.content, contains('已写入 20.1 万字正文'));

      // 点击正文内的 library:// 链接直接打开对应资料阅读器，不再提示无法打开链接。
      await tester.tap(find.text('打开或下载小说正文'));
      await tester.pumpAndSettle();
      expect(find.byType(PlanningLibraryReaderPage), findsOneWidget);
      expect(find.textContaining('无法打开该链接'), findsNothing);
      expect(find.textContaining('星舰驶入深空。'), findsOneWidget);
    } finally {
      assistant.stop();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => assistant.close());
      assistant.dispose();
      development.dispose();
      voice.dispose();
      await tester.runAsync(() async {
        await missions.dispose();
        await goals.dispose();
        await db.close();
      });
    }
  });
}

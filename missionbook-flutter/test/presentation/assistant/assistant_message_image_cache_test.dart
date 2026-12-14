import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/presentation/assistant/chat/assistant_page.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

// 1×1 PNG，仅用于生成稳定的 data URL 图片消息。
const _imageDataUrl =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=';

void main() {
  testWidgets('同页消息复用图片缓存，不同页面各自持有缓存', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final firstWorkspace = _Workspace();
    final secondWorkspace = _Workspace();
    try {
      late final AssistantController first;
      late final AssistantController second;
      // 会话初始化与模型调用走真实异步，避免在 fake async 中等待 Drift 写入。
      await tester.runAsync(() async {
        first = await firstWorkspace.open(2);
        second = await secondWorkspace.open(1);
        await _sendImage(first);
        await _sendImage(first);
        await _sendImage(second);
      });

      await tester.pumpWidget(_host(first, 'first'));
      await tester.pump();
      // 生产默认走后台 isolate 解码，首帧为占位；等待解码完成后重建。
      final firstImages = await _waitForImages(tester, 2);
      expect(firstImages, hasLength(2));
      expect(
        identical(firstImages[0], firstImages[1]),
        isTrue,
        reason: '同一页内同 URL 应命中同一份解码缓存',
      );

      await tester.pumpWidget(_host(second, 'second'));
      await tester.pump();
      final secondImages = await _waitForImages(tester, 1);
      expect(secondImages, isNotEmpty);
      expect(
        secondImages.any((image) => identical(image, firstImages.first)),
        isFalse,
        reason: '两个页面不应共享同一个缓存实例或可变计数',
      );
    } finally {
      // 页面与控制器在测试体内结束，避免 Drift 会话写入定时器挂到下一个用例。
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await firstWorkspace.close();
        await secondWorkspace.close();
      });
    }
  });
}

Widget _host(AssistantController controller, String pageId) => MaterialApp(
  theme: AppTheme.light,
  home: AssistantPage(
    key: ValueKey(pageId),
    controller: controller,
    development: DevelopmentModeController(supported: false),
  ),
);

Future<void> _sendImage(AssistantController controller) => controller
    .sendMessage(
      UserMessage.withContent(
        content: [
          const TextBlock(text: '图片'),
          ImageBlock(url: _imageDataUrl, label: 'shot.png'),
        ],
      ),
    )
    .then((_) {});

List<MemoryImage> _memoryImages(WidgetTester tester) {
  final result = <MemoryImage>[];
  for (final image in tester.widgetList<Image>(find.byType(Image))) {
    final provider = image.image;
    if (provider is ResizeImage && provider.imageProvider is MemoryImage) {
      result.add(provider.imageProvider as MemoryImage);
    }
  }
  return result;
}

/// 后台 isolate 解码需要真实事件循环；有界轮询直到图片全部装配完成。
Future<List<MemoryImage>> _waitForImages(
  WidgetTester tester,
  int expected,
) async {
  for (var i = 0; i < 100; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    final images = _memoryImages(tester);
    if (images.length >= expected) return images;
  }
  return _memoryImages(tester);
}

class _Workspace {
  final AppDatabase database = AppDatabase(executor: NativeDatabase.memory());
  late final MissionService missions = MissionService(
    DriftMissionRepository(database),
  );
  late final GoalService goals = goalServiceForTest(
    DriftGoalRepository(database),
  );
  final _controllers = <AssistantController>[];
  bool _closed = false;

  Future<AssistantController> open(int responses) async {
    final model = ScriptedModel([
      for (var i = 0; i < responses; i++) (_) => textResponse('收到'),
    ]);
    final settingsStore = MemoryAssistantSettingsStore();
    // 服务的凭据引用仍是 legacy 键；用例显式准备 Key，避免依赖替身默认值。
    await settingsStore.saveCredential('DEEPSEEK_API_KEY', 'test-key');
    final controller = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: DriftSessionStore(database),
      settingsStore: settingsStore,
      missions: missions,
      goals: goals,
      modelOverrides: {'deepseek-chat': model},
    );
    await controller.initialize();
    _controllers.add(controller);
    return controller;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final controller in _controllers) {
      await controller.close();
      controller.dispose();
    }
    await missions.dispose();
    await goals.dispose();
    await database.close();
  }
}

import 'dart:ui' show FrameTiming;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/chat/development_mode_view.dart';
import 'package:mission_book/presentation/assistant/chat/development_transcript.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_markdown.dart';

// 只替换事件来源。历史行、消息渲染、选择区域和滚动均使用生产组件。
class _Replay extends ChatTranscript {
  @override
  List<ChatItem> items = [];
}

class _Controller extends DevelopmentModeController {
  _Controller() : super(supported: true);
  @override
  final _Replay transcript = _Replay();
  @override
  bool get connected => true;

  void emit(List<ChatItem> history, String text) {
    transcript.items = [...history, _reply('tail', text, live: true)];
    notifyListeners();
  }
}

AssistantChatItem _reply(String id, String text, {bool live = false}) =>
    AssistantChatItem(
      id: id,
      text: text,
      reasoning: '',
      streaming: live,
      interrupted: false,
      isFinalAnswer: true,
    );

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final turns in [20, 200]) {
    testWidgets('开发会话与流式 Markdown 负载 $turns', (tester) async {
      expect(kProfileMode, isTrue);
      final dev = _Controller();
      final scroll = ScrollController();
      final history = <ChatItem>[
        for (var i = 0; i < turns; i++) ...[
          UserChatItem(
            seq: i,
            time: DateTime(2026),
            text: '安排第 $i 周的计划',
            images: const [],
            files: const [],
          ),
          _reply('m$i', '第 **$i** 周，先核对进度，再安排复习。'),
        ],
        UserChatItem(
          seq: turns,
          time: DateTime(2026),
          text: '整理计划',
          images: const [],
          files: const [],
        ),
      ];
      final source = ValueNotifier('开始');
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        dev.dispose();
        scroll.dispose();
        source.dispose();
      });
      dev.emit(history, '开始');
      Future<void> mount(Widget child) => tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(body: child),
        ),
      );
      await mount(
        DevelopmentModeView(
          controller: dev,
          scrollController: scroll,
          onUsePrompt: (_) {},
          onOpenSettings: () {},
          onPickWorkspace: () {},
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      for (var i = 0; i < 4; i++) {
        scroll.jumpTo(scroll.position.maxScrollExtent);
        await tester.pump();
      }
      final hz = tester.view.display.refreshRate;
      final budget = 1000000 / (hz > 0 ? hz : 60);
      Future<void> measure(String name, ValueChanged<int> step) async {
        await Future<void>.delayed(const Duration(milliseconds: 1100));
        final frames = <FrameTiming>[];
        void collect(List<FrameTiming> batch) => frames.addAll(batch);
        binding.addTimingsCallback(collect);
        try {
          for (var i = 0; i < 60; i++) {
            step(i);
            await tester.pump(const Duration(milliseconds: 20));
          }
          await Future<void>.delayed(const Duration(milliseconds: 1200));
        } finally {
          binding.removeTimingsCallback(collect);
        }
        expect(frames, isNotEmpty);
        double p90(Duration Function(FrameTiming) part) {
          final us = frames.map((f) => part(f).inMicroseconds).toList()..sort();
          return us[((us.length - 1) * .9).ceil()] / 1000;
        }

        final result = {
          'hz': hz,
          'frames': frames.length,
          'ui_p90_ms': p90((f) => f.buildDuration),
          'raster_p90_ms': p90((f) => f.rasterDuration),
          'over_budget': frames
              .where(
                (f) =>
                    f.buildDuration.inMicroseconds > budget ||
                    f.rasterDuration.inMicroseconds > budget,
              )
              .length,
          'mounted_history': find
              .byType(DevelopmentUserBubble)
              .evaluate()
              .length,
        };
        binding.reportData ??= {};
        binding.reportData!['${name}_$turns'] = result;
        debugPrint('LOAD $name $turns $result');
      }

      await measure('development', (i) {
        dev.emit(history, '正在整理第 $i 条记录');
        if (i % 3 == 0) {
          scroll.jumpTo(
            (scroll.position.maxScrollExtent - (i % 6 == 0 ? 80 : 0))
                .clamp(
                  scroll.position.minScrollExtent,
                  scroll.position.maxScrollExtent,
                )
                .toDouble(),
          );
        }
      });
      source.value = List.generate(turns, (i) => '**计划 $i**，检查进度。\n\n').join();
      await mount(
        SingleChildScrollView(
          child: ValueListenableBuilder<String>(
            valueListenable: source,
            builder: (context, value, _) =>
                AssistantMarkdown(text: value, streaming: true),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await measure('markdown', (i) => source.value += '第 $i 项 **复习**\n\n');
    }, skip: !const bool.fromEnvironment('RUN_PERFORMANCE_AUDIT'));
  }
}

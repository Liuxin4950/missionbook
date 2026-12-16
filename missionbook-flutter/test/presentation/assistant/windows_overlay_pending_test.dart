import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/presentation/assistant/desktop/windows_assistant_overlay.dart';

void main() {
  group('windowsOverlayPhaseLabel', () {
    test('把已知阶段映射为可见文案', () {
      expect(windowsOverlayPhaseLabel('failed'), '处理失败');
      expect(windowsOverlayPhaseLabel('waitingConfirmation'), '等待确认');
      expect(windowsOverlayPhaseLabel('waitingAnswer'), '等待回答');
      expect(windowsOverlayPhaseLabel('executingTool'), '正在执行工具');
      expect(windowsOverlayPhaseLabel('receivingOutput'), '正在接收输出');
      expect(windowsOverlayPhaseLabel('requestingModel'), '正在请求模型');
    });

    test('空闲或未知阶段不显示文案', () {
      expect(windowsOverlayPhaseLabel('idle'), isEmpty);
      expect(windowsOverlayPhaseLabel(''), isEmpty);
      expect(windowsOverlayPhaseLabel('unknown'), isEmpty);
    });
  });

  group('windowsOverlayPendingPreviewList', () {
    test('最多截断到 3 条且忽略非 Map 元素', () {
      final raw = [
        {'id': 'a'},
        'invalid',
        {'id': 'b'},
        {'id': 'c'},
        {'id': 'd'},
      ];
      final previews = windowsOverlayPendingPreviewList(raw);
      expect(previews.map((item) => item['id']), ['a', 'b', 'c']);
    });

    test('非列表输入返回空列表', () {
      expect(windowsOverlayPendingPreviewList(null), isEmpty);
      expect(windowsOverlayPendingPreviewList('x'), isEmpty);
    });
  });

  group('windowsOverlayPendingTotal', () {
    test('总数取原始列表长度', () {
      expect(
        windowsOverlayPendingTotal(
          const <Map<String, Object?>>[{}, {}, {}, {}],
        ),
        4,
      );
      expect(windowsOverlayPendingTotal([]), 0);
      expect(windowsOverlayPendingTotal(null), 0);
    });
  });
}
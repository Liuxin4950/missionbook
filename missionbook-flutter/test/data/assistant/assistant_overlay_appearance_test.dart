import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/settings/appearance_settings.dart';
import 'package:mission_book/data/assistant/assistant_overlay_appearance.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    test('$platform 悬浮窗不覆盖分页与转场偏好，只接收相关外观变化', () async {
      final desktop = platform == TargetPlatform.windows;
      debugDefaultTargetPlatformOverride = platform;
      const channel = MethodChannel('mission_book/device');
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      });
      final theme = ThemeSettings(read: () async => null, write: (_) async {});
      final scale = UiScaleSettings(
        read: () async => null,
        write: (_) async {},
      );
      String? saved;
      final motion = MotionSettings(
        read: () async => saved,
        write: (value) async => saved = value,
      );
      bindAssistantOverlayAppearance(
        theme: theme,
        scale: scale,
        motion: motion,
      );
      expect(calls, hasLength(desktop ? 3 : 0));
      calls.clear();
      await motion.selectPageStyle(PageMotionStyle.fade);
      await motion.selectOpenSubpagesInPane(false);
      expect(calls, isEmpty);
      await motion.selectCurveStyle(MotionCurveStyle.gentle);
      await theme.select(ThemePreference.dark);
      await scale.select(UiScalePreference.high);
      expect(
        calls.map((call) => call.method),
        desktop
            ? [
                'syncAssistantOverlayMotion',
                'syncAssistantOverlayTheme',
                'syncAssistantOverlayUiScale',
              ]
            : List.filled(3, 'refreshAssistantOverlayAppearance'),
      );
      if (!desktop)
        expect(calls.map((call) => call.arguments), everyElement(isNull));
      final restored = MotionSettings(
        read: () async => saved,
        write: (_) async {},
      );
      await restored.load();
      expect(restored.pageStyle, PageMotionStyle.fade);
      expect(restored.openSubpagesInPane, isFalse);
      expect(restored.curveStyle, MotionCurveStyle.gentle);
      for (final preference in [theme, scale, motion, restored]) {
        preference.dispose();
      }
    });
  }
}

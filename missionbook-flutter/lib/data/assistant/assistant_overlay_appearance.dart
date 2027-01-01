import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../application/assistant/assistant_settings.dart';
import '../../application/settings/appearance_settings.dart';

/// 在三个本机偏好读完后绑定，监听随偏好实例一同释放。
/// Android 读取同一份文件，Windows 独立引擎需要接收最新显示值。
void bindAssistantOverlayAppearance({
  required ThemeSettings theme,
  required UiScaleSettings scale,
  required MotionSettings motion,
}) {
  if (!_supportsOverlay) return;
  final desktop = defaultTargetPlatform == TargetPlatform.windows;
  void bind<T>(
    ChangeNotifier settings,
    T Function() read,
    String method,
    Object Function(T) encode,
  ) {
    var previous = read();
    if (desktop) unawaited(_notifyOverlay(method, encode(previous)));
    settings.addListener(() {
      final current = read();
      if (current == previous) return;
      previous = current;
      unawaited(
        desktop
            ? _notifyOverlay(method, encode(current))
            : _notifyOverlay('refreshAssistantOverlayAppearance'),
      );
    });
  }

  bind(
    theme,
    () => theme.preference,
    'syncAssistantOverlayTheme',
    (value) => value.name,
  );
  bind(
    scale,
    () => scale.preference,
    'syncAssistantOverlayUiScale',
    (value) => value.name,
  );
  bind(
    motion,
    () => (motion.preference, motion.curveStyle),
    'syncAssistantOverlayMotion',
    (value) => {'preference': value.$1.name, 'curveStyle': value.$2.name},
  );
}

bool get _supportsOverlay =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.windows);

/// 将已保存角色的展示字段同步给原生悬浮入口。
Future<void> syncAssistantOverlayPersona(AssistantPersona persona) async {
  if (!_supportsOverlay) return;
  await _notifyOverlay('syncAssistantOverlayPersona', {
    'name': persona.name,
    'avatar': persona.avatar.name,
    'avatarAsset': persona.avatar.asset,
    'customAvatarBase64': persona.customAvatarBase64,
  });
}

Future<void> _notifyOverlay(String method, [Object? value]) async {
  try {
    await const MethodChannel(
      'mission_book/device',
    ).invokeMethod<void>(method, value);
  } on MissingPluginException {
    // 测试环境或未装配悬浮入口的宿主。
  } on PlatformException catch (error) {
    debugPrint('悬浮入口刷新失败：${error.code}');
  }
}

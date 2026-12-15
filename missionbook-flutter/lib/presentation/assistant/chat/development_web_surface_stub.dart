import 'package:flutter/material.dart';

import '../../../core/theme/app_tokens.dart';
import 'development_web_surface.dart' show DevelopmentWebSurfaceController;

bool get developmentWebSurfaceSupported => false;
bool get developmentWebSurfaceUsesNativeWindow => false;

class DevelopmentWebSurface extends StatelessWidget {
  const DevelopmentWebSurface({
    super.key,
    required this.launchUrl,
    this.active = true,
    this.controller,
    required this.onOpenExternal,
    required this.onSwitchToNative,
  });

  final String launchUrl;
  final bool active;
  final DevelopmentWebSurfaceController? controller;
  final VoidCallback onOpenExternal;
  final VoidCallback onSwitchToNative;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(AppMetrics.spaceXl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('当前平台暂不支持内嵌完整 DSH 视图。', textAlign: TextAlign.center),
          const SizedBox(height: AppMetrics.spaceMd),
          Wrap(
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceSm,
            alignment: WrapAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: onOpenExternal,
                icon: const Icon(Icons.open_in_new_rounded),
                label: const Text('在浏览器中打开'),
              ),
              OutlinedButton(
                onPressed: onSwitchToNative,
                child: const Text('返回精简视图'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

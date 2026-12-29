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
    this.sandboxed = false,
    this.onBlockedNavigation,
    this.loadingLabel,
    this.errorTitle,
    this.errorHint,
    this.switchActionLabel,
    required this.onOpenExternal,
    required this.onSwitchToNative,
  });

  final String launchUrl;
  final bool active;
  final DevelopmentWebSurfaceController? controller;
  final bool sandboxed;
  final ValueChanged<Uri>? onBlockedNavigation;
  final String? loadingLabel;
  final String? errorTitle;
  final String? errorHint;
  final String? switchActionLabel;
  final VoidCallback onOpenExternal;
  final VoidCallback onSwitchToNative;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(AppMetrics.spaceXl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            errorHint ?? '当前平台暂不支持内嵌网页视图。',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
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
                child: Text(switchActionLabel ?? '返回精简视图'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

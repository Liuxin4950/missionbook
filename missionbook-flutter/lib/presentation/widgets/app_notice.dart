import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';

typedef AppNoticeAction = ({String label, VoidCallback onPressed});

/// 应用内的短提示按窗口展示，左右栏和弹层共用一个位置。
void showAppNotice(
  BuildContext context,
  String message, {
  AppNoticeAction? action,
}) {
  AppNotice.maybeOf(context)?.show(
    message,
    action: action == null
        ? null
        : (
            label: action.label,
            onPressed: () {
              if (context.mounted) action.onPressed();
            },
          ),
  );
}

class AppNotice {
  AppNotice._(this._overlay);
  final OverlayState _overlay;
  static final _windows = Expando<AppNotice>();
  OverlayEntry? _entry;
  Widget _banner = const SizedBox.shrink();

  static AppNotice? maybeOf(BuildContext context) =>
      forOverlay(Overlay.maybeOf(context, rootOverlay: true));

  static AppNotice? forOverlay(OverlayState? overlay) =>
      overlay == null ? null : _windows[overlay] ??= AppNotice._(overlay);

  void show(String message, {AppNoticeAction? action}) {
    if (!_overlay.mounted || message.trim().isEmpty) return;
    _banner = _NoticeBanner(message, action, dismiss);
    if (_entry == null) {
      _entry = OverlayEntry(builder: (_) => _banner);
      _overlay.insert(_entry!);
    } else {
      // 同一帧的多次请求也只构建一份，新提示取代旧提示，不排队重放。
      _entry!.markNeedsBuild();
    }
  }

  void dismiss() {
    _entry?.remove();
    _entry?.dispose();
    _entry = null;
    _banner = const SizedBox.shrink();
  }
}

class _NoticeBanner extends StatefulWidget {
  const _NoticeBanner(this.message, this.action, this.dismiss);
  final String message;
  final AppNoticeAction? action;
  final VoidCallback dismiss;

  @override
  State<_NoticeBanner> createState() => _NoticeBannerState();
}

class _NoticeBannerState extends State<_NoticeBanner> {
  Timer? _timer;
  bool _actionInvoked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _restartTimer();
  }

  @override
  void didUpdateWidget(_NoticeBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    _actionInvoked = false;
    _restartTimer();
  }

  void _restartTimer() {
    _timer?.cancel();
    if (MediaQuery.accessibleNavigationOf(context) && widget.action != null) {
      return;
    }
    _timer = Timer(
      Duration(seconds: widget.action == null ? 3 : 8),
      widget.dismiss,
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final theme = Theme.of(context).snackBarTheme;
    final action = widget.action;
    final close = IconButton(
      tooltip: '关闭提示',
      onPressed: widget.dismiss,
      icon: Icon(
        Icons.close_rounded,
        color: colors.onInverseSurface,
        size: AppMetrics.iconSm,
      ),
    );
    return SafeArea(
      bottom: false,
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppMetrics.spaceLg,
            vertical: AppMetrics.spaceSm,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 560,
              maxHeight: MediaQuery.sizeOf(context).height * .35,
            ),
            child: TweenAnimationBuilder<double>(
              key: ValueKey(widget.message),
              tween: Tween(begin: 0, end: 1),
              duration: AppMotion.resolve(context, AppMotion.quick),
              curve: AppMotion.curveOf(context),
              builder: (_, t, child) => Opacity(
                opacity: t,
                child: Transform.translate(
                  offset: Offset(0, -12 * (1 - t)),
                  child: child,
                ),
              ),
              child: Semantics(
                liveRegion: true,
                child: Material(
                  key: const Key('app-top-notice'),
                  color: theme.backgroundColor ?? colors.inverseSurface,
                  shape: theme.shape,
                  elevation: 4,
                  clipBehavior: Clip.antiAlias,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: SingleChildScrollView(
                          primary: false,
                          padding: const EdgeInsets.fromLTRB(
                            AppMetrics.spaceLg,
                            AppMetrics.spaceMd,
                            AppMetrics.spaceXs,
                            AppMetrics.spaceMd,
                          ),
                          child: Text(
                            widget.message,
                            style:
                                theme.contentTextStyle ??
                                Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(color: colors.onInverseSurface),
                          ),
                        ),
                      ),
                      if (action != null)
                        TextButton(
                          onPressed: () {
                            if (_actionInvoked) return;
                            _actionInvoked = true;
                            widget.dismiss();
                            action.onPressed();
                          },
                          style: AppTheme.textActionStyle(
                            foregroundColor: colors.onInverseSurface,
                          ),
                          child: Text(action.label),
                        ),
                      close,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../application/errors/user_error_message.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../application/notifications/proactive_notifications.dart';
import '../../widgets/app_chrome.dart';

/// 主动助手提醒的渠道与安静时段；其余频率参数沿用默认策略。
class AssistantProactiveSettings extends StatefulWidget {
  const AssistantProactiveSettings({super.key, required this.preferences});

  final ProactivePreferencesStore preferences;

  @override
  State<AssistantProactiveSettings> createState() =>
      _AssistantProactiveSettingsState();
}

class _AssistantProactiveSettingsState extends State<AssistantProactiveSettings> {
  ProactivePreferences _value = const ProactivePreferences();
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _value = widget.preferences.value;
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      await widget.preferences.load();
      if (mounted) setState(() => _value = widget.preferences.value);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '主动提醒设置读取失败'),
        );
      }
    }
  }

  Future<void> _save(ProactivePreferences next) async {
    if (_saving) return;
    final previous = _value;
    setState(() {
      _value = next;
      _saving = true;
      _error = null;
    });
    try {
      await widget.preferences.save(next);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _value = previous;
        _error = userErrorMessage(error, fallback: '主动提醒设置未保存，请重试');
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppSectionCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            key: const Key('assistant-proactive-notifications'),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.spaceLg,
              vertical: AppMetrics.spaceSm,
            ),
            secondary: const Icon(Icons.notifications_active_outlined),
            title: const Text('主动助手提醒'),
            subtitle: const Text('有待跟进任务时推送系统通知'),
            value: _value.systemNotificationsEnabled,
            onChanged: _saving
                ? null
                : (enabled) => _save(
                    _value.copyWith(systemNotificationsEnabled: enabled),
                  ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppMetrics.spaceLg,
              AppMetrics.spaceMd,
              AppMetrics.spaceLg,
              AppMetrics.spaceLg,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('安静时段', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: AppMetrics.spaceXs),
                Text(
                  '此期间仅在应用内提示',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.appColors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppMetrics.spaceMd),
                Row(
                  children: [
                    Expanded(
                      child: _HourDropdown(
                        key: const Key('assistant-proactive-quiet-start'),
                        label: '开始',
                        value: _value.quietStartHour,
                        enabled: !_saving,
                        onChanged: (hour) => _save(
                          _value.copyWith(quietStartHour: hour),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppMetrics.spaceMd),
                    Expanded(
                      child: _HourDropdown(
                        key: const Key('assistant-proactive-quiet-end'),
                        label: '结束',
                        value: _value.quietEndHour,
                        enabled: !_saving,
                        onChanged: (hour) => _save(
                          _value.copyWith(quietEndHour: hour),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppMetrics.spaceLg,
                0,
                AppMetrics.spaceLg,
                AppMetrics.spaceLg,
              ),
              child: Text(
                error,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.appColors.error,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _HourDropdown extends StatelessWidget {
  const _HourDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final int value;
  final bool enabled;
  final ValueChanged<int> onChanged;

  static String _hourLabel(int hour) => '${hour.toString().padLeft(2, '0')}:00';

  @override
  Widget build(BuildContext context) {
    return InputDecorator(
      decoration: InputDecoration(labelText: label, isDense: true),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: value,
          isDense: true,
          isExpanded: true,
          onChanged: enabled
              ? (hour) {
                  if (hour != null) onChanged(hour);
                }
              : null,
          items: [
            for (var hour = 0; hour < 24; hour++)
              DropdownMenuItem(value: hour, child: Text(_hourLabel(hour))),
          ],
        ),
      ),
    );
  }
}
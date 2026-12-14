import '../../domain/calendar_date.dart';
import 'dart:convert';

import 'app_usage_service.dart';

/// 生成桌面「使用统计」小组件快照。
///
/// 复用与今天页/使用页相同的 [AppUsageService]（只读 JSONL；系统聚合兜底保持关闭），
/// 输出亮屏为主、应用前台为次、屏幕关闭/24 小时分布与 Top 应用。
/// 日期按设备本地日（与使用记录一致），不跟随任务排期的 Asia/Shanghai 日界。
/// 未授权、感知关闭或暂停时返回 null：原生状态下会显示对应引导，不把“无权限”
/// 伪装成“零使用”。
Future<Map<String, Object?>?> buildUsageWidgetSnapshot({
  required AppUsageService service,
  required DateTime now,
}) async {
  final status = await service.status();
  if (status['granted'] != true) return null;
  if (status['enabled'] != true || status['paused'] == true) return null;

  final date = calendarDate(now);
  final appsResult = await service.query(
    range: 'custom',
    start: date,
    end: date,
    groupBy: 'app',
    limit: 5,
  );
  final hoursResult = await service.query(
    range: 'custom',
    start: date,
    end: date,
    groupBy: 'hour',
    limit: 24,
  );

  final hourly = List<int>.filled(24, 0);
  for (final item in hoursResult.items) {
    final hour = item.hour;
    if (hour != null && hour >= 0 && hour < 24) {
      hourly[hour] = item.seconds.clamp(0, 24 * 60 * 60);
    }
  }
  final screenHourly = (appsResult.screenOnByHour ?? List<int>.filled(24, 0))
      .map((value) => value.clamp(0, 24 * 60 * 60))
      .toList(growable: false);
  final total = appsResult.totalSeconds;
  final apps = <Map<String, Object?>>[];
  for (final item in appsResult.items.take(5)) {
    if (item.seconds <= 0) continue;
    final rawShare = item.share ?? (total > 0 ? item.seconds / total : 0.0);
    apps.add({
      'label': _boundedLabel(item.label),
      'seconds': item.seconds,
      'share': double.parse(rawShare.clamp(0.0, 1.0).toStringAsFixed(4)),
    });
  }
  return {
    'schemaVersion': 2,
    'date': date,
    'screenOnSeconds': appsResult.screenOnSeconds,
    'appSeconds': total,
    'screenOffSeconds': appsResult.screenOffSeconds,
    'elapsedSeconds': appsResult.elapsedSeconds,
    'screenCoverage': appsResult.screenCoverage.wire,
    'hourly': hourly,
    'screenHourly': screenHourly,
    'apps': apps,
    'generatedAt': now.millisecondsSinceEpoch,
  };
}

/// 原生快照限制 label ≤ 80 字符；这里先截断，避免一次发布因单个应用名失败。
String _boundedLabel(String value) {
  final trimmed = value.trim();
  final safe = trimmed.isEmpty ? '未知应用' : trimmed;
  return String.fromCharCodes(safe.runes.take(80));
}


/// 让快照可被日志/测试识别的编码入口；发布前不再二次包装。
String encodeUsageWidgetSnapshot(Map<String, Object?> snapshot) =>
    jsonEncode(snapshot);

import 'package:flutter/services.dart';

import '../../domain/entities/app_usage.dart';
import '../../domain/repositories/repositories.dart';

/// 应用使用查询入口：先核对感知开关与系统授权，再读取本机日志。
class AppUsageService {
  AppUsageService(
    this.repository, {
    MethodChannel? channel,
    DateTime Function()? clock,
  }) : _channel = channel ?? const MethodChannel('mission_book/device'),
       _clock = clock ?? DateTime.now;

  final AppUsageRepository repository;
  final MethodChannel _channel;
  final DateTime Function() _clock;

  bool get supported => repository.supported;

  Future<Map<String, Object?>> status() async {
    try {
      return await _channel.invokeMapMethod<String, Object?>(
            'observationStatus',
          ) ??
          const {};
    } on MissingPluginException {
      return const {'error': 'unsupported'};
    } on PlatformException catch (error) {
      return {'error': error.message ?? error.code};
    }
  }

  Future<AppUsageResult> query({
    String range = 'today',
    String? start,
    String? end,
    String groupBy = 'app',
    String? packageName,
    int limit = 10,
  }) async {
    if (!supported) {
      throw const AppUsageException(
        'unsupported_platform',
        '当前平台不支持应用使用记录',
      );
    }
    final state = await status();
    // error 只作为状态卡提示；一次采样/启动错误不应让历史查询整体失效。
    if (state['enabled'] != true) {
      throw const AppUsageException('perception_disabled', '应用感知未开启');
    }
    if (state['paused'] == true) {
      throw const AppUsageException('perception_disabled', '应用感知已暂停');
    }
    if (state['granted'] != true) {
      throw const AppUsageException('permission_missing', '缺少使用情况访问权限');
    }
    if (!const ['app', 'hour', 'day', 'session'].contains(groupBy)) {
      throw const AppUsageException('invalid_range', '分组方式无效');
    }
    final window = _window(range, start, end);
    return repository.query(
      AppUsageQuery(
        start: window.$1,
        end: window.$2,
        groupBy: groupBy,
        packageName: (packageName?.trim().isEmpty ?? true)
            ? null
            : packageName!.trim(),
        limit: limit.clamp(1, 50),
      ),
    );
  }

  Future<void> clear() => repository.clear();

  Future<void> configure({bool? enabled, bool? paused}) async {
    await _channel.invokeMethod<Object?>('configureObservation', {
      'enabled': ?enabled,
      'paused': ?paused,
    });
  }

  Future<void> requestUsageAccess() =>
      _channel.invokeMethod<Object?>('requestUsageAccess');

  (DateTime, DateTime) _window(String range, String? start, String? end) {
    final now = _clock();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    DateTime day(String value) {
      final parts = value.split('-');
      if (parts.length != 3) {
        throw const AppUsageException('invalid_range', '日期格式应为 YYYY-MM-DD');
      }
      final parsed = DateTime.tryParse(value);
      if (parsed == null) {
        throw const AppUsageException('invalid_range', '日期格式应为 YYYY-MM-DD');
      }
      return DateTime(parsed.year, parsed.month, parsed.day);
    }

    switch (range) {
      case 'today':
        return (today, tomorrow);
      case 'yesterday':
        return (today.subtract(const Duration(days: 1)), today);
      case 'last7days':
        return (today.subtract(const Duration(days: 6)), tomorrow);
      case 'last30days':
        return (today.subtract(const Duration(days: 29)), tomorrow);
      case 'custom':
        if (start == null || end == null) {
          throw const AppUsageException('invalid_range', '自定义范围需要开始和结束日期');
        }
        final from = day(start);
        final through = day(end);
        if (through.isBefore(from)) {
          throw const AppUsageException('invalid_range', '结束日期不能早于开始日期');
        }
        final days = through.difference(from).inDays + 1;
        if (days > 31) {
          throw const AppUsageException('range_too_large', '查询范围最多 31 天');
        }
        // 按本地日历取下一日零点；Duration(days: 1) 在 DST 切换日会偏移 1 小时。
        return (from, DateTime(through.year, through.month, through.day + 1));
      default:
        throw const AppUsageException('invalid_range', '查询范围无效');
    }
  }
}

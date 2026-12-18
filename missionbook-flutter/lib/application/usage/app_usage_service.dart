import 'package:flutter/services.dart';

import '../../domain/calendar_date.dart';
import '../../domain/entities/app_usage.dart';
import '../../domain/entities/execution_entities.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/rules/mission_misc_rules.dart';
import '../settings/device_settings_ports.dart';
import '../../domain/repositories/repositories.dart';

/// 应用使用查询入口：先核对感知开关与系统授权，再读取本机日志。
class AppUsageService {
  AppUsageService(
    this.repository, {
    MethodChannel? channel,
    DateTime Function()? clock,
    this.executionStart,
  }) : _channel = channel ?? const MethodChannel('mission_book/device'),
       _clock = clock ?? DateTime.now;

  final AppUsageRepository repository;
  final MethodChannel _channel;
  final DateTime Function() _clock;
  final Future<DateTime?> Function(String eventId)? executionStart;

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
    final state = await status();
    final denied = _denied(state);
    if (denied != null) throw denied;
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
        excludedPackages: _excludedPackages(state),
      ),
    );
  }

  Set<String> _excludedPackages(Map<String, Object?> state) => {
    if (state['selfPackage'] case final String pkg) pkg,
    if (state['systemPackages'] case final List<Object?> keys)
      ...keys.whereType<String>(),
  };

  AppUsageException? _denied(Map<String, Object?> state) {
    if (!supported) {
      return const AppUsageException('unsupported_platform', '当前平台不支持应用使用记录');
    }
    // error 只作为状态卡提示；一次采样/启动错误不应让历史查询整体失效。
    if (state['enabled'] != true) {
      return const AppUsageException('perception_disabled', '应用感知未开启');
    }
    if (state['paused'] == true) {
      return const AppUsageException('perception_disabled', '应用感知已暂停');
    }
    if (state['granted'] != true) {
      return const AppUsageException('permission_missing', '缺少使用情况访问权限');
    }
    return null;
  }

  /// 设备本地日。关闭或未授权与授权后没有记录必须区分。
  Future<AppUsageResult?> daily(DateTime date, {int top = 0}) async {
    final state = await status();
    if (_denied(state) != null) return null;
    return repository.query(
      AppUsageQuery(
        start: _offset(date, 0),
        end: _offset(date, 1),
        groupBy: 'hour',
        includeRanking: top > 0,
        limit: top,
        excludedPackages: _excludedPackages(state),
      ),
    );
  }

  Future<({Map<String, Object?> status, AppUsageResult? trend, int? previous})>
  overview(DateTime date, String range) async {
    final days = switch (range) {
      'day' => 1,
      'week' => 7,
      'month' => 30,
      _ => throw const AppUsageException('invalid_range', '查询范围无效'),
    };
    final state = await status();
    if (_denied(state) != null) {
      return (status: state, trend: null, previous: null);
    }
    final start = _offset(date, 1 - days);
    final excluded = _excludedPackages(state);
    final trend = await repository.query(
      AppUsageQuery(
        start: start,
        end: _offset(date, 1),
        groupBy: days == 1 ? 'hour' : 'day',
        includeRanking: true,
        excludedPackages: excluded,
      ),
    );
    int? previous;
    try {
      previous = (await repository.query(
        AppUsageQuery(
          start: _offset(start, -days),
          end: start,
          groupBy: 'day',
          excludedPackages: excluded,
        ),
      )).totalSeconds;
    } on AppUsageException {
      // 上一周期不可用时仍展示当前统计。
    }
    return (status: state, trend: trend, previous: previous);
  }

  /// 仅供本机执行记录读取。按任务实际运行区间查询，避开统计页的会话合并。
  Future<List<ExecutionAppUsage>> executionUsage(MissionDetail detail) async {
    final state = await status();
    final denied = _denied(state);
    if (denied != null) throw denied;
    final now = _clock().toUtc();
    final scheduledEnd = detail.schedule.timePolicy == TimePolicy.fixed ? detail.fixedEnd : null;
    final endBound = scheduledEnd != null && scheduledEnd.isBefore(now)
        ? scheduledEnd
        : now;
    final cutoff = now.subtract(const Duration(days: 90));
    final excluded = _excludedPackages(state);
    final results = <ExecutionAppUsage>[];
    ExecutionEvent? opened;
    Future<void> finish(DateTime at) async {
      final event = opened;
      opened = null;
      if (event == null) return;
      final end = at.isBefore(endBound) ? at : endBound;
      if (!end.isAfter(cutoff)) return;
      final fixedStart = event.type == ExecutionEventType.start &&
          detail.schedule.timePolicy == TimePolicy.fixed;
      final actual = fixedStart ? await executionStart?.call(event.id) : event.occurredAt;
      final effectiveStart = actual ?? event.occurredAt;
      final start = effectiveStart.isAfter(cutoff) ? effectiveStart : cutoff;
      if (!end.isAfter(start)) return;
      final usage = await repository.query(AppUsageQuery(
        start: start,
        end: end,
        groupBy: 'session',
        exactSegments: true,
        excludedPackages: excluded,
      ));
      results.add(ExecutionAppUsage(event.id, usage, estimated: actual == null || start != effectiveStart));
    }

    for (final event in detail.events) {
      if (event.isRetrospective) return const [];
      switch (event.type) {
        case ExecutionEventType.start:
        case ExecutionEventType.resume:
          opened = event;
        case ExecutionEventType.pause:
        case ExecutionEventType.stop:
        case ExecutionEventType.end:
          await finish(event.occurredAt);
        case ExecutionEventType.extend:
          break;
      }
    }
    await finish(endBound);
    final current = _denied(await status());
    if (current != null) throw current;
    return results;
  }

  Future<void> clear() async {
    await repository.clear();
    ObservationController.instance.invalidate();
  }

  Future<void> configure({bool? enabled, bool? paused}) async {
    final value = await _channel.invokeMapMethod<String, Object?>('configureObservation', {
      'enabled': ?enabled,
      'paused': ?paused,
    });
    if (value != null) ObservationController.instance.update(value);
  }

  Future<void> requestUsageAccess() =>
      _channel.invokeMethod<Object?>('requestUsageAccess');

  (DateTime, DateTime) _window(String range, String? start, String? end) {
    final now = _clock();
    final today = _offset(now, 0);
    final tomorrow = _offset(now, 1);
    DateTime day(String value) {
      final parsed = DateTime.tryParse(value);
      if (parsed == null || calendarDate(parsed) != value) {
        throw const AppUsageException('invalid_range', '日期格式应为 YYYY-MM-DD');
      }
      return parsed;
    }

    switch (range) {
      case 'today':
        return (today, tomorrow);
      case 'yesterday':
        return (_offset(today, -1), today);
      case 'last7days':
        return (_offset(today, -6), tomorrow);
      case 'last30days':
        return (_offset(today, -29), tomorrow);
      case 'custom':
        if (start == null || end == null) {
          throw const AppUsageException('invalid_range', '自定义范围需要开始和结束日期');
        }
        final from = day(start);
        final through = day(end);
        if (through.isBefore(from)) {
          throw const AppUsageException('invalid_range', '结束日期不能早于开始日期');
        }
        if (!through.isBefore(_offset(from, 31))) {
          throw const AppUsageException('range_too_large', '查询范围最多 31 天');
        }
        // 按本地日历取下一日零点；Duration(days: 1) 在 DST 切换日会偏移 1 小时。
        return (from, _offset(through, 1));
      default:
        throw const AppUsageException('invalid_range', '查询范围无效');
    }
  }
}

class ExecutionAppUsage {
  const ExecutionAppUsage(this.eventId, this.usage, {required this.estimated});

  final String eventId;
  final AppUsageResult usage;
  final bool estimated;
}

DateTime _offset(DateTime date, int days) =>
    DateTime(date.year, date.month, date.day + days);

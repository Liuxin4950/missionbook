import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import '../../domain/entities/app_usage.dart';
import '../../domain/repositories/repositories.dart';

const _device = MethodChannel('mission_book/device');

/// 系统 `INTERVAL_DAILY` 在目标 HyperOS 上是滚动窗口，不是本地日历日；
/// 保留代码便于其它系统核对，但默认不用它补日总量，避免跨午夜重复计数。
/// 系统 INTERVAL_DAILY 聚合保持关闭：目标 HyperOS 的日窗口跨本地午夜，
/// 会在今天重复计入昨天；页面/组件只使用带时间戳的 JSONL 并标 screenCoverage。
const bool useSystemAggregate = false;

AppUsageRepository createAppUsageRepository() => FileAppUsageRepository();

/// 读取原生写入的 JSONL 使用明细，在 Dart 侧按区间合并与聚合。
class FileAppUsageRepository implements AppUsageRepository {
  FileAppUsageRepository({
    MethodChannel? channel,
    DateTime Function()? clock,
    bool? supported,
  }) : _channel = channel ?? _device,
       _clock = clock ?? DateTime.now,
       _supported =
           supported ?? (!kIsWeb && (Platform.isAndroid || Platform.isWindows));

  final MethodChannel _channel;
  final DateTime Function() _clock;
  final bool _supported;

  @override
  bool get supported => _supported;

  @override
  Future<AppUsageResult> query(AppUsageQuery query) async {
    if (!supported) {
      return AppUsageResult(
        groupBy: query.groupBy,
        start: query.start,
        end: query.end,
        totalSeconds: 0,
        screenOnSeconds: 0,
        hasData: false,
        note: '当前平台不支持应用使用记录',
      );
    }
    final directory = await _directory();
    final now = _clock();
    final startMs = query.start.millisecondsSinceEpoch;
    final endMs = query.end.millisecondsSinceEpoch;
    final app = <String, List<_Interval>>{};
    final labels = <String, String>{};
    final labelEnd = <String, int>{};
    final screens = <_Interval>[];
    void addApp(String pkg, String label, int from, int to) {
      if (pkg.isEmpty || excludedUsagePackages.contains(pkg)) return;
      final s = math.max(from, startMs);
      final e = math.min(to, endMs);
      if (e <= s) return;
      app.putIfAbsent(pkg, () => []).add(_Interval(s, e));
      if (e >= (labelEnd[pkg] ?? 0)) {
        labelEnd[pkg] = e;
        labels[pkg] = label.isEmpty ? pkg : label;
      }
    }

    void addScreen(int from, int to) {
      final s = math.max(from, startMs);
      final e = math.min(to, endMs);
      if (e > s) screens.add(_Interval(s, e));
    }

    for (final file in await _files(directory, query.start, query.end)) {
      try {
        for (final line in await file.readAsLines()) {
          if (line.trim().isEmpty) continue;
          final Object? value;
          try {
            value = jsonDecode(line);
          } on FormatException {
            continue;
          }
          if (value is! Map) continue;
          final start = value['start'];
          final end = value['end'];
          if (start is! int || end is! int || end <= start) continue;
          if (value['kind'] == 'screen') {
            addScreen(start, end);
          } else if (value['kind'] == 'app') {
            final pkg = value['pkg'];
            if (pkg is! String) continue;
            addApp(
              pkg,
              value['label'] is String ? value['label'] as String : pkg,
              start,
              end,
            );
          }
        }
      } on FileSystemException {
        // 半行或文件被清理时跳过该天。
      }
    }
    final state = await _readState(directory);
    if (state != null) {
      final heartbeat = state['heartbeat'];
      final fresh =
          heartbeat is int && now.millisecondsSinceEpoch - heartbeat <= 120000;
      final pkg = state['appPackage'];
      final appStart = state['appStart'];
      if (fresh && pkg is String && pkg.isNotEmpty && appStart is int) {
        addApp(
          pkg,
          state['appLabel'] is String ? state['appLabel'] as String : pkg,
          appStart,
          now.millisecondsSinceEpoch,
        );
      }
      final screenStart = state['screenStart'];
      if (fresh && screenStart is int) {
        addScreen(screenStart, now.millisecondsSinceEpoch);
      }
    }

    final filter = query.packageName;
    final merged = <String, List<_Interval>>{};
    for (final entry in app.entries) {
      if (filter != null && entry.key != filter) continue;
      final value = _merge(entry.value);
      if (value.isNotEmpty) merged[entry.key] = value;
    }
    final mergedScreen = _merge(screens);
    final screenHours = List<int>.filled(24, 0);
    for (final interval in mergedScreen) {
      _addByHour(screenHours, interval);
    }
    final screenByDayIntervals = _splitByDay(mergedScreen);
    final screenByDayMs = <String, int>{
      for (final entry in screenByDayIntervals.entries)
        entry.key: _totalMs(entry.value),
    };

    final first = DateTime(
      query.start.year,
      query.start.month,
      query.start.day,
    );
    final last = DateTime(query.end.year, query.end.month, query.end.day);
    final dayKeys = <String>[];
    var cursor = first;
    while (cursor.isBefore(last)) {
      dayKeys.add(_dateKey(cursor));
      cursor = DateTime(cursor.year, cursor.month, cursor.day + 1);
    }

    // 应用段与亮屏段按天求交：
    // - 有亮屏段：只保留已知亮屏窗口内的交集；窗口外保留原值（未知亮屏，不能静默丢弃）。
    // - 没有亮屏段：保留原值并标记 missing。
    // - 应用段伸出已知亮屏窗口：标记 partial。
    final effectiveByDay = <String, Map<String, List<_Interval>>>{};
    var anyScreen = mergedScreen.isNotEmpty;
    var anyOutsideCoverage = false;
    var anyMissingScreenDay = false;
    var jsonlDays = 0;
    var screenDays = 0;
    for (final key in dayKeys) {
      final day = _parseDay(key);
      final dayStartMs = day.millisecondsSinceEpoch;
      final dayEndMs = DateTime(day.year, day.month, day.day + 1)
          .millisecondsSinceEpoch;
      final screenDay = screenByDayIntervals[key] ?? const <_Interval>[];
      if (screenDay.isNotEmpty) screenDays++;
      final effective = <String, List<_Interval>>{};
      for (final entry in merged.entries) {
        final pieces = <_Interval>[];
        for (final interval in entry.value) {
          if (interval.end <= dayStartMs || interval.start >= dayEndMs) {
            continue;
          }
          final s = math.max(interval.start, dayStartMs);
          final e = math.min(interval.end, dayEndMs);
          if (e <= s) continue;
          if (screenDay.isEmpty) {
            pieces.add(_Interval(s, e));
            continue;
          }
          final coveredStart = screenDay.first.start;
          final coveredEnd = screenDay.last.end;
          if (s < coveredStart) {
            pieces.add(_Interval(s, math.min(e, coveredStart)));
            anyOutsideCoverage = true;
          }
          if (e > coveredEnd) {
            pieces.add(_Interval(math.max(s, coveredEnd), e));
            anyOutsideCoverage = true;
          }
          final insideStart = math.max(s, coveredStart);
          final insideEnd = math.min(e, coveredEnd);
          if (insideEnd > insideStart) {
            for (final screen in screenDay) {
              final from = math.max(insideStart, screen.start);
              final to = math.min(insideEnd, screen.end);
              if (to > from) pieces.add(_Interval(from, to));
            }
          }
        }
        final value = _merge(pieces);
        if (value.isNotEmpty) effective[entry.key] = value;
      }
      if (effective.isNotEmpty) {
        jsonlDays++;
        if (screenDay.isEmpty) anyMissingScreenDay = true;
      }
      effectiveByDay[key] = effective;
    }

    final screenCoverage = !anyScreen
        ? AppUsageScreenCoverage.missing
        : (anyOutsideCoverage || anyMissingScreenDay)
        ? AppUsageScreenCoverage.partial
        : AppUsageScreenCoverage.full;

    final elapsedByDay = <String, int>{
      for (final key in dayKeys) key: _elapsedSecondsForDay(key, now),
    };
    final elapsedSeconds = elapsedByDay.values.fold<int>(0, (a, b) => a + b);
    final screenTotalMs = _totalMs(mergedScreen);
    int? screenOffSeconds;
    if (screenCoverage != AppUsageScreenCoverage.missing) {
      var off = 0;
      for (final key in dayKeys) {
        final on = screenByDayMs[key] ?? 0;
        off += math.max(0, elapsedByDay[key]! * 1000 - on);
      }
      screenOffSeconds = off ~/ 1000;
    }

    final appTotalMs = effectiveByDay.values.fold<int>(
      0,
      (sum, perDay) =>
          sum +
          perDay.values.fold<int>(
            0,
            (inner, intervals) => inner + _totalMs(intervals),
          ),
    );
    var jsonlTotalMs = 0;
    for (final perDay in effectiveByDay.values) {
      for (final intervals in perDay.values) {
        jsonlTotalMs += _totalMs(intervals);
      }
    }

    final timelineOnly = query.groupBy == 'hour' || query.groupBy == 'session';
    final partial = screenCoverage != AppUsageScreenCoverage.full;
    final coverage = {
      'jsonl_days': jsonlDays,
      'screen_days': screenDays,
      'days': dayKeys.length,
    };
    final items = <AppUsageItem>[];
    final days = <AppUsageDay>[];
    final sessions = <AppUsageItem>[];
    var truncated = false;
    switch (query.groupBy) {
      case 'hour':
        final hours = List<int>.filled(24, 0);
        for (final perDay in effectiveByDay.values) {
          for (final intervals in perDay.values) {
            for (final interval in intervals) {
              _addByHour(hours, interval);
            }
          }
        }
        items.addAll([
          for (var hour = 0; hour < 24; hour++)
            AppUsageItem(
              key: '$hour',
              label: '${hour.toString().padLeft(2, '0')}:00',
              seconds: (hours[hour] / 1000).floor(),
              hour: hour,
            ),
        ]);
      case 'day':
        for (final key in dayKeys) {
          final day = _parseDay(key);
          final appMs = effectiveByDay[key]?.values.fold<int>(
                0,
                (sum, intervals) => sum + _totalMs(intervals),
              ) ??
              0;
          days.add(
            AppUsageDay(
              date: day,
              appSeconds: appMs ~/ 1000,
              screenSeconds: (screenByDayMs[key] ?? 0) ~/ 1000,
            ),
          );
        }
      case 'session':
        for (final entry in _mergeEffectivePerPackage(effectiveByDay).entries) {
          final value = _merge(entry.value, gapSeconds: 60);
          for (final interval in value) {
            sessions.add(
              AppUsageItem(
                key: entry.key,
                label: labels[entry.key] ?? entry.key,
                seconds: ((interval.end - interval.start) / 1000).floor(),
                start: DateTime.fromMillisecondsSinceEpoch(interval.start),
                end: DateTime.fromMillisecondsSinceEpoch(interval.end),
              ),
            );
          }
        }
        sessions.sort((a, b) => b.start!.compareTo(a.start!));
        truncated = sessions.length > query.limit;
        items.addAll(sessions.take(query.limit));
      default:
        final totals = <String, int>{};
        for (final perDay in effectiveByDay.values) {
          for (final entry in perDay.entries) {
            totals[entry.key] =
                (totals[entry.key] ?? 0) + _totalMs(entry.value);
          }
        }
        for (final entry in totals.entries) {
          items.add(
            AppUsageItem(
              key: entry.key,
              label: labels[entry.key] ?? entry.key,
              seconds: (entry.value / 1000).floor(),
              share: appTotalMs <= 0 ? 0 : entry.value / appTotalMs,
            ),
          );
        }
        items.sort((a, b) => b.seconds.compareTo(a.seconds));
        truncated = items.length > query.limit;
        items.removeRange(query.limit.clamp(0, items.length), items.length);
    }
    final totalMs = timelineOnly ? jsonlTotalMs : appTotalMs;
    final current = _current(state, query, now);
    final note = appTotalMs == 0 && screenTotalMs == 0
        ? '暂无使用记录'
        : screenCoverage == AppUsageScreenCoverage.missing
        ? '没有亮屏记录，应用前台按原始采集'
        : screenCoverage == AppUsageScreenCoverage.partial
        ? '部分时段缺少亮屏记录，已在有记录区间与亮屏求交'
        : null;
    return AppUsageResult(
      groupBy: query.groupBy,
      start: query.start,
      end: query.end,
      totalSeconds: (totalMs / 1000).floor(),
      screenOnSeconds: (screenTotalMs / 1000).floor(),
      screenOffSeconds: screenOffSeconds,
      screenCoverage: screenCoverage,
      screenOnByHour: screenHours.map((value) => value ~/ 1000).toList(growable: false),
      elapsedSeconds: elapsedSeconds,
      items: items,
      days: days,
      sessions: query.groupBy == 'session' ? items : const [],
      current: current,
      truncated: truncated,
      hasData: totalMs > 0 || screenTotalMs > 0,
      source: 'jsonl',
      partial: partial,
      coverage: coverage,
      note: note,
    );
  }

  @override
  Future<void> clear() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('clearUsageLogs');
    } on Exception catch (error) {
      throw AppUsageException('internal', '清除使用记录失败：$error');
    }
  }

  Future<String> _directory() async {
    try {
      final path = await _channel.invokeMethod<String>('usageLogDirectory');
      if (path == null || path.isEmpty) {
        throw const AppUsageException('internal', '无法读取使用记录目录');
      }
      return path;
    } on AppUsageException {
      rethrow;
    } on Exception catch (error) {
      throw AppUsageException('internal', '读取使用记录目录失败：$error');
    }
  }

  Future<List<File>> _files(String path, DateTime start, DateTime end) async {
    final directory = Directory(path);
    if (!await directory.exists()) return const [];
    await _prune(directory);
    final files = <File>[];
    var day = DateTime(start.year, start.month, start.day - 1);
    final last = DateTime(end.year, end.month, end.day);
    while (!day.isAfter(last)) {
      final file = File('$path/segments-${_dateKey(day)}.jsonl');
      if (await file.exists()) files.add(file);
      day = DateTime(day.year, day.month, day.day + 1);
    }
    return files;
  }

  Future<Map<String, Object?>?> _readState(String path) async {
    final file = File('$path/state.json');
    if (!await file.exists()) return null;
    try {
      final value = jsonDecode(await file.readAsString());
      return value is Map ? value.cast<String, Object?>() : null;
    } on Exception {
      return null;
    }
  }

  Future<void> _prune(Directory directory) async {
    final pattern = RegExp(r'^segments-(\d{4})-(\d{2})-(\d{2})\.jsonl$');
    final limit = _clock().subtract(const Duration(days: 90));
    try {
      await for (final entity in directory.list()) {
        if (entity is! File) continue;
        final match = pattern.firstMatch(entity.uri.pathSegments.last);
        if (match == null) continue;
        final date = DateTime(
          int.parse(match.group(1)!),
          int.parse(match.group(2)!),
          int.parse(match.group(3)!),
        );
        if (date.isBefore(limit)) await entity.delete();
      }
    } on FileSystemException {
      // 清理失败不影响读取。
    }
  }

  CurrentAppUsage? _current(
    Map<String, Object?>? state,
    AppUsageQuery query,
    DateTime now,
  ) {
    if (state == null) return null;
    final heartbeat = state['heartbeat'];
    final start = state['appStart'];
    final screenStart = state['screenStart'];
    final pkg = state['appPackage'];
    if (heartbeat is! int ||
        start is! int ||
        screenStart is! int ||
        screenStart <= 0 ||
        pkg is! String ||
        pkg.isEmpty ||
        excludedUsagePackages.contains(pkg) ||
        (query.packageName != null && query.packageName != pkg) ||
        now.millisecondsSinceEpoch - heartbeat > 120000 ||
        start < query.start.millisecondsSinceEpoch ||
        start >= query.end.millisecondsSinceEpoch) {
      return null;
    }
    // 当前段也只算亮屏与前台重叠的部分，不把屏幕关闭期间残留的 appStart 计入。
    final effectiveStart = math.max(start, screenStart);
    if (effectiveStart >= query.end.millisecondsSinceEpoch) return null;
    final seconds =
        math.max(0, now.millisecondsSinceEpoch - effectiveStart) ~/ 1000;
    final label = state['appLabel'] is String
        ? state['appLabel'] as String
        : pkg;
    final self = state['selfPackage'] is String && state['selfPackage'] == pkg;
    return CurrentAppUsage(
      packageName: pkg,
      label: label,
      seconds: seconds,
      self: self,
    );
  }
}

int _totalMs(List<_Interval> intervals) =>
    intervals.fold<int>(0, (sum, interval) => sum + interval.end - interval.start);

/// 把跨午夜区间切成按本地日的片段，供“屏幕窗口”与按日聚合共用。
Map<String, List<_Interval>> _splitByDay(List<_Interval> intervals) {
  final result = <String, List<_Interval>>{};
  for (final interval in intervals) {
    var cursor = interval.start;
    while (cursor < interval.end) {
      final local = DateTime.fromMillisecondsSinceEpoch(cursor);
      final next = DateTime(local.year, local.month, local.day + 1)
          .millisecondsSinceEpoch;
      final end = math.min(interval.end, next);
      result.putIfAbsent(_dateKey(local), () => []).add(_Interval(cursor, end));
      cursor = end;
    }
  }
  return result;
}

int _elapsedSecondsForDay(String key, DateTime now) {
  final day = _parseDay(key);
  final end = DateTime(day.year, day.month, day.day + 1);
  if (!now.isAfter(day)) return 0;
  if (!now.isBefore(end)) return 24 * 60 * 60;
  return now.difference(day).inSeconds;
}

Map<String, List<_Interval>> _mergeEffectivePerPackage(
  Map<String, Map<String, List<_Interval>>> byDay,
) {
  final raw = <String, List<_Interval>>{};
  for (final perDay in byDay.values) {
    for (final entry in perDay.entries) {
      raw.putIfAbsent(entry.key, () => []).addAll(entry.value);
    }
  }
  return {
    for (final entry in raw.entries) entry.key: _merge(entry.value),
  };
}

DateTime _parseDay(String value) {
  final parts = value.split('-').map(int.parse).toList();
  return DateTime(parts[0], parts[1], parts[2]);
}

class _Interval {
  _Interval(this.start, this.end);
  final int start;
  final int end;
}

List<_Interval> _merge(List<_Interval> input, {int gapSeconds = 0}) {
  if (input.isEmpty) return const [];
  final sorted = [...input]..sort((a, b) => a.start.compareTo(b.start));
  final result = <_Interval>[];
  var start = sorted.first.start;
  var end = sorted.first.end;
  final gapMs = gapSeconds * 1000;
  for (final interval in sorted.skip(1)) {
    if (interval.start <= end + gapMs) {
      end = math.max(end, interval.end);
    } else {
      result.add(_Interval(start, end));
      start = interval.start;
      end = interval.end;
    }
  }
  result.add(_Interval(start, end));
  return result;
}

void _addByHour(List<int> hours, _Interval interval) {
  var cursor = interval.start;
  while (cursor < interval.end) {
    final local = DateTime.fromMillisecondsSinceEpoch(cursor);
    final next = DateTime(
      local.year,
      local.month,
      local.day,
      local.hour + 1,
    ).millisecondsSinceEpoch;
    final end = math.min(interval.end, next);
    hours[local.hour] += end - cursor;
    cursor = end;
  }
}

String _dateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

import '../../domain/calendar_date.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import '../../domain/entities/app_usage.dart';
import '../../domain/repositories/repositories.dart';

const _device = MethodChannel('mission_book/device');

/// HyperOS 的系统日聚合跨本地午夜，只使用带时间戳的本机记录。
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
      if (pkg.isEmpty ||
          excludedUsagePackages.contains(pkg) ||
          query.excludedPackages.contains(pkg) ||
          (query.packageName != null && query.packageName != pkg)) {
        return;
      }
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

    for (final file in await _files(directory, query.start.toLocal(), query.end.toLocal())) {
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

    final mergedScreen = _merge(screens);
    final screenHours = List<int>.filled(24, 0);
    for (final interval in mergedScreen) {
      _addByHour(screenHours, interval);
    }
    final screenByDay = _splitByDay(mergedScreen);
    final hours = List<int>.filled(24, 0);
    final appByDay = <DateTime, int>{};
    final totals = <String, int>{};
    final rankApps = query.groupBy == 'app' || query.includeRanking;
    final items = <AppUsageItem>[];
    var appTotalMs = 0;
    var outside = false;
    for (final MapEntry(:key, value: raw) in app.entries) {
      final sessions = <_Interval>[];
      var total = 0;
      for (final MapEntry(key: day, value: segments) in _splitByDay(
        _merge(raw),
      ).entries) {
        final screen = screenByDay[day] ?? const <_Interval>[];
        if (screen.isEmpty ||
            segments.first.start < screen.first.start ||
            segments.last.end > screen.last.end) {
          outside = true;
        }
        for (final piece in _visible(segments, screen)) {
          final ms = piece.end - piece.start;
          total += ms;
          appByDay[day] = (appByDay[day] ?? 0) + ms;
          if (query.groupBy == 'hour') _addByHour(hours, piece);
          if (query.groupBy == 'session') sessions.add(piece);
        }
      }
      if (total == 0) continue;
      appTotalMs += total;
      if (rankApps) totals[key] = total;
      final displayed = query.exactSegments ? _merge(sessions) : _coalesce(sessions, gapMs: 60000);
      for (final interval in displayed) {
        items.add(
          AppUsageItem(
            key: key,
            label: labels[key] ?? key,
            seconds: (interval.end - interval.start) ~/ 1000,
            start: DateTime.fromMillisecondsSinceEpoch(interval.start),
            end: DateTime.fromMillisecondsSinceEpoch(interval.end),
          ),
        );
      }
    }

    final screenCoverage = mergedScreen.isEmpty
        ? AppUsageScreenCoverage.missing
        : outside
        ? AppUsageScreenCoverage.partial
        : AppUsageScreenCoverage.full;
    final days = <AppUsageDay>[];
    var elapsedSeconds = 0;
    var offMs = 0;
    var screenTotalMs = 0;
    final localStart = query.start.toLocal();
    var day = DateTime(localStart.year, localStart.month, localStart.day);
    while (day.isBefore(query.end)) {
      final next = DateTime(day.year, day.month, day.day + 1);
      final elapsed = math.max(
        0,
        (now.isBefore(next) ? now : next).difference(day).inSeconds,
      );
      final on = _totalMs(screenByDay[day] ?? const []);
      elapsedSeconds += elapsed;
      screenTotalMs += on;
      offMs += math.max(0, elapsed * 1000 - on);
      days.add(
        AppUsageDay(
          date: day,
          appSeconds: (appByDay[day] ?? 0) ~/ 1000,
          screenSeconds: on ~/ 1000,
        ),
      );
      day = next;
    }

    final ranking = <AppUsageItem>[];
    if (rankApps) {
      for (final MapEntry(:key, value: ms) in totals.entries) {
        ranking.add(
          AppUsageItem(
            key: key,
            label: labels[key] ?? key,
            seconds: ms ~/ 1000,
            share: ms / appTotalMs,
          ),
        );
      }
      ranking.sort((a, b) => b.seconds.compareTo(a.seconds));
    }
    switch (query.groupBy) {
      case 'hour':
        for (var hour = 0; hour < 24; hour++) {
          items.add(
            AppUsageItem(
              key: '$hour',
              label: '${hour.toString().padLeft(2, '0')}:00',
              seconds: hours[hour] ~/ 1000,
              hour: hour,
            ),
          );
        }
      case 'session':
        items.sort((a, b) => b.start!.compareTo(a.start!));
      case 'app':
        items.addAll(ranking.take(query.limit));
    }
    final sessions = query.groupBy == 'session';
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
      totalSeconds: appTotalMs ~/ 1000,
      screenOnSeconds: screenTotalMs ~/ 1000,
      screenOffSeconds: mergedScreen.isEmpty ? null : offMs ~/ 1000,
      screenCoverage: screenCoverage,
      screenOnByHour: screenHours
          .map((value) => value ~/ 1000)
          .toList(growable: false),
      elapsedSeconds: elapsedSeconds,
      items: sessions && !query.exactSegments ? items.take(query.limit).toList() : items,
      days: query.groupBy == 'day' ? days : const [],
      ranking: query.includeRanking
          ? ranking.take(query.limit).toList()
          : const [],
      current: _current(state, query, now),
      truncated: sessions
          ? !query.exactSegments && items.length > query.limit
          : ranking.length > query.limit,
      hasData: appTotalMs > 0 || screenTotalMs > 0,
      partial: screenCoverage != AppUsageScreenCoverage.full,
      coverage: {
        'jsonl_days': appByDay.length,
        'screen_days': screenByDay.length,
        'days': days.length,
      },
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
      final file = File('$path/segments-${calendarDate(day)}.jsonl');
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

int _totalMs(List<_Interval> intervals) => intervals.fold<int>(
  0,
  (sum, interval) => sum + interval.end - interval.start,
);

/// 把跨午夜区间切成按本地日的片段，供“屏幕窗口”与按日聚合共用。
Map<DateTime, List<_Interval>> _splitByDay(List<_Interval> intervals) {
  final result = <DateTime, List<_Interval>>{};
  for (final interval in intervals) {
    var cursor = interval.start;
    while (cursor < interval.end) {
      final local = DateTime.fromMillisecondsSinceEpoch(cursor);
      final next = DateTime(
        local.year,
        local.month,
        local.day + 1,
      ).millisecondsSinceEpoch;
      final end = math.min(interval.end, next);
      result
          .putIfAbsent(DateTime(local.year, local.month, local.day), () => [])
          .add(_Interval(cursor, end));
      cursor = end;
    }
  }
  return result;
}

/// 两组区间都已有序且各自不重叠。只扣除相邻亮屏段之间确定的灭屏空隙，
/// 首段之前和末段之后没有观测依据，保留应用原值。
Iterable<_Interval> _visible(
  List<_Interval> apps,
  List<_Interval> screens,
) sync* {
  var i = 1;
  for (final app in apps) {
    var start = app.start;
    while (i < screens.length && screens[i - 1].end < app.end) {
      final gapStart = screens[i - 1].end;
      final gapEnd = screens[i].start;
      if (start < gapStart) yield _Interval(start, gapStart);
      start = math.max(start, gapEnd);
      if (start >= app.end) break;
      i++;
    }
    if (start < app.end) yield _Interval(start, app.end);
  }
}

class _Interval {
  _Interval(this.start, this.end);
  final int start;
  final int end;
}

List<_Interval> _merge(List<_Interval> input) {
  input.sort((a, b) => a.start.compareTo(b.start));
  return _coalesce(input).toList();
}

Iterable<_Interval> _coalesce(List<_Interval> sorted, {int gapMs = 0}) sync* {
  if (sorted.isEmpty) return;
  var start = sorted.first.start;
  var end = sorted.first.end;
  for (final interval in sorted.skip(1)) {
    if (interval.start <= end + gapMs) {
      end = math.max(end, interval.end);
    } else {
      yield _Interval(start, end);
      start = interval.start;
      end = interval.end;
    }
  }
  yield _Interval(start, end);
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

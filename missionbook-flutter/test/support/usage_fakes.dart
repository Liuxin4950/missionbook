import 'package:mission_book/application/usage/app_usage_service.dart';
import 'package:mission_book/domain/entities/app_usage.dart';
import 'package:mission_book/domain/repositories/repositories.dart';

/// 可控的使用记录替身：只替换系统仓储边界，权限判断与日期窗口仍走生产服务。
class FakeUsageService extends AppUsageService {
  factory FakeUsageService({
    bool enabled = true,
    bool granted = true,
    bool paused = false,
    bool supported = true,
    bool failing = false,
    bool empty = false,
    int previousSeconds = 1800,
    List<AppUsageItem> ranking = const [],
    List<AppUsageDay> days = const [],
    List<AppUsageItem> sessions = const [],
  }) {
    final repository = FakeAppUsageRepository(
      supported: supported,
      failing: failing,
      empty: empty,
      previousSeconds: previousSeconds,
      ranking: ranking,
      days: days,
      sessions: sessions,
    );
    return FakeUsageService._(
      repository,
      enabled: enabled,
      granted: granted,
      paused: paused,
    );
  }

  FakeUsageService._(
    this._fake, {
    required this.enabled,
    required this.granted,
    required this.paused,
  }) : super(_fake);

  final FakeAppUsageRepository _fake;
  bool enabled;
  bool granted;
  bool paused;

  /// 服务实际下发给仓储的查询，用来核对日期窗口与分组口径。
  List<AppUsageQuery> get queries => _fake.queries;

  /// 本机清理被调用的次数。
  int get clearCount => _fake.clearCount;

  bool get failing => _fake.failing;
  set failing(bool value) => _fake.failing = value;

  bool get empty => _fake.empty;
  set empty(bool value) => _fake.empty = value;

  @override
  Future<Map<String, Object?>> status() async => {
    'enabled': enabled,
    'granted': granted,
    'paused': paused,
    'running': true,
    'selfPackage': 'chat.liuxin.mission_book',
  };
}

/// 本机日志替身：稳定返回一天 24 小时的分布，可切换失败与空数据。
///
/// 与 `FileAppUsageRepository` 保持同一口径：`hour` 分组返回 24 个小时桶，
/// `session` 分组返回时段明细，`includeRanking` 时另行返回排行；
/// 生产 `overview` 的环比用「按日、不含排行」的区间查询上一周期。
class FakeAppUsageRepository implements AppUsageRepository {
  FakeAppUsageRepository({
    this.supported = true,
    this.failing = false,
    this.empty = false,
    this.previousSeconds = 1800,
    this.ranking = const [],
    this.days = const [],
    this.sessions = const [],
  });

  @override
  final bool supported;
  bool failing;
  bool empty;

  /// 上一周期的应用前台秒数，用于环比文案。
  final int previousSeconds;
  final List<AppUsageItem> ranking;
  final List<AppUsageDay> days;
  final List<AppUsageItem> sessions;

  final queries = <AppUsageQuery>[];
  int clearCount = 0;

  @override
  Future<AppUsageResult> query(AppUsageQuery query) async {
    queries.add(query);
    if (failing) {
      throw const AppUsageException('internal', '读取失败，请稍后重试');
    }
    if (query.groupBy == 'day' && !query.includeRanking) {
      return AppUsageResult(
        groupBy: query.groupBy,
        start: query.start,
        end: query.end,
        totalSeconds: previousSeconds,
        screenOnSeconds: previousSeconds,
        screenOffSeconds: 0,
        elapsedSeconds: previousSeconds,
        items: const [],
        hasData: previousSeconds > 0,
      );
    }
    return AppUsageResult(
      groupBy: query.groupBy,
      start: query.start,
      end: query.end,
      totalSeconds: empty ? 0 : 3600,
      screenOnSeconds: empty ? 0 : 5400,
      screenOffSeconds: empty ? null : 1800,
      elapsedSeconds: empty ? 0 : 7200,
      screenCoverage: empty
          ? AppUsageScreenCoverage.missing
          : AppUsageScreenCoverage.full,
      screenOnByHour: List<int>.generate(24, (hour) => empty ? 0 : 1800),
      items: switch (query.groupBy) {
        'hour' => [
          for (var hour = 0; hour < 24; hour++)
            AppUsageItem(
              key: '$hour',
              label: '${hour.toString().padLeft(2, '0')}:00',
              seconds: !empty && hour == 17 ? 3600 : 0,
              hour: hour,
            ),
        ],
        'session' => sessions,
        _ => query.includeRanking ? ranking : const <AppUsageItem>[],
      },
      days: query.groupBy == 'day' ? days : const [],
      ranking: query.includeRanking ? ranking : const [],
      hasData: !empty,
    );
  }

  @override
  Future<void> clear() async {
    clearCount++;
    queries.clear();
  }
}

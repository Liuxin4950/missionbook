import '../../domain/entities/app_usage.dart';
import '../../domain/repositories/repositories.dart';

/// 浏览器与不支持的桌面平台：不读取本机使用记录。
class UnsupportedAppUsageRepository implements AppUsageRepository {
  const UnsupportedAppUsageRepository();

  @override
  bool get supported => false;

  @override
  Future<AppUsageResult> query(AppUsageQuery query) async => AppUsageResult(
    groupBy: query.groupBy,
    start: query.start,
    end: query.end,
    totalSeconds: 0,
    screenOnSeconds: 0,
    hasData: false,
    note: '当前平台不支持应用使用记录',
  );

  @override
  Future<void> clear() async {}
}

AppUsageRepository createAppUsageRepository() =>
    const UnsupportedAppUsageRepository();

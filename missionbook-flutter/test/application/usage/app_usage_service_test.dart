import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/usage/app_usage_service.dart';
import 'package:mission_book/domain/entities/app_usage.dart';
import 'package:mission_book/domain/repositories/repositories.dart';

class _RecordingUsageRepository implements AppUsageRepository {
  AppUsageQuery? last;

  @override
  bool get supported => true;

  @override
  Future<AppUsageResult> query(AppUsageQuery value) async {
    last = value;
    return AppUsageResult(
      groupBy: value.groupBy,
      start: value.start,
      end: value.end,
      totalSeconds: 0,
      screenOnSeconds: 0,
    );
  }

  @override
  Future<void> clear() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _RecordingUsageRepository repository;
  late AppUsageService service;
  const channel = MethodChannel('mission_book/device');
  final now = DateTime(2026, 3, 25, 10);

  setUp(() {
    repository = _RecordingUsageRepository();
    service = AppUsageService(repository, clock: () => now);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'observationStatus') {
            return {'enabled': true, 'paused': false, 'granted': true};
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('custom 结束日取下一本地日零点，不按 24 小时推进', () async {
    await service.query(
      range: 'custom',
      start: '2026-03-25',
      end: '2026-03-29',
    );

    final query = repository.last!;
    expect(query.start, DateTime(2026, 3, 25));
    expect(query.end, DateTime(2026, 3, 30));
    // DST 切换日若用 Duration(days: 1)，结束时刻会落在 23:00 或 01:00。
    expect(query.end.hour, 0);
    expect(query.end.minute, 0);
  });

  test('today 与 custom 的结束日界口径一致', () async {
    await service.query(range: 'today');
    expect(repository.last!.end, DateTime(2026, 3, 26));

    await service.query(
      range: 'custom',
      start: '2026-03-25',
      end: '2026-03-25',
    );
    expect(repository.last!.end, repository.last!.start.add(const Duration(days: 1)));
    expect(repository.last!.end.hour, 0);
  });
}
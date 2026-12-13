import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/analysis/analysis_service.dart';
import 'package:mission_book/domain/entities/record_entities.dart';

/// 只验证启动装配：记录调用次数，并按开关模拟存储异常。
class FlakyStartupStore implements AnalysisStore {
  bool failEnsure = true;
  bool failRecover = false;
  int ensureCalls = 0;
  int recoverCalls = 0;
  int claimCalls = 0;

  @override
  Future<void> ensureReflectionJob() async {
    ensureCalls++;
    if (failEnsure) throw StateError('database busy');
  }

  @override
  Future<void> recover() async {
    recoverCalls++;
    if (failRecover) throw StateError('database corrupted');
  }

  @override
  Future<void> resumeBlocked() async {}

  @override
  Future<AnalysisWork?> claim({Set<AnalysisScope>? automaticScopes}) async {
    claimCalls++;
    return null;
  }

  @override
  Future<AnalysisInput> input(AnalysisWork work) async =>
      const AnalysisInput({}, []);

  @override
  Future<bool> publish(
    AnalysisWork work,
    String content,
    List<Map<String, Object?>> sources,
    int coverage,
  ) async => true;

  @override
  Future<bool> completeReflection(AnalysisWork work, String json) async => true;

  @override
  Future<void> fail(
    AnalysisWork work,
    String message, {
    bool blocked = false,
    bool interrupted = false,
  }) async {}

  @override
  Future<void> retry(
    AnalysisScope scope,
    String id, {
    bool closing = false,
    bool manual = true,
    String? operationId,
  }) async {}

  @override
  Future<void> saveMemoryCandidates(AnalysisWork work, String json) async {}
}

void main() {
  AnalysisService makeService(
    FlakyStartupStore store, {
    bool Function()? mainBusy,
    Stream<void>? missionChanges,
  }) => AnalysisService(
    store: store,
    model: (prompt, {imageKey, mime, json = false}) async => '',
    mainBusy: mainBusy ?? () => true,
    missionChanges: missionChanges,
  );

  test('ensureReflectionJob 抛错不吞异常，状态可见且 retry 可恢复', () async {
    final store = FlakyStartupStore();
    final service = makeService(store);
    addTearDown(service.dispose);

    await service.start();

    expect(service.startupError, '自动总结启动失败，请重试');
    expect(store.ensureCalls, 1);
    expect(store.recoverCalls, 0);

    store.failEnsure = false;
    await service.retry();

    expect(service.startupError, isNull);
    expect(store.ensureCalls, 2);
    expect(store.recoverCalls, 1);

    // 下次 start 同样可以重新装配，服务不会永久不可用。
    await service.start();
    expect(service.startupError, isNull);
    expect(store.ensureCalls, 3);
  });

  test('recover 抛错同样可诊断，retry 成功后清空错误', () async {
    final store = FlakyStartupStore()
      ..failEnsure = false
      ..failRecover = true;
    final service = makeService(store);
    addTearDown(service.dispose);

    await service.start();
    expect(service.startupError, isNotNull);

    store.failRecover = false;
    await service.retry();

    expect(service.startupError, isNull);
    expect(store.recoverCalls, 2);
  });

  test('任务变更通知在 400ms 内合并为一次 drain', () async {
    final store = FlakyStartupStore()..failEnsure = false;
    final changes = StreamController<void>.broadcast();
    addTearDown(changes.close);
    final service = makeService(
      store,
      mainBusy: () => false,
      missionChanges: changes.stream,
    );
    addTearDown(service.dispose);

    await service.start();
    expect(store.claimCalls, 0);

    changes
      ..add(null)
      ..add(null)
      ..add(null);
    await Future<void>.delayed(const Duration(milliseconds: 700));

    expect(store.claimCalls, 1);
  });

  test('释放后任务变更不再触发 drain', () async {
    final store = FlakyStartupStore()..failEnsure = false;
    final changes = StreamController<void>.broadcast();
    addTearDown(changes.close);
    final service = makeService(
      store,
      mainBusy: () => false,
      missionChanges: changes.stream,
    );
    addTearDown(service.dispose);

    await service.start();
    await service.dispose();
    final baseline = store.claimCalls;

    changes.add(null);
    await Future<void>.delayed(const Duration(milliseconds: 700));

    expect(store.claimCalls, baseline);
  });
}

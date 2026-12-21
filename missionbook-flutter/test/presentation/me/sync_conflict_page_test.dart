import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/cloud/snapshot_sync_ports.dart';
import 'package:mission_book/application/cloud/snapshot_sync_service.dart';
import 'package:mission_book/application/cloud/sync_conflict_view.dart';
import 'package:mission_book/application/cloud/three_way_merge.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/cloud/sync_aggregate_catalog.dart';
import 'package:mission_book/presentation/me/sync_conflict_page.dart';

class _DummyRemote implements SnapshotSyncRemote {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _DummyStore implements SnapshotSyncStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeConflictService extends SnapshotSyncService {
  _FakeConflictService(this.view)
    : super(
        remote: _DummyRemote(),
        store: _DummyStore(),
        catalog: syncAggregateCatalog,
        serverUrl: 'https://sync.example.test',
        currentAccountId: () => null,
      );

  final SyncConflictView view;
  Map<String, SyncChoiceSide>? applied;

  @override
  Future<SyncConflictView> prepareConflictView() async => view;

  @override
  SyncConflictView? get currentConflictView => null;

  @override
  Future<SyncRunResult> applyConflictChoices(
    Map<String, SyncChoiceSide> choices,
  ) async {
    applied = Map.of(choices);
    return const SyncRunResult(
      added: 0,
      updated: 1,
      conflicts: 0,
      applied: false,
      uploaded: true,
      changed: true,
    );
  }
}

void main() {
  const fieldChoiceKey = '["field","mission:\\"m1\\"","missions","[\\"m1\\"]","title"]';
  const wholeChoiceKey = '["whole","mission:\\"m2\\""]';
  final view = SyncConflictView(
    autoMergedCount: 1,
    groups: const [
      SyncConflictGroupView(
        aggregateId: 'mission:"m1"',
        modelLabel: '任务',
        title: '写周报',
        subtitle: '字段冲突 1 处',
        wholeRequired: false,
        wholeChoiceKey: '["whole","mission:\\"m1\\""]',
        fields: [
          SyncFieldDiffView(
            choiceKey: fieldChoiceKey,
            fieldLabel: '标题',
            localValue: '本机标题',
            remoteValue: '云端标题',
          ),
        ],
        localSummary: '未开始',
        remoteSummary: '未开始',
        localDeleted: false,
        remoteDeleted: false,
        showSideSummaries: false,
      ),
      SyncConflictGroupView(
        aggregateId: 'mission:"m2"',
        modelLabel: '任务',
        title: '跑步',
        subtitle: '两端执行或续聊冲突，合并后不成立',
        wholeRequired: true,
        wholeChoiceKey: wholeChoiceKey,
        fields: [],
        localSummary: '已完成 · 10:00–10:30',
        remoteSummary: '执行中 · 开始 10:05',
        localDeleted: false,
        remoteDeleted: false,
        showSideSummaries: false,
      ),
    ],
  );

  testWidgets('冲突页支持全部保留与逐项选择，全部选完才能应用', (tester) async {
    final service = _FakeConflictService(view);
    addTearDown(service.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: SyncConflictPage(service: service),
      ),
    );
    await tester.pumpAndSettle();

    final applyFinder = find.byKey(const Key('conflict-apply'));
    expect(tester.widget<FilledButton>(applyFinder).onPressed, isNull);
    expect(find.textContaining('写周报'), findsOneWidget);
    expect(find.text('本机标题'), findsOneWidget);
    expect(find.text('云端标题'), findsOneWidget);
    expect(find.text('已完成 · 10:00–10:30'), findsOneWidget);

    await tester.tap(find.byKey(const Key('conflict-all-local')));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(applyFinder).onPressed, isNotNull);

    await tester.tap(applyFinder);
    await tester.pumpAndSettle();
    expect(service.applied, {
      fieldChoiceKey: SyncChoiceSide.local,
      wholeChoiceKey: SyncChoiceSide.local,
    });
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('单独选择字段和聚合冲突后可应用为云端', (tester) async {
    final service = _FakeConflictService(view);
    addTearDown(service.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: SyncConflictPage(service: service),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('conflict-remote-$fieldChoiceKey')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('conflict-apply'))).onPressed,
      isNull,
    );
    await tester.tap(
      find.byKey(const ValueKey('conflict-remote-mission:"m2"')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('conflict-apply')));
    await tester.pumpAndSettle();
    expect(service.applied, {
      fieldChoiceKey: SyncChoiceSide.remote,
      wholeChoiceKey: SyncChoiceSide.remote,
    });
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}

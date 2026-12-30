import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mission_book/application/assistant/pending_request_service.dart';
import 'package:mission_book/core/theme/app_tokens.dart';
import 'package:mission_book/domain/entities/pending_request.dart';
import 'package:mission_book/presentation/assistant/shared/pending_request_center.dart';

class _FakeAdapter implements PendingRequestAdapter {
  _FakeAdapter(this.requests);

  final List<PendingRequest> requests;
  final List<PendingRequestAction> acted = [];

  @override
  String get adapterId => 'test-adapter';

  @override
  Listenable? get listenable => null;

  @override
  List<PendingRequest> read() => requests;

  @override
  Future<PendingRequestActionResult> act(
    PendingRequest request,
    PendingRequestAction action, {
    Map<String, Object?>? input,
  }) async {
    acted.add(action);
    return const PendingRequestActionResult(
      PendingRequestActionResultStatus.submitted,
      message: '已提交',
    );
  }
}

PendingRequest _operationRequest() => PendingRequest(
  header: const PendingRequestHeader(
    id: 'operation:s1:call-1',
    version: 'v1',
    kind: PendingRequestKind.operationApproval,
    source: PendingRequestSource.chat,
    status: PendingRequestStatus.pending,
    summary: '确认创建任务「整理周报」',
    createdAt: 1,
    actions: [
      PendingRequestActionSpec(
        action: PendingRequestAction.approve,
        label: '批准',
      ),
      PendingRequestActionSpec(
        action: PendingRequestAction.reject,
        label: '拒绝',
      ),
    ],
  ),
  content: const OperationPendingContent(
    operationId: 'call-1',
    toolName: 'createMission',
    isWrite: true,
    isPlan: false,
    itemCount: 1,
    hasConflicts: false,
    canConfirm: true,
    preview: 'createMission',
  ),
);

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  for (final compact in [true, false]) {
    testWidgets(compact ? '竖屏气泡在底部头像正上方，点击落在可见动作上' : '宽屏气泡跟随左侧头像，点击落在可见动作上', (
      tester,
    ) async {
      final size = Size(compact ? 360 : 1100, 760);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final link = LayerLink();
      const launcher = Key('launcher');
      PendingRequestAction? selected;
      await tester.pumpWidget(
        _host(
          Stack(
            children: [
              Positioned(
                left: compact
                    ? (size.width - AppMetrics.touchTargetMin) / 2
                    : AppMetrics.spaceLg,
                bottom: compact ? AppMetrics.spaceLg : size.height / 2,
                child: CompositedTransformTarget(
                  link: link,
                  child: const SizedBox.square(
                    key: launcher,
                    dimension: AppMetrics.touchTargetMin,
                  ),
                ),
              ),
              Positioned.fill(
                child: AssistantRequestPosition(
                  link: link,
                  child: AssistantRequestBubble(
                    assistantName: '书祺',
                    summary: _operationRequest().header.toSummary(),
                    onOpen: () {},
                    onDismiss: () {},
                    onAct: (_, action) async {
                      selected = action.action;
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bubble = tester.getRect(find.byType(AssistantRequestBubble));
      final target = tester.getRect(find.byKey(launcher));
      expect(bubble.top, greaterThanOrEqualTo(0));
      expect(bubble.right, lessThanOrEqualTo(size.width));
      if (compact) {
        expect(bubble.center.dx, closeTo(target.center.dx, 1));
        expect(bubble.bottom, lessThan(target.top));
      } else {
        expect(bubble.left, greaterThan(target.right));
        expect(bubble.bottom, closeTo(target.bottom, 1));
      }
      await tester.tap(find.text('批准'));
      expect(selected, PendingRequestAction.approve);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('窄屏询问气泡保留触控区，短选项并排，长选项折行后仍可提交', (tester) async {
    const longLabel = '先看看完整计划，再决定是否需要调整下周的安排';
    String? selected;
    await tester.pumpWidget(
      _host(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.35)),
          child: SizedBox(
            width: 240,
            height: 300,
            child: SingleChildScrollView(
              child: AssistantRequestBubble(
                assistantName: '这是一个很长的自定义助手名称',
                summary: const PendingRequestSummary(
                  id: 'question',
                  version: '1',
                  kind: PendingRequestKind.question,
                  source: PendingRequestSource.chat,
                  status: PendingRequestStatus.pending,
                  summary: '你想现在开始执行这项计划吗？',
                  createdAt: 1,
                  actions: [
                    PendingRequestActionSpec(
                      action: PendingRequestAction.answer,
                      label: '开始',
                      optionId: 'yes',
                    ),
                    PendingRequestActionSpec(
                      action: PendingRequestAction.answer,
                      label: '稍后',
                      optionId: 'later',
                    ),
                    PendingRequestActionSpec(
                      action: PendingRequestAction.answer,
                      label: longLabel,
                      optionId: 'review',
                    ),
                  ],
                ),
                onOpen: () {},
                onDismiss: () {},
                onAct: (_, action) async {
                  selected = action.optionId;
                },
              ),
            ),
          ),
        ),
      ),
    );
    Rect button(String label) =>
        tester.getRect(find.widgetWithText(TextButton, label));
    expect(
      button('开始').height,
      greaterThanOrEqualTo(AppMetrics.touchTargetMin),
    );
    expect(button('开始').center.dy, button('稍后').center.dy);
    expect(button(longLabel).top, greaterThanOrEqualTo(button('开始').bottom));
    await tester.ensureVisible(find.text(longLabel));
    await tester.pumpAndSettle();
    await tester.tap(find.text(longLabel));
    expect(selected, 'review');
    expect(tester.takeException(), isNull);
  });

  testWidgets('PendingRequestStrip 只保留中心入口，不重复渲染审批和动作', (tester) async {
    final adapter = _FakeAdapter([_operationRequest()]);
    final service = PendingRequestService();
    service.attach(adapter);
    await service.refresh();
    addTearDown(service.dispose);

    var opened = false;
    await tester.pumpWidget(
      _host(PendingRequestStrip(service: service, onOpen: () => opened = true)),
    );

    expect(find.text('待处理 1 项'), findsOneWidget);
    expect(find.textContaining('整理周报'), findsNothing);
    expect(find.text('批准'), findsNothing);
    await tester.tap(find.text('查看'));
    await tester.pump();
    expect(opened, isTrue);
  });

  testWidgets('PendingRequestBadge 无请求时隐藏，有请求时显示计数', (tester) async {
    final adapter = _FakeAdapter([]);
    final service = PendingRequestService();
    service.attach(adapter);
    await service.refresh();
    addTearDown(service.dispose);

    var tapped = 0;
    await tester.pumpWidget(
      _host(PendingRequestBadge(service: service, onTap: () => tapped++)),
    );
    expect(find.text('1'), findsNothing);

    adapter.requests.add(_operationRequest());
    await service.refresh();
    await tester.pump();

    expect(find.text('1'), findsOneWidget);
    await tester.tap(find.byType(PendingRequestBadge));
    await tester.pump();
    expect(tapped, 1);
  });

  testWidgets('PendingRequestSheet 列出请求并分发动作', (tester) async {
    final adapter = _FakeAdapter([_operationRequest()]);
    final service = PendingRequestService();
    service.attach(adapter);
    await service.refresh();
    addTearDown(service.dispose);

    PendingRequestSummary? openedRequest;
    await tester.pumpWidget(
      _host(
        PendingRequestSheet(
          service: service,
          onOpen: (request) => openedRequest = request,
          onAct: (request, spec) async => adapter.acted.add(spec.action),
        ),
      ),
    );

    expect(find.text('待处理中心'), findsOneWidget);
    expect(find.text('待确认'), findsOneWidget);
    expect(find.textContaining('整理周报'), findsOneWidget);

    await tester.tap(find.textContaining('整理周报'));
    await tester.pump();
    expect(openedRequest?.id, 'operation:s1:call-1');

    await tester.tap(find.text('拒绝'));
    await tester.pump();
    expect(adapter.acted, contains(PendingRequestAction.reject));
  });

  testWidgets('最后一项处理完成后关闭待处理中心，标题与列表只留一份间距', (tester) async {
    final adapter = _FakeAdapter([_operationRequest()]);
    final service = PendingRequestService()..attach(adapter);
    await service.refresh();
    addTearDown(service.dispose);
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => Dialog(
                child: PendingRequestSheet(
                  service: service,
                  onOpen: (_) {},
                  onAct: (_, _) async {
                    adapter.requests.clear();
                    await service.refresh();
                  },
                ),
              ),
            ),
            child: const Text('查看'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('查看'));
    await tester.pumpAndSettle();
    final title = tester.getRect(find.text('待处理中心'));
    final card = tester.getRect(find.byType(PendingRequestActionCard));
    expect(card.left, title.left);
    expect(card.top - title.bottom, AppMetrics.dialogTitleGap);
    await tester.tap(find.text('批准'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('查看'), findsOneWidget);
  });

  testWidgets('空服务时各组件保持静默', (tester) async {
    final service = PendingRequestService();
    addTearDown(service.dispose);

    await tester.pumpWidget(
      _host(
        Column(
          children: [
            PendingRequestBadge(service: service, onTap: () {}),
            PendingRequestStrip(service: service, onOpen: () {}),
          ],
        ),
      ),
    );

    expect(find.byType(GestureDetector), findsNothing);
    expect(find.text('查看'), findsNothing);
  });
}

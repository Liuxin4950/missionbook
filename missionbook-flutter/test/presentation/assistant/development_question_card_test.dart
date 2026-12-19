import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/chat/development_question_card.dart';

UserQuestionRequest _sampleRequest({
  String eventId = 'q-evt-1',
  bool multiSelect = false,
}) => UserQuestionRequest(
  eventId: eventId,
  sessionId: 's1',
  questions: [
    UserQuestion(
      id: 'q1',
      header: '部署策略',
      question: '选择发布环境？',
      detail: '可以单选或填写自定义目标',
      multiSelect: multiSelect,
      options: const [
        QuestionOption('Staging', '预发布环境'),
        QuestionOption('Production', '生产环境'),
      ],
    ),
  ],
);

void main() {
  Widget wrap(Widget child) => MaterialApp(
    theme: AppTheme.light,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );

  testWidgets('单选、多选与自定义文本回答正确提交', (tester) async {
    List<QuestionAnswer>? submitted;
    await tester.pumpWidget(
      wrap(
        DevelopmentQuestionCard(
          request: _sampleRequest(multiSelect: true),
          answering: false,
          onSubmit: (answers) => submitted = answers,
          onReject: () {},
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('development-question-option-q1-Staging')));
    await tester.tap(find.byKey(const Key('development-question-option-q1-Production')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('development-question-submit-q-evt-1')));
    await tester.pump();

    expect(submitted, hasLength(1));
    expect(submitted!.single.id, 'q1');
    expect(submitted!.single.selected, containsAll(['Staging', 'Production']));
    expect(submitted!.single.custom, isNull);

    // 填写自定义文本后优先提交 custom。
    await tester.enterText(
      find.byKey(const Key('development-question-custom-q1')),
      'Canary',
    );
    await tester.tap(find.byKey(const Key('development-question-submit-q-evt-1')));
    await tester.pump();

    expect(submitted!.single.custom, 'Canary');
    expect(submitted!.single.selected, isEmpty);
  });

  testWidgets('answering 为 true 时禁用按钮与自定义输入框', (tester) async {
    var submitted = 0;
    var rejected = 0;
    await tester.pumpWidget(
      wrap(
        DevelopmentQuestionCard(
          request: _sampleRequest(),
          answering: true,
          onSubmit: (_) => submitted++,
          onReject: () => rejected++,
        ),
      ),
    );

    final textField = tester.widget<TextField>(
      find.byKey(const Key('development-question-custom-q1')),
    );
    expect(textField.enabled, isFalse);

    await tester.tap(find.byKey(const Key('development-question-submit-q-evt-1')));
    await tester.tap(find.byKey(const Key('development-question-reject-q-evt-1')));
    await tester.pump();

    expect(submitted, 0);
    expect(rejected, 0);
  });

  testWidgets('切换 eventId 时清空旧输入与选中态，拒绝回调正常触发', (tester) async {
    var rejected = 0;
    await tester.pumpWidget(
      wrap(
        DevelopmentQuestionCard(
          request: _sampleRequest(eventId: 'q-evt-1'),
          answering: false,
          onSubmit: (_) {},
          onReject: () => rejected++,
        ),
      ),
    );

    await tester.enterText(
      find.byKey(const Key('development-question-custom-q1')),
      '旧回答',
    );
    await tester.pump();

    await tester.pumpWidget(
      wrap(
        DevelopmentQuestionCard(
          request: _sampleRequest(eventId: 'q-evt-2'),
          answering: false,
          onSubmit: (_) {},
          onReject: () => rejected++,
        ),
      ),
    );
    await tester.pump();

    final field = tester.widget<TextField>(
      find.byKey(const Key('development-question-custom-q1')),
    );
    expect(field.controller?.text, isEmpty);

    await tester.tap(find.byKey(const Key('development-question-reject-q-evt-2')));
    await tester.pump();
    expect(rejected, 1);
  });

  testWidgets('支持方向键移动、1-9 快选与 Ctrl+Enter 提交', (tester) async {
    List<QuestionAnswer>? submitted;
    await tester.pumpWidget(
      wrap(
        DevelopmentQuestionCard(
          request: _sampleRequest(multiSelect: false),
          answering: false,
          onSubmit: (answers) => submitted = answers,
          onReject: () {},
        ),
      ),
    );

    final focus = Focus.of(
      tester.element(find.byKey(const Key('development-question-card-q-evt-1'))),
    );
    focus.requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(submitted?.single.selected, ['Staging']);

    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(submitted?.single.selected, ['Production']);
  });
}

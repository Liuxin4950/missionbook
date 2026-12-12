import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_speech.dart';
import 'package:mission_book/data/speech/speech_model_store.dart';
import 'package:mission_book/presentation/assistant/settings/assistant_speech_test_page.dart';
import 'package:mission_book/presentation/assistant/settings/offline_speech_model_section.dart';

void main() {
  testWidgets('打开设置不下载；用户点击后显示进度；取消后可重试', (tester) async {
    final store = _Models();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: OfflineSpeechModelSection(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    expect(store.downloads, 0);
    expect(find.text('离线模型未下载（可选）'), findsOneWidget);
    await tester.tap(find.byKey(const Key('offline-model-download')));
    await tester.pump();
    store.progress!(50, 100);
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(store.downloads, 1);
    await tester.tap(find.byKey(const Key('offline-model-cancel')));
    await tester.pumpAndSettle();
    expect(find.text('下载已取消，可随时重新下载。'), findsOneWidget);
    await tester.tap(find.byKey(const Key('offline-model-download')));
    await tester.pump();
    store.installed = true;
    store.pending!.complete(_paths);
    await tester.pumpAndSettle();
    expect(find.text('离线模型已就绪 · 无网可用'), findsOneWidget);
    expect(find.byKey(const Key('offline-model-download')), findsNothing);
  });

  testWidgets('离开设置取消下载；不支持的平台不提供下载按钮', (tester) async {
    final store = _Models();
    await tester.pumpWidget(
      MaterialApp(home: OfflineSpeechModelSection(store: store)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('offline-model-download')));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(store.pending!.isCompleted, isTrue);
    await tester.pumpWidget(
      MaterialApp(
        home: OfflineSpeechModelSection(store: _Models()..supported = false),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('offline-model-download')), findsNothing);
    expect(find.text('当前平台不支持离线语音。'), findsOneWidget);
  });

  testWidgets('试用语音页在识别失败时展示具体错误原因', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AssistantSpeechTestPage(
          createVoice: () => AssistantVoiceController(_FailingSpeech()),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('speech-test-record')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('speech-test-error')), findsOneWidget);
    expect(find.text('录音转写服务未配置，请先完成语音设置'), findsOneWidget);
  });
}

class _FailingSpeech implements AssistantSpeech {
  @override
  Future<bool> start({
    required void Function(String) onText,
    required VoidCallback onDone,
    VoidCallback? onProcessing,
    required void Function(String) onError,
  }) async {
    onError('录音转写服务未配置，请先完成语音设置');
    return false;
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> cancel() async {}
}

const _paths = SpeechModelPaths(
  directory: '/speech',
  model: '/model',
  tokens: '/tokens',
);

class _Models implements SpeechModelStore {
  @override
  bool supported = true;
  bool installed = false;
  int downloads = 0;
  Completer<SpeechModelPaths>? pending;
  void Function(int, int)? progress;
  @override
  int get downloadBytes => 100;
  @override
  Future<SpeechModelPaths?> findInstalled() async => installed ? _paths : null;
  @override
  Future<SpeechModelPaths> ensureInstalled() async => _paths;
  @override
  Future<SpeechModelPaths> download({
    required void Function(int, int) onProgress,
  }) {
    downloads++;
    progress = onProgress;
    pending = Completer<SpeechModelPaths>();
    return pending!.future;
  }

  @override
  void cancelDownload() {
    if (pending != null && !pending!.isCompleted) {
      pending!.completeError(const SpeechModelDownloadCancelled());
    }
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:agent_core/agent_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_permission.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';
import 'package:mission_book/application/assistant/assistant_tool_router.dart';
import 'package:mission_book/application/assistant/planning_html_preview.dart';
import 'package:mission_book/application/assistant/planning_library.dart';
import 'package:mission_book/data/assistant/local_html_preview_server.dart';

void main() {
  test('library(update) 拒绝把缺失或错误 scope 的正文写入静默路由成书签', () {
    expect(
      () => resolveToolCall('library', {
        'method': 'update',
        'fileId': 'f1',
        'position': 10,
        'content': '第一章正文',
      }),
      throwsA(
        isA<ToolRejected>().having(
          (e) => e.message,
          'message',
          contains('scope="append"'),
        ),
      ),
    );
    expect(
      () => resolveToolCall('library', {
        'method': 'update',
        'scope': 'write',
        'fileId': 'f1',
        'position': 10,
        'content': '第一章正文',
      }),
      throwsA(
        isA<ToolRejected>().having(
          (e) => e.message,
          'message',
          contains('不支持 scope=write'),
        ),
      ),
    );
    final append = resolveToolCall('library', {
      'method': 'update',
      'scope': 'append',
      'fileId': 'f1',
      'content': '\n\n',
    });
    expect(append.legacyName, 'appendPlanningFile');
    expect(append.input['content'], '\n\n');

    final mark = resolveToolCall('library', {
      'method': 'update',
      'scope': 'mark',
      'fileId': 'f1',
      'position': 3,
    });
    expect(mark.legacyName, 'markPlanningFile');
  });

  test('library(post) 缺省 scope 传 name/content 时明确提示 scope=create', () {
    expect(
      () => resolveToolCall('library', {
        'method': 'post',
        'name': 'reader.html',
        'content': '<h1>hi</h1>',
      }),
      throwsA(
        isA<ToolRejected>().having(
          (e) => e.message,
          'message',
          contains('scope="create"'),
        ),
      ),
    );
  });

  test('assistantToolActionLabel 与 HTML 类型识别准确', () {
    expect(
      assistantToolActionLabel('library', {'method': 'get'}, isWrite: false),
      '浏览资料库',
    );
    expect(
      assistantToolActionLabel('skill', {'method': 'get', 'name': 'a'}, isWrite: false),
      '读取操作指南',
    );
    expect(
      assistantToolActionLabel('web', {'method': 'get', 'url': 'https://a.com'}, isWrite: false),
      '读取网页',
    );
    expect(isHtmlLibraryFile('html', 'reader.html'), isTrue);
    expect(isHtmlLibraryFile(null, 'index.HTM'), isTrue);
    expect(isHtmlLibraryFile('md', 'notes.md'), isFalse);
    expect(planningFileKindLabel('text', extension: 'html'), '网页 HTML');
  });

  test('资料库工具回执保留正文、续读位置与文件列表', () {
    final receipt = parsePlanningLibraryToolReceipt(
      jsonEncode({
        'fileId': 'library-1',
        'name': 'notes.md',
        'kind': 'text',
        'text': '下一段正文',
        'hasMore': true,
        'nextStartChar': 32000,
        'files': [
          {'fileId': 'library-2', 'name': 'report.html'},
        ],
      }),
    );

    expect(receipt?.text, '下一段正文');
    expect(receipt?.hasNext, isTrue);
    expect(receipt?.nextStartChar, 32000);
    expect(receipt?.files.single['name'], 'report.html');
  });

  test('markPlanningFile 在自动权限下免审批，在标准权限下仍需确认', () {
    final relaxed = decideAssistantToolPermission(
      toolName: 'library',
      isWrite: true,
      input: const {'method': 'update', 'scope': 'mark', 'fileId': 'f1', 'position': 2},
      permissionMode: AssistantPermissionMode.relaxed,
      planningStrategy: AssistantPlanningStrategy.collaborate,
      planningAuthorization: null,
      entryPoint: AssistantToolEntryPoint.chat,
    );
    expect(relaxed.outcome, AssistantPermissionOutcome.allow);

    final standard = decideAssistantToolPermission(
      toolName: 'library',
      isWrite: true,
      input: const {'method': 'update', 'scope': 'mark', 'fileId': 'f1', 'position': 2},
      permissionMode: AssistantPermissionMode.standard,
      planningStrategy: AssistantPlanningStrategy.collaborate,
      planningAuthorization: null,
      entryPoint: AssistantToolEntryPoint.chat,
    );
    expect(standard.outcome, AssistantPermissionOutcome.confirm);
  });

  test('本地安全 HTML 预览服务器按模式输出 CSP，并在释放后返回 404', () async {
    final sanitized = sanitizeStaticPreviewHtml(
      '<html><body><h1 onclick="alert(1)">Hi</h1><script>evil()</script><a href="javascript:void(0)">x</a></body></html>',
    );
    expect(sanitized, isNot(contains('<script>')));
    expect(sanitized, isNot(contains('onclick')));
    expect(sanitized, isNot(contains('javascript:')));

    final port = createPlanningHtmlPreviewPort();
    expect(port.supported, isTrue);
    final handle = await port.publish(
      title: '小说阅读器.html',
      html: '<html><body><h1>阅读器</h1><script>window.ok=1;</script></body></html>',
      mode: PlanningHtmlPreviewMode.interactive,
    );
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(handle.url));
      final res = await req.close();
      expect(res.statusCode, 200);
      expect(
        res.headers.value('content-security-policy'),
        contains("frame-src 'none'"),
      );
      final body = await utf8.decoder.bind(res).join();
      expect(body, contains('阅读器'));
      expect(body, contains('window.ok=1'));

      handle.dispose();
      final reqAfter = await client.getUrl(Uri.parse(handle.url));
      final resAfter = await reqAfter.close();
      expect(resAfter.statusCode, 404);
      await resAfter.drain<void>();
    } finally {
      client.close(force: true);
    }
  });
}

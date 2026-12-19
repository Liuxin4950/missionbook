import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import '../../application/assistant/fixed_schedule_import.dart';
import '../../application/assistant/missionbook_bridge.dart';

BridgeEndpoint createBridgeEndpoint() => LocalMcpEndpoint();

/// Stateless MCP Streamable HTTP. A fresh loopback address and credential
/// are handed only to the app-managed DSH launch overlay.
class LocalMcpEndpoint implements BridgeEndpoint {
  HttpServer? _server;
  int _generation = 0;
  @override
  Future<String> listen(MissionBookBridge bridge) async {
    final generation = ++_generation;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (generation != _generation || _server != null) {
      await server.close(force: true);
      throw StateError('互通已取消或已开启');
    }
    _server = server;
    final random = Random.secure();
    final token = base64Url.encode(
      List.generate(32, (_) => random.nextInt(256)),
    );
    final authority = '127.0.0.1:${server.port}';
    server.listen(
      (request) => _handle(request, bridge, server, authority, token),
    );
    return '''- insert:
    - id: missionbook-mcp
      name: '@deepseek-ai/dsh-mcp-client'
      config:
        serverName: missionbook
        transport: streamable-http
        url: http://$authority/mcp
        headers:
          Authorization: 'Bearer $token'
    - id: missionbook-skills
      name: '@deepseek-ai/dsh-skill-filesystem'
      config:
        providerName: missionbook
        includeDefaultRoots: false
        watch: false
        customSkillDirs: [__MISSIONBOOK_SKILLS__]
''';
  }

  @override
  Future<void> close() async {
    _generation++;
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  static const _limit = 128 * 1024;
  Future<void> _handle(
    HttpRequest req,
    MissionBookBridge bridge,
    HttpServer server,
    String host,
    String token,
  ) async {
    final res = req.response;
    try {
      if (req.uri.path != '/mcp' ||
          req.headers['origin'] != null ||
          req.headers.value('host') != host ||
          req.headers.value('authorization') != 'Bearer $token') {
        res.statusCode = 403;
        return;
      }
      if (req.method != 'POST') {
        res.statusCode = 405;
        res.headers.set('allow', 'POST');
        return;
      }
      if (req.headers.contentType?.mimeType != 'application/json') {
        res.statusCode = 415;
        return;
      }
      final bytes = <int>[];
      await for (final chunk in req.timeout(const Duration(seconds: 10))) {
        if (bytes.length + chunk.length > _limit) {
          res.statusCode = 413;
          return;
        }
        bytes.addAll(chunk);
      }
      if (_server != server) {
        res.statusCode = 403;
        return;
      }
      res.headers.contentType = ContentType.json;
      final Object? input;
      try {
        input = jsonDecode(utf8.decode(bytes));
      } on FormatException {
        res.write(jsonEncode(_error(null, -32700, 'Parse error')));
        return;
      }
      if (input is! JsonMap ||
          input['jsonrpc'] != '2.0' ||
          input['method'] is! String ||
          (input.containsKey('id') &&
              input['id'] is! String &&
              input['id'] is! int)) {
        res.write(jsonEncode(_error(null, -32600, 'Invalid Request')));
        return;
      }
      if (!input.containsKey('id')) {
        res.statusCode = 202;
        return;
      }
      final result = await _dispatch(bridge, input);
      res.write(jsonEncode(result));
    } catch (_) {
      res.statusCode = 400;
    } finally {
      try {
        await res.close();
      } catch (_) {}
    }
  }

  JsonMap _error(Object? id, int code, String message) => {
    'jsonrpc': '2.0',
    'id': id,
    'error': {'code': code, 'message': message},
  };

  Future<JsonMap> _dispatch(MissionBookBridge bridge, JsonMap req) async {
    final id = req['id'];
    final params = req['params'] ?? const <String, Object?>{};
    if (params is! JsonMap) return _error(id, -32602, 'Invalid params');
    final JsonMap result;
    switch (req['method']) {
      case 'initialize':
        const versions = ['2025-11-25', '2025-06-18', '2025-03-26'];
        final version = params['protocolVersion'];
        result = {
          'protocolVersion': versions.contains(version)
              ? version
              : versions.first,
          'capabilities': {'tools': <String, Object?>{}},
          'serverInfo': {'name': 'missionbook', 'version': '1.0.0'},
          'instructions':
              '按需调用 skill(method="get") 查看目录，传 name 读取指南。课表使用 missionbook-timetable。写操作只送审，用户在应用内确认后用 proposalStatus 查询。',
        };
      case 'ping':
        result = {};
      case 'tools/list':
        bridge.markConnected();
        result = {
          'tools': [
            for (final tool in bridge.tools)
              {
                'name': tool.definition.name,
                'description': tool.definition.description,
                'inputSchema': tool.definition.inputSchema,
                'annotations': {
                  'readOnlyHint': tool.readOnly,
                  'destructiveHint':
                      !tool.readOnly && tool.definition.name != 'previewFixed',
                  'openWorldHint': const {
                    'web',
                    'record',
                    'searchWeb',
                    'fetchWeb',
                    'getRecord',
                    'retryAnalysis',
                  }.contains(tool.definition.name),
                },
              },
          ],
        };
      case 'tools/call':
        final name = params['name'];
        final args = params['arguments'] ?? const <String, Object?>{};
        if (name is! String || args is! JsonMap) {
          return _error(id, -32602, 'Invalid params');
        }
        final out = await bridge.invoke(name, args);
        result = {
          'content': [
            {'type': 'text', 'text': out.text},
          ],
          'isError': out.isError,
        };
      default:
        return _error(id, -32601, 'Method not found');
    }
    return {'jsonrpc': '2.0', 'id': id, 'result': result};
  }
}

import 'dart:async';
import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:http/http.dart' as http;

/// 发现接口返回的模型候选元数据；缺失字段保持 null 由编辑器或默认值兜底。
class DiscoveredProviderModel {
  const DiscoveredProviderModel({
    required this.id,
    this.name,
    this.contextWindow,
    this.maxTokens,
    this.inputModalities,
  });

  final String id;
  final String? name;
  final int? contextWindow;
  final int? maxTokens;

  /// 仅保留 `text` / `image`；服务未声明时为 null。
  final List<String>? inputModalities;

  bool get supportsImages => inputModalities?.contains('image') ?? false;
}

/// 从自定义服务读取模型编号与元数据，地址可填服务根地址、API 前缀或完整请求地址。
class AssistantModelCatalog {
  const AssistantModelCatalog({this.clientFactory = http.Client.new});

  final http.Client Function() clientFactory;

  static Uri _baseUri(String address) {
    final uri = Uri.tryParse(address.trim());
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw ArgumentError('请填写完整 HTTP 服务地址，且不包含账号、查询参数或片段');
    }
    var path = uri.path.replaceFirst(RegExp(r'/+$'), '');
    if (path.isEmpty) path = '/v1';
    path = path.replaceFirst(
      RegExp(r'/(chat/completions|responses|messages|models)$'),
      '',
    );
    // 已保存的 DeepSeek Messages 根路径也按官方 API 前缀补全。
    if (uri.host == 'api.deepseek.com' && path == '/anthropic') {
      path = '/anthropic/v1';
    }
    return uri.replace(path: path);
  }

  /// 模型调用仍保存完整请求地址，已有完整地址按原值使用。
  static Uri requestEndpoint(String address, ModelProtocol protocol) {
    final base = _baseUri(address);
    final original = Uri.parse(address.trim());
    if (RegExp(r'/(chat/completions|responses|messages)/?$')
        .hasMatch(original.path)) {
      return original;
    }
    final suffix = switch (protocol) {
      ModelProtocol.messages => 'messages',
      ModelProtocol.responses => 'responses',
      ModelProtocol.chatCompletions => 'chat/completions',
    };
    return base.replace(path: '${base.path}/$suffix');
  }

  Future<List<String>> fetch({
    required String address,
    required ModelProtocol protocol,
    required String credential,
    CancellationToken? cancellation,
  }) async {
    final details = await fetchDetails(
      address: address,
      protocol: protocol,
      credential: credential,
      cancellation: cancellation,
    );
    return [for (final model in details) model.id];
  }

  Future<List<DiscoveredProviderModel>> fetchDetails({
    required String address,
    required ModelProtocol protocol,
    required String credential,
    CancellationToken? cancellation,
  }) async {
    final base = _baseUri(address);
    final client = clientFactory();
    final token = cancellation ?? CancellationToken();
    try {
      return await token
          .wait(
            _fetchPages(
              client: client,
              endpoint: base.replace(path: '${base.path}/models'),
              protocol: protocol,
              credential: credential.trim(),
              cancellation: token,
            ),
          )
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw StateError('获取模型超时，请检查网络后重试');
    } finally {
      token.cancel();
      client.close();
    }
  }

  Future<List<DiscoveredProviderModel>> _fetchPages({
    required http.Client client,
    required Uri endpoint,
    required ModelProtocol protocol,
    required String credential,
    required CancellationToken cancellation,
  }) async {
    final found = <String, DiscoveredProviderModel>{};
    final cursors = <String>{};
    var page = endpoint;
    for (var count = 0; count < 100; count++) {
      cancellation.throwIfCancelled();
      final request = http.Request('GET', page)..followRedirects = false;
      request.headers['Accept'] = 'application/json';
      if (credential.trim().isNotEmpty) {
        request.headers['Authorization'] = 'Bearer ${credential.trim()}';
        if (protocol == ModelProtocol.messages) {
          request.headers['x-api-key'] = credential.trim();
        }
      }
      if (protocol == ModelProtocol.messages) {
        request.headers['anthropic-version'] = '2023-06-01';
      }
      final response = await (() async {
        final streamed = await client.send(request);
        return http.Response.fromStream(streamed);
      })();
      cancellation.throwIfCancelled();
      switch (response.statusCode) {
        case 200:
          break;
        case 401 || 403:
          throw StateError('获取模型失败，请检查 API Key 和模型列表访问权限');
        case 404 || 405:
          throw StateError('此地址未提供模型列表，请检查服务地址或手动填写模型编号');
        default:
          throw StateError('获取模型失败（HTTP ${response.statusCode}），请稍后重试');
      }
      final Object? body;
      try {
        body = jsonDecode(utf8.decode(response.bodyBytes));
      } on FormatException {
        throw const FormatException('模型列表格式无效，请检查服务地址');
      }
      for (final model in _parseListingEntries(body)) {
        final existing = found[model.id];
        if (existing == null) {
          found[model.id] = model;
        } else {
          found[model.id] = DiscoveredProviderModel(
            id: existing.id,
            name: existing.name ?? model.name,
            contextWindow: existing.contextWindow ?? model.contextWindow,
            maxTokens: existing.maxTokens ?? model.maxTokens,
            inputModalities: existing.inputModalities ?? model.inputModalities,
          );
        }
      }
      if (body is! Map || body['has_more'] != true) {
        if (found.isEmpty) throw StateError('服务返回的模型列表为空，可重试或手动填写模型编号');
        final sorted = found.values.toList()
          ..sort((a, b) => a.id.compareTo(b.id));
        return sorted;
      }
      final cursor = body['last_id'];
      if (cursor is! String || cursor.isEmpty || !cursors.add(cursor)) {
        throw const FormatException('模型列表分页游标缺失或重复，请重试或手动填写模型编号');
      }
      page = endpoint.replace(
        queryParameters: {
          protocol == ModelProtocol.messages ? 'after_id' : 'after': cursor,
        },
      );
    }
    throw StateError('模型列表分页超过 100 页，请缩小服务范围或手动填写模型编号');
  }
}

List<DiscoveredProviderModel> _parseListingEntries(Object? body) {
  final List<({String? key, Object? raw})> listed;
  if (body is Map && body['data'] is List) {
    listed = [for (final raw in body['data'] as List) (key: null, raw: raw)];
  } else if (body is Map && body['models'] is Map) {
    listed = [
      for (final entry in (body['models'] as Map).entries)
        if (entry.key is String && entry.value is Map)
          (key: entry.key as String, raw: entry.value),
    ];
  } else if (body is List) {
    listed = [for (final raw in body) (key: null, raw: raw)];
  } else {
    throw const FormatException('服务未返回有效模型列表，可手动填写模型编号');
  }

  final models = <DiscoveredProviderModel>[];
  for (final item in listed) {
    final raw = item.raw;
    if (raw is String) {
      final id = raw.trim();
      if (id.isNotEmpty) models.add(DiscoveredProviderModel(id: id));
      continue;
    }
    if (raw is! Map) continue;
    final id = _firstNonEmptyString([item.key, raw['id']]);
    if (id == null) continue;
    final rawName = _firstNonEmptyString([
      raw['name'],
      raw['display_name'],
      raw['displayName'],
    ]);
    final limit = raw['limit'];
    final topProvider = raw['top_provider'];
    final contextWindow = _firstPositiveInt([
      raw['contextWindow'],
      raw['context_window'],
      raw['context_length'],
      raw['max_input_tokens'],
      if (limit is Map) limit['context'],
    ]);
    final maxTokens = _firstPositiveInt([
      raw['maxOutputTokens'],
      raw['max_output_tokens'],
      raw['maxTokens'],
      raw['max_tokens'],
      if (limit is Map) limit['output'],
      if (topProvider is Map) topProvider['max_completion_tokens'],
    ]);
    final modalities = _parseInputModalities(raw);
    models.add(
      DiscoveredProviderModel(
        id: id,
        name: rawName == null || rawName == id ? null : rawName,
        contextWindow: contextWindow,
        maxTokens: maxTokens,
        inputModalities: modalities,
      ),
    );
  }
  return models;
}

String? _firstNonEmptyString(List<Object?> candidates) {
  for (final value in candidates) {
    if (value is String) {
      final trimmed = value.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
  }
  return null;
}

int? _firstPositiveInt(List<Object?> candidates) {
  for (final value in candidates) {
    if (value is int && value > 0) return value;
    if (value is num && value.isFinite && value > 0 && value == value.toInt()) {
      return value.toInt();
    }
  }
  return null;
}

List<String>? _parseInputModalities(Map<Object?, Object?> entry) {
  final architecture = entry['architecture'];
  final modalitiesMap = entry['modalities'];
  final candidates = <Object?>[
    entry['inputModalities'],
    entry['input_modalities'],
    entry['input'],
    if (architecture is Map) architecture['input_modalities'],
    if (modalitiesMap is Map) modalitiesMap['input'],
  ];
  for (final candidate in candidates) {
    if (candidate is! List) continue;
    final found = <String>{};
    for (final value in candidate) {
      if (value is! String) continue;
      final normalized = value.trim().toLowerCase();
      if (normalized == 'text' || normalized == 'image') {
        found.add(normalized);
      }
    }
    if (found.isNotEmpty) {
      return [
        if (found.contains('text')) 'text',
        if (found.contains('image')) 'image',
      ];
    }
  }
  return null;
}

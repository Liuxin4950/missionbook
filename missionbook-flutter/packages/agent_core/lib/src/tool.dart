import 'dart:async';
import 'dart:convert';

import 'package:json_schema/json_schema.dart';

import 'cancellation.dart';
import 'content_block.dart';
import 'json_value.dart';

/// 发给模型的工具说明，不包含执行函数或应用服务对象。
final class ToolDefinition {
  ToolDefinition({
    required this.name,
    required this.description,
    required Map<String, Object?> inputSchema,
  }) : inputSchema = freezeJsonObject(inputSchema) {
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(name)) {
      throw ArgumentError.value(name, 'name', '工具名只能包含字母、数字、下划线和连字符');
    }
    if (inputSchema['type'] != 'object') {
      throw ArgumentError('工具 Schema 的根类型必须是 object');
    }
  }

  final String name;
  final String description;
  final Map<String, Object?> inputSchema;
}

/// 一次真实工具执行的输出；可预期的业务失败也作为输出交回模型。
final class ToolOutput {
  const ToolOutput.success(this.text) : isError = false, errorCode = null;

  ToolOutput.failure(
    String code,
    String message, {
    Map<String, Object?> details = const {},
  }) : isError = true,
       errorCode = code,
       text = jsonEncode({
         ...details,
         'ok': false,
         'status': 'error',
         'code': code,
         'message': message,
       });

  final String text; // 内容本身包含失败标记，不只依赖供应商的 is_error 字段。
  final bool isError;
  final String? errorCode;

  static const maxTextBytes = 16 * 1024;

  const ToolOutput._bounded(this.text, this.isError, this.errorCode);

  static const defaultPreservedKeys = <String>[
    'status',
    'saved',
    'id',
    'resultId',
    'operationId',
    'code',
    'counts',
  ];

  /// 对超长结果提供 UTF-8 有界预览，保留执行状态和调用方声明的可重新读取编号。
  ToolOutput bounded({
    int maxBytes = maxTextBytes,
    Iterable<String> preservedKeys = const [],
  }) {
    final bytes = utf8.encode(text);
    if (bytes.length <= maxBytes) return this;
    final envelope = <String, Object?>{
      'ok': !isError,
      'truncated': true,
      'originalBytes': bytes.length,
      'hint': '结果过长，仅返回预览。请缩小查询范围或按编号分段读取；已提交的写操作不要重复执行。',
    };
    try {
      final value = jsonDecode(text);
      if (value is Map<String, Object?>) {
        final keys = <String>{...defaultPreservedKeys, ...preservedKeys};
        for (final key in keys) {
          if (value.containsKey(key) &&
              utf8.encode(jsonEncode(value[key])).length <= 1024) {
            envelope[key] = value[key];
          }
        }
      }
    } on FormatException {
      // 普通文本也能降级为预览，写操作成功不会被误报为执行失败。
    }
    String prefix(int length) {
      var end = length;
      while (end > 0 && end < bytes.length && (bytes[end] & 0xc0) == 0x80) {
        end--;
      }
      return utf8.decode(bytes.sublist(0, end));
    }

    var low = 0;
    var high = maxBytes;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      envelope['preview'] = prefix(middle);
      if (utf8.encode(jsonEncode(envelope)).length <= maxBytes) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    envelope['preview'] = prefix(low);
    return ToolOutput._bounded(jsonEncode(envelope), isError, errorCode);
  }
}

/// 交给工具的执行上下文；应用据此关联调用与自己的业务命令。
final class ToolContext {
  const ToolContext({
    required this.callId,
    required this.cancellation,
    this.sessionId,
    this.maxOutputBytes,
  });

  final String callId; // 模型调用编号；业务幂等命令仍由应用创建、保留和校验。
  final CancellationToken cancellation;
  final String? sessionId; // 会话入口运行时提供，独立循环可以不传。
  /// 本次请求可用的工具回执字节预算；工具可据此在产生结果前分段。
  final int? maxOutputBytes;
  String get idempotencyKey => '${sessionId ?? 'standalone'}:$callId';
}

/// 工具明确保证本次没有提交副作用时，可用它报告业务拒绝或已确认的回滚。
final class ToolRejected implements Exception {
  const ToolRejected(this.code, this.message, {this.details = const {}});
  final Map<String, Object?> details;
  final String code;
  final String message;
}

typedef ToolHandler =
    FutureOr<ToolOutput> Function(
      Map<String, Object?> input,
      ToolContext context,
    );

/// 应用注册的工具，包含说明、参数校验和实际执行函数。
final class AgentTool {
  AgentTool({
    required this.definition,
    required this.execute,
    this.readOnly = false,
    this.readOnlyWhen,
    this.maxOutputBytes,
    this.foldableInputKeys = const {},
    this.foldRecoveryHint,
    this.preservedOutputKeys = const [],
    this.historyOutputKeys = const [],
  }) : _schema = JsonSchema.create(definition.inputSchema);

  final ToolDefinition definition;
  final ToolHandler execute; // 接入 App 时在这里调用已有 Service。
  final bool readOnly; // 只读工具的执行异常可安全回传；写工具的未知结果仍要核对。
  final bool Function(Map<String, Object?> input)? readOnlyWhen;
  final int? maxOutputBytes; // 单次工具输出上限；null 时沿用 ToolOutput.maxTextBytes。
  final Set<String> foldableInputKeys; // 历史已成功调用中可折叠的大文本输入字段名。
  final String? foldRecoveryHint; // 折叠占位中附带的回看提示，由业务侧声明。
  final List<String> preservedOutputKeys; // 结果超长截断时额外保留的业务主键字段。
  /// 历史结构化回执退出上下文后仍可保留的定位信息，不能包含续读游标。
  final List<String> historyOutputKeys;
  final JsonSchema _schema;

  /// 按本次调用参数动态判断只读性，未提供 `readOnlyWhen` 时回退静态 `readOnly`。
  bool isReadOnly(Map<String, Object?> input) =>
      readOnlyWhen?.call(input) ?? readOnly;

  String? validateInput(Map<String, Object?> input) {
    final result = _schema.validate(input);
    if (result.isValid) return null;
    final seen = <String>{};
    return result.errors
        .map(
          (error) => _describeValidationError(
            definition.inputSchema,
            input,
            error.instancePath,
            error.message,
          ),
        )
        .where(seen.add)
        .join('；');
  }
}

/// 一次调用的授权结果；需要确认时，应用先等用户选择再返回。
final class ToolDecision {
  const ToolDecision.allow()
    : allowed = true,
      reason = '',
      details = const {},
      code = null,
      input = null,
      confirmedByUser = false;

  /// 宿主批准的最终参数；执行前重新校验并先持久化，不改写模型原消息。
  ToolDecision.allowWithInput(
    Map<String, Object?> value, {
    this.confirmedByUser = false,
  }) : allowed = true,
       reason = '',
       details = const {},
       code = null,
       input = freezeJsonObject(value);

  /// [code] 保留拒绝原因的分类；省略时按权限不足处理。
  const ToolDecision.deny(this.reason, {this.code, this.details = const {}})
    : allowed = false,
      input = null,
      confirmedByUser = false;

  final Map<String, Object?> details;
  final bool allowed;
  final bool confirmedByUser;
  final String reason;
  final String? code;
  final Map<String, Object?>? input;
}

/// JSON Schema 的原始报错是英文；这里按字段路径和关键词给出可执行的中文提示。
String _describeValidationError(
  Map<String, Object?> schema,
  Map<String, Object?> input,
  String path,
  String message,
) {
  final prefix = _subject(input, path);
  // 上下限类报错用 violated/exceeded 区分，括号里是「收到值 符号 限制值」。
  final limit = RegExp(
    r'^(exclusiveMinimum|exclusiveMaximum|minimum|maximum) (?:violated|exceeded) \((.*) (<=|>=|<|>) (.*)\)$',
  ).firstMatch(message);
  if (limit != null) {
    final label = switch (limit[1]) {
      'minimum' => '不能小于',
      'exclusiveMinimum' => '必须大于',
      'maximum' => '不能大于',
      _ => '必须小于',
    };
    return '$prefix $label ${limit[4]}（收到 ${limit[2]}）';
  }
  // 长度、条数与格式类报错，括号里是「收到值 vs 限制值」。
  final ranged = RegExp(
    r'^(minLength|maxLength|minItems|maxItems|pattern) (?:violated|exceeded) \((.*) vs (.*)\)$',
  ).firstMatch(message);
  if (ranged != null) {
    final received = ranged[2]!;
    final bound = ranged[3]!;
    return switch (ranged[1]) {
      'minLength' => '$prefix 至少 $bound 个字符（收到 $received 个字符）',
      'maxLength' => '$prefix 最多 $bound 个字符（收到 $received 个字符）',
      'minItems' => '$prefix 至少 $bound 项（收到 $received 项）',
      'maxItems' => '$prefix 最多 $bound 项（收到 $received 项）',
      _ => '$prefix 格式不符合 $bound',
    };
  }
  final multiple = RegExp(
    r'^multipleOf violated \((.*) % (.*)\)$',
  ).firstMatch(message);
  if (multiple != null) {
    return '$prefix 必须是 ${multiple[2]} 的倍数（收到 ${multiple[1]}）';
  }
  if (message.startsWith('uniqueItems violated')) return '$prefix 不能有重复项';
  final type = RegExp(r'^type: wanted \[(.+)\] got (.*)$').firstMatch(message);
  if (type != null) {
    final maxItems = _subSchema(schema, path)?['maxItems'];
    return '$prefix 类型应为 ${type[1]}${maxItems == null ? '' : '（最多 $maxItems 项）'}';
  }
  final enumerated = RegExp(r'^enum violated (.+)$').firstMatch(message);
  if (enumerated != null) {
    final allowed = _subSchema(schema, path)?['enum'];
    if (allowed is List<Object?> && allowed.isNotEmpty) {
      return '$prefix 只能取 ${allowed.join('、')}';
    }
    return '$prefix 取值不支持：${enumerated[1]}';
  }
  final missing = RegExp(
    r'^required prop missing: (\w+) from ',
  ).firstMatch(message);
  if (missing != null) {
    final fieldName = missing[1]!;
    final member = _memberName(input, path, fieldName);
    final parts = path.split('/').where((part) => part.isNotEmpty).toList();
    final fieldPath = path.isEmpty
        ? '/$fieldName'
        : (parts.last == fieldName ? path : '$path/$fieldName');
    final allowed = _subSchema(schema, fieldPath)?['enum'];
    if (allowed is List<Object?> && allowed.isNotEmpty) {
      return '缺少必填参数 $member（可选值：${allowed.join('、')}）';
    }
    return '缺少必填参数 $member';
  }
  final additional = RegExp(
    r'^unallowed additional property (\w+)$',
  ).firstMatch(message);
  if (additional != null) {
    return '不支持参数 ${_memberName(input, path, additional[1]!)}';
  }
  return '$prefix 校验失败：$message';
}

/// 把实例路径拆成“所属条目 + 字段名”，不把内部数组下标直接暴露给用户。
({String? owner, String leaf}) _splitField(
  Map<String, Object?> input,
  String path,
) {
  final parts = path.split('/').skip(1).toList();
  final index = parts.lastIndexWhere((part) => int.tryParse(part) != null);
  if (index < 0) return (owner: null, leaf: parts.join('.'));
  Object? current = input;
  for (var position = 0; position <= index; position++) {
    final offset = int.tryParse(parts[position]);
    current = offset != null
        ? (current is List && offset < current.length ? current[offset] : null)
        : (current is Map<String, Object?> ? current[parts[position]] : null);
  }
  final id = current is Map ? current['itemId'] ?? current['id'] : null;
  final owner = id is String && id.trim().isNotEmpty
      ? '条目“$id”'
      : '第 ${int.parse(parts[index]) + 1} 项';
  return (owner: owner, leaf: parts.skip(index + 1).join('.'));
}

String _subject(Map<String, Object?> input, String path) {
  if (path.isEmpty) return '输入';
  final field = _splitField(input, path);
  if (field.owner == null) return '参数 ${field.leaf}';
  return field.leaf.isEmpty ? field.owner! : '${field.owner}的 ${field.leaf}';
}

String _memberName(Map<String, Object?> input, String path, String name) {
  final parts = path.split('/').where((part) => part.isNotEmpty).toList();
  // 同一条缺失会同时报在父路径和属性路径上；两者都归一到属性自身的名字。
  if (parts.isNotEmpty && parts.last == name) {
    final subject = _subject(input, path);
    return subject.startsWith('参数 ') ? subject.substring(3) : subject;
  }
  if (path.isEmpty) return name;
  final parent = _subject(input, path);
  return parent.startsWith('参数 ')
      ? '${parent.substring(3)}.$name'
      : '$parent的 $name';
}

/// 按实例路径取子 Schema，用于把校验错误补成可执行的取值说明。
Map<String, Object?>? _subSchema(Map<String, Object?> schema, String path) {
  Object? current = schema;
  for (final part in path.split('/').skip(1)) {
    if (current is! Map<String, Object?>) return null;
    if (int.tryParse(part) != null) {
      current = current['items'];
      continue;
    }
    final properties = current['properties'];
    if (properties is! Map<String, Object?>) return null;
    current = properties[part];
  }
  return current is Map<String, Object?> ? current : null;
}

typedef ToolAuthorizer =
    FutureOr<ToolDecision> Function(
      ToolDefinition tool,
      ToolCallBlock call,
      CancellationToken cancellation,
    );

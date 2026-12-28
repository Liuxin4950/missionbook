import 'dart:async';
import 'dart:ui' show ErrorCallback, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sqlite3/common.dart' show SqliteException;

/// 单个诊断日志文件的字节上限；超过后轮转为一份 `.1` 备份，避免无限增长。
const int diagnosticLogMaxBytes = 512 * 1024;
const String diagnosticLogFileName = 'missionbook-diagnostic.log';

const int _maxMessageRunes = 1000;
const int _maxStackRunes = 4000;

/// 诊断日志写入端；原生写入应用支持目录，Web 降级为 console。
abstract interface class DiagnosticLogWriter {
  Future<void> write(String record);

  Future<void> close();
}

/// 应用级错误记录：只保存时间、来源、错误类型/文本与堆栈。
/// 凭据、URL 参数与数据库绑定参数会脱敏，文本有长度上限；
/// 写入失败不会向外抛出，诊断记录不能反过来打断启动或业务。
class DiagnosticReporter {
  DiagnosticReporter({
    required DiagnosticLogWriter writer,
    DateTime Function()? clock,
  }) : _writer = writer,
       _clock = clock ?? DateTime.now;

  final DiagnosticLogWriter _writer;
  final DateTime Function() _clock;
  Future<void> _tail = Future<void>.value();
  FlutterExceptionHandler? _previousFlutterError;
  ErrorCallback? _previousPlatformError;
  bool _closed = false;

  /// 安装全局处理器；[restore] 供测试或宿主接管时还原。
  void install() {
    _previousFlutterError = FlutterError.onError;
    _previousPlatformError = PlatformDispatcher.instance.onError;
    FlutterError.onError = (details) {
      record(details.exception, details.stack, source: 'flutter');
      // 保留 Flutter 默认的控制台呈现，错误不会被静默吞掉。
      FlutterError.presentError(details);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      record(error, stack, source: 'platform');
      // 已记录后继续运行，避免一次异步错误直接终止进程。
      return true;
    };
  }

  void restore() {
    FlutterError.onError = _previousFlutterError;
    PlatformDispatcher.instance.onError = _previousPlatformError;
    _previousFlutterError = null;
    _previousPlatformError = null;
  }

  /// 记录一个错误；格式化或写入失败都被吞掉，不能反过来打断业务。
  void record(Object error, StackTrace? stack, {String source = 'app'}) {
    if (_closed) return;
    String line;
    try {
      line = formatDiagnosticRecord(
        time: _clock(),
        source: source,
        error: error,
        stack: stack,
      );
    } catch (_) {
      line =
          '${_clock().toUtc().toIso8601String()} [$source] unformattable-error\n---\n';
    }
    _tail = _tail.then((_) => _writer.write(line)).catchError((Object _) {});
  }

  /// 等待已排队的写入结束；测试与关闭流程使用。
  Future<void> flush() => _tail;

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _tail;
    try {
      await _writer.close();
    } catch (_) {
      // 关闭写入端失败同样不能影响应用退出。
    }
  }
}

/// 组装单条诊断记录；时间使用 UTC，来源只说明捕获位置。
String formatDiagnosticRecord({
  required DateTime time,
  required String source,
  required Object error,
  StackTrace? stack,
}) {
  final message = _clip(
    redactDiagnosticText(_errorText(error)),
    _maxMessageRunes,
  );
  final trace = _clip(
    redactDiagnosticText(stack?.toString() ?? ''),
    _maxStackRunes,
  );
  final buffer = StringBuffer()
    ..writeln(
      '${time.toUtc().toIso8601String()} [$source] ${error.runtimeType}',
    );
  if (message.isNotEmpty) buffer.writeln('message: $message');
  buffer.writeln('stack:');
  buffer.writeln(trace);
  buffer.writeln('---');
  return buffer.toString();
}

/// 脱敏凭据、URL 密钥与数据库绑定参数；不改变普通错误文本。
String redactDiagnosticText(String value) {
  var result = value.replaceAll('\u0000', '');
  result = result.replaceAllMapped(
    _urlUserInfoPattern,
    (match) => '${match[1]}[已脱敏]${match[2]}',
  );
  result = result.replaceAllMapped(
    _urlQuerySecretPattern,
    (match) => '${match[1]}[已脱敏]',
  );
  for (final pattern in _secretPatterns) {
    result = result.replaceAll(pattern, '[已脱敏]');
  }
  return result;
}

// URL 内嵌账号密码（scheme://user:password@host）。
final _urlUserInfoPattern = RegExp(
  r'([a-z][a-z0-9+.-]{1,15}://[^\s/:@?#]{1,128}:)[^\s/@?#]+(@)',
);

// URL 查询参数中的密钥。
final _urlQuerySecretPattern = RegExp(
  r'([?&](?:key|token|api_key|apikey|access_token|secret|sig|signature|auth)=)[^&\s]+',
  caseSensitive: false,
);

final _secretPatterns = <RegExp>[
  // PEM 私钥块（先脱敏整块，避免残留中间内容）。
  RegExp(
    r'-----BEGIN [A-Z0-9 ]{0,40}PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]{0,40}PRIVATE KEY-----',
  ),
  // 常见云端、模型、代码托管与搜索服务密钥（借鉴 dsh-Go secret_mask 规则集）。
  RegExp(r'sk-[A-Za-z0-9_-]{12,}', caseSensitive: false),
  RegExp(r'tvly-[A-Za-z0-9_-]{8,}', caseSensitive: false),
  RegExp(r'\bAIza[A-Za-z0-9_-]{35}\b'),
  RegExp(r'\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{36,}\b'),
  RegExp(r'\bgithub_pat_[A-Za-z0-9_]{22,}\b'),
  RegExp(r'\bglpat-[A-Za-z0-9_-]{20,}\b'),
  RegExp(r'\b(?:npm|hf)_[A-Za-z0-9]{24,}\b'),
  RegExp(r'\b(?:AKIA|ASIA)[A-Z0-9]{16}\b'),
  RegExp(r'\bLTAI[A-Za-z0-9]{12,20}\b'),
  RegExp(r'\bAKID[A-Za-z0-9]{28,36}\b'),
  RegExp(r'\bxox[abprs]-[A-Za-z0-9-]{10,}\b'),
  RegExp(r'\b(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}\b'),
  RegExp(r'\bwhsec_[A-Za-z0-9]{24,}\b'),
  // JWT 三段令牌。
  RegExp(r'\beyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b'),
  // Bearer/Basic 凭据。
  RegExp(r'(?:bearer|basic)\s+[A-Za-z0-9._~+/=-]{8,}', caseSensitive: false),
  // 键值形式的密码、密钥与令牌（覆盖中文标签与常见 Header）。
  RegExp(
    r'(?:x-api-key|api[_-]?key|access[_-]?token|refresh[_-]?token|authorization|token|secret|password|passwd|密码|密钥|凭据)\s*[:：=]\s*\S+',
    caseSensitive: false,
  ),
  // 数据库异常会附带绑定参数，可能包含用户输入。
  RegExp(r'parameters:\s*[^\n]*'),
];

String _errorText(Object error) {
  try {
    if (error is FlutterError) return error.message;
    if (error is ArgumentError) return error.message?.toString() ?? '';
    if (error is StateError) return error.message;
    if (error is FormatException) return error.message;
    if (error is MissingPluginException) return error.message ?? '';
    // 原生异常正文可能夹带用户数据，只保留稳定的错误码。
    if (error is PlatformException) return 'code=${error.code}';
    // SQLite 异常的正文含 SQL 与绑定参数，可能夹带用户输入，只保留结果码。
    if (error is SqliteException) return 'code=${error.extendedResultCode}';
    return error.toString();
  } catch (_) {
    return '';
  }
}

String _clip(String value, int maxRunes) {
  final runes = value.runes;
  if (runes.length <= maxRunes) return value;
  return '${String.fromCharCodes(runes.take(maxRunes))}…';
}

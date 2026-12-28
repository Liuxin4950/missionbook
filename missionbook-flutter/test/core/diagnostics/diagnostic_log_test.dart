import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/diagnostics/diagnostic_log.dart';
import 'package:mission_book/core/diagnostics/diagnostic_log_io.dart';
import 'package:mission_book/core/diagnostics/diagnostic_log_web.dart';
import 'package:sqlite3/common.dart' show SqliteException;

class _MemoryWriter implements DiagnosticLogWriter {
  final records = <String>[];
  Object? failure;
  int writes = 0;

  @override
  Future<void> write(String record) async {
    writes++;
    if (failure case final error?) throw error;
    records.add(record);
  }

  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final fixedTime = DateTime.utc(2026, 12, 1, 8);

  test('诊断记录只保留时间、类型、脱敏文本与截断堆栈', () {
    final record = formatDiagnosticRecord(
      time: fixedTime,
      source: 'flutter',
      error: StateError(
        '请求失败 api_key=sk-abcdefghijklmnop Bearer abcdefgh12345678 '
        'https://example.com/x?token=tvly-abcdefgh1234',
      ),
      stack: StackTrace.fromString(
        'stack line\nparameters: [用户正文, sk-abcdefghijklmnop]',
      ),
    );
    expect(record, contains('2026-12-01T08:00:00.000Z'));
    expect(record, contains('[flutter] StateError'));
    expect(record, contains('[已脱敏]'));
    expect(record, isNot(contains('sk-abcdefghijklmnop')));
    expect(record, isNot(contains('abcdefgh12345678')));
    expect(record, isNot(contains('tvly-abcdefgh1234')));
    expect(record, isNot(contains('用户正文')));

    final sqlite = formatDiagnosticRecord(
      time: fixedTime,
      source: 'platform',
      error: SqliteException(
        extendedResultCode: 19,
        message: 'constraint failed',
        causingStatement: 'INSERT INTO memory_items(content) VALUES (?)',
        parametersToStatement: ['用户正文'],
        operation: 'executing',
      ),
    );
    expect(sqlite, contains('code=19'));
    expect(sqlite, isNot(contains('用户正文')));
    expect(sqlite, isNot(contains('constraint failed')));

    final long = formatDiagnosticRecord(
      time: fixedTime,
      source: 'zone',
      error: StateError('长' * 5000),
    );
    expect(long.runes.length, lessThan(7000));
    expect(long, contains('…'));
  });

  test('写入失败不向外抛出，也不阻塞后续记录', () async {
    final writer = _MemoryWriter();
    final reporter = DiagnosticReporter(writer: writer, clock: () => fixedTime);
    writer.failure = const FileSystemException('磁盘已满');
    reporter.record(StateError('第一条'), StackTrace.current);
    await reporter.flush();
    expect(writer.records, isEmpty);

    writer.failure = null;
    reporter.record(StateError('第二条'), StackTrace.current);
    await reporter.flush();
    expect(writer.records.join(), contains('第二条'));
    expect(writer.writes, 2);
  });

  test('文件日志按 512 KiB 语义轮转并保留一份备份', () async {
    final directory = await Directory.systemTemp.createTemp(
      'missionbook-diagnostics-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final writer = FileDiagnosticLogWriter(
      directory: () async => directory,
      maxBytes: 200,
    );
    final log = File('${directory.path}/diagnostics/$diagnosticLogFileName');
    final backup = File('${log.path}.1');

    await writer.write('a' * 120);
    expect(await log.length(), 120);
    await writer.write('b' * 120);
    expect(await backup.readAsString(), startsWith('a' * 120));
    expect(await log.readAsString(), startsWith('b' * 120));
    expect(await log.length(), lessThanOrEqualTo(200));

    await writer.write('c' * 120);
    expect(await backup.readAsString(), startsWith('b' * 120));
    expect(await log.readAsString(), startsWith('c' * 120));
  });

  test('安装全局处理器后记录 Flutter 与平台错误并可恢复', () async {
    final writer = _MemoryWriter();
    final reporter = DiagnosticReporter(writer: writer, clock: () => fixedTime);
    final previousFlutter = FlutterError.onError;
    final previousPlatform = PlatformDispatcher.instance.onError;
    addTearDown(() {
      reporter.restore();
      FlutterError.onError = previousFlutter;
      PlatformDispatcher.instance.onError = previousPlatform;
    });

    reporter.install();
    FlutterError.onError!(FlutterErrorDetails(exception: StateError('界面构建失败')));
    final handled = PlatformDispatcher.instance.onError!(
      StateError('异步任务失败'),
      StackTrace.current,
    );
    expect(handled, isTrue);
    await reporter.flush();
    expect(writer.records.join(), contains('界面构建失败'));
    expect(writer.records.join(), contains('异步任务失败'));
    expect(writer.records.join(), contains('[platform]'));

    reporter.restore();
    expect(identical(FlutterError.onError, previousFlutter), isTrue);
    expect(
      identical(PlatformDispatcher.instance.onError, previousPlatform),
      isTrue,
    );
  });

  test('Web 降级写入端只写控制台且不抛错', () async {
    const writer = ConsoleDiagnosticLogWriter();
    await expectLater(
      writer.write('2026-12-01T08:00:00.000Z [zone] StateError\n'),
      completes,
    );
    await expectLater(writer.close(), completes);
  });

  test('脱敏覆盖 PEM 私钥、云商密钥、JWT、URL 账号密码与中文键值', () {
    final text = [
      '-----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEA123456\n-----END RSA PRIVATE KEY-----',
      'https://alice:topsecret99@sync.example.com/v1?sig=abc987654&ok=1',
      'ghp_1234567890abcdefghijklmnopqrstuvwxyzABCD',
      'AKIAIOSFODNN7EXAMPLE',
      'AIzaSyD1234567890abcdefGHIJKLMNOPQRSTUV',
      'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.signaturePayload12345',
      '密码：myPass1234',
    ].join(' ');
    final masked = redactDiagnosticText(text);
    expect(masked, isNot(contains('MIIEowIBAAKCAQEA123456')));
    expect(masked, isNot(contains('topsecret99')));
    expect(masked, contains('https://alice:[已脱敏]@sync.example.com/v1?sig=[已脱敏]&ok=1'));
    expect(masked, isNot(contains('ghp_1234567890')));
    expect(masked, isNot(contains('AKIAIOSFODNN7EXAMPLE')));
    expect(masked, isNot(contains('AIzaSyD1234567890')));
    expect(masked, isNot(contains('signaturePayload12345')));
    expect(masked, isNot(contains('myPass1234')));
  });
}

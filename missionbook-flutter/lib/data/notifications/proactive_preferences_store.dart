import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../application/notifications/proactive_notifications.dart';

/// JSON 偏好文件；写操作串行并整份替换，损坏时回退默认值并保留原件。
class FileProactivePreferencesStore implements ProactivePreferencesStore {
  FileProactivePreferencesStore(this.file);

  final File file;
  ProactivePreferences _value = const ProactivePreferences();
  final _changes = StreamController<void>.broadcast();
  Future<void> _writeQueue = Future<void>.value();

  @override
  ProactivePreferences get value => _value;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<void> load() async {
    if (!await file.exists()) return;
    final contents = await file.readAsString();
    try {
      final decoded = jsonDecode(contents);
      if (decoded is! Map) throw const FormatException('主动提醒偏好不是 JSON 对象');
      _value = ProactivePreferences.fromJson(
        Map<String, Object?>.from(decoded),
      );
    } on Object {
      await _recover(contents);
    }
  }

  @override
  Future<void> save(ProactivePreferences value) {
    value.validate();
    return _write(() async {
      final previous = _value;
      _value = value;
      try {
        await _persist(value);
      } catch (error) {
        _value = previous;
        rethrow;
      }
      _changes.add(null);
    });
  }

  Future<T> _write<T>(Future<T> Function() action) {
    final result = _writeQueue.then((_) => action());
    _writeQueue = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<void> _persist(ProactivePreferences value) async {
    await file.parent.create(recursive: true);
    // 先写同目录临时文件再 rename：中途失败不会留下半截 JSON。
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(value.toJson()), flush: true);
    await temp.rename(file.path);
  }

  Future<void> _recover(String contents) async {
    try {
      await File(
        '${file.path}.corrupt-${DateTime.now().microsecondsSinceEpoch}',
      ).writeAsString(contents, flush: true);
    } on Object {
      // 原件保留失败不阻碍按默认值继续运行。
    }
    _value = const ProactivePreferences();
    try {
      await _persist(_value);
    } on Object {
      // 当前会话仍以默认值运行，下次保存会重试写入。
    }
  }
}
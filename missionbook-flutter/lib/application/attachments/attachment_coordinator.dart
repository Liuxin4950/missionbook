import 'dart:typed_data';
import 'package:uuid/uuid.dart';
import '../../domain/entities/record_entities.dart';
import 'attachment_file_service.dart';

/// 协调记录和任务共用的附件草稿、正式引用与文件清理。
class AttachmentCoordinator {
  AttachmentCoordinator({
    required Future<Set<String>> Function() referencedKeys,
    AttachmentFileService? files,
  }) : _referencedKeys = referencedKeys,
       _files = files;

  final Future<Set<String>> Function() _referencedKeys;
  final AttachmentFileService? _files;
  final _preparedKeys = <String>{};
  final _uuid = const Uuid();
  Future<void>? _initialization;
  Future<void>? _queue;

  AttachmentFileService get _store =>
      _files ?? (throw StateError('当前环境未配置图片存储，请重新打开应用'));

  /// 把文件检查与数据库提交、草稿清理串行化；失败不会阻塞后续操作。
  Future<T> synchronized<T>(Future<T> Function() operation) {
    final previous = _queue;
    final result = previous == null
        ? Future<T>.sync(operation)
        : previous.then<T>((_) => operation());
    late final Future<void> tail;
    void release() {
      if (identical(_queue, tail)) _queue = null;
    }

    tail = result.then<void>(
      (_) => release(),
      onError: (Object _, StackTrace _) => release(),
    );
    _queue = tail;
    return result;
  }

  /// 首次准备时清理无引用文件；与正在提交的记录和材料互斥。
  Future<void> initialize() async {
    final initialization = _initialization ??= synchronized(() async {
      final referenced = await _referencedKeys();
      await _store.removeUnreferenced(referenced);
    });
    try {
      await initialization;
    } catch (_) {
      if (identical(_initialization, initialization)) _initialization = null;
      rethrow;
    }
  }

  Future<RecordDraft?> pick(String ownerId, {required bool file}) async {
    await initialize();
    final prepared = file
        ? await _store.pickFileAndPrepare(ownerId)
        : await _store.pickAndPrepare(ownerId);
    if (prepared == null) return null;
    return _draft(prepared, file ? ContentType.file : ContentType.image);
  }

  Future<RecordDraft> captureImage(
    String ownerId,
    Uint8List bytes, {
    required DateTime capturedAt,
  }) async {
    await initialize();
    final prepared = await _store.prepareCapturedImage(ownerId, bytes);
    return _draft(prepared, ContentType.image, capturedAt: capturedAt);
  }

  RecordDraft _draft(
    PreparedAttachment prepared,
    ContentType type, {
    DateTime? capturedAt,
  }) {
    _preparedKeys.add(prepared.storageKey);
    return RecordDraft(
      id: _uuid.v4(),
      type: type,
      source: capturedAt == null
          ? ContentSource.fileSystem
          : ContentSource.camera,
      attachmentStorageKey: prepared.storageKey,
      attachmentFileName: prepared.fileName,
      attachmentMimeType: prepared.mimeType,
      capturedAt: capturedAt?.toUtc(),
    );
  }

  Future<Uint8List> read(String key) => _store.read(key);

  /// 调用者持有 synchronized 时，在数据库删除后清理本批无引用附件。
  Future<void> removeDeletedReferences(Set<String> candidates) async {
    if (_files == null || candidates.isEmpty) return;
    final referenced = await _referencedKeys();
    for (final key in candidates) {
      if (!referenced.contains(key) && !_preparedKeys.contains(key)) {
        await _store.delete(key);
      }
    }
  }

  /// 在 synchronized 的提交成功后调用，解除对应草稿的清理资格。
  void markCommitted(Iterable<ContentDraft> items) {
    for (final item in items) {
      _preparedKeys.remove(item.attachmentStorageKey);
    }
  }

  Future<void> discard(Iterable<ContentDraft> items) {
    // 入队时固定本批附件，页面可能在查询期间释放草稿。
    final keys = items
        .map((item) => item.attachmentStorageKey)
        .whereType<String>()
        .toSet();
    if (keys.isEmpty) return Future.value();
    return synchronized(() async {
      keys.retainAll(_preparedKeys);
      if (keys.isEmpty) return;
      keys.removeAll(await _referencedKeys());
      for (final key in keys) {
        await _store.delete(key);
        _preparedKeys.remove(key);
      }
    });
  }
}

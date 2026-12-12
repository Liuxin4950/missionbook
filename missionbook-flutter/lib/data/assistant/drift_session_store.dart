import 'dart:async';
import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../local/app_database.dart';

import '../../application/assistant/assistant_conversation_store.dart';

/// 把基座原始日志存入 AppDatabase；列表索引与记录在同一事务更新。
///
/// 写租约模型：
/// - 一个会话同一时刻只允许一个写句柄（[SessionHandle]）追加记录；每个句柄持有
///   随机 token 与到期时间，续租把它推向未来，[SessionHandle.close] 按 token 释放。
/// - 运行期并发（同进程临时句柄、跨进程实例）由「token 独占 + 到期接管」保护：
///   未到期且不是自己的租约一律拒绝，避免两个写入者交错分配序号。
/// - 进程被终止或崩溃不会执行 close，库里会残留一个租约周期的租约。单实例宿主
///   在新进程启动、尚未持有任何租约时开启 [reclaimStaleOnStart]，首次写入前清空
///   上一进程的遗留，避免用户重启后进入 AI 被误判为“会话仍由另一个窗口或进程使用”。
///   该回收只发生一次，绝不清除本进程运行期已持有的租约。
class DriftSessionStore implements AssistantConversationStore {
  DriftSessionStore(
    this._database, {
    DateTime Function()? clock,
    Duration writerLease = const Duration(seconds: 30),
    bool reclaimStaleOnStart = false,
  }) : _clock = clock ?? DateTime.now,
       _writerLease = writerLease,
       _reclaimStaleOnStart = reclaimStaleOnStart {
    if (writerLease < const Duration(seconds: 3)) {
      throw ArgumentError('会话写租约不能短于 3 秒');
    }
  }

  final AppDatabase _database;
  final DateTime Function() _clock;
  final Duration _writerLease;

  /// 仅在真正的单实例宿主工作区开启：进程启动、首次写入前回收上一进程遗留的租约。
  /// 多标签页（Web）、临时句柄或测试实例保持关闭，避免误清其他活跃窗口的租约。
  final bool _reclaimStaleOnStart;
  final _activeTokens = <String>{};
  bool _startupReclaimed = false;
  Future<void>? _startupReclaim;


  final _uuid = const Uuid();

  static const _folderPrefix = 'assistant.sessionFolder.';
  static const _briefPrefix = 'assistant.recentBrief.';
  static bool isDerivedSetting(Object? key) =>
      key is String && key.startsWith(_briefPrefix);

  @override
  Future<String?> readRecentBrief(String id, String revision) async {
    final row =
        await (_database.select(_database.appSettings)
              ..where((table) => table.key.equals('$_briefPrefix$id')))
            .getSingleOrNull();
    if (row == null) return null;
    try {
      final data = jsonDecode(row.value);
      if (data is Map &&
          data['revision'] == revision &&
          data['brief'] is String) {
        return data['brief'] as String;
      }
    } on FormatException {
      /* 派生缓存可重新生成。 */
    }
    return null;
  }

  @override
  Future<void> saveRecentBrief(String id, String revision, String brief) =>
      _database.transaction(() async {
        if (await _sessionById(id) == null) return;
        await _database
            .into(_database.appSettings)
            .insertOnConflictUpdate(
              AppSettingsCompanion.insert(
                key: '$_briefPrefix$id',
                value: jsonEncode({'revision': revision, 'brief': brief}),
                updatedAt: _nowMilliseconds,
              ),
            );
        final expired =
            await (_database.select(_database.appSettings)
                  ..where((table) => table.key.like('$_briefPrefix%'))
                  ..orderBy([
                    (table) => OrderingTerm.desc(table.updatedAt),
                    (table) => OrderingTerm.asc(table.key),
                  ])
                  ..limit(100, offset: 12))
                .get();
        if (expired.isNotEmpty) {
          await (_database.delete(_database.appSettings)..where(
                (table) => table.key.isIn(expired.map((row) => row.key)),
              ))
              .go();
        }
      });

  int get _nowMilliseconds => _clock().toUtc().millisecondsSinceEpoch;
  int get _leaseUntil => _nowMilliseconds + _writerLease.inMilliseconds;

  /// 回收库中非本实例持有的会话写租约，用于单实例宿主启动时清除上一进程的遗留。
  ///
  /// 正常退出由宿主等待 [SessionHandle.close] 释放租约；进程被强杀或崩溃时不会执行
  /// close，库里会残留一个租约周期的未过期租约。本方法在事务内仅清理不属于本实例
  /// 活跃句柄（[_activeTokens]）的租约，不会误清当前进程正在使用的写句柄。
  Future<void> reclaimStaleWriterLeases() async {
    await _database.transaction(() async {
      final update = _database.update(_database.assistantSessions);
      update.where(
        (table) => _activeTokens.isEmpty
            ? table.writerToken.isNotNull() | table.writerLeaseUntil.isNotNull()
            : (table.writerToken.isNotNull() |
                      table.writerLeaseUntil.isNotNull()) &
                  (table.writerToken.isNull() |
                      table.writerToken.isNotIn(_activeTokens)),
      );
      await update.write(
        const AssistantSessionsCompanion(
          writerToken: Value(null),
          writerLeaseUntil: Value(null),
        ),
      );
    });
  }

  /// 首次写入前执行一次启动回收；并发写操作共用同一次回收。
  /// 仅在成功完成后标记已完成，避免短暂 I/O 失败永久锁死后续写入。
  Future<void> _prepareForWrite() {
    if (!_reclaimStaleOnStart || _startupReclaimed) return Future<void>.value();
    final existing = _startupReclaim;
    if (existing != null) return existing;
    late final Future<void> task;
    task = reclaimStaleWriterLeases()
        .then((_) => _startupReclaimed = true)
        .whenComplete(() {
          if (identical(_startupReclaim, task)) _startupReclaim = null;
        });
    _startupReclaim = task;
    return task;
  }

  @override
  Future<SessionHandle> create(
    String id, {
    List<SessionRecord> initialRecords = const [],
  }) async {
    _validateId(id);
    for (var index = 0; index < initialRecords.length; index++) {
      if (initialRecords[index].sequence != index) {
        throw const FormatException('初始日志序号不连续');
      }
    }
    await _prepareForWrite();
    final existing = await _sessionById(id);
    if (existing != null) throw StateError('会话已存在：$id');
    final token = _uuid.v4();
    final now = _nowMilliseconds;
    final createdAt = initialRecords.isEmpty
        ? now
        : initialRecords.first.timestamp.toUtc().millisecondsSinceEpoch;
    final updatedAt = initialRecords.isEmpty
        ? now
        : initialRecords.last.timestamp.toUtc().millisecondsSinceEpoch;
    final title = _initialTitle(initialRecords);
    final metadata = initialRecords.firstOrNull?.data;
    await _database.transaction(() async {
      await _database
          .into(_database.assistantSessions)
          .insert(
            AssistantSessionsCompanion.insert(
              id: id,
              title: title,
              missionId: Value(metadata?['missionId'] as String?),
              goalId: Value(metadata?['goalId'] as String?),
              nodeId: Value(metadata?['nodeId'] as String?),
              createdAt: createdAt,
              updatedAt: updatedAt,
              writerToken: Value(token),
              writerLeaseUntil: Value(_leaseUntil),
            ),
          );
      final folder = AssistantConversationSummary.normalizeFolderName(
        metadata?['folderName'] as String?,
      );
      if (folder != null) await _saveFolder(id, folder);
      for (final record in initialRecords) {
        await _insertRecord(id, record);
      }
    });
    _activeTokens.add(token);
    return _DriftSessionHandle._writer(
      _database,
      id,
      initialRecords.length,
      token,
      _clock,
      _writerLease,
      onClosed: () => _activeTokens.remove(token),
    );
  }

  @override
  Future<SessionHandle> open(String id, {bool readOnly = false}) async {
    _validateId(id);
    if (readOnly) {
      // 只读句柄不参与租约，可在写者持有时并行读取而不夺取写权。
      if (await _sessionById(id) == null) throw StateError('会话不存在：$id');
      return _DriftSessionHandle._reader(_database, id, await _recordCount(id));
    }
    await _prepareForWrite();
    if (await _sessionById(id) == null) throw StateError('会话不存在：$id');
    final count = await _recordCount(id);
    final token = _uuid.v4();
    final now = _nowMilliseconds;
    // 可获取的租约：无持有者或已到期。上一进程崩溃/重启遗留的未到期租约由
    // _prepareForWrite 的启动回收先行清除，这里不再做任何时间反推；
    // 运行期真正跨进程或同进程的并发持有仍由到期时间与 token 独占保护。
    final changed = await _database.transaction(() async {
      final update = _database.update(_database.assistantSessions);
      update.where(
        (table) =>
            table.id.equals(id) &
            (table.writerLeaseUntil.isNull() |
                table.writerLeaseUntil.isSmallerThanValue(now)),
      );
      return update.write(
        AssistantSessionsCompanion(
          writerToken: Value(token),
          writerLeaseUntil: Value(_leaseUntil),
        ),
      );
    });
    if (changed != 1) throw StateError('会话仍由另一个窗口或进程使用：$id');
    _activeTokens.add(token);
    return _DriftSessionHandle._writer(
      _database,
      id,
      count,
      token,
      _clock,
      _writerLease,
      onClosed: () => _activeTokens.remove(token),
    );
  }

  @override
  Future<List<String>> listSessionIds() async {
    final query = _database.select(_database.assistantSessions)
      ..orderBy([
        (table) => OrderingTerm.desc(table.updatedAt),
        (table) => OrderingTerm.asc(table.id),
      ]);
    final rows = await query.get();
    return [for (final row in rows) row.id];
  }

  @override
  Future<List<AssistantConversationSummary>> listConversations() async {
    final sessions = _database.assistantSessions;
    final settings = _database.appSettings;
    final query =
        _database.select(sessions).join([
          leftOuterJoin(
            settings,
            settings.key.equalsExp(const Constant(_folderPrefix) + sessions.id),
          ),
        ])..orderBy([
          OrderingTerm.desc(sessions.updatedAt),
          OrderingTerm.asc(sessions.id),
        ]);
    return (await query.get()).map((result) {
      final row = result.readTable(sessions);
      return AssistantConversationSummary(
        folderName: result.readTableOrNull(settings)?.value,
        id: row.id,
        title: row.title,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          row.createdAt,
          isUtc: true,
        ),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          row.updatedAt,
          isUtc: true,
        ),
        missionId: row.missionId,
        goalId: row.goalId,
        nodeId: row.nodeId,
      );
    }).toList();
  }

  @override
  Future<void> moveConversationToFolder(String id, String? folderName) =>
      _database.transaction(() async {
        if (await _sessionById(id) == null) throw StateError('会话不存在：$id');
        final folder = AssistantConversationSummary.normalizeFolderName(
          folderName,
        );
        if (folder == null) {
          await (_database.delete(
            _database.appSettings,
          )..where((table) => table.key.equals('$_folderPrefix$id'))).go();
        } else {
          await _saveFolder(id, folder);
        }
      });

  Future<void> _saveFolder(String id, String folder) => _database
      .into(_database.appSettings)
      .insertOnConflictUpdate(
        AppSettingsCompanion.insert(
          key: '$_folderPrefix$id',
          value: folder,
          updatedAt: _nowMilliseconds,
        ),
      );

  @override
  Future<void> attachReference(
    String id, {
    String? missionId,
    String? goalId,
    String? nodeId,
  }) async {
    if (missionId != null && goalId != null) {
      throw ArgumentError('一个会话只关联一个任务或一个目标');
    }
    final update = _database.update(_database.assistantSessions);
    update.where((table) => table.id.equals(id));
    final changed = await update.write(
      AssistantSessionsCompanion(
        missionId: Value(missionId),
        goalId: Value(goalId),
        nodeId: Value(nodeId),
      ),
    );
    if (changed != 1) throw StateError('会话不存在：$id');
  }

  @override
  Future<void> delete(String id) async {
    _validateId(id);
    await _prepareForWrite();
    final now = _nowMilliseconds;
    await _database.transaction(() async {
      final session = await _sessionById(id);
      if (session == null) return;
      final lease = session.writerLeaseUntil;
      if (lease != null && lease > now) {
        throw StateError('请先关闭该会话，再删除');
      }
      final records = _database.delete(_database.assistantSessionRecords);
      records.where((table) => table.sessionId.equals(id));
      await records.go();
      final sessions = _database.delete(_database.assistantSessions);
      sessions.where((table) => table.id.equals(id));
      await sessions.go();
      await (_database.delete(_database.appSettings)..where(
            (table) =>
                table.key.isIn(['$_briefPrefix$id', '$_folderPrefix$id']),
          ))
          .go();
    });
  }

  Future<AssistantSession?> _sessionById(String id) {
    final query = _database.select(_database.assistantSessions)
      ..where((table) => table.id.equals(id));
    return query.getSingleOrNull();
  }

  Future<int> _recordCount(String id) async {
    final sequence = _database.assistantSessionRecords.sequence;
    final query = _database.selectOnly(_database.assistantSessionRecords)
      ..addColumns([sequence.max()])
      ..where(_database.assistantSessionRecords.sessionId.equals(id));
    final row = await query.getSingle();
    // sequence 从 0 连续递增；MAX+1 让打开会话只读取一个聚合值。
    return (row.read<int>(sequence.max()) ?? -1) + 1;
  }

  Future<void> _insertRecord(String sessionId, SessionRecord record) {
    return _database
        .into(_database.assistantSessionRecords)
        .insert(
          AssistantSessionRecordsCompanion.insert(
            sessionId: sessionId,
            sequence: record.sequence,
            timestamp: record.timestamp.toUtc().millisecondsSinceEpoch,
            type: record.type,
            data: jsonEncode(record.data),
            version: Value(record.version),
            ignorable: Value(record.ignorable),
          ),
        );
  }

  static String _initialTitle(List<SessionRecord> records) {
    if (records.isEmpty) return '新会话';
    final title = records.first.data['title'];
    return title is String && title.trim().isNotEmpty ? title : '新会话';
  }

  static void _validateId(String id) {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(id)) {
      throw ArgumentError('无效会话编号');
    }
  }
}

final class _DriftSessionHandle implements SessionHandle {
  _DriftSessionHandle._reader(this._database, this.id, this._recordCount)
    : readOnly = true,
      _writerToken = null,
      _clock = null,
      _writerLease = null,
      _onClosed = null;

  _DriftSessionHandle._writer(
    this._database,
    this.id,
    this._recordCount,
    this._writerToken,
    this._clock,
    this._writerLease, {
    void Function()? onClosed,
  }) : readOnly = false,
       _onClosed = onClosed {
    _leaseTimer = Timer.periodic(
      Duration(milliseconds: _writerLease!.inMilliseconds ~/ 3),
      (_) => unawaited(_renewLease()),
    );
  }

  final AppDatabase _database;
  @override
  final String id;
  @override
  final bool readOnly;
  final String? _writerToken;
  final DateTime Function()? _clock;
  final Duration? _writerLease;
  final void Function()? _onClosed;
  int _recordCount;
  bool _closed = false;
  Timer? _leaseTimer;

  @override
  int get recordCount => _recordCount;

  String get _requiredWriterToken =>
      _writerToken ?? (throw StateError('只读会话没有写租约'));

  @override
  Future<List<SessionRecord>> readRecords({int start = 0, int? limit}) async {
    if (_closed) throw StateError('会话存储已关闭');
    if (start < 0 || limit != null && limit < 0) {
      throw ArgumentError('分页参数不能为负数');
    }
    final query = _database.select(_database.assistantSessionRecords)
      ..where((table) => table.sessionId.equals(id))
      ..orderBy([(table) => OrderingTerm.asc(table.sequence)])
      ..limit(limit ?? -1, offset: start);
    final rows = await query.get();
    return [
      for (final row in rows)
        SessionRecord(
          sequence: row.sequence,
          timestamp: DateTime.fromMillisecondsSinceEpoch(
            row.timestamp,
            isUtc: true,
          ),
          type: row.type,
          data: Map<String, Object?>.from(
            jsonDecode(row.data) as Map<String, dynamic>,
          ),
          version: row.version,
          ignorable: row.ignorable,
        ),
    ];
  }

  @override
  Future<SessionRecord> append(String type, Map<String, Object?> data) async {
    if (_closed) throw StateError('会话存储已关闭');
    if (readOnly) throw StateError('只读会话不能追加记录');
    final now = _clock!().toUtc();
    // 序号分配与插入在同一事务内完成：并发 append 各自读取当前 MAX，
    // _recordCount 只作读取缓存，不能作为第二条记录的序号依据。
    final sequence = await _database.transaction(() async {
      await _checkLease();
      final next = await _nextSequence();
      final duplicate =
          await (_database.select(_database.assistantSessionRecords)..where(
                (table) =>
                    table.sessionId.equals(id) & table.sequence.equals(next),
              ))
              .getSingleOrNull();
      if (duplicate != null) throw StateError('会话记录序号冲突');
      await _database
          .into(_database.assistantSessionRecords)
          .insert(
            AssistantSessionRecordsCompanion.insert(
              sessionId: id,
              sequence: next,
              timestamp: now.millisecondsSinceEpoch,
              type: type,
              data: jsonEncode(data),
            ),
          );
      final title = switch (type) {
        'session_created' || 'title_changed' => data['title'] as String?,
        _ => null,
      };
      final update = _database.update(_database.assistantSessions);
      update.where((table) => table.id.equals(id));
      await update.write(
        AssistantSessionsCompanion(
          title: title == null ? const Value.absent() : Value(title),
          updatedAt: Value(now.millisecondsSinceEpoch),
          writerLeaseUntil: Value(
            now.millisecondsSinceEpoch + _writerLease!.inMilliseconds,
          ),
        ),
      );
      return next;
    });
    // 事务串行完成；缓存只在序号前进时更新，避免交错返回时倒退。
    if (sequence >= _recordCount) _recordCount = sequence + 1;
    return SessionRecord(
      sequence: sequence,
      timestamp: now,
      type: type,
      data: data,
    );
  }

  Future<int> _nextSequence() async {
    final sequence = _database.assistantSessionRecords.sequence;
    final query = _database.selectOnly(_database.assistantSessionRecords)
      ..addColumns([sequence.max()])
      ..where(_database.assistantSessionRecords.sessionId.equals(id));
    final row = await query.getSingle();
    return (row.read<int>(sequence.max()) ?? -1) + 1;
  }

  Future<void> _checkLease() async {
    final query = _database.select(_database.assistantSessions)
      ..where((table) => table.id.equals(id));
    final session = await query.getSingleOrNull();
    if (session == null ||
        session.writerToken != _writerToken ||
        session.writerLeaseUntil == null) {
      throw StateError('会话写租约已失效，请重新打开');
    }
    // 后台可能暂停续租定时器。仍持有同一 token 时允许在当前写事务内续租；
    // 已被其他窗口接管则 token 不同，旧会话仍不能写入。
  }

  Future<void> _renewLease() async {
    if (_closed || readOnly) return;
    try {
      final now = _clock!().toUtc().millisecondsSinceEpoch;
      final update = _database.update(_database.assistantSessions);
      update.where(
        (table) =>
            table.id.equals(id) &
            table.writerToken.equals(_requiredWriterToken),
      );
      await update.write(
        AssistantSessionsCompanion(
          writerLeaseUntil: Value(now + _writerLease!.inMilliseconds),
        ),
      );
    } catch (_) {
      // 下次 append 会在事务内重新验证租约；后台续期失败不伪装写入成功。
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _leaseTimer?.cancel();
    _onClosed?.call();
    if (readOnly) return;
    final update = _database.update(_database.assistantSessions);
    update.where(
      (table) =>
          table.id.equals(id) & table.writerToken.equals(_requiredWriterToken),
    );
    await update.write(
      const AssistantSessionsCompanion(
        writerToken: Value(null),
        writerLeaseUntil: Value(null),
      ),
    );
  }
}

import 'dart:convert';

/// 用户显式切换的目标状态；任务完成数量不会自动改变它。
/// 目标状态与任务执行独立，切换状态不停止已有任务。
enum GoalStatus { active, paused, achieved, dropped }

/// 当前目标含暂停和已达成。全部列表将已放弃目标排在末尾。
enum GoalFilter { current, dropped, all }

/// 目标、节点和整份大纲三种可独立提交和核对的创建请求。
sealed class GoalCreation {}

/// 表达一个长期方向或希望达到的结果，不依赖 Flutter、Drift 或数据库行。
class Goal implements GoalCreation {
  const Goal({
    required this.id,
    required this.title,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.description,
    this.why,
    this.desireLevel,
  });

  final String id; // 全局唯一身份；改名后仍是同一个目标。
  final String title; // 已去除首尾空白的非空名称。
  final String? description; // 目标说明；不填为 null。
  final String? why; // 希望实现它的原因；不填为 null。
  final int? desireLevel; // 希望程度，1～5；未填写为空。
  final GoalStatus status; // 初始为 active（正在推进）。
  final DateTime createdAt; // UTC 创建时刻。
  final DateTime updatedAt; // UTC 最近修改时刻。

  /// 保存结果核对和写入前的版本检查共用同一组可编辑内容。
  bool matchesContent({
    required String title,
    required String? description,
    required String? why,
    required int? desireLevel,
  }) =>
      this.title == title &&
      this.description == description &&
      this.why == why &&
      this.desireLevel == desireLevel;

  bool sameVersion(Goal expected, {bool includeDesire = true}) =>
      id == expected.id &&
      updatedAt.millisecondsSinceEpoch ==
          expected.updatedAt.millisecondsSinceEpoch &&
      status == expected.status &&
      matchesContent(
        title: expected.title,
        description: expected.description,
        why: expected.why,
        desireLevel: includeDesire ? expected.desireLevel : desireLevel,
      );

  /// 助手重建请求时创建时间不同，核对稳定编号及全部业务输入。
  bool matchesRequest(Goal request) =>
      id == request.id &&
      status == request.status &&
      matchesContent(
        title: request.title,
        description: request.description,
        why: request.why,
        desireLevel: request.desireLevel,
      );

  /// 重试创建必须能确认原始请求，不能只凭同一个编号判断成功。
  bool matchesCreation(Goal request) =>
      status == GoalStatus.active &&
      sameVersion(request) &&
      createdAt.millisecondsSinceEpoch ==
          request.createdAt.millisecondsSinceEpoch;

  /// 在真正写入前检查创建约束，防止绕过表单的调用保存非法目标。
  void validateForCreation() {
    if (desireLevel != null && (desireLevel! < 1 || desireLevel! > 5)) {
      throw ArgumentError('希望程度为1～5');
    }
    if (id.trim().isEmpty || id != id.trim()) {
      throw ArgumentError('目标编号不能为空或带有首尾空白');
    }
    if (title.trim().isEmpty || title != title.trim()) {
      throw ArgumentError('请填写目标名称，并去除首尾空白');
    }
    for (final value in [description, why]) {
      if (value != null && (value.isEmpty || value != value.trim())) {
        throw ArgumentError('可选说明为空时应使用 null，有内容时去除首尾空白');
      }
    }
    if (status != GoalStatus.active) {
      throw ArgumentError('新目标必须从正在推进开始');
    }
    if (!createdAt.isUtc || !updatedAt.isUtc || createdAt != updatedAt) {
      throw ArgumentError('新目标的创建与修改时间必须是同一个 UTC 时刻');
    }
  }
}

/// 目标树全树统一深度上限；单节点创建、大纲导入与 AI 大纲共用，
/// AI 大纲入口另有更严的 4 层生成限制。
const maxGoalNodeDepth = 12;

/// 表达已经保存的目标节点；父子关系与顺序共同决定大纲位置。
class GoalNode extends GoalNodeCreation {
  const GoalNode({
    required super.id,
    required super.goalId,
    required super.title,
    required this.orderIndex,
    required super.createdAt,
    required this.updatedAt,
    super.parentNodeId,
    super.description,
    this.archivedAt,
  });

  final int orderIndex; // 含归档项的同级存储顺序。
  final DateTime? archivedAt;
  final DateTime updatedAt;
}

/// 保存前固定节点的编号和输入；同级顺序留给仓储在写入时分配。
class GoalNodeCreation implements GoalCreation {
  const GoalNodeCreation({
    required this.id,
    required this.goalId,
    required this.title,
    required this.createdAt,
    this.parentNodeId,
    this.description,
  });

  final String id; // 服务首次准备请求时生成，重试不再生成。
  final String goalId; // 打开编辑框的目标提供。
  final String? parentNodeId; // 添加子节点时传入父节点编号；添加顶层时为空。
  final String title; // 用户填写并整理后的名称。
  final String? description; // 用户填写并整理后的说明。
  final DateTime createdAt; // 请求首次准备时固定的 UTC 毫秒时刻。

  bool matchesRequest(GoalNodeCreation request) =>
      id == request.id &&
      goalId == request.goalId &&
      parentNodeId == request.parentNodeId &&
      title == request.title &&
      description == request.description;

  void validate() {
    final identifiers = [id, goalId];
    if (parentNodeId != null) identifiers.add(parentNodeId!);
    for (final value in identifiers) {
      if (value.trim().isEmpty || value != value.trim()) {
        throw ArgumentError('节点、目标或父节点编号不能为空或带首尾空白');
      }
    }
    validateGoalNodeText(title, description);
    if (parentNodeId == id) throw ArgumentError('节点不能作为自己的父节点');
    if (!createdAt.isUtc || createdAt.microsecond != 0) {
      throw ArgumentError('节点创建时刻必须使用 UTC 毫秒精度');
    }
  }
}

/// 创建和编辑共用文字校验，防止绕过表单后写入空名称。
void validateGoalNodeText(String title, String? description) {
  if (title.trim().isEmpty || title != title.trim()) {
    throw ArgumentError('请填写节点名称，并去除首尾空白');
  }
  if (description != null &&
      (description.isEmpty || description != description.trim())) {
    throw ArgumentError('节点说明为空时使用 null，有内容时去除首尾空白');
  }
}

/// 外部 JSON 校验后的预览结构；key 只在本次解析中去重，不写入数据库。
class GoalImportNode {
  const GoalImportNode({
    required this.key,
    required this.title,
    this.description,
    this.children = const [],
  });
  final String key;
  final String title;
  final String? description;
  final List<GoalImportNode> children;
}

class GoalOutlineImport {
  const GoalOutlineImport({
    required this.title,
    this.description,
    this.why,
    required this.nodes,
    required this.nodeCount,
  });
  final String title;
  final String? description;
  final String? why;
  final List<GoalImportNode> nodes;
  final int nodeCount;
}

/// 一次固定的导入请求，失败重试使用同样的编号、父子关系与顺序。
class GoalOutlineCreation implements GoalCreation {
  const GoalOutlineCreation({required this.goal, required this.nodes});
  final Goal goal;
  final List<GoalNode> nodes;

  bool matchesNodes(List<GoalNode> savedNodes, DateTime createdAt) {
    if (nodes.length != savedNodes.length) return false;
    final byId = {for (final node in savedNodes) node.id: node};
    return nodes.every((node) {
      final saved = byId[node.id];
      return saved != null &&
          saved.matchesRequest(node) &&
          saved.orderIndex == node.orderIndex &&
          saved.archivedAt == null &&
          saved.createdAt == createdAt &&
          saved.updatedAt == createdAt;
    });
  }
}

/// 外部计划输入的资源预算；文件不能覆盖这些限制。
abstract final class GoalImportLimits {
  static const fileBytes = 32 * 1024 * 1024;
  static const pasteBytes = 2 * 1024 * 1024;
  static const nodes = 500;
  static const missions = 10000;
  static const depth = maxGoalNodeDepth;
  static const jsonDepth = 64;
  static const jsonValues = 1000000;
  static const steps = 100000;
  static const missionBytes = 256 * 1024;
  static const batchBytes = 1024 * 1024;
  static const stageBytes = 256 * 1024 * 1024;
  static const pageSize = 50;
}

class GoalImportException implements Exception {
  const GoalImportException(this.code, this.path, this.message);
  final String code;
  final String path;
  final String message;
  @override
  String toString() => '$path：$message [$code]';
}

class GoalImportCancelled implements Exception {
  const GoalImportCancelled();
  @override
  String toString() => '已取消导入，未提交的数据已回滚';
}

/// 同一次读取、校验和提交共享取消信号；提交结果最终仍以回执为准。
class GoalImportCancellation {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
  void check() {
    if (_cancelled) throw const GoalImportCancelled();
  }
}

class GoalImportOptions {
  const GoalImportOptions({
    this.keepPastSchedules = false,
    this.allowDueAutoStart = false,
    this.allowOverlaps = false,
  });
  final bool keepPastSchedules;
  final bool allowDueAutoStart;
  final bool allowOverlaps;
}

/// 文件的元信息与可流读内容；不会为了选文件先完整分配字节数组。
class GoalImportSource {
  const GoalImportSource({
    required this.name,
    required this.openRead,
    this.length,
    this.maxBytes = GoalImportLimits.fileBytes,
  });
  final String name;
  final int? length;
  final int maxBytes;
  final Stream<List<int>> Function() openRead;

  factory GoalImportSource.text(String text) {
    if (text.length > GoalImportLimits.pasteBytes) {
      throw const GoalImportException('LIMIT_BYTES', '/', '粘贴内容过大，请选择 JSON 文件');
    }
    final bytes = utf8.encode(text);
    if (bytes.length > GoalImportLimits.pasteBytes) {
      throw const GoalImportException(
        'LIMIT_BYTES',
        '/',
        '粘贴内容超过 2 MiB，请选择 JSON 文件',
      );
    }
    return GoalImportSource(
      name: '粘贴的 JSON',
      length: bytes.length,
      maxBytes: GoalImportLimits.pasteBytes,
      openRead: () async* {
        for (var offset = 0; offset < bytes.length; offset += 65536) {
          final end = (offset + 65536).clamp(0, bytes.length);
          yield bytes.sublist(offset, end);
        }
      },
    );
  }
}

/// 一条暂存输入。节点用 sourceIndex/parentIndex 表达树，任务用 sourceIndex 保留顺序。
class GoalImportEntry {
  const GoalImportEntry({
    required this.kind,
    required this.sourceIndex,
    required this.key,
    required this.id,
    required this.raw,
    this.parentIndex,
    this.orderIndex = 0,
    this.scheduleId,
    this.planId,
    this.resolved,
  });
  final String kind;
  final int sourceIndex;
  final int? parentIndex;
  final int orderIndex;
  final String key;
  final String id;
  final String? scheduleId;
  final String? planId;
  final Map<String, Object?> raw;
  final Map<String, Object?>? resolved;
}

class GoalImportPreview {
  const GoalImportPreview({
    required this.jobId,
    required this.goalId,
    required this.root,
    required this.payloadHash,
    required this.contentHash,
    required this.nodeCount,
    required this.missionCount,
    required this.totalMinutes,
    required this.fixedCount,
    required this.requiredCount,
    required this.optionalCount,
    this.existingGoalId,
    this.duplicateGoalId,
  });
  final String jobId;
  final String goalId;
  final Map<String, Object?> root;
  final String payloadHash;
  final String contentHash;
  final int nodeCount;
  final int missionCount;
  final int totalMinutes;
  final int fixedCount;
  final int requiredCount;
  final int optionalCount;
  final String? existingGoalId;
  final String? duplicateGoalId;
  String get schema => root['schema']! as String;
  bool get isOutline => schema == 'mission-book.goal-outline';
  String get packageId => isOutline ? jobId : root['packageId']! as String;
  Map<String, Object?> get goal =>
      (root['goal']! as Map<String, dynamic>).cast<String, Object?>();
  String get title => (goal['title']! as String).trim();
}

class GoalImportResult {
  const GoalImportResult({
    required this.goalId,
    required this.nodeCount,
    required this.missionCount,
    this.alreadyImported = false,
  });
  final String goalId;
  final int nodeCount;
  final int missionCount;
  final bool alreadyImported;
}

/// 预览/提交共用的固定计划窗口，不把计划结束误当成实际 END。
class GoalImportWindow {
  const GoalImportWindow(this.id, this.title, this.start, this.end);
  final String id;
  final String title;
  final DateTime start;
  final DateTime end;
}

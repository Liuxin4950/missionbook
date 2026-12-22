part of 'assistant_operation_card.dart';

class AssistantProposalEditor extends StatefulWidget {
  const AssistantProposalEditor({
    super.key,
    required this.operation,
    required this.onSave,
    required this.onCancel,
  });
  final AssistantOperation operation;
  final String? Function(Map<String, Object?> input) onSave;
  final VoidCallback onCancel;

  @override
  State<AssistantProposalEditor> createState() =>
      _AssistantProposalEditorState();
}

Set<String> assistantEditableKeys(AssistantOperation operation) {
  final resolved = tryResolveToolCall(operation.toolName, operation.input);
  final tool = resolved?.legacyName ?? operation.toolName;
  final input = resolved?.input ?? operation.input;
  return switch (tool) {
    'createMission' || 'updateMission' => {
      'title',
      'scheduledDate',
      'plannedMinutes',
      'fixedStartLocal',
      'objective',
      'steps',
      'notes',
      'description',
      'why',
    },
    'rescheduleMission' => {
      'scheduledDate',
      'plannedMinutes',
      'fixedStartLocal',
    },
    'retryMission' => {
      'title',
      'scheduledDate',
      'plannedMinutes',
      'fixedStartLocal',
      'objective',
      'steps',
      'notes',
      if (operation.missionBefore?.mission.verificationPolicy ==
          VerificationPolicy.requiredEvidence)
        'evidenceDeadlineLocal',
    },
    'createGoal' || 'updateGoal' => {'title', 'description', 'why'},
    'createGoalNode' || 'updateGoalNode' => {'title', 'description'},
    'executeMission' => {
      if (input['type'] == 'EXTEND') 'minutes',
      if (input['type'] == 'PAUSE') 'reason',
    },
    'completeHistory' => {'statement'},
    'saveRecord' || 'updateRecord' || 'saveMemory' => {'content'},
    'reportExecution' ||
    'correctExecutionTime' => {'occurrenceDate', 'actualStart', 'actualEnd'},
    'startMakeup' => {'evidenceDeadlineAt'},
    _ => const {},
  };
}

class _AssistantProposalEditorState extends State<AssistantProposalEditor> {
  late Map<String, Object?> _draft;
  late final Map<String, TextEditingController> _controllers;
  String? _error;
  final _touched = <String>{};

  Set<String> get _editableKeys => assistantEditableKeys(widget.operation);

  @override
  void initState() {
    super.initState();
    _draft = Map<String, Object?>.of(widget.operation.input);
    _controllers = {
      for (final key in [
        'title',
        'scheduledDate',
        'plannedMinutes',
        'fixedStartLocal',
        'objective',
        'steps',
        'minutes',
        'reason',
        'description',
        'why',
        'notes',
        'evidenceDeadlineLocal',
        'statement',
        'content',
        'occurrenceDate',
        'actualStart',
        'actualEnd',
        'evidenceDeadlineAt',
      ])
        key: TextEditingController(text: _textValue(_draft[key])),
    };
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tool =
        tryResolveToolCall(
          widget.operation.toolName,
          widget.operation.input,
        )?.legacyName ??
        widget.operation.toolName;
    if (tool == 'createGoalOutline') {
      return AssistantOutlineEditor(
        input: widget.operation.input,
        onSave: widget.onSave,
        onCancel: widget.onCancel,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (['saveRecord', 'saveMemory'].contains(tool))
          _field('content', '内容', maxLines: 6),
        if (['reportExecution', 'correctExecutionTime'].contains(tool)) ...[
          _field('occurrenceDate', '实际发生日期 YYYY-MM-DD'),
          _field('actualStart', '实际开始 ISO8601，未知留空'),
          _field('actualEnd', '实际结束 ISO8601，未知留空'),
        ],
        if (tool == 'startMakeup')
          _field('evidenceDeadlineAt', '新的材料截止 ISO8601'),
        if ([
          'createMission',
          'updateMission',
          'retryMission',
          'createGoal',
          'updateGoal',
          'createGoalNode',
          'updateGoalNode',
        ].contains(tool))
          _field('title', '名称'),
        if ([
          'createMission',
          'updateMission',
          'rescheduleMission',
          'retryMission',
        ].contains(tool)) ...[
          _field('scheduledDate', '日期 YYYY-MM-DD'),
          _field('plannedMinutes', '计划分钟数', keyboardType: TextInputType.number),
          _field('fixedStartLocal', '固定开始 HH:mm（留空为自选）'),
        ],
        if (tool == 'createMission' ||
            tool == 'updateMission' ||
            tool == 'retryMission') ...[
          _field('objective', '具体目标'),
          _field('steps', '行动步骤，每行一步', maxLines: 4),
          _field('notes', '备注（可留空）', maxLines: 3),
        ],
        if (tool == 'retryMission' &&
            widget.operation.missionBefore?.mission.verificationPolicy ==
                VerificationPolicy.requiredEvidence)
          _field('evidenceDeadlineLocal', '新材料截止 YYYY-MM-DD HH:mm'),
        if (tool == 'rescheduleMission' || tool == 'updateMission')
          _choice('timePolicy', '时间方式', const ['FLEXIBLE', 'FIXED']),
        if (tool == 'completeHistory') _field('statement', '补记依据', maxLines: 3),
        if (tool == 'executeMission') ...[
          _choice('type', '执行动作', const [
            'START',
            'PAUSE',
            'RESUME',
            'EXTEND',
            'END',
          ]),
          if (_draft['type'] == 'EXTEND')
            _field('minutes', '增加分钟数', keyboardType: TextInputType.number),
          if (_draft['type'] == 'PAUSE') _field('reason', '暂停原因（可留空）'),
          if (_draft['type'] == 'END') ...[
            _choice('report', '用户报告结果', const ['COMPLETED', 'NOT_COMPLETED']),
            if (widget.operation.missionBefore?.mission.verificationPolicy ==
                    VerificationPolicy.optionalEvidence &&
                _draft['report'] == 'COMPLETED')
              SwitchListTile(
                title: const Text('稍后提交可选材料'),
                value: _draft['submitOptionalEvidence'] == true,
                onChanged: (value) =>
                    setState(() => _draft['submitOptionalEvidence'] = value),
              ),
          ],
        ],
        if ([
          'createGoal',
          'updateGoal',
          'createGoalNode',
          'updateGoalNode',
          'createMission',
          'updateMission',
        ].contains(tool))
          _field('description', '说明（可留空）'),
        if ([
          'createGoal',
          'updateGoal',
          'createMission',
          'updateMission',
        ].contains(tool))
          _field('why', '为什么（可留空）'),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
            child: Text(
              _error!,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: context.appColors.error),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: AppMetrics.spaceMd),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: AppMetrics.spaceSm,
            children: [
              TextButton(onPressed: widget.onCancel, child: const Text('取消修改')),
              FilledButton(onPressed: _save, child: const Text('保存提案')),
            ],
          ),
        ),
      ],
    );
  }

  Widget _field(
    String key,
    String label, {
    int maxLines = 1,
    TextInputType? keyboardType,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: AppMetrics.spaceMd),
    child: TextField(
      controller: _controllers[key],
      onChanged: (_) {
        _touched.add(key);
      },
      maxLines: maxLines,
      keyboardType: keyboardType,
      decoration: InputDecoration(labelText: label),
    ),
  );

  Widget _choice(String key, String label, List<String> values) => Padding(
    padding: const EdgeInsets.only(bottom: AppMetrics.spaceMd),
    child: AppDropdownFormField<String>(
      initialValue: values.contains(_draft[key]) ? _draft[key] as String : null,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final value in values)
          DropdownMenuItem(value: value, child: Text(value)),
      ],
      onChanged: (value) => setState(() => _draft[key] = value),
    ),
  );

  void _save() {
    for (final key in _editableKeys) {
      if (!_draft.containsKey(key) && !_touched.contains(key)) {
        continue;
      }
      final text = _controllers[key]!.text.trim();
      if (key == 'plannedMinutes' || key == 'minutes') {
        final value = int.tryParse(text);
        if (value == null || value <= 0) {
          setState(() => _error = '分钟数必须是正整数');
          return;
        }
        _draft[key] = value;
      } else if ([
            'actualStart',
            'actualEnd',
            'evidenceDeadlineAt',
          ].contains(key) &&
          text.isEmpty) {
        _draft.remove(key);
      } else if (key == 'steps') {
        _draft[key] = text
            .split('\n')
            .map((item) => item.trim())
            .where((item) => item.isNotEmpty)
            .toList();
      } else if (key == 'fixedStartLocal' && text.isEmpty) {
        _draft.remove(key);
      } else {
        _draft[key] = text;
      }
    }
    if ([
          'rescheduleMission',
          'updateMission',
        ].contains(widget.operation.toolName) &&
        _touched.contains('fixedStartLocal') &&
        _controllers['fixedStartLocal']!.text.trim().isEmpty) {
      _draft['timePolicy'] = 'FLEXIBLE';
    }
    if (_draft['timePolicy'] == 'FLEXIBLE') {
      _draft.remove('fixedStartLocal');
    }
    if (widget.operation.toolName == 'executeMission') {
      if (_draft['type'] != 'EXTEND') {
        _draft.remove('minutes');
      }
      if (_draft['type'] != 'PAUSE') {
        _draft.remove('reason');
      }
      if (_draft['type'] != 'END') {
        _draft.remove('report');
        _draft.remove('submitOptionalEvidence');
        _draft.remove('userReasonCategory');
        _draft.remove('userReasonText');
      } else if (_draft['report'] != 'COMPLETED' ||
          widget.operation.missionBefore?.mission.verificationPolicy !=
              VerificationPolicy.optionalEvidence) {
        _draft.remove('submitOptionalEvidence');
      }
    }

    final error = widget.onSave(_draft);
    if (error != null) setState(() => _error = error);
  }

  static String _textValue(Object? value) {
    if (value == null) {
      return '';
    }
    if (value is List) {
      return value.join('\n');
    }
    return '$value';
  }
}

String assistantToolLabel(String name, [Map<String, Object?>? input]) {
  final canonical = input == null
      ? name
      : (tryResolveToolCall(name, input)?.legacyName ?? name);
  return switch (canonical) {
    'goal' => '目标操作',
    'mission' => '任务操作',
    'record' => '记录操作',
    'memory' => '记忆操作',
    'library' => '资料库操作',
    'persona' => '角色设置',
    'web' => '联网检索',
    'usage' => '应用使用统计',
    'skill' => '技能指南',
    'planMissions' => '批量安排任务',
    'getPlanningReview' => '读取规划依据',
    'usage_query' => '查询应用使用情况',
    'listSkills' => '查看规划技能',
    'loadSkill' => '读取操作指南',
    'manageMissions' => '批量维护任务',
    'getGoal' => '读取目标与分层摘要',
    'getRecord' => '读取记录',
    'getMemory' => '读取助手记忆',
    'getOperation' => '读取操作回执',
    'saveRecord' => '保存记录',
    'setRecordOwnership' => '设置记录归属',
    'useRecordAsMaterial' => '提交记录材料',
    'reportExecution' => '补记执行情况',
    'correctExecutionTime' => '更正实际日期与时段',
    'startMakeup' => '现在补做并保留原排期',
    'saveMemory' => '保存助手记忆',
    'manageMemory' => '清理所选记忆',
    'retryAnalysis' => '更新分析摘要',
    'searchWeb' => '搜索实时信息',
    'fetchWeb' => '读取来源网页',
    'completeHistory' => '批量补记历史完成',
    'createGoalOutline' => '创建目标与分层大纲',
    'retryMission' => '安排新的尝试',
    'getSchedule' => '查看日期安排',
    'getMission' => '读取任务详情',
    'listGoals' => '查看目标列表',
    'getGoalDetail' => '读取目标与节点',
    'createMission' => '创建任务',
    'rescheduleMission' => '调整任务安排',
    'updateMission' => '修改任务',
    'manageGoal' => '变更目标状态或删除目标',
    'manageGoalNode' => '管理目标节点',
    'updateRecord' => '修改记录正文',
    'deleteRecord' => '删除记录',
    'getAssistantPersona' => '读取助手设定',
    'updateAssistantPersona' => '修改助手设定',
    'rollbackAssistantPersona' => '回滚助手设定',
    'listPlanningFiles' => '查看个人资料库',
    'getPlanningOutline' => '读取资料目录',
    'createPlanningFile' => '新建资料文件',
    'appendPlanningFile' => '追加写入资料',
    'replacePlanningFile' => '编辑资料文件',
    'getPlanningFile' => '查看资料详情与目录',
    'readPlanningFile' => '读取个人资料',
    'processPlanningPage' => '解析或识别资料页面',
    'inspectPlanningPage' => '使用视觉模型解读原页',
    'markPlanningFile' => '记录阅读位置或书签',
    'delegatePlanningFile' => '委托开发模式处理资料',
    'deletePlanningFile' => '永久删除资料库文件',
    'updateGoal' => '修改目标',
    'updateGoalNode' => '修改节点',
    'getGoalNode' => '读取节点',
    'findMissions' => '搜索任务',
    'getMissionContent' => '读取任务片段',
    'getMissionRecords' => '查看任务记录',
    'getMaterial' => '读取材料正文',
    'executeMission' => '提交执行动作',
    'cancelMission' => '取消任务',
    'createGoal' => '创建目标',
    'createGoalNode' => '创建目标节点',
    _ => canonical,
  };
}

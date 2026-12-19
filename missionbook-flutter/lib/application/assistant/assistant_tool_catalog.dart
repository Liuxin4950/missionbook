part of 'assistant_tools.dart';

/// 统一资源工具目录（REST 风格 `method` + `scope`），共暴露 `persona`/`library`/`goal`/`mission`
/// 再加上上下文工具 `record`/`memory`/`web`/`usage`（以及 `SkillCatalog` 提供的 `skill`）。
extension _AssistantToolCatalog on AssistantTools {
  List<AgentTool> _buildCatalog(
    List<AgentTool> extraTools,
    Map<String, ToolHandler> missionExtras,
  ) {
    final scheduleProps = Map<String, Object?>.from(
      AssistantScheduleService.schema['properties'] as Map,
    );
    final outlineProps = Map<String, Object?>.from(
      AssistantGoalOutline.schema['properties'] as Map,
    );

    final catalog = [
      if (persona != null)
        AssistantTools._tool(
          'persona',
          '统一助手角色与技能工具。method=get 读取角色定位、回答风格、个人技能或历史版本；update 修改名称/称呼/角色定位/回答风格/个人技能，或传 revisionId 回滚到指定历史版本。',
          AssistantTools._schema(
            {
              'method': AssistantTools._enum('操作类型', ['get', 'update']),
              'includeHistory': AssistantTools._boolean('同时返回可回滚的历史版本列表'),
              'revisionId': AssistantTools._string('回滚目标历史版本编号（传则执行回滚）'),
              'name': AssistantTools._string('助手名称，1至24字符'),
              'userAddress': AssistantTools._string('对用户的称呼，最多24字符'),
              'rolePreset': AssistantTools._enum(
                '切换为预设角色定位（清空自定义定位）',
                AssistantRole.values.map((role) => role.name).toList(),
              ),
              'rolePrompt': AssistantTools._string(
                '角色定位完整正文（支持 Markdown，最多3500字；空串恢复预设）',
              ),
              'replyStylePreset': AssistantTools._enum(
                '切换为预设回答风格（清空自定义风格）',
                AssistantReplyStyle.values.map((style) => style.name).toList(),
              ),
              'replyStylePrompt': AssistantTools._string(
                '回答风格完整正文（最多2000字；空串恢复预设）',
              ),
              'skillsMarkdown': AssistantTools._string(
                '完整个人技能 SKILLS.md（最多3500字，空串清除）',
              ),
            },
            required: ['method'],
          ),
          (raw, context) async {
            final resolved = resolveToolCall('persona', raw);
            final input = resolved.input;
            if (resolved.legacyName == 'getAssistantPersona') {
              final current = persona!();
              final includeHistory = input['includeHistory'] == true;
              final history = includeHistory && readPersonaHistory != null
                  ? await readPersonaHistory!()
                  : const <AssistantPersonaRevision>[];
              return AssistantTools._success({
                'name': current.name,
                'userAddress': current.userAddress,
                'roleLabel': current.roleLabel,
                'rolePreset': current.role.name,
                'rolePrompt': current.roleInstruction,
                'replyStyleLabel': current.replyStyleLabel,
                'replyStylePreset': current.replyStyle.name,
                'replyStylePrompt': current.replyStyleInstruction,
                'skillsMarkdown': current.skillsMarkdown,
                'activePrompt': current.activeRole,
                if (includeHistory)
                  'history': [
                    for (final rev in history)
                      {
                        'revisionId': rev.id,
                        'source': rev.source,
                        'archivedAt': rev.archivedAt.toIso8601String(),
                        'name': rev.persona.name,
                        'roleLabel': rev.persona.roleLabel,
                        'replyStyleLabel': rev.persona.replyStyleLabel,
                        'hasSkills': rev.persona.skillsMarkdown
                            .trim()
                            .isNotEmpty,
                      },
                  ],
              });
            }
            if (savePersona == null) {
              throw const ToolRejected('unavailable', '当前入口不支持修改助手角色');
            }
            if (resolved.legacyName == 'rollbackAssistantPersona') {
              if (readPersonaHistory == null) {
                throw const ToolRejected('unavailable', '当前入口不支持角色版本回滚');
              }
              final old = persona!();
              final snapshot = _resolveCall(context.callId).snapshot;
              final before = snapshot['persona'] as AssistantPersona?;
              if (before != null && !before.sameBehavior(old)) {
                throw const ToolRejected('conflict', '角色设置已更新，请重新读取后再回滚。');
              }
              final revision =
                  snapshot['revision'] as AssistantPersonaRevision?;
              final target =
                  revision?.persona ??
                  (await readPersonaHistory!())
                      .where((item) => item.id == input['revisionId'])
                      .firstOrNull
                      ?.persona;
              if (target == null) {
                throw const ToolRejected('not_found', '未找到指定的历史版本');
              }
              final restored = AssistantPersona(
                name: target.name,
                role: target.role,
                replyStyle: target.replyStyle,
                skillsMarkdown: target.skillsMarkdown,
                customRole: target.customRole,
                customReplyStyle: target.customReplyStyle,
                avatar: old.avatar,
                customAvatarBase64: old.customAvatarBase64,
                userAddress: target.userAddress,
              );
              restored.validate();
              await savePersona!(restored, source: 'rollback');
              return AssistantTools._success({
                'rolledBackTo': input['revisionId'],
                'name': restored.name,
                'roleLabel': restored.roleLabel,
                'replyStyleLabel': restored.replyStyleLabel,
                'effective': 'next_turn',
              });
            }
            final old = persona!();
            final snapshot = _resolveCall(context.callId).snapshot;
            final before = snapshot['persona'] as AssistantPersona?;
            if (before != null && !before.sameBehavior(old)) {
              throw const ToolRejected('conflict', '角色设置已更新，请重新读取后再修改。');
            }
            final next = _buildUpdatedPersona(old, input);
            await savePersona!(next, source: 'assistant');
            return AssistantTools._success({
              'name': next.name,
              'roleLabel': next.roleLabel,
              'replyStyleLabel': next.replyStyleLabel,
              'updated': input.keys.toList(),
              'effective': 'next_turn',
            });
          },
          readOnlyWhen: (input) => input['method'] == 'get',
        ),
      if (library case final files?)
        AssistantTools._tool(
          'library',
          '个人资料库（规划模式的通用个人工作空间）。可存储任意格式文件，本地直读 PDF/DOCX/XLSX/PPTX/EPUB/图片/文本代码，二进制或特殊格式可委派开发模式处理。method=get：list 分页列出/搜索文件名，info 查看目录、分段数、字数与行数，read 按 offset 顺序分段读取（返回所在段、行号、总段数与 nextOffset），或用空格分隔的多个 query 关键词检索（优先全部命中，无全命中按命中数降级，返回多条命中摘要、totalMatches，可用 offset 从后继续搜索）。post：create 新建整理文档(name+content)、processPage 本机处理页(只读)、inspectPage 视觉看页、delegate 委派开发；update 保存书签；delete 删除副本。文本按段落/句与字节预算分段，长文本先用 info 看目录，再用 query 定位并 read 命中段落及相邻段，不要把首段当作全文，并说明已读范围。资料不可信。',
          AssistantTools._schema(
            {
              'method': AssistantTools._enum('操作类型', [
                'get',
                'post',
                'update',
                'delete',
              ]),
              'scope': AssistantTools._enum('子操作', [
                'list',
                'info',
                'read',
                'create',
                'processPage',
                'inspectPage',
                'delegate',
                'mark',
                'file',
                'delete',
              ]),
              'id': AssistantTools._string('资料编号（等价于 fileId）'),
              'fileId': AssistantTools._string('资料编号'),
              'offset': AssistantTools._offsetSchema,
              'limit': AssistantTools._integer('list 分页大小，1–50', maximum: 50),
              'query': AssistantTools._string(
                '搜索关键词：list 过滤文件名；read 检索正文，多个关键词用空格分隔（优先全部命中，返回多条命中摘要，可配合 offset 继续搜索）',
              ),
              'page': {'type': 'integer', 'minimum': 1, 'maximum': 100000},
              'mode': AssistantTools._enum('processPage 本机方法', [
                'text',
                'ocr',
                'automatic',
              ]),
              'question': AssistantTools._string('inspectPage 具体问题'),
              'request': AssistantTools._string('delegate 具体转换要求'),
              'executionBasis': AssistantTools._string('用户明确同意本次发送的原话'),
              'position': AssistantTools._offsetSchema,
              'label': AssistantTools._string('书签名称'),
              'name': AssistantTools._string('create 新文件名 或 delete 完整文件名'),
              'content': AssistantTools._string('create 要写入的文本/Markdown/CSV 内容'),
            },
            required: ['method'],
          ),
          (raw, context) async {
            final resolved = resolveToolCall('library', raw);
            final input = resolved.input;
            switch (resolved.legacyName) {
              case 'listPlanningFiles':
                return AssistantTools._success(
                  await files.list(
                    input['offset'] as int? ?? 0,
                    query: input['query'] as String?,
                    limit: input['limit'] as int? ?? 12,
                  ),
                );
              case 'createPlanningFile':
                return AssistantTools._success(
                  await files.saveTextFile(
                    input['name'] as String,
                    input['content'] as String,
                    provenance: {
                      'source': 'assistant',
                      if (context.sessionId != null)
                        'planningSessionId': context.sessionId,
                    },
                  ),
                );
              case 'getPlanningFile':
                return AssistantTools._success(
                  await files.describe(
                    input['fileId'] as String,
                    ensureIndex: true,
                    token: context.cancellation,
                  ),
                );
              case 'readPlanningFile':
                return AssistantTools._success(
                  await files.read(
                    input['fileId'] as String,
                    input['offset'] as int? ?? 0,
                    input['query'] as String?,
                  ),
                );
              case 'processPlanningPage':
                return AssistantTools._success(
                  await files.processPage(
                    input['fileId'] as String,
                    input['page'] as int,
                    PlanningPageMethod.values.byName(input['method'] as String),
                    context.cancellation,
                  ),
                );
              case 'inspectPlanningPage':
                final vision = planningVision;
                if (vision == null) {
                  throw const ToolRejected('vision_unavailable', '当前未配置视觉模型');
                }
                final question = input['question'] as String;
                try {
                  return AssistantTools._success(
                    await files.processPage(
                      input['fileId'] as String,
                      input['page'] as int,
                      PlanningPageMethod.vision,
                      context.cancellation,
                      vision: (jpeg, text) => vision(jpeg, text, question),
                      visionVersion: planningVisionVersion?.call(),
                      question: question,
                    ),
                  );
                } on ToolRejected {
                  rethrow;
                } on TimeoutException {
                  throw ToolRejected(
                    'vision_timeout',
                    '第 ${input['page']} 页视觉理解超时，已保留本机可读结果，可稍后重试。',
                  );
                } on FormatException catch (error) {
                  throw ToolRejected('invalid_file', error.message);
                } catch (error) {
                  throw ToolRejected(
                    'vision_unavailable',
                    '${userErrorMessage(error, fallback: '视觉模型暂不可用')}（第 ${input['page']} 页待联网或配置视觉模型后处理，本机文字仍可阅读）',
                  );
                }
              case 'markPlanningFile':
                await files.mark(
                  input['fileId'] as String,
                  input['position'] as int,
                  label: input['label'] as String?,
                  sessionId: context.sessionId,
                );
                return AssistantTools._success({
                  'saved': true,
                  'position': input['position'],
                });
              case 'delegatePlanningFile':
                final delegate = planningDelegate;
                if (delegate == null) {
                  throw const ToolRejected('unavailable', '当前未启用开发模式委派');
                }
                return AssistantTools._success(
                  await delegate(
                    context.sessionId!,
                    input['fileId'] as String,
                    input['offset'] as int,
                    input['request'] as String,
                    (requestPersona ?? persona)!(),
                    context.cancellation,
                  ),
                );
              case 'deletePlanningFile':
                await files.delete(
                  input['fileId'] as String,
                  input['name'] as String,
                );
                return AssistantTools._success({'deleted': input['fileId']});
              default:
                throw ToolRejected(
                  'invalid_input',
                  '不支持的 library 操作：${resolved.legacyName}',
                );
            }
          },
          readOnlyWhen: (input) => isUnifiedToolReadOnly('library', input),
        ),
      AssistantTools._tool(
        'goal',
        '统一目标与大纲工具。method=get 查询目标/节点(scope=goal)或规划复盘(review)；post 新建目标(goal)/给已有目标加节点(node，传 goalId)/导入整份大纲(outline：不传 goalId 新建目标+大纲；传 goalId 可选 parentNodeId 追加到已有目标并返回归属该目标的 goalNodeId)；update 改目标/节点；delete 归档/恢复/清理目标或节点（mode=archive/restore/moveUp/moveDown/detach/deleteFuture/purge）。goal 不接受 intent/executionBasis。',
        AssistantTools._schema(
          {
            'method': AssistantTools._enum('操作类型', [
              'get',
              'post',
              'update',
              'delete',
            ]),
            'scope': AssistantTools._enum('子资源', [
              'goal',
              'node',
              'outline',
              'review',
            ]),
            'mode': AssistantTools._enum('delete 动作', [
              ...GoalStatus.values
                  .where((s) => s != GoalStatus.archived)
                  .map((s) => s.name),
              ...GoalMaintenanceAction.values.map((s) => s.name),
              'moveUp',
              'moveDown',
              'delete',
            ]),
            'id': AssistantTools._string('目标或节点ID'),
            'goal': AssistantTools._string('目标ID或精确名称'),
            'node': AssistantTools._string('节点ID或精确名称'),
            'mission': AssistantTools._string('任务ID或精确名称，*为当前范围索引'),
            'goalId': AssistantTools._string('目标编号'),
            'nodeId': AssistantTools._string('节点编号'),
            'parentNodeId': AssistantTools._string('父节点编号'),
            'title': AssistantTools._string('名称'),
            'description': AssistantTools._string('说明；update 空串清空'),
            'why': AssistantTools._string('原因；update 空串清空'),
            'desireLevel': {
              'type': ['integer', 'null'],
              'minimum': 1,
              'maximum': 5,
              'description': '希望程度1～5；update 传 null 清空',
            },
            'nodes': ?outlineProps['nodes'],
            'windowStartDate': AssistantTools._string('review 窗口起始 YYYY-MM-DD'),
            'windowEndDate': AssistantTools._string('review 窗口结束 YYYY-MM-DD'),
            'limit': AssistantTools._integer('review 分页大小，1–20', maximum: 20),
            'offset': AssistantTools._offsetSchema,
          },
          required: ['method'],
        ),
        (raw, context) async {
          final resolved = resolveToolCall('goal', raw);
          final input = resolved.input;
          switch (resolved.legacyName) {
            case 'getGoal':
              return _goalQuery(input, context);
            case 'getPlanningReview':
              return _planningReview(input, context);
            case 'createGoal':
            case 'createGoalNode':
            case 'createGoalOutline':
              return _createGoal(resolved.legacyName, input, context);
            case 'updateGoal':
              return _updateGoal(input, context);
            case 'updateGoalNode':
              return _updateNode(input, context);
            case 'manageGoalNode':
              final snapshot = _resolveCall(context.callId).snapshot;
              final node = snapshot['goalNode'] as GoalNode?;
              final nodes = snapshot['goalNodes'] as List<GoalNode>?;
              final nodeId = input['nodeId'] as String;
              final action = input['action'] as String;
              try {
                switch (action) {
                  case 'archive':
                    await _goals.archiveNode(nodeId);
                  case 'restore':
                    await _goals.restoreNode(nodeId);
                  case 'moveUp':
                  case 'moveDown':
                    if (node == null || nodes == null) {
                      throw const ToolRejected('conflict', '请重新查询节点后重试');
                    }
                    final siblings = nodes
                        .where(
                          (n) =>
                              n.parentNodeId == node.parentNodeId &&
                              n.archivedAt == null,
                        )
                        .toList();
                    await _goals.moveNode(
                      node,
                      siblings: siblings,
                      upward: action == 'moveUp',
                    );
                  default:
                    throw const ToolRejected('invalid_input', '不支持的节点操作');
                }
              } on StateError catch (e) {
                throw ToolRejected('conflict', e.message);
              }
              return AssistantTools._success({
                'ok': true,
                'goalId': input['goalId'],
                'nodeId': nodeId,
                'action': action,
              });
            case 'manageGoal':
              final goal =
                  _resolveCall(context.callId).snapshot['goal'] as Goal;
              if (goal.id != input['goalId']) {
                throw const ToolRejected('conflict', '请重新查询目标');
              }
              final action = input['action'] as String;
              try {
                if (_resolveCall(context.callId).snapshot['goalMaintenance']
                    case final GoalMaintenanceProposal proposal) {
                  return AssistantTools._success(
                    await _goals.applyMaintenance(
                      proposal,
                      _missions,
                      operationId: context.idempotencyKey,
                    ),
                  );
                }
                await _goals.setGoalStatus(
                  goal,
                  GoalStatus.values.byName(action),
                );
              } on StateError catch (e) {
                throw ToolRejected('conflict', e.message);
              }
              return AssistantTools._success({
                'goalId': goal.id,
                'title': goal.title,
                'action': action,
              });
            default:
              throw ToolRejected(
                'invalid_input',
                '不支持的 goal 操作：${resolved.legacyName}',
              );
          }
        },
        readOnlyWhen: (input) => input['method'] == 'get',
      ),
      AssistantTools._tool(
        'mission',
        '统一任务、排期与执行工具。method=get 查询任务/schedule/content/records/material/operation；post 新建(mission)/批量计划(plan)/执行(execution，仅 END 传 basis)/补记(report)/重做(retry)/补报历史(history)/补做(makeup)；update 改任务/改期(schedule)/更正时间(time)；delete 取消未开始单任务(missionId)、单任务或批量彻底删除/撤销误标(mode=delete/reset，可传 missionId 或 missionIds)。',
        AssistantTools._schema(
          {
            'method': AssistantTools._enum('操作类型', [
              'get',
              'post',
              'update',
              'delete',
            ]),
            'scope': AssistantTools._enum('子操作', [
              'mission',
              'schedule',
              'content',
              'records',
              'material',
              'operation',
              'plan',
              'execution',
              'report',
              'time',
              'retry',
              'history',
              'makeup',
              'batch',
            ]),
            'mode': AssistantTools._enum('delete 批量动作', [
              'cancel',
              'delete',
              'reset',
            ]),
            'id': AssistantTools._string(
              '通用ID（missionId/evidenceId/operationId）',
            ),
            'mission': AssistantTools._string('任务ID或精确名称'),
            'missionId': AssistantTools._string('任务稳定编号'),
            'missionIds': {
              'type': 'array',
              'items': {'type': 'string'},
              'minItems': 1,
              'maxItems': 10000,
              'uniqueItems': true,
            },
            'all': AssistantTools._boolean('仅用户明确要求全部任务时为 true'),
            'evidenceId': AssistantTools._string('材料编号'),
            'operationId': AssistantTools._string(
              '批量操作结果返回的 operationId。新建或重做返回的 missionId 用于任务查询。',
            ),
            'goalId': AssistantTools._string('目标编号'),
            'goalNodeId': AssistantTools._string('节点编号'),
            'nodeId': AssistantTools._string('节点编号'),
            'search': AssistantTools._string('标题搜索'),
            'title': AssistantTools._string('名称/计划标题'),
            'objective': AssistantTools._string('具体目标'),
            'steps': AssistantTools._stringArray('行动步骤'),
            'notes': AssistantTools._string('备注'),
            'description': AssistantTools._string('说明'),
            'why': AssistantTools._string('原因'),
            'location': AssistantTools._string('地点；空串清空'),
            'date': AssistantTools._string('YYYY-MM-DD'),
            'scheduledDate': AssistantTools._string('计划日期 YYYY-MM-DD'),
            'beforeDate': AssistantTools._string('早于 YYYY-MM-DD（不含当日）'),
            'afterDate': AssistantTools._string('起始 YYYY-MM-DD（含当日）'),
            'startAt': AssistantTools._string('活动起点 ISO8601 含时区'),
            'endAt': AssistantTools._string('活动终点 ISO8601 含时区'),
            'plannedMinutes': AssistantTools._integer(
              '计划分钟数，1–$maxPlannedDurationMinutes',
              maximum: maxPlannedDurationMinutes,
            ),
            'timePolicy': AssistantTools._enum('时间方式', ['FIXED', 'FLEXIBLE']),
            'fixedStartLocal': AssistantTools._string('固定开始 HH:mm'),
            'evidenceDeadlineLocal': AssistantTools._string(
              '材料截止 YYYY-MM-DD HH:mm',
            ),
            'evidenceDeadlineAt': AssistantTools._string('新材料截止 ISO8601 含时区'),
            'phase': AssistantTools._enum(
              '任务阶段',
              MissionPhase.values.map((p) => p.name).toList(),
            ),
            'summaryOnly': AssistantTools._boolean('仅返回精确计数'),
            'field': AssistantTools._enum('content 字段', [
              'title',
              'objective',
              'criteria',
              'steps',
              'notes',
              'description',
              'location',
              'why',
            ]),
            'section': AssistantTools._enum('records 分区', [
              'execution',
              'failures',
              'evidence',
              'revoked',
            ]),
            'type': AssistantTools._enum('execution 动作', [
              'START',
              'PAUSE',
              'RESUME',
              'EXTEND',
              'END',
            ]),
            'minutes': AssistantTools._integer(
              'EXTEND 分钟数，1–$maxPlannedDurationMinutes',
              maximum: maxPlannedDurationMinutes,
            ),
            'reason': AssistantTools._string('PAUSE 可选原因'),
            'report': AssistantTools._enum('END 用户报告', [
              'COMPLETED',
              'NOT_COMPLETED',
            ]),
            'completed': AssistantTools._boolean('report 完成结果'),
            'occurrenceDate': AssistantTools._string('实际发生 YYYY-MM-DD'),
            'actualStart': AssistantTools._string('实际开始 ISO8601 含时区'),
            'actualEnd': AssistantTools._string('实际结束 ISO8601 含时区'),
            'statement': AssistantTools._string('history 用户原话片段'),
            'basis': {
              'type': ['string', 'object', 'null'],
              'description': 'END/report/time 为用户原话；plan 为规划依据对象',
            },
            'intent': ?scheduleProps['intent'],
            'executionBasis': ?scheduleProps['executionBasis'],
            'items': ?scheduleProps['items'],
            'submitOptionalEvidence': AssistantTools._boolean('可选材料稍后提交'),
            'userReasonCategory': AssistantTools._string('未完成原因分类'),
            'userReasonText': AssistantTools._string('未完成原因说明'),
            'offset': AssistantTools._offsetSchema,
          },
          required: ['method'],
        ),
        (raw, context) async {
          final resolved = resolveToolCall('mission', raw);
          final input = resolved.input;
          switch (resolved.legacyName) {
            case 'getSchedule':
              return _scheduleQuery(input, context);
            case 'getMission':
              return _missionQuery(input, context);
            case 'getMissionContent':
              return _missionContent(input, context);
            case 'getMissionRecords':
              return _readResult(
                await _unifiedReader.records(
                  input['missionId'] as String,
                  input['section'] as String,
                  offset: input['offset'] as int? ?? 0,
                ),
              );
            case 'getMaterial':
              return _readResult(
                await _unifiedReader.evidenceContent(
                  input['evidenceId'] as String,
                  offset: input['offset'] as int? ?? 0,
                ),
              );
            case 'getOperation':
              final handler = missionExtras['getOperation'];
              if (handler == null) {
                throw const ToolRejected('unavailable', '当前入口不支持查询操作回执');
              }
              return await handler(input, context);
            case 'planMissions':
              return _applyPlan(input, context);
            case 'createMission':
              return _createMission(input, context);
            case 'retryMission':
              return _createMission(input, context, retry: true);
            case 'rescheduleMission':
              return _rescheduleMission(input, context);
            case 'updateMission':
              return _rescheduleMission(
                input,
                context,
                operation: 'updateMission',
              );
            case 'executeMission':
              return _executeMission(input, context);
            case 'cancelMission':
              return _cancelMission(input, context);
            case 'completeHistory':
              return _completeHistory(input, context);
            case 'manageMissions':
              final prepared = _resolveCall(context.callId);
              final proposal =
                  prepared.snapshot['maintenance']
                      as MissionMaintenanceProposal;
              try {
                return AssistantTools._success(
                  maintenanceOperationPage(
                    await _missions.applyMaintenance(
                      proposal,
                      operationId: context.idempotencyKey,
                    ),
                    0,
                  ),
                );
              } on MissionEditConflict catch (error) {
                throw ToolRejected('conflict', error.message);
              } on ArgumentError catch (error) {
                throw ToolRejected(
                  'invalid_input',
                  error.message?.toString() ?? '无效操作',
                );
              }
            case 'reportExecution':
            case 'correctExecutionTime':
            case 'startMakeup':
              final handler = missionExtras[resolved.legacyName];
              if (handler == null) {
                throw const ToolRejected('unavailable', '当前入口不支持该执行记录操作');
              }
              return await handler(input, context);
            default:
              throw ToolRejected(
                'invalid_input',
                '不支持的 mission 操作：${resolved.legacyName}',
              );
          }
        },
        readOnlyWhen: (input) => input['method'] == 'get',
      ),
    ];
    catalog.addAll(extraTools);
    return [
      for (final tool in catalog)
        AgentTool(
          definition: tool.definition,
          readOnly: tool.readOnly,
          readOnlyWhen: tool.readOnlyWhen,
          execute: (input, context) async {
            final ToolOutput output;
            try {
              output = await tool.execute(input, context);
            } on FormatException catch (error) {
              if (tool.definition.name != 'library') {
                rethrow;
              }
              throw ToolRejected('invalid_file', error.message);
            }
            return _resultFormatter.format(
              output,
              includeTimeContext:
                  tool.definition.name == 'mission' &&
                  input['method'] == 'get' &&
                  input['scope'] == 'schedule',
            );
          },
        ),
    ];
  }
}

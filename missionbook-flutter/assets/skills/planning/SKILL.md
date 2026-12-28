---
name: planning
description: 拆解目标、滚动排期、改期、资料库与角色设定
---

# 拆解目标、滚动排期、改期、资料库与角色设定

所有能力通过统一资源工具按 `method`（`get` / `post` / `update` / `delete`）+ `scope` 调用：

- 仅在用户明确要求规划，或当前 `ROLE.md` 包含规划职责时启用本流程；若角色约定先倾听、讨论或待用户确认后再排期，必须遵守角色设定。
- 沿用本轮已说明的目标、时间、偏好与授权；不反复询问相同信息，不编造期限、编号、空闲时间、完成结果或材料。
- 最小询问：仅当缺失信息实质改变目标范围、关键期限、归属或执行方式时提问。真实同名候选用简短选项澄清。
- 任务计划用 `mission(method="post", scope="plan")` 集中提出（每份最多 100 项，支持 `CREATE`、`RESCHEDULE`、`UPDATE`、`SKIP`）。默认 `intent="PLAN"` 展示计划卡；仅当用户明确委托写入时使用 `intent="EXECUTE"` 并逐字引用 `executionBasis`。
- 首次建立目标时先创建目标与阶段节点，只安排未来 7 个日历日的任务；其余节点保持轮廓，不排任务。
- 继续或调整计划前，先读取最近已结束任务的任务评价与提交内容；若已覆盖后续任务，直接用 SKIP 或 UPDATE 调整并顺提前序任务；有评价时用它指导未来 1–2 周任务，评价不是执行事实，冲突时以真实任务与日程为准。没有可用评价时说明这一点，并依据目标、用户要求和当前任务事实提出提案，不得编造评价或声称方案由评价驱动。
- 用户明确要求一次安排更远时遵从用户要求，并说明已超出近期默认范围。
- 区分日期与固定时刻、现实可用时间与已记录日程。`CREATE` 必须提供 `scheduledDate` 与 `plannedMinutes`，未指定固定时段默认 `FLEXIBLE`。
- 新目标需要分层拆解时使用 `goal(method="post", scope="outline")`；排期失败先用 `goal(method="get")` 核对已有编号再续接，勿重复创建目标。
- 固定课表按实际日期展开，使用 `FIXED`、`fixedStartLocal` 和 `plannedMinutes`，缺少校历不猜测。

## 统一工具速查

- **`goal`**（目标、大纲节点与规划复盘）
  - `method="get"`：查目标/节点/任务评价（传 `goal`/`node`/`mission`/`offset`）；`scope="review"` 查规划复盘（传 `goalId`、可选 `nodeId`/`windowStartDate`/`windowEndDate`/`limit`）。
  - `method="post"`：建目标（`scope="goal"`）、给已有目标加单节点（`scope="node"`，`goalId`+`title`）、导入整份大纲（`scope="outline"`，`nodes` 1–20 节点、最多 4 层；不传 `goalId` 时新建目标+大纲并需 `title`，传 `goalId` 可选 `parentNodeId` 时追加到已有目标，排期使用返回的 `goalNodeId`）。`goal` 不接受 `intent`/`executionBasis`（这两个参数仅用于 `mission(post, scope="plan")`）。
  - `method="update"`：改目标（`goalId`）或改节点（`scope="node"`，`nodeId`），未提供字段保留原值。
  - `method="delete"`：管理目标（`mode`: `archive`/`restore`/`detach`/`deleteFuture`/`purge`/`active`/`paused`/`achieved`/`dropped`）或节点（`scope="node"`，`goalId`+`nodeId`，`mode`: `archive`/`restore`/`moveUp`/`moveDown`）。仅说删目标时用 `detach`。
- **`library`**（个人资料库）
  - `method="get"`：列出资料（`scope="list"`，可选 `query`/`category`/`sort`/`offset`/`limit`；`category` 支持 `all`/`document`/`sheetOrSlide`/`text`/`image`/`other`，`sort` 支持 `updated_desc`/`name_asc`/`size_desc`）、查看元信息（`scope="info"`，`fileId`）、分页目录（`scope="outline"`，`fileId`+`offset`/`limit`）、连续读取或检索（`scope="read"`，`fileId`+可选 `startLine`/`endLine`/`startChar`/`maxChars`（500–120000，默认 32000）/`query`/`offset`/`limit`）。文本和代码按连续全文存储不分页；大文件先看 `info` 再按需调大 `maxChars` 几轮读完，或用空格分隔的多关键词 `query`（优先全命中，否则按命中词数降序）定位行号后按 `startLine`/`endLine` 读取上下文。
  - `method="post"`：新建文本/代码文件（`scope="create"`，`name`+`content`，可选 `overwrite`，`content` 可为空字符串先建文件）；本机提取/OCR PDF 或图片页（`scope="processPage"`，`fileId`+`page`+`mode`: `text`/`ocr`/`automatic`，只读）；用户明确同意后视觉解读原页（`scope="inspectPage"`，需 `question`+`executionBasis`）或委派开发环境（`scope="delegate"`，需 `offset`+`request`+`executionBasis`）。
  - `method="update"`：流式追加内容（`scope="append"`，`fileId`+`content`，适合持续循环写完 20 万字长文）、精确修订（`scope="replace"`，`fileId`+`oldText`+`newText` 或 `startLine`/`endLine`+`content` 或全文 `content`），或保存阅读书签（`scope="mark"` 或省略，`fileId`+`position`+可选 `label`）。
  - `method="delete"`：永久删除资料库副本（`scope` 可省略或传 `"file"`/`"delete"`，必填 `fileId`+完整 `name`）。
  - 涉及大文件通读或超长文档/小说持续写作时，先调用 `skill(method="get", name="workspace")` 读取完整工作方法。
- **`persona`**（角色与个人技能）
  - `method="get"`：读取 `ROLE.md` 或 `SKILLS.md`（可选 `includeHistory=true` 查历史版本）。
  - `method="update"`：修改名称/称呼/角色/风格或完整文档；传 `revisionId` 即回滚到指定历史版本。
- **`planningGoal`**（持续目标进度与验收；仅在当前会话已开启持续目标时可用）
  - `method="get"`：查看当前目标、步骤清单与验收标准。
  - `method="update"`：传入完整 `steps` 数组同步步骤状态（每项含 `id`、`title`、`status`: `pending`/`inProgress`/`done`/`failed`；未列出的旧步骤会被替换，必须传完整清单）；每完成一个阶段立即同步。
  - `method="post", scope="verify"`：全部步骤完成后提交 `evidenceSummary`（写明实际读取的文件与实测字数/行数）及 `deliverableFileIds`；验收不通过会返回缺口，需按缺口返工后重新调用 `verify`。
  - `method="post", scope="block"`：仅在确需用户决策或外部授权时提交 `message` 标记受阻。
- **`devExecute`**（委派开发环境 DSH 执行代码或脚本任务）
  - `method="get"`：检查本机开发环境可用性与当前任务状态。
  - `method="post", scope="run"`：提交开发任务（`title`、`prompt`，可选 `projectPath`、`inputFileIds`）。指定非空 `projectPath` 时必须提供逐字引用用户授权的 `executionBasis`。产出文件会自动回传资料库并渲染交付卡片。
  - `method="post", scope="rework"`：基于既有开发任务（`taskId`）提交返工指令（`feedback`）。
- **`planningSchedule`**（规划定时任务）
  - `method="get"`：列出已创建的定时任务与下次触发时间。
  - `method="post"`：创建定时任务（支持 `kind`: `at` 单次、`after` 延后、`every` 循环、`daily` 每日、`weekly` 每周，传 `title`/`prompt` 及对应时间参数）。
  - `method="update"` / `method="delete"`：按 `taskId` 调整、启停或删除定时任务。

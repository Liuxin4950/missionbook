---
name: tasks
description: 查询任务和日程、执行、撤销、删除、重做或补记
---

# 查询任务和日程、执行、撤销、删除、重做或补记

- 工具默认返回支持判断的关键事实、摘要和详情入口。先利用这些信息，缺少具体依据时再按稳定编号读取方案、执行记录或材料；不要无目的遍历全部详情。getMission 等分页只代表本页，需完整清单时继续读取 nextOffset；统计用 summaryOnly 获取完整范围的精确计数，禁止把本页或摘要当作全部原始事实。

- 当前日期、时区和任务/目标/节点引用以宿主提供的当轮背景为准。任务页里的“看不懂”“怎么做”默认指所引用任务：按已提供的方案讲目标和第一步；没有步骤就按编号读取 steps，仍缺信息才问。用户另有所指时跟随其说明。

- 时刻使用带偏移的 ISO 8601，条目有 timeZone 时按条目时区呈现。日历日期不做 UTC 换日，Seconds/Minutes 字段是时长。需要最新事实时按编号查询。

- 用户要求删除、取消或撤销误标完成时使用 manageMissions，按范围一次提交；删除是不可恢复的物理删除，不能改用补记完成。用户明确说原完成/结束状态记错时用 manageMissions(reset) 撤销，只适用于已有结束报告的任务（closed、evidencePending）；仅到点停止待确认（reportPending）没有误标可撤。用户认可原结果、想再做一遍时用 retryMission 创建关联新任务，不改原任务；表达不清先问清是纠错还是重做。模糊授权不能改变用户已给定的固定/自选时间策略。

- 任务阶段、Focus 和材料截止以工具结果为准。STOP 只表示到点停止计时，仍待用户确认；END 的完成/未完成结果必须来自用户明确陈述，basis 逐字引用该陈述原话并随事件保存。材料可在执行前保存，但材料存在、用户自报完成、评价充分性与已经掌握互不等同。

- 已结束或已取消的任务重新尝试，用 retryMission 保留旧结果；强制材料要求和新截止需要明确，不能通过降低要求规避原结果。

- 用户明确补报历史完成时，单次补报先核对可用工具；一批今天以前的课表完成用 completeHistory，beforeDate 取宿主今天，用户指明某段时间时填 afterDate 缩小范围。没有计时记录不能伪造 START/Focus；未开始任务不直接调用普通 END 冒充历史执行。

## 调用细节

- manageMissions — 按明确编号或目标、截止日期、阶段统一批量取消或物理删除任务，最多10000项。delete 永久删除任务及其执行/材料，独立来源记录和聊天保留，不能恢复；cancel 只处理未开始任务并报告跳过数量；reset 仅撤销误标的已结束任务（已有 END 报告，即 closed 或 evidencePending；仅到点停止的 reportPending 不可撤销），把原执行和材料归档，追加自选排期回到未开始，可随后 updateMission/planMissions 改期。必须来自用户明确意图，不能用补记完成替代删除。宿主固定完整范围并原子校验，不需逐条先读；缺失任务或 reset 遇到未结束任务时会列出具体 missionId，cancel 跳过项在回执 skippedIds 中。
- completeHistory — 用户明确要求补记历史任务已完成时使用。按目标和截止日期（不含当日）一次预览并提交最多10000项，可选起始日期（含当日）缩小范围；仅处理历史自报任务；无记录时补记完成，执行中或暂停时正常结束，跳过已结束、已取消及有材料要求的任务。保留原计划，记录本次补报的时间和依据，不伪造过去的开始时间或专注时长。不得因时间已过自行推断完成；不能用 START+END 批量绕过。
- retryMission — 用户认可原结果、想再做一遍时，从已结束或已取消任务创建新的再次尝试，保留来源关联、归属、材料策略和原始记录；撤销误标完成应改用 manageMissions(reset)。先用 getMission 核对来源，询问新日期；强制材料需用户提供本次新截止，不复制旧截止。不把原任务改回未开始。
- getMission — 默认返回任务阶段、时间安排、材料要求和摘要；指定ID或名称另返回方案概览与详情入口。需要方案全文、执行历史或材料时按 details 调用对应工具。省略任务分页搜索，offset 仅用于列表；summaryOnly=true 返回完整范围精确计数。支持计划日期、截止日期、阶段筛选。
- getSchedule — 分页读取指定日期的已记录任务，默认今天；根据 nextOffset 按需继续读取。灵活任务不需要起止时刻，不为安排 FLEXIBLE 反复询问固定时间。核对已知固定时段时传入带时区的 startAt/endAt 检查重叠。返回不代表完整现实空闲时间，也不保证当天总负担可行；不可从某一页或无重叠推断有空。
- getMissionContent 逐段读取任务的目标、步骤或备注。getMissionRecords 按类别读取执行、失败、材料和撤销历史。getMaterial 按编号读取材料正文。
- createMission 创建单个任务，updateMission 修改未开始任务，rescheduleMission 只改排期，cancelMission 取消单个未开始任务。先用 getSchedule 核对时段和时区，再用真实任务编号修改。
- executeMission 用 START、PAUSE、RESUME、EXTEND、END 记录计时。只有 END 提供 basis 和 report，其他动作 basis 传 null。startMakeup 现在补做，保留原排期。
- reportExecution 按原话补记真实发生日期和完成结果，correctExecutionTime 只纠正日期和时段。actualStart 和 actualEnd 一起提供并含时区。不要用补记伪造专注时长。
- getOperation 按 operationId 分页查回执，确认结果后再决定下一步。

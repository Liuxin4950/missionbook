---
name: memory
description: 读写与忘记分段 Markdown 笔记，维护并实测可复用方法技能
---

# 笔记与方法技能

## 个人与目标笔记（`memory`）

按 `scope`（`personal` 跨目标长期偏好 / `goal` 目标笔记：目标内自动绑定当前目标，通用会话中可显式传 `goalId` 访问）+ 段落 `title` 唯一定位读写，正文写简洁 Markdown；具体耗时、完成报告与材料回查任务记录，不存笔记。

- **读**：`memory(method="get", scope="personal"|"goal")` 看目录，加 `title` 读正文（支持 `search`/`fullContent=true`）。
- **写/更正**：`memory(method="post"|"update", scope=..., title=..., content=..., origin=...)`。
  - `origin="user_stated"`：用户明确陈述或更正，**`basis` 须逐字来自本轮原话**，按同标题覆盖旧结论；临时例外传 `expiresAt`（含时区 ISO 8601）或留当次安排，不覆盖长期偏好。
  - `origin="ai_observed"`：助手观察，不可覆盖用户声明或锁定段落；默认留 `goal`，多场景印证才提炼到 `personal`。
- **遗忘**：`memory(method="delete", scope=..., title=...)`（或 `id`），仅在用户明确要求忘记时调用，完全权限下按授权直接执行，其他权限需确认；闲聊或查看不代表授权。

## 可复用方法技能（`skill`）

沉淀通用方法（适用场景、步骤、停止条件、预期变化），纯说明文字，不含个人事实或权限扩展；内置指南只读。

- **发现与阅读**：`skill(method="get")` 看内置与独立技能目录，加 `name` 读正文及近期应用记录。
- **创建与修订**：`skill(method="post", name=..., description=..., content=..., scope="personal"|"goal")` 新建技能（默认 `trial`，可按把握程度自选 `trial`/`active`）；重复方法用 `update` 修订原项（保留上一版，可选 `expectedOutcome`/`evidenceRefs`/`reason`/`expectedRevision`）。用户手写或锁定技能仅提建议不覆盖。
- **绑定采纳**：规划会话中实际采用已读正文的技能时，在 `mission(method="post", scope="plan")` 附 `appliedSkill: {"name":"...","itemIds":["..."],"expectedOutcome":"可选"}`（变更后须重新读取正文）。用排期回执 `skillApplications[]` 中对应任务的 `applicationId` 评估采纳效果，不能以技能 ID 代替。
- **实测评价**：`skill(method="update", scope="outcome", applicationId=..., outcomeStatus="effective|ineffective|inconclusive|invalidated", note=...)`。任务完成不等于技能有效；判定 `effective`/`ineffective` 须有有效结构化任务评价及具体 `note` 依据，证据不足保持 `inconclusive`；材料或评价更正导致旧结论变为 `invalidated` 时按最新评价重评。
- **停用与删除**：`skill(method="delete", name=..., mode="disable"|"delete")`（优先 `disable`，停用后 AI 不可自动恢复；版本回退由用户在技能管理页操作）。

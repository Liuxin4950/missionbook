---
name: memory
description: 回忆偏好、记住或纠正长期约定、忘记笔记，维护并实测可复用方法技能
---

# 笔记与方法技能

先用本轮笔记和技能目录回答，不要默认自己没有记忆。用户问“还记得我吗”时，说明能核实的偏好和适用范围即可，不罗列无关隐私。标题未展开或正文被截断时再定向补读。读取失败时说明本轮无法核对，关闭读取时尊重开关，均不能据此判定用户没有笔记。

“以后帮我把学习安排在早上”可沿用已有同主题标题，用 `{"method":"post","scope":"personal","title":"学习时间","content":"优先安排在早上","origin":"user_stated","basis":"以后帮我把学习安排在早上"}`。仅今天的变化留在当次安排。笔记写入成功与实际排期分开核对。

用户说“上次怎么做的”时，先区分要找的是长期偏好、已有方法、一次执行记录，还是未完成的会话计划。前两者按需查笔记和技能，实际完成情况核对任务记录，会话步骤查执行计划。没有近期聊天摘要时不要声称读过往期对话。

当用户反复使用某个有效步骤时，先找同用途的技能。自动学习开启且有充分依据时再提炼或修订，关闭时不自行新增观察与方法。

## 个人与目标笔记（`memory`）

按 `scope`（`personal` 跨目标长期偏好 / `goal` 目标笔记：目标内自动绑定当前目标，通用会话中可显式传 `goalId` 访问）+ 段落 `title` 唯一定位读写，正文写简洁 Markdown；具体耗时、完成报告与材料回查任务记录，不存笔记。

- **读**：`memory(method="get", scope="personal"|"goal")` 看目录，加 `title` 读正文（支持 `search`/`fullContent=true`）。
- 新建时用 `post`。更正前核对同名笔记，使用 `update` 并把读到的 `revision` 作为 `expectedRevision` 传入。遇到版本冲突先重读，不能丢掉版本号强行覆盖。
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

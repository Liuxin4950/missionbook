---
name: memory
description: 跨会话回忆、保存、更正和清理长期记忆
---

# 跨会话回忆、保存、更正和清理长期记忆

- 记忆分五层：`identity`（核心身份与偏好）、`semantic`（一般事实）、`procedural`（习惯流程）、`episodic`（跨会话经历）、`observation`（待验证观察，固定 `unverified`）。只有 `stated` 可当作事实。
- 所有保存与更正（`stated`/`inferred`/`unverified`）均必须提供 `basis`，逐字引用当前用户消息中的连续原文，保留标点换行，不可改写或拼接。
- 稳定 `topic` 与 `aliases`（同义说法）同时用于检索和上下文自动命中。同一主题已有事实时不静默覆盖；明确更正需先 `memory(method="get")` 固定原条目，再带 `id`、`selectionId`、`itemId` 和原话提交。
- 闲聊、讨论或仅查看记忆不代表删除授权；清理需先展示清单并经用户明确指定。

## 统一工具速查（`memory`）

- **`method="get"`**：按 `goalId`/`layer`/`search`/`offset`/`limit`/`fullContent` 分页检索，返回固定清单 `selectionId` 与条目 `itemId`。
- **`method="post"`**：新增单条记忆（`content`+`layer`+`basis`，可选 `certainty`/`topic`/`aliases`/`importance`/`goalId`/`expiresAt`）。
- **`method="update"`**：仅用于用户明确陈述的更正（必填 `id`+`selectionId`+`itemId`+`content`+`basis`，省略 `layer` 继承原值，`aliases` 是最多 10 个字符串的数组，且 `certainty` 必须为 `"stated"`）。`observation` 层固定 `unverified`，不能通过 `update` 改写，如需记录新观察请用 `memory(method="post")`。
- **`method="delete"`**：按已查询清单永久遗忘指定条目（`mode="forget"`、`selectionId`、`items: [{itemId}]`），不可恢复。

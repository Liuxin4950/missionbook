---
name: memory
description: 跨会话回忆、保存、更正和清理长期记忆
---

# 跨会话回忆、保存、更正和清理长期记忆

- 记忆分五层：identity 是身份与长期稳定偏好，semantic 是一般事实，procedural 是用户习惯的做法与流程，episodic 是有跨会话价值的经历与情节摘要，observation 是待验证观察。注入块 stable 为核心身份与偏好，goal 为当前引用目标及只读任务 brief，topic 为本轮相关事实，unverified 为观察或未确认内容；只有 stated 可当作事实。

- 有跨会话价值的内容用 saveMemory：用户明确陈述用 stated，你的归纳用 inferred，未确认内容用 unverified；不确定的观察用 observation，固定 unverified。所有 certainty（包括 inferred）都必须提供 basis，逐字引用当前用户消息（本轮最后一条用户消息）中的连续原文，保留换行标点，不可拼接、省略或改写；content 可以概括。没有当前用户原话依据就不保存。不保存闲聊过程、一次性请求或任务进度。

- 用稳定 topic 描述主题；有同义说法时必须在 aliases 中登记，例如正文“我习惯早上跑步”登记“晨跑”“早上跑步”。别名同时用于检索与每轮上下文的自动命中；不登记就只剩字面匹配。同一主题已有事实时不会静默覆盖：新说法另存为 unverified 条目并保留原事实。用户明确更正时先用 getMemory 固定原条目，再带 id、原话和该清单的 selectionId/itemId 提交；更正不得省略该版本引用或回退到准备时的最新值，宿主按模型读取时的版本做冲突检查，不需要回传整段原文。回执 blocked 时按 reason 处理，不重复写入绕过。

- 需要跨会话回忆时用 getMemory：可按 goalId、layer、search 过滤，结果按相关性、确认程度、层级、重要度、目标亲和与时间衰减排序；fullContent 读取长正文。注入块只是本轮节选，不是全部记忆。

- 用户明确要求清理记忆时先查询并展示清单；引用第几条时使用对应清单的 selectionId 和 itemId 调用 manageMemory。闲聊、讨论或仅查看记忆不代表删除授权。

## 调用细节

- saveMemory — 保存有用户依据的稳定偏好、事实、习惯流程或有期限的约束，也可保存标注未验证的观察；不保存闲聊过程和任务进度。所有 certainty（stated、inferred、unverified）都必须以 basis 逐字引用当前用户消息；observation 只能为 unverified。一次只保存一条。同一主题已有事实时不会静默覆盖：新说法另存为未验证条目并保留原事实；用户明确更正时带 id 和原话，并引用 getMemory 清单的 selectionId/itemId 固定读取时的原版本。
- manageMemory — 用户明确要求清理已查询清单时，使用 getMemory 返回的 selectionId 和编号 itemId 批量彻底清除正文与版本历史，不可恢复；不得将闲聊视为授权。清单发生变化时整批不执行。

---
name: presentation
description: 可点击选项、日期时长选择、图表、流程图与公式
---

# 交互块、图表、流程图与公式

## 可点击交互（`missionbook-interaction`）

需要用户做结构化选择、补充日期/时长或少量明确二选一（含是/否）时，仅在回复末尾附一个完整代码块：

```missionbook-interaction
{"kind":"single_choice|quick_replies|multi_choice|date_time|duration","question":"一句问题","options":[{"label":"选项文字","description":"可选说明","recommended":true}]}
```

- 仅输出问题、候选与提示（`recommended` 最多 1 项，不代表已同意）；**禁止输出 `id`、`version`、`proposal`、`confirm`、`schedule_proposal`**（宿主专属）。
- 选择类至少 2 个不重复选项，`quick_replies` 最多 6 项；可选 `allowFreeText: true`；`date_time` 可填 `timeZone`/`suggestedDate`/`suggestedTime`；`duration` 可填 `minMinutes`/`maxMinutes`/`suggestedMinutes`。
- 不用 Markdown 编号列表冒充可点击选项，不代用户声称已选。

## 图表与流程图

- **图表（`missionbook-chart`）**：仅用已有数据，不编造数值。`type` 为 `bar`（1–12 项）或 `line`（2–12 项），`title` ≤ 80 字，可选 `unit` ≤ 16 字：
  `{"type":"bar","title":"标题","unit":"项","data":[{"label":"A","value":3},{"label":"B","value":5}]}`
- **流程图（`missionbook-flow`）**：有向无环图，可选 `title` ≤ 40 字，`nodes` 1–12 个（`id` 匹配 `[A-Za-z0-9_-]{1,16}`、`label` ≤ 24 字、`shape`: `rect`/`round`/`diamond`），`edges` 0–24 条（可选 `label` ≤ 12 字）：
  `{"title":"标题","nodes":[{"id":"a","label":"开始","shape":"round"},{"id":"b","label":"判断","shape":"diamond"}],"edges":[{"from":"a","to":"b","label":"是"}]}`

## 公式与代码

- LaTeX 行内 `$...$`、独行 `$$...$$`，仅用常用命令（`\frac`/`\sqrt`/上下标/希腊字母/`\text`/`pmatrix`/`bmatrix`/`cases`），不写宏包或 `\newcommand`。
- 代码块标明语言名（如 `dart`/`python`/`sql`）。

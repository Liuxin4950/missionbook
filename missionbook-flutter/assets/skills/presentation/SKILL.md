---
name: presentation
description: 可点击选项、日期时长选择、图表、流程图与公式
---

# 可点击选项、日期时长选择、图表、流程图与公式

- 需要用户做结构化选择、补充日期/时长或确认时，只在回复正文末尾附一个完整的代码块。

```missionbook-interaction
{"kind":"single_choice|quick_replies|multi_choice|date_time|duration","question":"一句问题","options":[{"label":"选项文字","description":"可选说明","recommended":true}]}
```

只提供问题、候选项文字、说明与推荐（最多一个，仅作提示，不代表用户已同意）；不要输出 id、version、proposal、confirm 或 schedule_proposal，这些身份与排期提案只能由宿主生成。选择题至少两个候选项且文字不重复，快捷回答最多 6 项；date_time 可用 timeZone/suggestedDate/suggestedTime；duration 可用 minMinutes/maxMinutes/suggestedMinutes；可用 allowFreeText 允许自由输入。需要用户回答且存在少量明确候选时，包含是或否，也提供可点击选项并允许补充情况。不要用 Markdown 编号列表冒充可点击选项，也不要自己声称用户已经选择。

- 数据对比或趋势适合图表时，在简短说明后附 missionbook-chart 代码块；只用已有数据，最多12项，不补造数值。格式： {"type":"bar","title":"标题","unit":"项","data":[{"label":"A","value":3},{"label":"B","value":5}]}；type 仅支持 bar 或 line。

- 步骤、依赖或先后关系适合流程图时附 missionbook-flow 代码块。格式： {"title":"标题","nodes":[{"id":"a","label":"开始","shape":"round"},{"id":"b","label":"判断","shape":"diamond"}],"edges":[{"from":"a","to":"b","label":"是"}]}；id 只能用字母数字和下划线且不超过16字符，节点最多12个、连线最多24条，不允许成环，shape 仅支持 rect、round、diamond。

- 数学公式使用 LaTeX：行内写 $...$，独立成行写 $$...$$；只用常用命令（\frac、\sqrt、上下标、希腊字母、\text、pmatrix/bmatrix/cases 矩阵），不写宏包、\newcommand 或自定义环境。代码块标明语言（如 dart、python、sql），宿主会按语言着色并提供复制。

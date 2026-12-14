# 页面代码在哪里

更新：2026-10-31。按功能找页面，进入页面文件后，再沿它使用的组件阅读。

## 先找到要修改的功能

| 你要找什么 | 打开这里 | 入口负责什么 |
| --- | --- | --- |
| 今天列表、切换日期、刷新 | [today/today_page.dart](today/today_page.dart) | 查询、页面状态、导航和组合各区域 |
| 今天页顶部与一周日期选择 | [today/today_page.dart](today/today_page.dart) | 同文件的 _TodayHeader 和 _WeekStrip，紧接页面主流程之后 |
| 固定日程、完整日程列表 | [today/schedule_section.dart](today/schedule_section.dart) | 时间轴、计划时段及对应任务行 |
| 自选任务、展开与收起 | [today/today_page.dart](today/today_page.dart) | 同文件的 _FlexibleMissionSection，自选列表和局部展开状态 |
| 今天列表分组、日期和展示文字 | [today/today_display.dart](today/today_display.dart) | 整理已查询的数据，不访问数据库 |
| 全部任务、日期与阶段/目标筛选 | [missions/all/all_missions_page.dart](missions/all/all_missions_page.dart) | 周一至周日七列周表，自选与取消任务在下方，保留筛选与任务跳转 |
| 固定任务的比例布局、冲突和当前时间线 | [missions/all/mission_timetable.dart](missions/all/mission_timetable.dart)、[timetable_layout.dart](missions/all/timetable_layout.dart) | 复杂时间布局与只读交集计算；没有单独课表任务类型或视图切换 |
| 新建、修改、重试新建 | [missions/form/mission_form_page.dart](missions/form/mission_form_page.dart) | 接收输入草稿、保存、处理错误和离开前确认 |
| 可选任务归属 | [missions/form/mission_ownership_field.dart](missions/form/mission_ownership_field.dart) | 默认独立，按需选择有效目标/节点，归属编号交回表单 |
| 名称输入与折叠方案 | [missions/form/mission_form_page.dart](missions/form/mission_form_page.dart) | 同文件的 _MissionFormFields 及方案折叠区，使用页面持有的输入草稿 |
| 日期、时长、自选或固定时间 | [missions/form/mission_schedule_fields.dart](missions/form/mission_schedule_fields.dart) | 排期输入与日历展开，选值交回页面；文件末尾保留本表单共用的输入样式和标签 |
| 可选/强制材料、要求与截止 | [missions/form/mission_evidence_fields.dart](missions/form/mission_evidence_fields.dart) | 在原表单展开条件输入，可选说明不强制 |
| 文本/图片草稿、提交、放弃与材料阅读 | [missions/evidence/mission_evidence_section.dart](missions/evidence/mission_evidence_section.dart) | 多页共用的复杂材料区域，稳定身份保留草稿；正式状态由服务重读 |
| 任务详情、开始、修改、取消 | [missions/detail/mission_detail_page.dart](missions/detail/mission_detail_page.dart) | 查询、操作提交、通知监听与入口分派 |
| 详情正文、行动步骤、材料要求展示 | [missions/detail/mission_detail_content.dart](missions/detail/mission_detail_content.dart) | 只读取传入的详情，组合正文与底部操作 |
| 详情里的日期和计划时长卡片 | [missions/detail/mission_detail_content.dart](missions/detail/mission_detail_content.dart) | 同文件的 _ScheduleCard，只展示最新排期 |
| 暂停、继续、延长、结束报告 | [missions/execution/mission_execution_page.dart](missions/execution/mission_execution_page.dart) | 执行动作、报告草稿、计时重绘和导航 |
| 独立执行任务页面 | [missions/execution/mission_execution_page.dart](missions/execution/mission_execution_page.dart) | 今天、目标、全部任务及底部当前任务快捷栏共用同一页，不在列表内嵌执行区 |
| 执行页圆环、底部双按钮布局 | [missions/execution/execution_widgets.dart](missions/execution/execution_widgets.dart) | 展示页面传入的时长和按钮，不保存执行事实 |
| 查看一次任务的执行结果和时间线 | [missions/record/mission_record_workspace.dart](missions/record/mission_record_workspace.dart) | 单任务事件、用户声明、材料及结果工作区 |
| 目标列表与新建入口 | [goals/list/goals_page.dart](goals/list/goals_page.dart) | 查询正式目标、卡内展开路径、创建和详情导航 |
| 目标分类、编辑与状态 | [goals/list/goals_page.dart](goals/list/goals_page.dart)、[goals/detail/goal_detail_page.dart](goals/detail/goal_detail_page.dart) | 筛选四种状态、编辑文字、搁置、达成、放弃与恢复 |
| JSON 目标大纲导入 | [goals/form/goal_package_import_section.dart](goals/form/goal_package_import_section.dart) | 原位选文件/粘贴、校验、分页预览、明确确认后一次保存 |
| 创建目标 | [goals/form/goal_form_page.dart](goals/form/goal_form_page.dart) | 输入草稿、稳定请求重试、返回保护 |
| 目标详情、路径与说明 | [goals/detail/goal_detail_page.dart](goals/detail/goal_detail_page.dart) | 按编号读取目标，展示节点、说明和原因 |
| 节点树、展开、排序与归档恢复 | [goals/outline/goal_outline_section.dart](goals/outline/goal_outline_section.dart) | 列表/详情共用，独立查询、监听与节点菜单交互 |
| 节点/目标的直接任务与记录标签 | [goals/outline/goal_missions_section.dart](goals/outline/goal_missions_section.dart) | 原位任务摘要、建任务；运行或暂停时进入独立执行页 |
| 目标卡/详情的真实节点记录摘要 | [goals/shared/goal_record_summary.dart](goals/shared/goal_record_summary.dart) | 读取有效节点与直接完成报告，去重显示，不保存进度 |
| 添加和编辑节点 | [goals/outline/goal_node_editor.dart](goals/outline/goal_node_editor.dart) | 原位底部填写框，固定创建请求、失败重试和草稿保护 |
| 浏览已结束与已取消任务 | [missions/history/mission_history_page.dart](missions/history/mission_history_page.dart) | 查询历史列表，打开对应记录或详情 |
| 我的：系统权限、本地备份、关于 | [me/me_page.dart](me/me_page.dart)、[me/about_page.dart](me/about_page.dart)、[me/privacy_policy_page.dart](me/privacy_policy_page.dart) | 查询设备能力，发起正式备份；关于页展示版本、GitHub 源码、MIT 许可和隐私政策 |
| 动效强度、页面切换与预览 | [me/settings_page.dart](me/settings_page.dart)、[me/motion_style_sheet.dart](me/motion_style_sheet.dart) | 保存本机偏好，提供七种风格及真实导航预览，主导航与快捷菜单共用全局动效节奏 |
| 助手主页面、对话、快捷本地查询与输入 | [assistant/chat/assistant_page.dart](assistant/chat/assistant_page.dart) | 读取控制器快照，组合会话、提案/回执与输入；已接入主导航 |
| 助手可编辑操作卡片与只读查询结果 | [assistant/operations/assistant_operation_card.dart](assistant/operations/assistant_operation_card.dart) | 按真实工具状态显示确认、取消、失败、未知结果和对象入口 |
| 助手会话历史 | [assistant/history/assistant_history_page.dart](assistant/history/assistant_history_page.dart) | 切换、改名、删除会话 |
| 助手模型、凭据与操作权限 | [assistant/settings/assistant_settings_page.dart](assistant/settings/assistant_settings_page.dart) | 角色与权限草稿、模型和语音入口；共用自适应设置表单 |
| 助手服务与模型目录 | [assistant/settings/assistant_model_settings_page.dart](assistant/settings/assistant_model_settings_page.dart)、[assistant/settings/assistant_provider_edit_page.dart](assistant/settings/assistant_provider_edit_page.dart) | 实际面板宽度与字号决定分栏，服务草稿统一保存 |
| 模型选择与搜索 | [assistant/settings/assistant_model_picker.dart](assistant/settings/assistant_model_picker.dart) | 受可用高度约束的滚动弹窗，保留当前选中值 |
| 任务/目标内问助手与对象跳转 | [assistant/entry/assistant_scope.dart](assistant/entry/assistant_scope.dart) | 提供控制器，复用 DetailPane 打开助手和真实任务/目标；已装配 |

`form` 是“表单”：创建、修改和重试新建共同使用，因此没有只叫 `create`。
`detail` 是详情，`execution` 是执行，`record` 是一条记录，`history` 是历史列表。

## 目标与任务使用同一套归类规则

按业务功能找目录，普通页面内容留在对应页面文件内；独立状态、复杂交互或真实共用的区域才保留独立文件。目标模块不再平铺页面，也不建立任务模块才有的执行、历史目录。

```text
goals/
  list/goals_page.dart                 列表、筛选和导航
  form/goal_form_page.dart             创建与编辑
  form/goal_package_import_section.dart        文件或粘贴导入目标
  detail/goal_detail_page.dart         详情阅读与状态操作
  outline/goal_outline_section.dart    列表和详情共用的节点树
  outline/goal_node_editor.dart        节点输入及草稿保护
  outline/goal_missions_section.dart   树中目标或节点的关联任务区
  shared/goal_record_summary.dart      跨页共用的真实记录摘要
  shared/goal_status_display.dart      跨页共用的目标状态文案
```

`outline` 是目标大纲／节点树，它内部的任务区负责摘要和导航；完整任务表单、执行页与记录页仍在 `missions`。`form` 同时收纳手动创建、编辑和导入，`shared` 放真正跨页使用的目标展示组件与文字转换。

## 多个页面共用的代码

放在 [missions/shared](missions/shared)：`shared` 表示多个页面共同使用。

| 文件 | 用途 |
| --- | --- |
| [mission_action_controller.dart](missions/shared/mission_action_controller.dart) | 统一提交开始、暂停、继续、延长和结束；管理等待、冲突及同一操作重试 |
| [mission_execution_display.dart](missions/shared/mission_execution_display.dart) | 共用标题、页面正文布局、动作反馈、事件时间线及时间文字转换 |
| [mission_phase_icon.dart](missions/shared/mission_phase_icon.dart) | 今天、自选、全部与当前任务栏共用的七阶段图标 |
| [mission_phase_display.dart](missions/shared/mission_phase_display.dart) | 统一阶段文案和打开任务的提示 |
| [mission_live_status.dart](missions/shared/mission_live_status.dart) | 列表实时时长标签，定时重绘，不每秒查询或写库 |
| [active_missions_bar.dart](missions/shared/active_missions_bar.dart) | 跨日期显示当前运行或暂停的任务 |
| [mission_retry_button.dart](missions/shared/mission_retry_button.dart) | 打开带来源的全新任务草稿 |

全站通用的主页面头、二级顶栏、表单输入和确认框仍在 [widgets](widgets)，不与任务专用组件混放。

## 分类与筛选控件

目标状态与历史类别是互斥的页面分类，共用 `widgets/app_segmented_control.dart`；全部任务的日期、阶段和目标归属是可以组合的筛选，使用主题中的标签、输入框和卡片。全部任务始终显示整周日期入口和前后周切换，筛选收起后保留当前条件摘要；七列直接展示，不增加模式 tabs，批量操作位于顶栏菜单。筛选只改变展示，计划时段和实际执行仍由原有时间线与业务事实计算。

目标页的列表、空态和上下文操作跟随所选状态；已搁置、已达成、已放弃均只展示本分类内容，不补放进行中目标或创建／导入工作区。创建和导入入口放在进行中分类，切换分类前复用导入区的草稿保护。节点标记保持行首定位，右侧建任务和菜单作为一个操作区在标题与状态区域内垂直居中。

目标树通过一致缩进、连续分支线和浅底根节点表达父子关系，不在每行重复显示层级编号。任务归属弹层可搜索目标、节点或父路径中的多个关键词，并保留完整路径区分同名节点。今天页在周日期栏直接标记今天，跨周时才在日期旁提供今天快捷入口；全部任务日期区直接显示所选整周，日期范围保留本周／全部日期；七天始终完整显示，点击日期展开当天安排。时间轴使用 4px 小圆角条保留时段形状；图例、短时任务收在同一分区内，任务列表与统计复用白色分区表面及统一内边距。

## 状态应该去哪里找

- **任务阶段与真实时长**：由 domain 规则读取已保存事件及材料/失败/放弃事实计算；正式材料通过记录内容及材料引用保存，草稿不参与阶段。
- **整页查询、保存与返回保护**：在对应的 `*_page.dart` 中。广播只触发重查，保存仍经过同一个 MissionService。
- **提交等待、冲突、原操作重试**：在 `MissionActionController` 中。
- **区域内部交互**：日历是否展开在 `MissionScheduleFields`；自选列表是否展开在今天页文件内的 `_FlexibleMissionSection`。
- **待保存输入**：名称、目标、时长和时分控制器由表单页面创建和释放；子组件使用同一份控制器。日期和时间策略由子组件通过回调交回页面，保存和丢弃判断都读取页面草稿。

目录归类用于解决“文件平铺太多，找不到页面”；拆文件用于解决具体的复杂度问题。普通页面组件优先留在页面文件中，不因行数或区域数量拆文件；状态变量很多、交互复杂或独立性很高时，才考虑独立文件。显示转换函数明显遮挡页面主流程时，可像 today_display.dart 一样单独放置。今天页保留 today_page.dart、today_display.dart、schedule_section.dart 三个文件。

业务调用链继续看[任务与材料调用链](../../docs/架构/前端/任务与材料/README.md)。


## 个人资料与设置

- [me/me_page.dart](me/me_page.dart)：本机资料、资料编辑草稿保护、真实目标与已结束任务概览；右上角设置入口。
- [me/settings_page.dart](me/settings_page.dart)：按实际平台和提醒能力展示权限、执行通知与计划提醒，提供备份及关于入口；返回个人页。
- [me/about_page.dart](me/about_page.dart)：展示版本、项目简介、GitHub 源码、MIT 许可、问题反馈和隐私政策入口。
- [me/privacy_policy_page.dart](me/privacy_policy_page.dart)：按当前客户端能力说明本机保存、模型请求、远程语音、系统权限、备份和用户控制边界。
- [local_profile.dart](../application/settings/local_profile.dart)：本机资料值对象；[AppDevice](../application/settings/app_device.dart) 提供资料读写和系统能力，平台实现在 `data/settings`，不增加领域表。

## 助手与记录页面的当前组织

助手已接入主导航与任务/目标详情。主页面按输入、会话提示、欢迎区和消息气泡拆 part，仍由页面 state 管理生命周期；控制器和工具职责见[助手与总结](../../docs/架构/前端/助手与总结/README.md)。真实设备与模型验收范围见[整改记录](../../docs/审查/2026-10-31-全局样式与架构整改.md)。

独立记录库入口在 `records/records_page.dart`，编辑、关联、详情及每日条带在所属 part 内；单任务工作区为 `missions/record/mission_record_workspace.dart`。两者含义见[术语](../../docs/架构/术语.md)。

### 2026-10-26 图形引导与工作区

`goals/list/goals_page.dart` 按可用宽度排列目标列表和行动路径。创建与导入使用独立页面，`goal_import_page.dart` 负责离开确认，`goal_package_import_section.dart` 负责草稿恢复、预览与提交。

## 首次体验

`launch/launch_page.dart` 展示品牌封面，由 App 控制停留和提前进入；`onboarding/onboarding_page.dart` 负责步骤、滑动、键盘、完成保存及响应式操作区，`onboarding/onboarding_scene.dart` 负责不写业务数据的连续示意画布。手机纵排，平板重新展开图形关系，再按窗口宽高决定纵向组合或左右演示/操作分区；完成状态与减少动效由既有本机设置提供。设置可重新打开引导，返回原工作区。完整约束见[全局样式](../../docs/架构/设计/全局样式/README.md#首次体验与媒体上下文)。

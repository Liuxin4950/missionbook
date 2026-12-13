# 助手与总结架构

> 控制器拥有状态与生命周期，具体协作者负责会话、配置、操作确认和模型请求；工具仍调用既有业务服务。2026-11-13 已接续完善记忆召回、版本变化后的回答/摘要失效、读取提示和工具结果上限。实现见[长期记忆](长期记忆.md)，本轮结果见[本机复验](../../../审查/2026-11-13-长期记忆本机复验.md)。

2026-12-13 开发模式与助手设置完成深度统一：vendored `dsh_client` 同步至 DSH 3.0 (`0.3.0-rc.1`，`ccch1mneyyy/dsh-Go` `v1.9.0-run.1` `7d5a22520`)，补齐 `+` 分组面板、`/` 指令与技能补全、`@` 文件/会话引用、`Plan` 模式、长期目标交互、上下文用量环、ZIP 日志导出、语音输入与图片/文件附件，Windows/Android 运行环境新增 `git`/`python`/`pnpm` 等工具链探测；规划模式角色重对齐为“目标督促与执行监督”，全局设置页收敛为 1160dp/760dp 响应式分栏并统一 `AppDropdownFormField`，合并 5 个过碎微文件。

`lib/presentation/assistant/` 按职责分目录，与任务页面一致：`chat/` 放主对话页及其 5 个 part 文件（`part` 必须与主 library 同目录）、`entry/` 放应用内气泡入口与共享 Scope、`history/` 放会话历史页、`settings/` 放设置入口与各子页、`shared/` 放 Markdown、思考、轮次投影、头像和语音状态等通用展示组件、`operations/` 放工具操作确认与排期、大纲预览。文件名保留 `assistant_` 前缀，业务行为与数据流不变。

| 入口与协作者 | 职责 |
| --- | --- |
| [assistant_controller.dart](../../../../lib/application/assistant/assistant_controller.dart) | 公开状态、通知、生命周期及统一转发 |
| [development_mode_controller.dart](../../../../lib/application/assistant/development_mode_controller.dart) | 开发模式唯一状态所有者：原生环境、DSH 客户端、工作区、会话订阅、模型同步、运行方式、能力兼容、工作台快照、草稿与审批 |
| [development_runtime.dart](../../../../lib/application/assistant/development_runtime.dart) | 开发偏好安全存储；Android PRoot/chroot 原生通道、Root 探测、安装进度、启动停止与版本状态 |
| [development_compatibility.dart](../../../../lib/application/assistant/development_compatibility.dart) | DSH 版本分类、端点/能力快照与诊断脱敏 |
| [development_workbench.dart](../../../../lib/application/assistant/development_workbench.dart) | 插件 bundle/Loader 与技能分组、搜索及 DSH 工作台加载器 |
| [development_model_sync.dart](../../../../lib/application/assistant/development_model_sync.dart) | 共享模型目录到 DSH 服务、模型、凭据引用、协议与思考档位的映射 |
| [assistant_prompt.dart](../../../../lib/application/assistant/assistant_prompt.dart) | 主会话行为、事实边界、工具策略与角色设定组合 |
| [assistant_sessions.dart](../../../../lib/application/assistant/assistant_sessions.dart) | 会话切换、消息与订阅 |
| [assistant_configuration.dart](../../../../lib/application/assistant/assistant_configuration.dart) | 目录编译、统一保存事务、默认/摘要/会话选择与权限设置 |
| [assistant_provider_catalog.dart](../../../../lib/application/assistant/assistant_provider_catalog.dart) | 服务、模型、选择的稳定身份、校验与旧配置迁移 |
| [assistant_model_catalog.dart](../../../../lib/application/assistant/assistant_model_catalog.dart) | 模型列表地址归一化、鉴权请求与错误分类 |
| [assistant_operations.dart](../../../../lib/application/assistant/assistant_operations.dart) | 写操作确认、未知结果恢复与安排预览 |
| [assistant_schedule.dart](../../../../lib/application/assistant/assistant_schedule.dart) | PLAN/EXECUTE 计划输入、1–2 周弹性窗口（initial/adaptive/rolling）、`CREATE/RESCHEDULE/UPDATE/SKIP` 原任务快照与排期转换 |
| [user_planning_profile.dart](../../../../lib/application/assistant/user_planning_profile.dart) | 近 14 天完成率、专注容量、耗时偏差比、失败原因聚合与五层记忆只读上下文组装 |
| [assistant_model_gateway.dart](../../../../lib/application/assistant/assistant_model_gateway.dart) | 模型调用、连接测试及总结请求 |
| [assistant_tools.dart](../../../../lib/application/assistant/assistant_tools.dart) | 工具外观；catalog / preparation / queries / execution 分担职责 |
| [assistant_tool_result.dart](../../../../lib/application/assistant/assistant_tool_result.dart) | 模型结果边界统一时刻与查询时间上下文，不更改持久化事实 |
| [assistant_persona_text_page.dart](../../../../lib/presentation/assistant/settings/assistant_persona_text_page.dart) | 定位和风格预设、自定义正文、写法参考及复制 |
| [assistant_settings_page.dart](../../../../lib/presentation/assistant/settings/assistant_settings_page.dart) | 助手设置入口、角色与权限草稿及应用使用授权监督区（宽屏双列分栏） |
| [assistant_model_settings_page.dart](../../../../lib/presentation/assistant/settings/assistant_model_settings_page.dart) | 服务目录总览、默认/摘要/当前会话模型入口 |
| [assistant_provider_edit_page.dart](../../../../lib/presentation/assistant/settings/assistant_provider_edit_page.dart) | 单个服务的地址、协议、Key、模型列表与停用 |
| [assistant_model_edit_page.dart](../../../../lib/presentation/assistant/settings/assistant_model_edit_page.dart) | 单个模型的参数页：思考档位声明、额度、协议兼容 |
| [assistant_model_picker.dart](../../../../lib/presentation/assistant/settings/assistant_model_picker.dart) | 服务分组选择与远端模型搜索，共用受可用高度约束的滚动弹窗 |
| [assistant_speech_settings_page.dart](../../../../lib/presentation/assistant/settings/assistant_speech_settings_page.dart) | 语音方式、转写配置、离线模型下载与独立语音试用页 |
| [assistant_settings_form.dart](../../../../lib/presentation/assistant/settings/assistant_settings_form.dart) | 设置加载、主设置与子页的草稿保护、阅读限宽（760/1160）、键盘避让与保存布局 |
| [development_session_features.dart](../../../../lib/application/assistant/development_session_features.dart) | 开发模式 `/` 指令与技能解析合并、`@` 引用触发替换、上下文用量模型与待发附件 |
| [development_composer_overlays.dart](../../../../lib/presentation/assistant/chat/development_composer_overlays.dart) | 开发模式 `+` 菜单、`/` 补全浮层、`@` 引用浮层、上下文环面板与长期目标/反馈弹层 |
| [chat_composer_tools.dart](../../../../lib/presentation/assistant/chat/chat_composer_tools.dart) | 规划与开发模式共用的输入区外框 `ChatComposerSurface`、模型切换胶囊与发送按钮 |
| [data_backup_page.dart](../../../../lib/presentation/me/data_backup_page.dart) | 两处设置打开相同完整备份页 |
| [unified_reader.dart](../../../../lib/application/assistant/unified_reader.dart) | 目标、任务、日程及材料片段的唯一读取契约 |
| [drift_unified_reader.dart](../../../../lib/data/assistant/drift_unified_reader.dart) | 组合有界查询与真实任务事实，结果在工具层使用 |
| [assistant_page.dart](../../../../lib/presentation/assistant/chat/assistant_page.dart) | 页面状态，输入区、会话提示、上下文用量面板、欢迎区和消息气泡按可见区域拆 part |
| [development_mode_view.dart](../../../../lib/presentation/assistant/chat/development_mode_view.dart) | 共用助手外壳中的开发精简视图、环境引导、侧栏抽屉、工作区选择及运行中三态输入区（插话/排队/中断）；接入提问卡、停靠条、分层消息与审批卡 |
| [development_transcript.dart](../../../../lib/presentation/assistant/chat/development_transcript.dart) | 开发消息纯函数分组与行组件：用户气泡、过程行、工具卡（摘要/预览/改动）、最终回复、通知与审批 |
| [development_question_card.dart](../../../../lib/presentation/assistant/chat/development_question_card.dart) | `user-questions/request` 交互式单选/多选/自定义回答卡片 |
| [development_dock.dart](../../../../lib/presentation/assistant/chat/development_dock.dart) | 精简视图底部停靠条：待办进度、目标状态（含受阻原因）与发送队列插队/撤回 |
| [development_tool_summary.dart](../../../../lib/presentation/assistant/chat/development_tool_summary.dart) | 命令/搜索/读取工具结构化摘要与路径提取 |
| [development_file_preview.dart](../../../../lib/presentation/assistant/chat/development_file_preview.dart) | 等宽、可选择、带行号与超长截断的文件内容预览弹层 |
| [development_diff.dart](../../../../lib/presentation/assistant/chat/development_diff.dart) | 单文件与多文件补丁（`apply_patch` / unified diff）解析、工具卡改动摘要与独立 Diff 页 |
| [development_mode_settings_page.dart](../../../../lib/presentation/assistant/settings/development_mode_settings_page.dart) | 本机环境安装、运行方式与 Root 检测、版本/兼容性、脱敏诊断、模型同步开关、工作台入口、权限与工作区只读列表 |
| [development_workbench_page.dart](../../../../lib/presentation/assistant/workbench/development_workbench_page.dart) | 插件开关与技能浏览/预览/回填；按快照缓存分组索引，只读消费控制器，不直接写 DSH 文件 |
| [assistant_scope.dart](../../../../lib/presentation/assistant/entry/assistant_scope.dart) | 统一助手入口；固定会话身份接入 DetailPaneController，独立预览才回退根 Navigator |
| [assistant_output_scroll.dart](../../../../lib/presentation/assistant/shared/assistant_output_scroll.dart) | 正向/反向消息列表的最新位置判定与用户主动滚动识别 |
| [assistant_launcher.dart](../../../../lib/presentation/assistant/entry/assistant_launcher.dart) | 应用内快捷入口；任务、目标、节点与记录页按来源打开对应上下文；文字/语音菜单使用共享动效节奏展开与收起 |
| [assistant_speech.dart](../../../../lib/application/assistant/assistant_speech.dart) | 语音控制器状态与可等待的后端销毁契约 |
| [configured_assistant_speech.dart](../../../../lib/data/assistant/configured_assistant_speech.dart) | 按设置选择转写后端，并在释放时关闭本地语音资源 |
| [drift_session_store.dart](../../../../lib/data/assistant/drift_session_store.dart) | 会话日志持久化；记录数通过 SQL 聚合读取最大序号 |
| [drift_analysis_store.dart](../../../../lib/data/analysis/drift_analysis_store.dart) | 总结任务、版本与上下文读取；子项摘要按批装配 |
| [assistant_thinking.dart](../../../../lib/presentation/assistant/shared/assistant_thinking.dart) | 主对话和浮窗共用的过程分组及思考预览/展开 |
| [assistant_turn_content.dart](../../../../lib/presentation/assistant/shared/assistant_turn_content.dart) | 主聊天与浮窗共用的连续请求/内容块时间线及中断展示 |
| [assistant_turn_display.dart](../../../../lib/presentation/assistant/shared/assistant_turn_display.dart) | 按原消息与内容块顺序投影单轮过程，保留消息编号及块索引 |
| [assistant_message_bubble.dart](../../../../lib/presentation/assistant/chat/assistant_message_bubble.dart) | 页面 part：用户/助手消息气泡、单轮过程装配（原 `assistant_turn`）与媒体预览 |
| [assistant_markdown.dart](../../../../lib/presentation/assistant/shared/assistant_markdown.dart) | GFM 回复块渲染；长回复以有界视口和惰性列表显示；选择由调用方 SelectionArea 统一承载 |
| [assistant_markdown_cache.dart](../../../../lib/presentation/assistant/shared/assistant_markdown_cache.dart) | Markdown AST 有界 LRU 缓存；注册行内公式语法并提升图表、流程图与块级公式节点，不缓存样式或 Widget 状态 |
| [assistant_markdown_chart.dart](../../../../lib/presentation/assistant/shared/assistant_markdown_chart.dart) | 校验图表 JSON 并绘制原生柱状图或折线图 |
| [assistant_math.dart](../../../../lib/presentation/assistant/shared/assistant_math.dart) | 常用 LaTeX 子集解析与 InlineSpan 渲染；行内 `$...$`、块级 `$$...$$`，解析失败回退原文 |
| [assistant_flow_chart.dart](../../../../lib/presentation/assistant/shared/assistant_flow_chart.dart) | 校验 `missionbook-flow` JSON，按最长路径分层并原生绘制节点与连线 |
| [assistant_code_block.dart](../../../../lib/presentation/assistant/shared/assistant_code_block.dart) | 代码块语言标签、复制入口与轻量词法着色 |
| [assistant_block_frame.dart](../../../../lib/presentation/assistant/shared/assistant_block_frame.dart) | 图表、流程图与块级公式共用的外框，标题可省略 |
| [analysis_service.dart](../../../../lib/application/analysis/analysis_service.dart) | 可恢复的单串行总结队列及偏好控制 |
| [analysis_scope.dart](../../../../lib/domain/entities/analysis_scope.dart) | 类型化总结范围 |
| [drift_memory_repository.dart](../../../../lib/data/repositories/drift_memory_repository.dart) | 五层记忆条目、主题别名、版本历史、usage 统计、检索评分与四态写入 |
| [memory_context.dart](../../../../lib/application/memory/memory_context.dart) | 五层记忆纯读装配、目标 brief、token 预算与注入原因 |
| [drift_memory_settings_store.dart](../../../../lib/data/memory/drift_memory_settings_store.dart) | 记忆抽取开关的数据库设置，随备份恢复 |
| [user_error_message.dart](../../../../lib/application/errors/user_error_message.dart) | 操作级中文错误映射，避免显示路径、地址和凭据细节 |

## 开发模式：移动工作站

开发模式仍复用助手页面外壳、模型目录和输入区，但由 `DevelopmentModeController` 单一持有状态，经 `AssistantScope` 注入聊天、设置和工作台；规划模式的 Agent Loop、业务工具、数据库、草稿与历史继续隔离。

### 运行方式与 Root

- 运行方式为 `DevelopmentBackend { proot, chroot }`，默认 PRoot；设置页展示两种方式、Root 状态、风险说明与切换入口，选择写入开发偏好安全存储，未知值回退 PRoot。
- Root 只在用户显式点击「检测 Root 权限」后由 `RootProbe` 通过 `su -c` 探测 uid、su 路径和 KernelSU/Magisk/APatch/generic；超时、拒绝或不可用返回原因且不改变当前方式，结果在当前进程内复用，不持久化授权。
- chroot 使用同一 rootfs，通过 `su -c` 按规划挂载自包含 `/proc`、`/sys`、`/dev`（tmpfs + devpts + `/dev/shm` + 设备节点 bind + `fd` 等符号链接），再 `chroot` 启动 DSH 并从 stdout 解析一次性 token。切换前先断开客户端并停止当前环境，避免双进程。
- 停止顺序为 guest pid → wrapper → 逆序卸载并删除 pid/挂载标记；应用进程被回收后按 pid 与 `/proc/<pid>/cmdline` 校验清理孤儿，无法确认时保留现场。启动失败只清理本次挂载与临时进程，不修改 rootfs、不自动回退 PRoot，返回 `root_denied`、`chroot_unavailable`、`mount_failed`、`unmount_failed`、`start_failed` 等可区分错误。
- chroot 尚未在 Root 真机验收。

### 三档响应式与阅读宽度

- 统一分档：compact（<600dp 或高度 <480dp）、medium（600–839dp）、expanded（≥840dp）；开发最终回复阅读上限 820dp，工作台分栏门槛 1000dp。
- compact / medium 使用会话与工作区模态抽屉（`DevelopmentSidebarDrawer`）；expanded 且高度 ≥480、宽度达到门槛时保留常驻侧栏，否则退回抽屉（独立历史页已移除）。多栏设置页统一限宽 1160dp（`AppLayout.settingsMaxWidth`）并用 `AppSettingsGrid` 双列瀑布流排布，单栏表单页统一限宽 760dp（`AppLayout.settingsFormMaxWidth`）。
- 正文、输入区和空态复用同一阅读列，窄屏边距 16、其余 24；技能页窄屏用弹层详情、宽屏用列表加详情分栏。

### 会话目录与模型选择

规划和开发对话共用 820dp 阅读列及紧凑会话侧栏。规划会话可以移入自定义文件夹，从目录新建时草稿与最近聊天摘要按目录和业务引用区分。分支继承原会话所在目录。目录归属随数据库备份恢复，旧会话默认未分组。开发侧栏按 DSH 返回的会话工作目录分组。

两种模式共用助手设置中的服务、模型目录和凭据。开发新会话首次使用共享默认模型，手动选择后单独保存开发模型和思考强度。打开已有开发会话时优先恢复 DSH 的实际选择；档位菜单取模型声明与当前 DSH 支持档位的交集。规划聊天和自动总结继续使用各自的选择。

### 消息分层

- `development_transcript.dart` 以纯函数把 `ChatItem` 分组为用户、过程、最终回复和通知；优先 `isFinalAnswer`，无标记时取一轮最后一个非屏幕行且有正文的 assistant 文本。
- 最终回复无气泡裸排，按 820dp 阅读宽度换行，末尾提供复制和选择文字；用户消息保持右对齐气泡；思考、中间说明和连续工具调用折叠为过程行，默认收起并显示首行或工具摘要。
- 工具摘要统计命令、读取、修改、搜索、其他与失败数；失败或等待审批的过程默认展开，展开后可看每个工具的结构化摘要（命令与退出码、搜索命中、读取路径与行数）、参数、状态与结果。读取类工具提供行号文件预览弹层；编辑/补丁工具展示改动摘要卡并可进入多文件 Diff 页。
- 精简视图同步承载 `user-questions/request` 交互提问卡、底部停靠条（待办、目标进度/受阻原因、排队项插队与撤回）、运行中三态发送（插话/排队/中断，空输入保持一键停止）及会话事件流断线退避自动重连；通知与审批独立呈现，审批使用警示边框并只提交一次；流式、中断、复制和 PageStorage 展开状态各自保留。

### Harness 兼容与诊断

- `development_compatibility.dart` 将 DSH 版本分为已验证、较新、较旧和未知；已验证范围为 `>=0.2.0 <0.3.0`，按 `major.minor.patch` 判断，预发布标识不影响范围分类。
- 连接后读取 `RuntimeCapabilities`、`DshGoBridgeCapabilities` 和 `supportsEndpoint`，形成 `DevelopmentFeatureSupport`（插件读取/开关、技能读取、技能文件读取、运行时能力和 native-ui）；端点缺失时禁用对应入口，不发送注定失败的请求。
- 较新或未知版本显示提示但不阻断基本聊天；启动、连接与诊断文本经 `redactDevelopmentDiagnostics` 脱敏 token、带 token 的启动 URL、`sk-` Key、Bearer 和 `DEEPSEEK_API_KEY`。设置页显示运行环境、DSH、Node、Ubuntu、桥接版本、架构、兼容性，并提供可复制的脱敏诊断摘要。

### 插件与技能工作台

- 插件页只读 `pluginManager/listBundles` 与 `listPlugins`，按 DSH 官方/第三方和 Loader 条目分组，支持搜索、刷新、只读原因、错误和 `restart-required` 重启横幅；开关只调用 `setBundleEnabled` / `setPluginEnabled`，操作中禁止重复点击。
- 技能页只读 `skills/list`，按项目/用户/内置分组，显示 `/名称`、说明、适用场景、路径与模型调用标记；`SKILL.md` 通过 `workspaceFiles/readBytes` 预览，单文件上限 256 KiB。
- 「使用技能」把 `/名称 ` 填入当前开发输入框，不自动发送；「新建项目技能」只把 `.dsh/skills/<名称>/SKILL.md` 的结构化模板填入输入框，由 Agent 在审批下创建。App 不修改 DSH 安装目录、插件源码或技能文件。
- 工作台独立读取 Bundle、Loader 插件和当前会话技能，并通过 `DevelopmentBundleIndex` / `DevelopmentSkillIndex` 按快照缓存预排序分组索引，某项端点失败只影响对应列表。技能预览同时检查 `stat`、`readBytes` 和当前技能清单；切换会话后丢弃迟到的正文。聊天入口将调用前缀补到原开发草稿前，设置入口可复制前缀。

### 双视图承载与模型同步开关

- 开发模式提供两种视图模式（`DevelopmentViewMode { native, web }`），偏好写入开发安全存储：
  - `native`（精简视图）：现有 Flutter 原生开发会话与工作台，适合手机竖屏与轻量交互。
  - `web`（完整 DSH）：直接通过原生 WebView 容器（Windows 端使用 `flutter_inappwebview_windows` / Edge WebView2，数据目录隔离在 `development_runtime/webview2_data`）加载本机 `dsh web` 返回的带令牌回环地址 `webLaunchUrl`，100% 承接官方 `+` 菜单、`/` 插件注册指令、智能体团队协作、插件市场、右侧文件/终端/预览等完整生态，不因 DSH 升级（如 `0.3.x`）而受限于 `dsh_client` 端点映射。
- 顶栏保留返回与模式切换入口，并提供「完整 DSH / 精简视图」一键切换（切入完整 DSH 后自动收起 MissionBook 左侧会话栏避免双侧栏嵌套，并用 `IndexedStack` 保活已挂载的 WebView 实例）；同时提供「刷新」与「在外部浏览器打开」快捷动作。同源回环导航留在内嵌视图，外链转系统浏览器。
- 承载实现：Windows 用 Edge WebView2（`flutter_inappwebview_windows`）；Android 用自有原生 `android.webkit.WebView` PlatformView（[DevelopmentWebView.kt](../../../../android/app/src/main/kotlin/chat/liuxin/mission_book/DevelopmentWebView.kt)，视图类型 `mission_book/development_web_view`），文件上传走 `onShowFileChooser → MainActivity.openWebFileChooser`，`blob:`/`data:`/同源下载落 cache 后经系统「另存为」保存；返回键优先 `goBack`。WebView 在 `dsh web` 运行期间用 `IndexedStack` 保活，快速切换视图不重建实例；视图偏好落盘合并为只写最新快照。
- Windows 稳定性：Flutter 3.47.7 引擎在外部 UI Automation 探测（`WM_GETOBJECT` → `accHitTest` → `FlutterPlatformNodeDelegateWindows::HitTestSync`）与快速界面切换并发时会空指针崩溃（崩溃转储已定位）。runner 的 `ShouldSuppressUnrequestedUia`（[utils.cpp](../../../../windows/runner/utils.cpp)）在系统未开启屏幕阅读器时拦截该类探测，主窗口、悬浮球窗口及 FLUTTERVIEW 子窗口均已接入；开启屏幕阅读器时放行。
- `DevelopmentModeSettings.syncModelsToDsh`（默认开启）可在开发模式设置页开关：开启时沿用 `mb-` 路由自动同步助手共享模型与凭据；关闭后停止向 DSH 写入模型与 Key，完全交由 DSH 自身「设置 → 模型」管理。

### 验证范围

- `flutter analyze` 无问题；助手应用层与表现层 450 项测试通过；dsh_client 相关 4 个测试文件 34 通过、1 跳过；Kotlin 单元测试通过（chroot planner 14、RootProbe 8、安装事务）。
- APK 构建成功，含 x86_64/arm64-v8a PRoot 库与新原生类。
- 设备实测 Android 15 / API 35 / x86_64 / SM-S9280（emulator-5556）：2400×1080 平板与 1080×2400 手机布局验证 PRoot 启动、真实模型、工具过程、最终回复、工作台插件读取/开关/恢复、技能列表/预览/回填、Root 不可用时 chroot 禁用。
- 未验证：chroot Root 真机、Android 16 手机、Android 17 平板、正式 Release 下载。

## 多服务模型目录

模型配置以“服务 → 模型 → 选择”三层运行。`ProviderConfig.providerId` 是目录身份，`modelProvider` 是编译到 `ModelProfile.provider` 的供应商适配身份，两者独立。服务还保存名称、地址、协议、凭据引用与是否需要 Key。`ProviderModel.profileId` 为本地生成的稳定编号，供应商 `modelId` 保持原值，另存上下文、输出预算、图片、思考、采样温度与输出上限字段。`ModelSelection` 保存新会话默认模型与全局摘要模型。整份目录是安全存储中的一个带版本 JSON，Key 按 `credentialRef` 独立存放，目录、日志与会话导出仅携带引用。

```text
设置总览 → 服务编辑（名称/地址/协议/Key/停用）
  → 获取模型列表（草稿）或手动添加
  → saveProvider 校验 → 写新版本 Key → 提交指向新引用的目录
  → 重建运行时 → 重开会话 → 回收未被其他服务引用的旧 Key
  → ProviderCatalog.compileProfiles → AgentConfiguration → AgentRuntime
```

[assistant_provider_catalog.dart](../../../../lib/application/assistant/assistant_provider_catalog.dart) 负责身份与校验；[assistant_configuration.dart](../../../../lib/application/assistant/assistant_configuration.dart) 编译目录并区分默认模型、当前会话模型与摘要模型；[assistant_settings_store.dart](../../../../lib/data/assistant/assistant_settings_store.dart) 只在目录缺失时读取旧固定三档与 `customProfile` 做幂等迁移，成功后以目录为唯一运行来源。停用的服务与模型仍编译进运行时，历史会话可以打开；新会话列表与发送检查使用 `isSelectable` 和凭据状态，不会静默指向其他模型。

模型请求参数随目录保存并编译进 `ModelProfile`：`temperature` 为空时不发送该字段，填写后在 0–2 之间校验；`outputLimitField` 决定 Chat Completions 请求体把本次输出上限写成 `max_tokens` 还是 `max_completion_tokens`（OpenAI 推理模型只接受后者），Messages 协议始终写 `max_tokens`，目录里残留的其它写法不改变请求。旧目录缺少这两个字段时按“不发送温度 + `max_tokens`”读取。

思考档位由模型自己声明，不再是全局枚举。`ProviderModel.reasoningEfforts` 编译为 `ModelProfile.reasoningEfforts`：键是界面可以提供的档位（词表 `off / minimal / low / medium / high / xhigh / max`），值是该档位在协议里发送的拼写。`off` 声明为 null 表示提供“不思考”且不发送任何参数；不声明 `off` 表示该模型总是思考；空映射表示模型不具备推理能力，不提供任何档位、请求也不带推理参数；为 null 表示旧配置，沿用 off/low/high/max 四档同名拼写。默认档位必须是声明过的档位；请求里的档位若未被声明，在网络 I/O 之前以 `unsupported_reasoning_effort` 失败，不做静默降级。已保存的档位偏好只在模型仍提供该档位时生效，模型声明变更或切换模型后会话档位会被改回模型提供的档位。

安全存储不提供跨 Key 与目录的数据库事务。Key 替换使用独立版本引用，清除操作提交一个尚无 Key 的新引用。目录写入异常时先读回核实，确认未生效才清理新 Key，确认已提交则继续发布并提示。无法核实时保留凭据并提示重新打开设置。目录提交成功后旧引用若仍由另一服务使用则保留，清理失败通过保存结果提示。配置期间阻止发送和切换，运行结束后才提交。服务页的名称、协议、模型编辑和停用均保留为草稿，保存成功后更新表单基线，放弃修改可撤销整份草稿。

`ModelProfile.requiresCredential == false` 时，HTTP 模型跳过凭据解析与鉴权头。打开会话时优先使用当前配置，配置缺失时解析日志中的主模型与摘要模型快照。`ModelRegistry.model` 接收已解析的 `ModelProfile`，按完整快照复用客户端，请求规格记录使用同一快照。App 继续在发送前检查主模型是否可选。全局摘要选择在设置保存、会话挂载时写入 `models_changed`，历史摘要已移除时重新绑定当前有效选择。默认主模型只影响新会话，未独立选择摘要时摘要跟随默认主模型。

内置 DeepSeek 的 `modelProvider` 为 `deepseek`，保持核心已有的思考、视觉和请求预算适配。Messages 地址为 `/anthropic/v1/messages`，已有目录中的官方 `/anthropic` 前缀在地址边界补全。自定义网关可显式选择 DeepSeek 适配。[AssistantModelCatalog](../../../../lib/application/assistant/assistant_model_catalog.dart) 使用 `has_more` 和 `last_id` 读取分页，Messages 发送 `after_id`，Chat 兼容分页发送 `after`。列表整体限时 20 秒、最多 100 页，重复游标或中途失败整体报错。用户取消及页面释放会取消等待、关闭客户端，手动输入入口保留。

## 设置页面与自适应布局

助手设置与模型配置共用 1080 设置限宽。正文、顶栏和保存底栏在全屏与并排分页中保持同一内容边界，普通阅读设置页仍使用 792 限宽。窄窗口的主操作占满一行，宽窗口固定 240dp 并靠右；保存反馈仍占满正文宽度。草稿由各页面持有，AssistantSettingsForm 负责返回保护、键盘避让、反馈和保存底栏。

模型总览、服务编辑与模型参数编辑使用 1080 设置外框。AdaptiveColumns 按实际内容宽度和系统字号分栏，区块间隔 16；连接、模型与输入控件保持同一子树，窗口缩放时保留草稿。模型选择弹窗以 560 为宽高上限，搜索和列表随键盘后的视口滚动。模型参数编辑是独立设置页（`AssistantModelEditPage`），与服务页共用 AssistantSettingsForm 的顶栏、草稿保护与底部主按钮。

模型参数页按“模型 → 思考与能力 → 额度 → 生成参数”分组：思考是开关，打开后可多选该模型提供的档位（整行点按即勾选）并选择是否提供“不思考”，默认档位在档位少时用块状点选、档位多时改用下拉。上下文窗口提供 4K 至 1M 的常用预设并允许手动填写，单次回复预算和输出硬上限随窗口宽度并为三列、两列或单列。生成参数中采样温度可直接设置；输出上限写法与思考档位映射收在默认折叠的特殊模型选项中，说明各写法的使用场景。设置切换行保持左右内边距，卡片和分区沿用统一节奏（轻标签 → 8 → 卡片 → 20）。

助手设置页沿用应用设置的分区节奏（轻标签 → 8 → 卡片 → 20），分为“AI 能力”（模型、语音、日记本、联网搜索、自动总结）、“权限与设备”（操作权限、使用感知、跨应用悬浮窗）和“数据与隐私”（数据备份与本机保存说明）。

助手页左侧栏顶部提供“规划 / 开发”切换，窄屏将它收纳为顶栏模式菜单，避免压缩聊天列表。开发模式复用助手页面外壳，但使用独立 DSH 会话，不经过 `AssistantController`。首次切入开发时会检查本机运行环境：未安装时在聊天页内展示清单获取、下载、校验、解包进度，并提供取消、重试与更新检查；已安装时由 Android 原生宿主按用户选择的 PRoot 或 chroot 启动 DSH，Flutter 使用 `dsh_client` 连接本机 loopback 服务。正常使用不要求安装另一个 DSH 应用、填写远程主机地址或设置远程项目目录。

`DevelopmentModeController` 是开发模式的唯一状态所有者，由应用组合根 `_AppServices` 创建，经 `AssistantScope` 同时提供给聊天页、助手设置页和开发模式设置页，并在应用工作区关闭时释放一次。它拥有原生安装/启动状态、运行方式、能力兼容、工作台快照、`DshClient`、工作区订阅、会话订阅、当前会话草稿和模型同步；页面只消费状态并调用动作。关闭聊天页或设置页不会停止运行中的 PRoot/chroot DSH；应用退到后台保留进程，回到前台刷新状态并在进程被回收时重连。安装器在原生层支持清单进度、磁盘空间检查、Range 断点续传、取消、失败清理和更新检查，升级时保留 rootfs 内的 `/root` 数据（DSH 会话、凭据与项目文件），停止环境会按 pid 文件清理遗留 PRoot/Node 进程，chroot 还会回收进程并按逆序卸载挂载。

开发模式直接复用助手模型目录：按服务生成稳定的 DSH 路由，写入地址、协议、模型元数据和凭据引用；Key 只通过 `credentials/set` 临时提交，配置删除、模型清空或 Key 缺失时清理对应 provider 与引用，后续请求不会沿用旧凭据。新建开发会话默认使用 MissionBook 当前选中的共享模型；聊天页切换模型只作用于当前模式的会话。PRoot 只翻译路径与系统调用，不是文件系统沙箱；开发权限来自 DSH `permissionPresets/catalog`，首次连接采用 DSH 的默认预设（通常是 `workspace-write`）且不会静默保存完全访问。受限沙箱不可用时聊天页给出权限操作提示，`danger-full-access` 只能由用户显式选择；DSH 逐次审批由会话事件驱动，允许或拒绝只对本次调用生效。

工作区与会话使用 DSH 自己的工作区/目录接口：新建会话可浏览或新建本机目录，已有会话继续使用自己的目录；历史页和侧栏支持重命名会话；新会话、停止、断开/重启环境都对应开发模式自己的 DSH 会话。规划和开发共用聊天页框架、输入区与视觉组件，但草稿、附件、消息、历史和发送/停止状态按模式隔离。当前源码不再使用远程 DSH 地址或手填主机目录。工作区是 PRoot guest 内部路径（`/root`，由 `createWorkspace('/root')` 建立、经 DSH 客户端 `browseDirectory` 读取），不等于 Android 文件选择器或共享存储可访问：开发链路没有 `file_picker`/`share_plus` 这类导出桥，产物只对 guest 内 Agent 可读写，并以文本路径在 UI 展示。

运行环境资产由清单（`manifest-<abi>.json`）和 `rootfs-<abi>.tar.gz`（放入 assets 时改名 `.bin`）组成，安装前校验字节数与 SHA-256。安装包内置清单与归档齐全时完全走内置、不请求网络；内置缺失时只有配置了可用发布地址才走远端，否则安装与更新检查直接返回中文错误，指出缺少 `assets/development_runtime/manifest-<abi>.json` 且需由构建脚本放入，不发起网络请求。正式默认地址是 GitHub Release `development-runtime`，2026-12-08 复核可用：`arm64-v8a` 与 `x86_64` 两套 manifest/rootfs 均返回 HTTP 200 且字节数与各自 manifest 的 `rootfsBytes` 一致，`armeabi-v7a` 无资产（404，不在支持的 ABI 内）；`LocalDevelopmentRuntime.unpublishedReleaseTags` 当前为空，将来替换为未发布 tag 时在该集合登记即可让默认地址回到不可用。发布版与内置版是同一 `dshVersion 0.2.2-rc.1` 的不同构建（`runtimeVersion`/`rootfsSha256`/`rootfsBytes` 不同），应用按“内置优先、缺失才远端”处理。测试构建可用 `--dart-define=MISSIONBOOK_DEVELOPMENT_RUNTIME_BASE_URL=http://127.0.0.1:8765` 指向本机校验服务；地址可用性证据见[开发模式运行时验收核对](../../../审查/2026-12-08-开发模式运行时验收核对.md)，其中 rootfs 下载后 SHA-256 复算未执行，不能替代正式发布与设备验收。

清单发布者签名使用 ECDSA P-256（`SHA256withECDSA`）：payload 固定为 `dsh-runtime-v1`、abi、runtimeVersion、rootfsSha256、rootfsBytes 依次换行的 UTF-8 文本，base64 DER 签名与 keyId 写入清单的可选字段 `signature`/`keyId`。公钥放 `assets/development_runtime/manifest-public.pem`（X.509 SubjectPublicKeyInfo）：文件不存在时不校验，`status` 标记 `signature=unverified` 并记录可读告警；文件存在时安装与更新检查强制校验，签名缺失、keyId 不匹配或签名无效都会失败并给出期望/实际 keyId 与 sha256 前缀。已安装用户的 `status`/`start` 不重新验签，升级时才校验新清单。2026-12-08 实测状态：远端 manifest 无 `signature` 字段、内置资产缺 `manifest-public.pem`，`status.signature` 为 `unverified`（文档化降级，非发布中断）；补齐公钥并对发布清单重新签名后才变为 `verified`。密钥、清单生成与签名流程见 [tool/development_runtime/README.md](../../../../tool/development_runtime/README.md)。

手机顶栏保留新会话、历史和设置入口，已打开会话在正文上方通过模型名称直接切换。对话顶栏显示当前会话标题，欢迎页使用紧凑插画和图标动作。消息操作、模型编号与停用状态的展示及多尺寸验收见[UI 适配记录](../../../审查/2026-11-15-助手UI适配与信息密度.md)。

规划 AI 回复卡片和 Stack 内的正文容器共同使用当前可用宽度、最多 860dp；开发会话的最终回复改用 820dp 阅读上限并裸排。外层固定卡片宽度，内层防止短段落在 loose 约束下收缩后被右对齐。正文从左侧内边距开始，复制/更多操作放在卡片下方并与卡片左缘对齐，用户消息继续靠右且按内容收窄。普通、流式及长回复切片复用同一消息气泡约束；切片回复的描边由前景画笔只在整条首尾绘制，中间接缝不画线。气泡不再承载长按或右键手势，消息动作统一由“更多”按钮打开，避免与文字选择手势竞争。

## 消息分支与编辑重发

气泡“更多”按钮提供消息级动作：用户消息可“编辑后重发”或“从这里分支”，助手消息可“重新回答”（仅最后一条）或“从这里分支”。所有动作都先确认当前轮次已结束，再在运行时中建立新会话，原会话保持完整。

```text
消息更多 → fork(throughMessageId / beforeMessageId, metadata)
  → importSession 复制前缀并写入 branchFromSessionId / branchFromMessageId
  → DriftSessionStore.create 同一事务保存日志与任务/目标/节点索引
  → 关闭旧会话 → 挂载新分支 → 刷新历史 → 按需发送编辑后内容
```

`beforeMessageId` 严格排除边界消息，用户输入边界也排除本轮 `turn_started`。`throughMessageId` 包含边界，已完成回答会带上紧邻的 `turn_ended`。主动截断的部分轮次保存取消结束事实，工具调用与结果仍不可切开。再次分支使用新父会话和新边界元数据。App 将原索引中的 `missionId`、`goalId`、`nodeId` 放入分支种子，存储建立索引后才切换，重开仍可恢复引用与目标记忆范围。来源对象已删除时保留失效提示。

编辑重发保留图片及由 `TextBlock` 编码的文本附件，只替换用户输入正文。重新回答只在当前轮次不含工具调用和工具结果时允许。来源会话跳转入口仍属 B01 接续项，详见实施计划。

## 执行与会话可靠性

工具固定身份、END 报告、提交后核对、未执行与未知结果、会话分支隔离及结果缓存见[执行工具与会话提交](执行工具与会话提交.md)。五层记忆、主题消解、版本历史、检索评分、目标 brief 与上下文预算见[长期记忆](长期记忆.md)。

## 数据流

```text
新会话 / 对象入口 → 未持久化草稿（独立 draftKey）
首次有效发送 → 页面输入区 → Controller → 创建会话与关联对象 → 会话协作者 → agent_core
  → mission_book_context（时间与显式引用）
  → MemoryContextAssembler（五层记忆纯读装配）→ replaceContext（同来源只留最新一份）
  → 公开工具 schema → prepare / 校验 / 快照
  → 需要确认的写操作 → 用户确认 → 业务服务 → 仓储事务 → 保存回执
  ← 成功结果 → AssistantToolResultFormatter → 会话消息与引用
  ← 拒绝或可恢复错误 → 会话消息与引用

事实变化 → 持久总结队列 → AnalysisService.claim
  → 按 AnalysisScope 读取上下文 → 模型 → 版本匹配才发布

助手页“规划 / 开发”药丸 → AssistantPage 模式状态 → AssistantScope.development
  → DevelopmentModeController（应用组合根唯一实例）
  → LocalDevelopmentRuntime.status / checkUpdate / install / cancelInstall / start(backend: proot|chroot)
  → RootProbe.probeRoot（仅用户显式检测）→ chroot: su -c 挂载 + chroot 启动 DSH
  → DshClient.connect(launchUrl) → workspace/follow + session/list
  → RuntimeCapabilities / DshGoBridgeCapabilities / supportsEndpoint → DevelopmentFeatureSupport
  → DevelopmentModelConfig + 助手凭据引用 → DSH provider / credentials/set / session/selectModel
  → 工作台: pluginManager/* / skills/list / workspaceFiles/readBytes
  → session/create(workspaceId) / session/rename / session/watch + ChatTranscript
  → session/prompt / session/cancel / 权限预设与逐次审批
  → development_transcript 分组 → 过程行 / 最终回复 / 通知 / 审批
  → 关闭聊天/设置页只保存草稿；停止环境或应用工作区关闭时取消订阅、关闭客户端并停止原生进程
```

开发会话不使用 `AssistantController`、MissionBook 数据库、业务工具或自动总结队列。运行环境安装、校验、解包和进程生命周期由 Android 原生层拥有，Flutter 只接收安装进度与 loopback 启动地址；地址和临时令牌不展示、不写日志。Android 网络安全配置只对 `127.0.0.1`、`localhost` 与模拟器宿主别名 `10.0.2.2` 放开明文 HTTP，其他网络仍使用系统默认策略。规划与开发共享聊天页框架和模型目录，但草稿、附件、消息、历史与会话状态按模式隔离。

主会话在 AppShell 中由 DetailPaneController 作为统一页面载体：首页、任务/目标/记录/设置入口和 Windows 悬浮窗的“打开完整会话”都进入同一嵌套 Navigator。页面链入口按本机“以分页打开子页面”偏好决定初始展示为并排或全屏；链建立后偏好变化不迁移已有页面，历史、设置、任务与目标详情继续在所属 Navigator 中逐级返回。常规并排右栏最大 1180；助手全屏时内容外框可随桌面工作区放宽至 1920。没有 DetailPaneScope 的独立预览才保留根 Navigator 回退。

```text
首页 / 任务 / 目标 / Windows“打开完整会话”
  → AssistantController.prepareExternalEntry / 已选对象上下文
  → showAssistantConversation
  → openDetailPane(identity: assistant-conversation, maxWidth: 1180)
       [已有] DetailPaneController 与嵌套 Navigator
       [本轮统一] 助手会话压入同一栈并保留之前的工作区详情
  → AssistantPage
       ├─ 历史 / 设置：同一 Navigator 内进入子页
       └─ 任务 / 目标引用：DetailPaneEntry，普通详情上限 640
```

具体任务投影移到 application/missions/mission_projection.dart，domain 不输出助手展示 Map。模型及 JSON 协议字段仍在边界转换；内部用枚举消除魔法 scope 字符串。

助手 Markdown 在生成期间即按 GFM 显示，正文与思考共用渲染器。控制器仍按约 66 ms 合并活动快照；流式版本不挤占全局 AST 缓存，未变化的块复用节点及样式。完成内容使用有界 AST 缓存（最多 8 项、128 KiB 估算权重，超过 32 Ki 字符的单条不缓存）。正文和展开思考自然增加页面高度，不拥有独立的纵向滚动窗口；文字选择由聊天列表与悬浮窗的外层 `SelectionArea` 统一承载，`AssistantMarkdown` 不再自带选择区，因此可以跨气泡、跨块连续选择；回复按钮复制完整原始正文，消息动作面板另提供“复制内容”。

主聊天对已完成轮次中达到 4,000 字符的正文复用整篇 AST，并将顶层块切片直接交给外层聊天 ListView 按可见范围构建；首尾圆角、底色和整条回复复制入口保持连续。普通轮次改为列表项进入可视范围时才构建，不再在每次控制器通知时构造全部气泡。流式轮次仍在活动区域更新；单个超长段落、表格、展开过程和浮窗的整体布局成本仍需按设备样本测量，不能用限高窗口代替优化。

回答正文可包含四类结构块，均只接受受限数据或受限语法，不执行模型提供的任何代码：

- `missionbook-chart`：柱状图与折线图。AST 缓存只提升该语言标记且不超过 4,096 字符的代码块；解析器只接受 `bar` / `line`、最多 12 个数据点及受限标签、单位和数值。
- `missionbook-flow`：流程图。最多 12 个节点、24 条连线，标识限定字母数字与下划线且不超过 16 字符，形状仅 `rect` / `round` / `diamond`；连线必须引用已有节点且不允许成环，布局按最长路径分层。
- 数学公式：行内 `$...$` 与独占一行的 `$$...$$`，由自实现的常用 LaTeX 子集解析器渲染成分式、根号、上下标、希腊字母与矩阵等结构；未知命令按原样文字保留，结构不完整或超过 4,000 字符时回退为可选择原文。
- 代码块：显示语言标签、提供复制入口，并做轻量词法着色（关键字、字符串、注释、数字、标点），超过 20,000 字符不做着色。

无效结构一律以可选择文本回退；模型输出的 HTML、脚本或任意绘图代码不会执行。流式阶段共用 Markdown 渲染器；结构块满足校验后即可显示，未完成或无效内容按文本回退。主提示词同步说明四类结构块的格式与限制。

应用内助手快捷入口提供文字和语音：手机快捷模式圆按钮为 56dp，入口上方留 4dp 间距，保持至少 48dp 触控面积。输入区加号菜单只提供拍照、添加图片和添加文件；上下文面板承担手动压缩及实际用量查看。预算环点按和长按都打开同一个主题化图表面板，不以纯文本 Tooltip 显示整份统计；读屏语义仍包含预算和会话用量。预算、缓存率和异常状态使用全局颜色、字号与紧凑统计行。跨应用悬浮入口在助手设置中开启。应用内不再提供页面截图入口。

Android 和 Windows 的跨应用悬浮窗通过 [AssistantWorkspaceBridge](../../../../lib/data/assistant/assistant_workspace_bridge.dart)接续当前会话，图片、录音转写、回复和确认留在悬浮窗。手动截图凭票据回填原草稿；选择“打开完整会话”后由 AppShell 消费入口，并进入同一个 DetailPaneController 右栏。开启使用感知后，前台应用名与估算时长可用于本轮悬浮提问，回合结束从活跃上下文撤下。后台提醒只走本地规则。见 [Android 平台资源](../平台资源/README.md#android-跨应用助手)和 [Windows 桌面助手](../平台资源/Windows桌面助手.md)。

## 附件选择与截图交接

Android、Windows 和 Web 的聊天选择器支持批量选择。每条消息最多 12 个图片或文本附件，合计最多 24 MiB；单张发送副本保持最多 4 MiB，原图选择最多 20 MiB，超过发送大小时沿用用户确认压缩流程。文本大小、编码及合计字符限制保持由 `AssistantAttachment` 和输入区校验。批量处理按顺序读取，整批超限或处理失败时保留原草稿。自定义头像继续单选。图片草稿以 48dp 方形触控区显示 40dp 缩略图，不另占删除按钮和文件名宽度；点按打开预览，预览右上角提供移除操作，文件名在预览和读屏名称中保留。

截图加入草稿通过 `AssistantController.addCapturedAttachment` 通知已经打开的聊天页，页面本地附件修改同步到控制器。AppShell 的 DetailPaneController 持有实际聊天 Route 并按稳定身份恢复已有会话；只有独立预览没有详情导航容器时才使用根 Navigator。AppShell 在消费截图期间再次收到截图通知时排队再消费，确认成功交接后才向原生确认删除缓存。全局、对象、指定会话和新会话切换、删除和重命名由 `_AssistantSessions._navigate` 串行执行，并通过 `_changingConversation` 阻止切换期间发送。恢复对象引用或配置失败时关闭刚打开的运行时会话，退出时等待进行中的切换完成。

## 会话创建与提示词

点击新会话或首次进入某个对象的助手，只切换到空白草稿，不写 assistant_sessions；首条有效文字或附件发送时才创建持久会话。重复点击新会话不新增历史。全局和各对象的草稿按 draftKey 隔离；创建后页面切换到会话编号，语音气泡显式接续本轮消息的身份。删除持久会话会同时回收该会话编号下的文字与附件草稿；旧页面在删除完成后的延迟保存不得复活该编号，未删除会话的草稿继续保留。发送准备失败时如果用户已经输入新草稿，原内容进入该草稿身份下的未发送内容队列，可在输入区恢复；不覆盖新输入。附件选择固定原草稿身份，选择完成时若已切换会话，则加入原会话草稿并提示。对象已删除或不可读时显示关联失效提示，后续请求不继续使用旧对象引用。打开另一个持久会话时清除上一会话遗留的错误提示和本地日程暂态。

首条输入在预检或上下文准备阶段失败且未保存用户消息时，清理本次新建空壳。用户消息已经保存后即使模型失败，保留真实历史供重试和恢复。既有历史不批量删除。

任务详情、任务执行、目标详情和记录列表页使用应用内 `AssistantSurface` 提供快捷入口；记录页根据 mission / goal / node 来源绑定对应会话，助手输入区仍负责选择相册图片、相机拍摄或文字/语音。该入口仍是 MissionBook 窗口内的 Flutter overlay，不代表跨应用悬浮或系统截屏。

主提示词独立由 assistant_prompt.dart 组合：愿望可触发主动分析与规划，先利用已有信息，自主拆解与估时，只问影响决策的关键问题；计划用 PLAN/EXECUTE 区分待决定提案与已委托执行，宿主保留原权限并控制提案确认，详见[主动规划与表达策略](主动规划与表达策略.md)。事实、用户声明、材料、模型评价与掌握分别处理。恢复历史时沿用当前提示词及用户角色设置，不改写历史消息。

规划模式在建立目标与阶段节点后只编排近期 1–2 周（首轮默认未来 7 个日历日，实时调整使用 14 天 `adaptive` 窗口，续排使用 `rolling` 窗口），其余远期节点保持轮廓。`planMissions` 支持 `CREATE`、`RESCHEDULE`、`UPDATE`（就地调整未开始任务名称/目标/步骤/排期）与 `SKIP`（跳过或取消已被超前完成覆盖的未开始任务并释放固定时段）。应用层在提案准备、编辑后检查和提交复核时校验日期、任务归属与 `basis` 评价版本；普通助手入口没有窗口，用户明确要求跨周时继续可用。实时重排结合最近已结束任务的评价与提交内容、未来排期及 `UserPlanningProfileBuilder` 提供的近 14 天客观执行画像（完成率、日均专注时长、耗时偏差比 `durationBiasRatio`、高频失败原因）和五层记忆上下文做判断，不编造评价，冲突时以真实任务、事件与日程为准。`createGoalOutline` 与 `planMissions` 的工具描述只解释默认值与恢复方式，不是范围事实来源。

任务结束后的主动编排采用置信度门控与多端轻量闭环：`ProactivePlanner` 结合 `UserPlanningProfileBuilder` 与未来 14 天 `planningReview` 输出 `decision`（`none` / `direct_plan` / `micro_question`）。进度正常且未来排期充足时返回 `none` 并由 `ProactiveOrchestrator` 调用 `expireById` 静默过期；高置信度、零冲突的 `direct_plan` 在完全权限（`AssistantPermissionMode.full`）下由 `tryAutoApplyProactivePlan` 自动落库并通过 `appendProactiveExecutionToSession` 原子写入会话，向用户推送带「撤销本次调整」（`undoProactiveAutoApply`）的通知与回执；非完全权限则展示就地「一键应用」（`applyProactivePlanInPlace`）或快捷回复卡片，并在选择快捷回复时继续携带 `proactive_draft` 上下文。轻量触达通道包括：任务执行结束未完成原因 1 键 `ChoiceChip`、`TodayPage` 与 `MissionReviewSection` 就地应用卡片、Windows/Android 跨应用悬浮窗 `proactiveNotice` 动作气泡，以及 Android 系统通知快捷按钮（`proactive_apply` / `proactive_undo` / `proactive_dismiss` / `proactive_reply_i`）。

`createGoalOutline` 的成功回执在既有 `ok`、`operation`、`goalId`、`title`、`nodeCount`、`references` 之外新增只读字段 `nextStep`，固定为 `AssistantGoalOutline.nextStep`：首轮只使用 `planMissions` 安排未来 7 个日历日的任务，其余节点保持轮廓；后续有任务评价时据此滚动安排，暂无评价时应说明并依据目标和当前任务事实提出计划。该字段只补回执语义，不参与导入校验，导入失败仍走原 `outline_rejected` 与恢复流程。

## 偏好与失败恢复

角色名称首次使用默认“书祺”；已保存的自定义名称继续沿用，缺少名称字段的旧配置按当前默认名称读取，不改写已持久化配置。

角色头像由 [assistant_avatar.dart](../../../../lib/presentation/assistant/shared/assistant_avatar.dart) 的 `AssistantPersonaAvatar` 统一显示。默认 `spark` 选项展示 `assets/branding/shuqi-avatar.png`，设置页名称为“书祺”；书页和指南针仍显示各自图标。中央入口按可用宽高的较短边等比显示头像，手机入口为 56dp，平板侧栏受限时保持正圆。设置摘要、角色选择和语音气泡标题复用同一组件；录音、生成及打开中的状态继续由入口显示对应状态图标或进度。

“角色与风格”位于助手设置首项，折叠摘要用 48dp 头像预览当前名称与风格；“操作权限”复用设置卡片与折叠行，默认收起并显示当前模式，展开后选择，随底部保存提交。角色的名称、称呼及定位/表达字段按内容宽度和字号自适应排列。头像选择复用 `AppSelectionOption`，手机最多两列；选中使用浅绿底及勾选。输入正文沿用 `bodyLarge`（14），说明与选项沿用 12 号文字，区块标题为 14。

自定义头像复用跨平台 `pickAssistantAttachment(image: true)` 选择图片，由 [assistant_image.dart](../../../../lib/application/assistant/assistant_image.dart) 的 `prepareAssistantAvatar` 校验像素、处理方向并居中裁成 192×192 PNG。缩略图通过 `AssistantPersona.customAvatarBase64` 随角色设置原子保存到现有设备安全存储；预览、选择取消及处理失败均不写入配置。选择内置头像或恢复默认会清除该字段，保存后更新中央入口、设置摘要及气泡标题。旧配置缺少头像字段时使用内置选择；损坏头像字段单独回退，其他有效角色字段继续读取。头像组件只在图片内容改变时重建 `MemoryImage`，解码失败时回退内置图标。角色提示词组合名称、有效定位正文、有效回答风格正文及称呼字段。角色定位与回答风格各有六种预设，支持最多 2000 字符的自定义正文；选用预设时清除相应自定义覆盖。customRole 与 customReplyStyle 随现有角色 JSON 保存，旧配置缺字段沿用原预设，损坏的自定义字段分别回退。

自动总结范围为 mission、node、goal；memory 为独立的后台提取范围，可由设置开关关闭；关闭后不排新抽取，已有记忆仍检索并注入。记录没有独立 AI 摘要。偏好读取失败时保留最近成功快照或初始默认快照，显示错误和重试入口；实际自动取任务暂停，避免在不知道用户设置时发送数据。

角色与风格区以两条统一设置行打开编辑页，预填当前正文，可选择预设继续改写。顶部感叹号打开写法参考，示例和 AI 提示词分别可复制；编辑完成交回草稿，由设置页统一保存，离开时保留丢弃确认。实际模型请求使用有效正文，已有和重开会话均生效。

## 摘要来源与层级

```text
任务执行中的记录 / 照片
  → RecordsPage(missionId) 保存 Record + 任务 Evidence 内容快照
  → END 事件提交后排队 mission 总结
    → 任务事实 + 有效材料快照 → 任务评价
      → 节点总结：直接任务总结 + 子节点总结
        → 目标总结：直接任务总结 + 根节点总结
```

执行中的材料保存只写业务事实，不启动任务 AI 总结；首次自动任务总结以 END 为门槛。任务结束后的材料补交、修正和任务事实更改会使任务总结重新排队。直接关联目标或节点的原始记录仍可在记录列表浏览，但不进入节点/目标 AI 摘要；分层摘要只消费任务与子节点的摘要，避免把原始记录重复放入上下文。助手设置中只配置任务、节点和目标三层自动总结。

提交 END 后，自报任务进入「执行记录」，有材料流程的任务留在「执行记录与材料」。这两个完成页面与任务详情共用 `MissionReviewSection`，按已派生的 `closed` 或 `evidencePending` 阶段展示同一任务的 `AnalysisPanel(AnalysisScope.mission)`。面板显示待分析、失败或已有评价，订阅 `analysis.changes` 就地刷新，并提供手动生成入口。有关联目标时可按本次评价打开后续计划的助手草稿，待补材料时提示依据不完整。独立任务提供「复盘与下一步」。缺少记录作用域时隐藏内联评价，缺少助手作用域时隐藏内联复盘操作。

目标详情的 AI 总结卡在 `AnalysisPanel` 后提供「根据最近评价调整下一周」。目标与任务入口通过 `openAssistant` 打开对应对象会话，空输入框填入可编辑指令，由用户发送。现行自动分析队列以发布评价为终点，滚动排期仍由会话内的 PLAN/EXECUTE 提案与授权处理。首周与下一周的宿主窗口与应用层校验、只读评价读取和确定性计划身份已实现并自动化验证；评价完成后自动生成待确认提案已实现并自动化验证（脚本模型），由 `AnalysisService.onPublished` 触发且不写任务；滚动排期仍由会话内的 PLAN/EXECUTE 提案与授权处理，由用户从目标或任务入口触发。

显式手动请求表达本次意图，可在偏好读取失败时处理。领取任务时自动范围为空仍允许 manual 任务，不能把读设置失败写成用户关闭所有开关。设置重读成功后恢复正常范围；主会话占用模型时后台队列暂停取下一项。

## 模型请求的生命周期

后台分析、主会话工具内的按需分析、连接检查分别登记取消令牌。主会话开始立即抢占后台分析，停止主会话取消其按需分析，关闭控制器取消所有在途网关请求。控制器直接通知状态变化，不再依赖 200ms 轮询。

分析默认 60 秒、连接检查 30 秒；取消等待覆盖图片读取及模型响应，结果返回后再次校验令牌。迟到成功不能返回，迟到异常有接收端；finally 释放超时定时器和注册表连接。后台抢占作为 AnalysisInterrupted 交回持久队列，超时是失败，可以按队列策略重试。分析仍只携带本次来源，不附带主会话、记忆或工具。

显式配置独立摘要模型时，切换主模型保留摘要选择；默认摘要才跟随主模型。文字分析使用独立摘要模型，图片分析使用主模型能力。按需分析输出为 `min(profile.maxOutputTokens, 2000)`，连接检查为 `min(profile.maxOutputTokens, 64)`；请求前估算文本、图片、输出预留与 headroom，超预算直接拒绝。分析和连接检查只接受 completed、无工具调用且非空正文，截断或空响应不给成功回执。模型预算与生命周期专项已通过，真实供应商对最终实现的复验未执行。

总结队列保留 10 秒轮询：analysis_triggers.dart 在 SQLite 写事务内排待办，失败任务还受 available_at 控制；只监听页面通知会遗漏这些入口。轮询只领取满足条件的任务，不把空轮询当作模型请求。

## 流式输出与重建边界

模型逐 token 推送时，`AssistantController.liveActivity` 只承载当前请求的正文、思考与请求身份；只有正在生成的轮次订阅它，输入区、会话列表和已完成消息只在消息、工具、会话或运行状态变化时重建。`_refreshSnapshot` 先比较 `AgentSession.transcriptLength` 与 `lastTranscriptMessageId`；只有消息数量或最后一条编号变化时才读取新的不可变 `transcript`，纯文本增量不复制整条历史。控制器随后直接持有该不可变快照，不再在每次公开读取时二次包装。

当前轮次使用稳定的请求序号及连续块分段身份，实时内容与正式消息共用轮次组件。思考与过程的手动展开状态通过 PageStorage 保留；展开内容暂停主聊天跟随，重新滚回底部后恢复。页面按草稿身份记录切换前的阅读位置。生成正文和思考使用相同 Markdown 渲染器，主题样式和未变化的节点可复用。

主应用聊天按时间顺序从顶部向下构建消息，短会话首屏顶端对齐；跟随最新输出时滚至最大滚动范围，用户主动离开最新位置后保留阅读位置并在有新输出时提供返回入口。Windows 悬浮聊天仍使用反向列表，`AssistantOutputScroll.isAtLatest` 按列表方向判断最新端。

## 回到前台与输入区

`App.didChangeAppLifecycleState` 在 hidden/paused 通知 `AssistantController.setForeground(false)`，resumed 通知 true；切后台保留健康模型请求，语音单独取消。返回前台后，在当前运行期间每隔 `resumeGrace` 对比消息、模型尝试、正文和思考快照；有进展、待确认或工具执行时继续观察，没有进展则请求取消并提供“继续本轮”。重复前台通知不会撤销仍有效的检查，新发送、继续和关闭会取消旧检查，运行结束释放定时器。已开始的业务工具仍等待真实结果，不能通过清空忙碌状态冒充完成。

聊天点麦克风开始，录音时操作区仅显示“取消 / 完成”，完成只转成可检查文字，再由用户另行发送。按开始录音前的光标或文字选区插入/替换，保留前后原文。准备、录音及转写期间取消均恢复原稿与光标；系统后台取消也同步恢复保存的草稿。页面始终响应共享语音控制器的忙碌变化，只有当前页面发起且尚未完成/取消的录音才回填文字，迟到结果不能覆盖后续编辑；系统后台取消完成后重新计算发送按钮。没有已持久会话时也发布状态刷新，避免准备失败后保留旧按钮状态。消息生成状态只显示进度，停止入口集中在输入区；无输入区的语音浮窗保留自己的停止入口。

进入文字聊天只连接共享语音控制器，不预热离线识别模型；用户首次录音时才按配置准备后端。控制器的 `close()` 会取消录音并等待语音服务释放本地后端；同步 `dispose()` 只启动同一关闭流程，调用方可选用 `close()` 等待完成。聊天图片按 data URL 复用 `MemoryImage`，进程内缓存限制为最多 24 项和 12 MiB；超限单张图片可显示但不进入缓存。

总结读取子项时先批量查询子项事实、任务和最近总结，再按 SQLite 参数数分块；500 个直接子项的隔离审计从 1,505 次 SELECT 降至 7 次。此数字描述固定审计夹具的查询数，不代表所有目标形状或设备耗时。会话日志计数由读取所有序号改为 `MAX(sequence)+1` 聚合，避免打开时为计数额外传回整列数据。

## 思考程度

档位词表是 `ReasoningEffort` 的 off、minimal、low、medium、high、xhigh、max，显示文字由 `assistant_reasoning_display.dart` 提供；**某个模型提供哪些档位由模型自己的 `reasoningEfforts` 声明决定**（见“多服务模型目录”）。`AssistantSettings.reasoningEfforts` 按模型配置编号保存用户在输入区选中的档位，`SecureAssistantSettingsStore` 写入设备安全存储中的 `assistant_reasoning_efforts`，不改任务数据库或凭据内容。

```text
模型参数页声明档位 → 目录 → ModelProfile.reasoningEfforts
输入区选择 → AssistantController.setReasoningEffort → 配置协作者
  → AssistantSettingsStore.saveReasoningEffort → 重读偏好
  → 当前 AgentSession.configureGeneration(thinking: effort)
  → AgentLoop → ModelRequest.reasoningEffort → 协议编码器按声明拼写发送

新建 / 重开 / 切换模型 → 应用该模型仍提供的已保存档位，否则用模型默认档位
```

运行中禁用更改。已保存的档位若不再被模型提供，则改用模型默认档位；模型声明变更后会话里残留的旧档位在挂载会话时被改回。切换模型时 agent_core 的 `models_changed` 会清掉会话里的档位，避免把上一个模型的档位带到新模型。主会话的生成设置沿用 agent_core 日志持久化，不通过新增消息模拟参数。服务实际接受的档位及效果依供应商而定，界面不将本地保存成功当作供应商能力验收。

输入区的快捷菜单只列出当前模型声明的档位，模型只提供一个档位时整个入口隐藏（一个只有单项的控件会让人误以为有得选）。菜单沿用 MenuAnchor 和 MenuItemButton 的原生键盘、焦点和关闭行为；默认内容宽度 128，外层留白 4，单项最小触控高度 48，按字号和视口约束调整。

### 思考与工具过程

本地原项目 `/root/Working/deepseek-harness-master` 的 `packages/client/ui-chat/src/client/chat/ReasoningRow.tsx`、`ReasoningContent.tsx` 与 `ChatGroupSeat.tsx` 作为展示参考：思考使用次级文字的一行预览，完整内容按需展开；同一轮的思考与工具归入过程，最终回答独立。本项目沿用自己的颜色、字号和最小触控规范。

`assistantTurnParts` 按 AssistantMessage 和内容块原顺序引用位置；`assistantTurnSections` 仅合并同一请求中连续的过程块。主聊天和浮窗共用 `AssistantTurnContent`，按请求依次呈现思考、工具、中间说明和回答，不把后续请求的过程提前到已有回答之前。生成期间过程可展开，待确认、失败、未知操作自动展开；用户手动展开思考后，结束不会自动隐藏该过程。过程和思考均不设内部纵向视口。

`request_failed` 保存当前正文请求的部分正文、部分思考及重试信息；SessionState 将它投影为 `InterruptedModelAttempt`，主聊天与浮窗按所属用户消息及请求位置显示“本次输出未完成”。该列表独立于 transcript/contextMessages，重开会话可回看，但不会作为已完成消息回传模型。结果未知的工具继续按真实回执核对，不能借重试重放写入。

浮窗的单项工具入口通过 initialOperationCallId 打开主对话，自动展开所属过程及该项结果，避免新增分组后再次逐层展开；一般打开对话仍使用默认收起规则。

`AssistantThinking` 默认收起，使用无卡片边框的一行预览和 12 号文字；完整内容通过紧凑 Markdown 展开，标题也保持次级层级。只有思考没有正文的消息也保留，签名不呈现，不为未返回的思考补写内容。

```text
用户输入 → AssistantMessage.content 原顺序
  → ThinkingBlock → 思考行
  → ToolCallBlock → 真实操作状态与回执
  → 下一条 AssistantMessage 的 ThinkingBlock → 下一段思考行
  → 最终 TextBlock → 过程外的回答正文
```

`SessionActivity.requestSerial` 在每次正文模型尝试（包括工具后的再次请求、重试）递增，`modelRequestRunning` 从请求开始持续到完整消息接收或失败，`turnUserMessageId` 将快照绑定本次用户输入，恢复时沿用原用户消息。只有当前运行且当前模型请求在途才展示流尾，完整消息接收后立即转为原消息块；失败或取消后的未完成内容由独立展示投影保留；不再按字符串内容相等判重，因此相同文字的后续思考不会被此前请求吞掉。这些是内存展示快照，不新增持久化状态；原消息、工具结果、签名和模型回传保持不变。

## 工具与生命周期约束

`setRecordOwnership` 在仓储写锁内检查来源记录，不存在或已删除时，在写入前以带记录编号的参数错误拒绝；工具返回 `invalid_input`，模型可以继续处理本轮。真正执行异常仍保留 `outcome_unknown`，按已提交的操作回执核对，不能把所有 `StateError` 都当成未执行。旧会话已保存的未知结果不会因修复自动改写，无可确认回执时仍保留核对状态。

普通写操作已完成或已取消后，AssistantOperationCard 默认呈现单行展开摘要：18 状态图标、12 字号的操作/对象名称和状态，最小触控高度 48。整行展开后展示原输入摘要、历史补记明细、对象入口和返回数据，去除默认铺开的两个独立详情标题及重复底部留白。待确认、运行、失败和结果未知仍保留原操作内容及确认、编辑、取消和核对入口；查询结果与专用排期卡继续使用原组件。返回数据保留非对象 JSON 和纯文本的原文回退；长 JSON 初始展示节选，可展开完整数据。只读查询确认显示完整参数。工具详情的展开状态可按调用编号保留。这些展示不修改操作状态、执行或回执。

工具的读写属性由实际注册的 `AgentTool.readOnly` 提供，准备和权限判断共用该属性；注册时拒绝重名。记忆保存由事务做主题消解并返回 NOOP / UPDATE / ADD / BLOCK 四态与 reason，每次实际变更追加 memory_versions。同主题正文不同时：原条目未被用户编辑则保留原事实、新说法以未验证条目并存并带 keptId，原条目已由用户编辑则保持原样；用户显式更正必须带 id 与同会话 getMemory 清单的 selectionId/itemId；宿主从持久清单固定 14 字段版本快照，模型不回传整段旧正文，读取后已变化则拒绝覆盖。墓碑按条目或同范围相同内容匹配，不能因来源相同阻止无关内容。后台提取只接收带用户原文引用的陈述、偏好、习惯并写 stated，不写未验证观察。五层语义、主题别名、评分与预算见[长期记忆](长期记忆.md)。保存记忆时须显式登记同义别名；装配器与检索查别名，不能据单次真实 B 的上下文命中宣称通用同义消解。通用 save 派生同步、所有 certainty 的 basis 门控与 usage 召回/注入记录已有代码和定向测试。旧摘要回放、连续安全摘要，以及 getMemory、saveMemory、manageMemory、getOperation 的旧参数、结果与恢复通知失效已完成本机回归；真实模型和 Android 模拟器结果及能力边界见[收尾复验](../../../审查/2026-11-13-长期记忆本机复验.md#接续收尾)。原始聊天记录与回执仍可回看。

`getMemory` 按相关性、确认程度、目标亲和与时间衰减排序，将本页编号、对象和版本作为固定选择保存，默认20条，可指定最多100条；任何 AI `saveMemory(id:...)` 更正都必须引用同会话清单的 selectionId/itemId，不能回退到准备阶段重读的最新版本；新增记忆不能带更正清单。`manageMemory` 当前支持批量忘记，执行时校验所属会话、持久化用户消息和全部对象快照，变动时整批零写入。回执默认展示20条，`getOperation` 支持分页读取记忆清理和历史补记回执。选择快照和回执保存在现有操作回执表，不使用正式数据做测试。自然语言授权意图目前依赖主模型遵循提示词；来源消息存在本身不能证明用户确已授权。记忆保存、合并与恢复尚未合入 `manageMemory`，其他业务工具也尚未接入统一结果和回执查询。

`completeHistory` 固定目标及日期范围内的候选与跳过任务，可选 `afterDate`（含当日）缩小起始范围，事务内重读整个范围，任何范围或对象变化均回滚；回执分别列出已取消、已结束、强制材料及可选材料等跳过原因。零候选仍保存统计回执；模型默认收到前20项跳过明细，可用 `getOperation` 读取余下页面。补记依据要能关联本会话用户原话，但原话匹配本身不证明语义授权。

`planMissions` 接受最多100项，新建与改期共用整份事务；固定时间的一批冲突候选由一次查询读取，计划内冲突另带对方条目编号。冲突时不改变任务或排期，保存阻塞回执及完整冲突明细；成功和阻塞回执默认只返回20项，可通过 `getOperation` 分页。校验或准备失败的错误消息带具体 itemId 和 missionId，指出是哪一条。批量改期准备按编号批量装配原任务。单条旧工具与重做尚未收敛到该入口，也尚未提供可用时段候选。

工具目录、确认及执行使用同一组名称，不再注册隐藏别名；目标、任务、日程统一使用 getGoal / getMission / getSchedule 与同一读取契约，扩展能力不替换查询工具。权限只使用 AssistantPermissionMode 三档配置，删除旧布尔开关和读取适配；首装没有配置时沿用当前完整权限策略，但已保存的非空损坏值必须显式报错，不得静默落到完整权限。凭据状态按模型分别保存，当前模型状态由配置派生。操作回执需匹配命令类别与目标，材料回执还核对来源记录。模型配置只接受 credentialKey；摘要会话使用当前消息引用格式，旧格式报错并保留原数据。

页面 state 统一释放文本、滚动和语音对象；控制器关闭会话订阅、事件流及模型资源。协作者共享所属对象状态，不创建重复 ChangeNotifier 或新的数据库连接。错误映射保留短中文业务原因，其他错误显示相应操作的重试提示。

## 2026-11-03 实际使用修复

会话写租约仍为 30 秒。`DriftSessionStore` 追加日志时在写事务内检查 writerToken；后台暂停定时器后，原持有者若未被接管可以继续写入并续租。续租也以 token 为条件，不因时间过期永久锁死；另一窗口接管后旧 token 仍被拒绝。`AgentSession.needsReopen` 表明存储失败，下一次发送先关闭旧句柄并重读持久日志；未知工具结果仍必须核对，不能自动重放写入。

助手新增 `manageMissions`，与页面共用 [任务维护入口](../任务与材料/README.md#任务维护与撤销历史)。action 为 cancel/delete/reset，支持 missionIds、goalId、beforeDate、phase；没有范围时必须显式 all=true。reset 只撤销已有 END 报告的误标任务（closed/evidencePending），reportPending 不可撤销；用户认可原结果想重做时用 retryMission，提示词已写明两者意图判定。准备时固定整个范围、完整事实及指纹；确认遵循现有三档权限，提交时事务重读范围，变化则整批拒绝。回执按 20 项返回，`getOperation` 可分页；结果未知按同一操作编号核对回执。缺失任务或 reset 遇到未结束任务时，错误列出具体 missionId（必要时带标题），不只报告批次失败；cancel 的跳过项继续由回执 skippedIds 表达。删除是物理删除，不进入回收站。自然语言授权仍依赖模型遵循用户意图，不能把 all 字段本身当作授权证明。

`getGoal` 默认只返回当前层的直接子节点和直接任务，指定 `node` 逐层深入，`mission: '*'` 才分页读取整个子树。`getMission` 的列表项返回阶段、时间安排、材料要求和摘要；指定任务只返回方案概览、材料数量与 `details` 入口，不再内联执行历史、失败原因和材料索引，需要时按 `details` 调用 `getMissionContent` / `getMissionRecords` / `getMaterial`。筛选链先按日期、目标、节点和标题取候选编号，再批量装配事实并派生完整 `MissionDetail.phase`；summaryOnly 返回整个筛选范围的精确 total 和 countsByPhase，items 固定为空。普通分页的本页 items 与全量统计分开表达，nextOffset 继续读取。读取不再累计字符预算，单次查询由页大小和分段上限约束，上下文接近预算时由自动压缩处理。`getMissionRecords(section: revoked)` 与 `getMaterial` 可以追溯已撤销的历史材料，结果标识不参与当前阶段或评价。

记忆 basis 须逐字引用本轮最后一条用户消息的连续原文，不含此前对话，保留换行和标点，不能拼接或改写；content 可概括。本轮将 AI save 的强制依据扩大到所有 certainty（stated、inferred、unverified），工作树已有校验调整，最终测试待回填；撤回旧的“仅 stated 强制”说明。observation 固定未验证，带 id 的 AI 更正必须 stated。失败提示区分记忆保存与执行报告。saveMemory 一次一条；批量清理使用 manageMemory 的 selectionId/itemId，手动编辑与后台反思另有入口。

聊天在 Android 和 Web 的附件菜单显示拍照，复用 PhotoCapturePanel 的预览、重拍与相机生命周期；拍照失败时可改选文件。照片确认后进入原消息草稿，不直接发送。拍照和系统选图共用超限压缩确认：原图最多 20 MiB，超过发送上限 4 MiB 时用户可选压缩副本，保持原文件；CPU 压缩在独立任务运行，检查像素上限、纠正方向、按尺寸缩小并转 JPEG。多帧图压缩只取第一帧。仍保留每条 12 个附件、合计 24 MiB 以及发送前预览和取消。文件读取、压缩和总量错误不会清空草稿。

记录详情只展示原始文字和附件，不单独调用模型。关联任务时提交快照；任务总结按快照分析文字与图片，不读取记录之后的修改。直接记录归属仍用于记录筛选和列表展示，不作为 AI 总结来源。

## 独立设置与工具时间输出（2026-11-03）

助手设置通过统一设置行进入 AI 模型、语音输入、联网搜索、自动总结、AI 日记本和数据备份。“自动总结”页的“自动整理对话记忆”即时独立保存，任务/节点/目标开关仍点“保存设置”；关闭新抽取不关闭已有记忆使用。日记本的“目标范围（含全局记忆）”是浏览筛选，手动新增目前为全局，更正保留原 goalId，不因筛选而改绑。聊天预算圆环打开“上下文与用量 → 压缩早期对话”，忘记与备份的完整待验收路径见[长期记忆](长期记忆.md#用户体验与待验收路径)。模型子页只保存模型、思考和凭据，语音子页只保存语音配置与独立 Key；主设置只保存角色、称呼、风格与权限。子页等初始化完成后再建立表单，各自校验、显示保存结果并保护未保存草稿。Key 可显隐，读取状态仅显示已配置，不回填安全存储中的密钥。联网搜索说明明确搜索词会发送给 Tavily、网页读取请求会发送给目标网站；该告知不改变工具权限或现有网络限制。

语音页保留离线模型检查、下载、取消及错误重试；转写模式说明录音去向。App 装配独立试用控制器工厂，试用页新建并拥有实例，离开或切后台释放录音；识别结果不写聊天、不创建会话。测试使用注入的语音实现，不能据此声称真实人声识别通过。

软件设置与助手设置都进入 DataBackupPage，共用完整备份的范围说明、导出与导入恢复。恢复由装配层关闭旧助手和分析队列，完成后重新建立工作区；具体格式、事务及附件边界见[数据备份与恢复](../数据备份与恢复/README.md)。

```text
业务查询 / 写回执 / 扩展工具 / 未知结果恢复
  → AssistantToolResultFormatter（仅成功 JSON）
    → 已知时刻字段：毫秒或含时区 ISO → ISO 8601 + 明确偏移
    → 条目 timeZone / timeZoneId 优先，子项继承；默认产品排期时区
    → 查询附 timeContext：本次时刻、今天、默认时区、日期和时长约定
  → AgentLoop 持久化结果 → 模型
```

日历日期、编号、版本、数量、秒/分钟时长不转换。材料/任务/目标索引、嵌套总结及撤销历史同样处理；错误和非 JSON 输出保留。数据库、原回执与业务日期过滤不修改。读取量由分页、分段和自动压缩约束，不累计字符预算。无效条目时区使用 UTC 偏移，避免格式化令已成功操作变成失败；真实夏令时由 timezone 数据计算。

## 上下文压缩与 token 预算

[ContextCompactor](../../../../packages/agent_core/lib/src/context/context_compactor.dart) 和 [TokenEstimator](../../../../packages/agent_core/lib/src/context/token_estimator.dart) 负责本次请求预算。输入估算按实际协议中的系统提示、消息和工具定义计算，排除输出额度等请求控制参数；历史回答和工具结果在下一次请求中属于输入。

```text
上下文总窗口 − 本次输出预留 − 安全余量 → 可用输入预算
实际请求输入估算 ≥ 可用输入预算 × triggerRatio → 压缩旧历史
摘要 + 保留消息 + 系统提示 + 工具定义 → 重新估算并校验可用输入预算
```

自动与手动压缩均使用当前会话的输出额度和请求设置，摘要分块另按摘要模型的输出额度预留空间。输入区圆环按可用输入预算计算比例，提示分别显示输入估算、可用输入、输出预留与总窗口；默认按可用输入的 80% 触发自动压缩。轻触圆环打开上下文与用量面板，除预算外还展示会话累计、缓存命中率、最近一次正文请求和手动压缩入口。

服务端实际用量通过 `TokenUsage` 保存：`inputTokens` 是包含缓存读写在内的总输入，`cachedInputTokens`、`cacheWriteTokens` 和 `reasoningTokens` 分别是输入/输出中的子集；`cacheReported`、`reasoningReported` 区分“供应商报告了 0”和“供应商没有报告”，不能把未知当成 0。Chat Completions 解析 `prompt_cache_hit_tokens`、`prompt_tokens_details.cached_tokens` 和 `completion_tokens_details.reasoning_tokens`；Messages 解析 `cache_read_input_tokens`、`cache_creation_input_tokens` 及可选的输出推理桶。

`SessionState` 回放日志中的 `usage_reported` 形成 `SessionUsage`：全部尝试（含摘要与重试）累计总用量，正文请求单独累计；只有全部正文样本都报告缓存时才标记 `cacheComplete`。命中率按 `cachedInputTokens / inputTokens` 计算；正文样本不全时仍可显示带“仅已报告请求”标注的样本值。重开、导入和分支通过同一日志回放恢复，不新增数据库表或迁移。

输入区圆环仍用本地估算决定压缩与预算；提示另外显示会话累计、正文缓存命中率以及最近一次正文请求的供应商输入和缓存命中。估算不等于精确 tokenizer 或账单；原始会话日志、工具完整组和供应商原始用量保留。DeepSeek 的前缀缓存是自动的，关键优化是系统提示、工具 schema 和历史消息保持追加式稳定，不需要新增 cache key。[真实缓存 E2E](../../../../packages/agent_core/test/deepseek_cache_e2e_test.dart) 使用环境变量门控验证每次后续请求都有缓存命中；[请求前缀测试](../../../../packages/agent_core/test/model_streaming_test.dart) 在本地锁定工具说明不重排、历史只追加。

节点菜单打开助手时临时选中该节点；取消快捷菜单会清除临时选择，随后普通入口按当前页面的任务或目标上下文打开。

## 系统入口与运行会话

~~~text
手动截图 → 原生票据 → 共享草稿 → 用户发送 → 原 Agent 会话
使用信号 [+ 已授权的帧] → AssistantSupervision → 正常历史中的助手提醒
用户确认 → 共享提案协调器 → 业务服务与事务 → 真实回执
显式打开会话、任务或记录 → MainActivity → AppShell 按身份交付
~~~

悬浮写入通常保持确认边界；主动编排在完全权限（`full`）下仅对零冲突高置信 `direct_plan` 自动落库并提供「撤销本次调整」回执（`undoProactiveAutoApply`），其余权限下均提供就地「一键应用」（确认后提交）或仅发送快捷回复进入会话调整，不直接绕过确认。主动判断不带写工具，提醒不替换运行会话或抢走草稿。今天、执行/详情、目标节点、悬浮窗动作气泡与通知按钮复用同一主动队列与控制器入口。任务完成及材料仍走原事务。详见[实施任务书](../../../设计/Agent能力升级/个人助手实施任务书.md)。

## 任务地点

`Mission.location` 是可选任务基本信息。助手的 `getMission`、`getSchedule`、`getMissionContent(location)` 可读取；`createMission`、`retryMission`、`updateMission` 和 `planMissions CREATE` 可写入。`RESCHEDULE` 只改变排期并保留原地点。

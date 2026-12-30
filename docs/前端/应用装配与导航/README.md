# 应用装配与导航架构

> Flutter 客户端从启动到首帧的应用装配、单工作区服务聚合、生命周期，以及主导航壳与页面路由组织。

## 目录

本模块暂无子文档。跨模块领域术语见 [术语](../../术语.md)；助手页面与入口细节见 [助手与总结](../助手与总结/README.md)。

## 模块职责

- **负责**：应用启动入口与诊断捕获、`App` 宿主与启动/引导/外壳三态切换、`_AppServices` 单工作区业务服务装配与释放、工作区生命周期（关闭/重建/备份恢复重连）、`AppShell` 主导航与右栏栈、外部入口（通知/悬浮球/桌面小组件）到页面路由的分发。
- **不负责**：任务/目标/记录的领域规则（属各业务服务）、助手对话与工具主流程（见助手文档）、平台原生通道实现（属 `data/` 与原生侧）、主题与设计令牌细节（属全局样式）。
- **边界**：装配层只创建并持有服务与平台能力，不写业务事实；页面通过 `AppShell` 获取同一份服务引用，不得自行创建控制器。`_AppServices` 关闭顺序决定释放安全：先停写（编排/桥接），再释放订阅与数据库。

## 文件地图

### 启动与装配

| 文件 | 职责 |
|---|---|
| [lib/main.dart](../../../missionbook-flutter/lib/main.dart) | 启动入口：`bootstrapMissionBook` 用 `runZonedGuarded` 先装 `DiagnosticReporter` 再 `runApp`；含 Android/Windows 无界面后台入口与 Windows 悬浮小窗入口 |
| [lib/app.dart](../../../missionbook-flutter/lib/app.dart) | `App`/`_AppHostState`/`_AppWorkspace`/`_AppState`/`LaunchNotice`：宿主与工作区桥接、启动→引导→外壳切换、`WidgetsBindingObserver` 生命周期、通知装配、备份恢复 |
| [lib/app_services.dart](../../../missionbook-flutter/lib/app_services.dart) | `_AppServices`：一个工作区的全部业务服务构造与释放；`_AppRuntime`：`ValueNotifier<_AppServices?>` 工作区生命周期（Android `mission_book/workspace_lifecycle` 的 close/open） |

### 导航壳

| 文件 | 职责 |
|---|---|
| [presentation/shell/app_shell.dart](../../../missionbook-flutter/lib/presentation/shell/app_shell.dart) | `AppShell`：compact 用底部胶囊、宽屏用左侧栏，四入口 `IndexedStack` 保页；`DetailPane` 右栏栈；通知 UI 动作、悬浮球/小组件/助手路由等外部入口统一分发到页面；订阅 `pendingRequestOpenRequests` 按 `service.find(id)` 的 target 路由待处理请求（operation → 助手会话、proactive → 待办箱、dsh → 开发模式、capability → 设置、recovery → 助手页提示） |

### 页面分组

| 目录 | 职责 |
|---|---|
| [launch/](../../../missionbook-flutter/lib/presentation/launch/launch_page.dart) | 品牌封面 `LaunchPage`，书页山林插画与引导共用。读取偏好和等待桌面工作区时用翻页指示，减少动效时保持静态 |
| [onboarding/](../../../missionbook-flutter/lib/presentation/onboarding/onboarding_page.dart) | 首次引导 `OnboardingPage` 与可选功能设置。手机主操作上移，平板与桌面沿用居中或双栏布局。Android 逐项回读，Windows 通知由用户手动核对，跳过精确闹钟 |
| [today/](../../../missionbook-flutter/lib/presentation/today/today_page.dart) | `TodayPage` 今日排期、日期切换、用量卡与创建/详情导航 |
| [me/](../../../missionbook-flutter/lib/presentation/me/me_page.dart) | `MePage` 我的/设置入口：云端账号状态与登录/注册、外观、数据备份恢复、应用使用、任务同步、关于、隐私 |
| [goals/](../../../missionbook-flutter/lib/presentation/goals/list/goals_page.dart) | 目标列表/详情/表单/大纲/批量导入（`list`/`detail`/`form`/`outline`/`shared`） |
| [missions/](../../../missionbook-flutter/lib/presentation/missions/history/mission_history_page.dart) | 任务历史/全量日程/详情/执行/证据/表单/记录工作台（`history`/`all`/`detail`/`execution`/`evidence`/`form`/`record`/`shared`） |
| [records/](../../../missionbook-flutter/lib/presentation/records/list/records_page.dart) | 记录列表/编辑/详情、分析面板、记忆与联网设置（`list`/`analysis`/`settings`/`shared`） |
| [attachments/](../../../missionbook-flutter/lib/presentation/attachments/photo_capture_panel.dart) | 图片选择/拍照等附件共享组件 |
| [assistant/entry/](../../../missionbook-flutter/lib/presentation/assistant/entry/assistant_launcher.dart) | 助手启动入口 `AssistantLauncher` 与统一右栏路由 `AssistantScope`（含可选 `voiceCall` 注入） |

### 平台条件装配

| 平台 | 装配内容 |
|---|---|
| Android | `TodayWidgetBridge`、`AssistantWorkspaceBridge`、`PlannedAlarmBridge`、`AppNotificationService`+`AndroidNotificationDispatcher`、`mission_book/device` 外部入口通道 |
| Windows | `AssistantWorkspaceBridge`（悬浮球/小窗/朗读开关）、`WindowsPendingRequestNotificationPort`、桌面退出 `AppLifecycleListener`；老用户跳过启动页等待并启用引导能力步骤；主题/字号/动效同步至原生悬浮层 |
| Web | 跳过原生提醒/小组件/引导权限，`_prepareLaunch` 完成后直接进入 |

## 页面背景与卡片交互

`AppTheme` 统一浅色和深色的页面背景、卡片表面、裁剪形状，以及悬停、按下和键盘聚焦的颜色。普通内容卡使用 `AppSectionCard`，独立设置项、导航项和选项在各自的交互范围内使用公共行组件。

| 用法 | 组件 |
|---|---|
| 整张卡片打开详情或执行主操作 | `AppSectionCard.action`。内容内边距在点击区域内，反馈沿卡片圆角裁剪；次级按钮照常处理各自的操作。 |
| 内容分区、设置分组或仅局部可点 | `AppSectionCard`。卡片内的行、展开头或按钮分别提供反馈。 |
| 独立交互行或可选择的选项 | `AppInteractiveSurface` 或对应的共享设置、展开组件。选中底色与临时状态分别绘制。 |

新增内容卡时，先确定主操作的范围并选用对应组件。状态边框可通过卡片的 `shape` 表达，留白通过 `padding` 设置。标题和说明沿用子组件的读屏文本，需要调整单个文本的读法时，在该文本上设置语义标签。

卡片内的可点击行有两层留白。卡片内边距控制行的反馈背景距卡片边缘的距离，`AppMetrics.rowHorizontalInset` 控制文字和尾部图标距反馈背景边缘的距离。普通列表行和开关、勾选行继承 `ListTileTheme` 的内容内边距。展开标题通过 `headerVerticalPadding` 调整行高，左右留白由组件统一提供。

## 右栏分页与整页模式

`DetailPaneController` 统一持有右栏显示状态，「以分页打开子页面」偏好由 `AppShell` 监听并同步到控制器：

- 开启时从工作区打开的入口默认并排；只有用户经分隔门主动折叠的全屏才视为可还原（`canRestorePaneSplit`），顶栏显示「还原并排分页」，系统或顶栏返回先恢复并排。
- 关闭时当前并排立即收起，之后子页面与子链都以整页铺满工作区，`canRestorePaneSplit` 为假，顶栏不显示「还原并排分页」；重新开启时已有整页恢复并排。

## 数据流概览

```text
main() → bootstrapMissionBook
  └ runZonedGuarded: ensureInitialized + DiagnosticReporter.install → runMissionBook
      ├ Windows: runApp(App()) → _AppHostState 先渲染 _buildDesktopStartup 占位
      │           → 首帧后 _startDesktopWorkspace 装配 _AppRuntime
      └ 移动/Web: _startMobileWorkspace → 载 proactive 偏好 → _AppRuntime().install() → runApp(App._(runtime))

_AppServices 构造（单工作区装配，按依赖序）：
  AppDatabase → Drift 仓储 → AttachmentCoordinator/MissionService/GoalService/RecordService
  /AssistantKnowledgeService/AppUsageService/WebService/MissionSyncService
  → AssistantController(+DevelopmentModeController) → AnalysisService → ProactiveOrchestrator
  → PendingRequestService(store: DriftPendingRequestStore) ← attach 操作、主动跟进、DSH 审批与提问，按能力接入执行与监督
  → AssistantVoiceController → 平台: TodayWidgetBridge / AssistantWorkspaceBridge(带 pending service) → orchestrator.start()

_AppHostState.build: ValueListenableBuilder(runtime) → _AppWorkspace(_AppState)
  → LaunchPage → _AppState 首帧后 _prepareLaunch（等外观/引导加载）
      → 未完成引导: OnboardingPage → 完成
      → AppShell(IndexedStack 四页 + DetailPane 右栏)  ← 备份恢复时 runtime.reload() 以新库重建整个 _AppServices
          → AssistantRequestOverlay 与底部或侧栏的助手头像共用 LayerLink
          → 键盘或上层路由占用操作区域时暂缓新气泡，返回后恢复未处理请求

备份恢复: _runRestore → _stopForRestore 先停止主动编排并释放后台服务 → DatabaseBackupRestorer
  → onRestoreFinished(LaunchNotice 提示) → _AppHostState 调 runtime.reload()

生命周期: WidgetsBindingObserver.didChangeAppLifecycleState
  → assistant/development 前后台切换、通知对账、计划任务刷新
  → resumed: ProactiveOrchestrator.onForegroundResumed 重读跨日跟进事实并唤醒队列
  → 主动通知前台标记
```

## 启动到首帧关键步骤

1. `bootstrapMissionBook` 在 Zone 内初始化 Binding、安装诊断，再分派 `runMissionBook`；Windows 先起 `App` 保证有窗口再装配，移动端先载主动提醒偏好。
2. `_AppRuntime` 构造即装配 `_AppServices`（生产不传库，由 `AppDatabase` 按平台选择文件或浏览器存储；测试注入内存库）。
3. `_AppHostState` 以 `ValueListenableBuilder` 监听 runtime，非空时挂载 `_AppWorkspace`（`key: ObjectKey(services)` 保证重建换新）。
4. `_AppState.initState` 装配外观/引导/计划任务/通知，首帧后 `_prepareLaunch` 等外观与引导读取完成后由 `LaunchPage` 进入；`_completeLaunch` 后按引导状态进 `OnboardingPage` 或 `AppShell`。
关闭工作区时等待整次备份恢复，包括已提交后的资源写回。测试工作区如需重建，应通过 `App.forTesting(reopen: ...)` 提供隔离数据库工厂。

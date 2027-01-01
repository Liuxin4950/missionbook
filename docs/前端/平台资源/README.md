# 平台资源架构

> 承载 Android / Windows 的系统提醒、桌面小组件、应用使用感知、跨应用悬浮与离线语音；Flutter 侧只做业务投影与只读查询，业务事实统一经任务域写入。

## 目录

| 文档 | 内容 |
|---|---|
| [提醒恢复与资源释放](提醒恢复与资源释放.md) | 通知调度、进程/重启后的提醒恢复、稳定通知编号与有界队列、监听器与服务的关闭顺序与失败降级 |
| [Android 桌面任务小组件](Android桌面任务小组件.md) | AppWidget/RemoteViews 真实类与刷新链路、外观契约 v2 核心（尺寸档位/布局元素/刷新时机/点击意图）、数据来源与限制 |
| [应用使用感知](应用使用感知.md) | UsageStats 权限与采集、数据存储/脱敏、使用统计小组件契约 v1 与设置开关 |
| [Windows 桌面助手](Windows桌面助手.md) | 悬浮窗/托盘/语音状态统一协议（voiceState/getVoiceState）、voiceStart/voiceFinish 控制与主进程通信 |

## 模块职责

平台资源把必须在系统层存在的能力与纯 Flutter 业务隔离：

- **负责**：Android / Windows 原生进程的采集、呈现与生命周期；向 Flutter 暴露 MethodChannel 端口；离线语音模型的安装、校验与隔离执行。
- **不负责**：任务/目标的业务事实与状态机。这些只经 `MissionService` 等应用服务写入，平台层只呈现或只读，不自行改写数据库。
- **边界**：Flutter 侧（`lib/application/*`、`lib/data/*`）持有端口契约、提醒投影、使用记录聚合与语音控制器，业务规则唯一；原生侧（`android/.../chat/liuxin/mission_book`、`windows/runner`）负责系统 API、RemoteViews 渲染、录音采集、窗口与托盘，不做业务判断、不读安全存储、不持转写凭据；Web 端系统提醒、桌面小组件、使用感知、悬浮均不支持，端口统一降级为 `no-op`/`unsupported` 并如实上报。

平台能力矩阵：

| 能力 | Android | Windows | Web |
|---|---|---|---|
| 系统提醒 | fln 定时/即时显示，按 `exactAlarms` 分精确/非精确闹钟 | Toast 直发；非 MSIX 撤销降级为 no-op | 不支持 |
| 待处理请求通知 | 独立通道 `assistant_requests` + payload 编号空间 `0x60000000` | Toast 优先、失败回退托盘气泡（`WindowsPendingRequestNotificationPort`） | 不支持 |
| 今日任务小组件 | AppWidget 三档 RemoteViews（Bar/Small/Medium） | 无 | 无 |
| 使用统计小组件 | AppWidget 三档 + JobScheduler 刷新 | 无 | 无 |
| 应用使用感知 | `UsageStatsManager` + 前台服务采集 JSONL | 主窗口 `WM_TIMER`（`0x4D425553`）独立于悬浮球开关 + `WTSRegisterSessionNotification` 锁屏感知 + `EnumWindows` `supervisionApps` | 不支持 |
| 跨应用悬浮助手 | `AssistantOverlayService` 悬浮球 + 快照/语音 + 深浅色/字号/动效实时同步 | `WindowsAssistantOverlay` 悬浮窗 + 深浅色截图胶囊与预览排序 + `pendingAssistantRoute` 路由 | 无 |
| 离线语音 | SenseVoice（sherpa-onnx，支持包内安装/下载） | SenseVoice（sherpa-onnx，完整安装包从 data/speech/sensevoice 校验并复制） | 不支持 |
| 朗读与扩展音色 | `TextToSpeech`（可选系统音色）+ `MediaPlayer`（外部 TTS 音频） | SAPI `ISpVoice`（系统音色）+ WinMM MCI（外部 TTS 音频） | 不支持 |
| 系统托盘 | 无 | `WindowsSystemTray` | 无 |
| 备份与文件导出 | 文件选择器放开空 MIME 至 4 GiB；原生文件另存为 | 原生文件对话框导出 | Blob + `<a download>` UTF-8 导出；同步基线存 `localStorage`；`DevelopmentArchiveStore.supportsWrite=false` 跳过开发档案恢复 |

`syncAssistantOverlayPersona` 由 [assistant_overlay_appearance.dart](../../../missionbook-flutter/lib/data/assistant/assistant_overlay_appearance.dart) 发送名称、稳定头像标识、内置资源相对路径 `avatarAsset` 和可选的自定义缩略图。Android 更新偏好后刷新悬浮球，优先解码自定义图片，其次读取 Flutter 资源，旧书祺设置没有路径时沿用原始资源。Windows 通过标识解析相同预设。

平台端口（文件选择、设备信息、小组件外观设置存储）与诊断日志、错误提示见[设置与诊断](../设置与诊断/README.md)；客户端整体装配见[应用装配与导航](../应用装配与导航/README.md)；助手对话与待处理请求主流程见[助手与总结](../助手与总结/README.md)。

## 文件地图

按子领域分组（Flutter 侧统一在 `missionbook-flutter/lib` 下）；类级、常量级与通道方法细节见各细分文档。

| 文件 | 职责 |
|---|---|
| **通知与提醒** | |
| [notification_ports.dart](../../../missionbook-flutter/lib/application/notifications/notification_ports.dart) | 分发器/主动通知/待处理请求端口契约（含 `PendingRequestNotificationPort` 与 `UnsupportedPendingRequestNotificationPort`）、`executionReminder` 执行通知投影、`notificationRuntimeTimeout` 3s |
| [app_notification_service.dart](../../../missionbook-flutter/lib/application/notifications/app_notification_service.dart) / [reminder_store.dart](../../../missionbook-flutter/lib/data/notifications/reminder_store.dart) | 提醒对账编排、通知动作执行、UI 有界队列（上限 64）；送达偏好与稳定通知编号的 JSON 持久化与损坏恢复 |
| [notification_models.dart](../../../missionbook-flutter/lib/domain/notifications/notification_models.dart) / [proactive_notifications.dart](../../../missionbook-flutter/lib/application/notifications/proactive_notifications.dart) / [pending_request_notifications.dart](../../../missionbook-flutter/lib/application/notifications/pending_request_notifications.dart) | `ReminderRequest`/`ReminderKind`/`ProactiveNotification`/`PendingRequestNotification` 投影与 `0x60000000` 编号空间；主动通知偏好、静默与频率策略；`PendingRequestNotifier` 投递 |
| [android_notification_dispatcher.dart](../../../missionbook-flutter/lib/data/notifications/android_notification_dispatcher.dart) / [windows_notification_dispatcher.dart](../../../missionbook-flutter/lib/data/notifications/windows_notification_dispatcher.dart) / [android_planned_mission_background.dart](../../../missionbook-flutter/lib/data/notifications/android_planned_mission_background.dart) | fln 调度/显示/撤销、澎湃 OS 3 计时模板与待处理请求端口实现；C++/WinRT Toast 直发与撤销降级；无界面计划任务后台引擎装配 |
| [device_capability_service.dart](../../../missionbook-flutter/lib/application/settings/device_capability_service.dart) / [device_capability_ports.dart](../../../missionbook-flutter/lib/application/settings/device_capability_ports.dart) / [close_resources.dart](../../../missionbook-flutter/lib/application/lifecycle/close_resources.dart) | 系统通知/提醒渠道/准时闹钟/悬浮能力的统一快照与待处理能力请求；按声明顺序释放全部资源、逐项吸收失败 |
| **桌面小组件** | |
| [today_widget_bridge.dart](../../../missionbook-flutter/lib/data/notifications/today_widget_bridge.dart) / [android_widget_bridges.dart](../../../missionbook-flutter/lib/data/notifications/android_widget_bridges.dart) | 今日任务只读快照协议（通道 `mission_book/today_widget`）与外观通道转发；计划闹钟桥、无界面入口与使用组件通道 |
| [TodayWidgetProvider.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/TodayWidgetProvider.kt) / [TodayWidgetLayoutPlanner.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/TodayWidgetLayoutPlanner.kt) / [TodayWidgetAppearance.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/TodayWidgetAppearance.kt) | 三种 `AppWidgetProvider`、RemoteViews 渲染、原子缓存、日期轮换与通道；不依赖 View 的纯布局规划器与预览回执；外观 v2 模型、校验、AtomicFile 持久化与 v1 迁移 |
| [UsageWidgetProvider.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/UsageWidgetProvider.kt) / [UsageWidgetPlanner.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/UsageWidgetPlanner.kt) / [UsageChartRenderer.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/UsageChartRenderer.kt) | 使用统计三档 provider、缓存、预览与 JobScheduler 刷新；纯排版规划器；24 小时 Canvas 位图 |
| **使用感知** | |
| [app_usage_service.dart](../../../missionbook-flutter/lib/application/usage/app_usage_service.dart) / [usage_widget_snapshot.dart](../../../missionbook-flutter/lib/application/usage/usage_widget_snapshot.dart) | 感知开关/授权校验与查询入口；使用统计小组件快照生成 |
| [file_app_usage_repository.dart](../../../missionbook-flutter/lib/data/usage/file_app_usage_repository.dart) / [app_usage_platform.dart](../../../missionbook-flutter/lib/data/usage/app_usage_platform.dart) / [unsupported_app_usage_repository.dart](../../../missionbook-flutter/lib/data/usage/unsupported_app_usage_repository.dart) | 只读 JSONL 区间合并/求交/聚合；平台条件装配与 Web/不支持平台降级 |
| [AssistantUsageMonitorService.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantUsageMonitorService.kt) / [UsageLogWriter.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/UsageLogWriter.kt) / [UsageRules.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/UsageRules.kt) | 原生 3500ms 采样、JSONL 写入、排除包集合与事件规则 |
| **悬浮与语音** | |
| [assistant_speech.dart](../../../missionbook-flutter/lib/application/assistant/assistant_speech.dart) / [assistant_voice_call.dart](../../../missionbook-flutter/lib/application/assistant/assistant_voice_call.dart) / [android_voice_call_audio.dart](../../../missionbook-flutter/lib/data/assistant/android_voice_call_audio.dart) / [assistant_call_transcriber.dart](../../../missionbook-flutter/lib/data/assistant/assistant_call_transcriber.dart) | 语音控制器：录音会话、超时、watchdog、generation 隔离与 `AssistantVoiceAccess` 独占票据；通话状态与音频端口；Android 音频桥及复用现有配置的转写适配 |
| [speech_model_store.dart](../../../missionbook-flutter/lib/data/speech/speech_model_store.dart) / [local_speech_io.dart](../../../missionbook-flutter/lib/data/speech/local_speech_io.dart) / [sherpa_speech_engine.dart](../../../missionbook-flutter/lib/data/speech/sherpa_speech_engine.dart) | 模型安装/下载、离线后端与常驻 worker isolate |
| [assistant_workspace_bridge.dart](../../../missionbook-flutter/lib/data/assistant/assistant_workspace_bridge.dart) / [assistant_overlay_voice.dart](../../../missionbook-flutter/lib/data/assistant/assistant_overlay_voice.dart) / [AssistantWorkspaceHost.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantWorkspaceHost.kt) | 悬浮宿主通道：快照/待处理摘要/语音阶段推送与查询、工作区代次校验；应用前后台与 `voiceFeedback` 决定录音保留 |
| [AssistantOverlayService.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantOverlayService.kt) / [AssistantOverlayQuickMenu.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantOverlayQuickMenu.kt) / [AssistantOverlayPanel.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantOverlayPanel.kt) / [AssistantOverlayVoiceActivity.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantOverlayVoiceActivity.kt) | Android 跨应用悬浮球、圆形动作层、紧凑输入、Markdown 聊天与可折叠工具记录；票据化录音面板与 beginVoice/voice/cancelVoice |
| [AssistantOverlayCallPanel.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantOverlayCallPanel.kt) / [AssistantVoiceCallStartActivity.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantVoiceCallStartActivity.kt) / [AssistantVoiceCallAudio.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantVoiceCallAudio.kt) / [AssistantVoiceCallService.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantVoiceCallService.kt) | 通话面板（阶段/消息/静音/免提/挂断，标题与角色名跟随人格）与可见启动授权；音频采集与通话路由（MODE_IN_COMMUNICATION、AudioFocus、免提/听筒）、系统 TTS（音色枚举/切换）、`MediaPlayer` 外部合成音频播报与麦克风前台服务 |
| [AssistantBubbleHint.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantBubbleHint.kt) / [OverlayGeometry.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/OverlayGeometry.kt) / [AssistantScreenCaptureService.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantScreenCaptureService.kt) / [AssistantNativeTheme.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantNativeTheme.kt) / [MainActivity.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/MainActivity.kt) | 悬浮球旁唯一短时提示窗口与 `OverlayVoiceStatus` 投影、提示几何；屏幕捕获与悬浮几何；原生自绘表面共用设计令牌；系统桥、外部入口、设备能力与通道注册 |
| [windows_assistant_overlay.cpp](../../../missionbook-flutter/windows/runner/windows_assistant_overlay.cpp) / [windows_system_tray.cpp](../../../missionbook-flutter/windows/runner/windows_system_tray.cpp) / [windows_tts_audio.cpp](../../../missionbook-flutter/windows/runner/windows_tts_audio.cpp) / [windows_usage_monitor.cpp](../../../missionbook-flutter/windows/runner/windows_usage_monitor.cpp) | Windows 悬浮窗、系统托盘、SAPI/MCI 语音输出通道（`mission_book/voice_call_audio`）与使用监控 |

悬浮球动作按相邻圆心距离排布，矮屏收紧间距时仍需避免热区重叠。Android 文字、通话与截图共用 `AssistantOverlayService.placePanel`，以 52dp 头像为锚，面板与球间隔 8dp。文字与通话优先用 280dp 宽，截图默认 240dp，大字时按图文实测宽度增至最多 280dp，仍放不下时先保留标签。横向空间不足时由 `OverlayPanelPlacement` 选择球的上方或下方。

三种面板、选区工具条、截图预览、录音和通话连接页从 `AssistantNativeTheme` 取圆角、间距和深浅色。快捷入口与面板的操作图标统一 20dp。标题 14sp，正文与操作 12sp，辅助标注 11sp，统一叠加应用比例与系统字体缩放。通话和截图使用 [AssistantOverlayAction.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantOverlayAction.kt) 横排图文，状态底在 48dp 触控区内收至 36dp。通话状态随标题显示，空会话不放占位卡。收到消息后可展开记录。聊天和通话的减号只收起面板，拖动打开的面板不会把头像吸成侧边把手。通话进行中且球旁无其他面板时，`AssistantBubbleHint` 提供返回入口，直接恢复原通话，停止朗读、收起和挂断互相独立。

## 数据流概览

```text
任务事实（MissionService）
  ├→ AppNotificationService ── 对账/动作 ──→ NotificationDispatcher ──→ Android fln / Windows Toast
  ├→ TodayWidgetBridge ── 只读快照 ──→ TodayWidgetProvider(RemoteViews) ──→ Launcher
  └→ 使用统计快照（复用 AppUsageService 只读 JSONL）──→ UsageWidgetProvider(RemoteViews)

原生采集（UsageStatsManager / GetForegroundWindow）
  └→ filesDir|APPDATA usage/*.jsonl ──只读聚合──→ FileAppUsageRepository
       └→ usage_query 工具 / 应用使用页 / 今天页屏幕使用卡 / 使用统计小组件

悬浮动作
  └→ AssistantOverlayService ── beginVoice/voice/cancelVoice ──→ ConfiguredAssistantSpeech（离线/远程）

Android 悬浮通话
  └→ AssistantVoiceCallStartActivity ── callStart ──→ AssistantVoiceCall
       ├→ 设置（AssistantCallSettings）：判停档位 / 插话打断 / 口语提示 / 默认免提 / 语速 / 附词停令词表
       ├→ 前台服务与原生采集（VOICE_COMMUNICATION + AEC/NS、MODE_IN_COMMUNICATION、AudioFocus）
       │    ── PCM、能量判停 ──→ 既有语音转写 ──→ AssistantController.sendVoiceMessage
       ├→ 助手正文分句 ──→ Android 系统 TTS（中文校验、语速、通话音频流）
       ├→ AssistantWorkspaceBridge ── phase/assistantRunning/assistantName/muted/speaker/messages ──→ AssistantOverlayCallPanel
       └→ 通知栏静音/挂断/打开应用 + onTaskRemoved ── callMuted/callEnded ──→ Bridge

语音状态同步
  └→ AssistantVoicePhase 统一阶段 ── AssistantWorkspaceBridge 去重推送 voiceState(phase/seconds/managed/error)
       ──→ Android 悬浮球旁提示 / Windows 悬浮窗提示与面板；原生就绪经 getVoiceState 补查

设置/外观
  └→ getAppearance / setAppearance / redrawWidgets / previewAppearance（今日任务与应用使用各自独立外观文件）
```

跨平台语音归属：`AssistantVoiceAccess` 在一个工作区内协调聊天、开发模式、语音试用与 Android 悬浮录音——Android 票据在预检前申请独占权，持有至转写完成、失败、取消或工作区释放，只有当前持有者可以归还，旧票据回调不能解除新一轮占用。`AssistantOverlayVoice` 结合应用前后台状态与原生 `voiceFeedback` 决定是否保留应用内录音（Linux/Web 切后台直接取消）。`AssistantWorkspaceBridge` 按工作区代次校验事件、去重推送 `voiceState` 并在就绪时补发。Windows 侧通道白名单与托盘/桌面输入细节见[Windows 桌面助手](Windows桌面助手.md)。

Android 与 Windows 普通聊天朗读均由工作区级 `AssistantChatReadAloud` 订阅助手流式回复，经 `ConfiguredAssistantVoiceOutput` 共享多引擎 TTS 音色配置（系统音色与扩展云端音色，失败可自动回退系统语音）；Android 通话准备时等待聊天朗读停止并以代次隔离迟到启动，开关不跨工作区持久化。通话窗把麦克风阶段、助手处理状态、错误与带稳定编号的用户/助手消息分别呈现，最近 40 条用于悬浮窗展示；收起消息区不结束通话，挂断才释放麦克风与播报。

待处理请求投递：`PendingRequestNotifier` 按请求编号与版本统一记录投递——对应会话可见时在会话内处理，其他前台页面跟随底部或侧栏助手头像显示气泡，入口不可见时使用底部安全区，后台优先请求悬浮窗展示，无法展示才尝试 Android 系统通知（通道 `assistant_requests`、编号空间 `0x60000000`）；快捷动作允许通知内提交且无需完整审查，文字由 RemoteInput 收集，所有入口由实时来源复核版本与动作。领域模型与服务编排见[助手与总结](../助手与总结/README.md)。

Android 通知正文通过 `openPayload` 传递请求编号和版本，系统打开链接也区分版本。主窗口只接受查看请求。旧版无版本的提醒、已失效版本和误传的按钮不能打开替换后的请求或提交答案。

Android 主窗口从 `onStart` 到 `onStop` 隐藏系统悬浮球与伴随面板，Windows 通过工作区的 `appForeground` 控制窗口显隐。前台隐藏不改变悬浮开关或截图批次。异步展示返回后再次核验前后台与请求版本，迟到的窗口或通知撤回后由当前入口承接。

Android 连续截图使用 [AssistantCaptureCapsuleView.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantCaptureCapsuleView.kt)。进入时保留原球，拖动球移动工具栏，轻点球收放工具栏并保留批次。第一张图采集成功后显示预览计数、撤销和完成。已有内容时，工具栏退出需确认放弃当前批次或正在拼接的长图，收起面板会撤掉确认。悬浮窗不可见时，系统通知保留直接放弃整批的独立入口。取帧、全屏选区与预览时球和工具栏一起暂隐。恢复时按原截图票据和入口返回，完成才将本批次提交给原草稿。

同一批次一次授权可复用虚拟显示器，每次取图接入新表面。长图由用户手动滚动并选择「接下一屏」，先粗定位再逐行复核，保留至少 10% 重叠。匹配不确定时保留已确认画面，可预览、撤销或重新采集，退出时释放投影并清理临时文件。

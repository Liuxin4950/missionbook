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

模块边界：

- **Flutter 侧**（`lib/application/*`、`lib/data/*`）持有端口契约、提醒投影、使用记录聚合与语音控制器，业务规则唯一。
- **原生侧**（`android/.../chat/liuxin/mission_book`、`windows/runner`）负责系统 API、RemoteViews 渲染、录音采集、窗口与托盘，不做业务判断、不读安全存储、不持转写凭据。
- **Web**：系统提醒、桌面小组件、使用感知、悬浮均不支持，端口统一降级为 `no-op` / `unsupported` 并如实上报。

平台端口（文件选择、设备信息、小组件外观设置存储）与诊断日志、错误提示见[设置与诊断](../设置与诊断/README.md)；客户端整体装配见[应用装配与导航](../应用装配与导航/README.md)。

## 平台能力矩阵

| 能力 | Android | Windows | Web |
|---|---|---|---|
| 系统提醒 | fln 定时/即时显示，按 `exactAlarms` 分精确/非精确闹钟 | Toast 直发；非 MSIX 撤销降级为 no-op | 不支持 |
| 待处理请求通知 | 独立通道 + payload 命名空间（`0x60000000`），仅 Android 启用 | 无（应用内保留） | 不支持 |
| 今日任务小组件 | AppWidget 三档 RemoteViews（Bar/Small/Medium） | 无 | 无 |
| 使用统计小组件 | AppWidget 三档 + JobScheduler 刷新 | 无 | 无 |
| 应用使用感知 | `UsageStatsManager` + 前台服务采集 JSONL | `GetForegroundWindow` 后台线程采集 | 不支持 |
| 跨应用悬浮助手 | `AssistantOverlayService` 悬浮球 + 快照/语音 | `WindowsAssistantOverlay` 悬浮窗 | 无 |
| 离线语音 | SenseVoice（sherpa-onnx，支持包内安装/下载） | SenseVoice（sherpa-onnx） | 不支持 |
| 系统托盘 | 无 | `WindowsSystemTray` | 无 |

## 文件地图

按子领域分组（Flutter 侧统一在 `missionbook-flutter/lib` 下）：

| 文件 | 职责 |
|---|---|
| **通知与提醒** | |
| [notification_ports.dart](../../../missionbook-flutter/lib/application/notifications/notification_ports.dart) | 分发器/主动通知端口契约，`executionReminder` 执行通知投影 |
| [pending_request_notifications.dart](../../../missionbook-flutter/lib/application/notifications/pending_request_notifications.dart) | `PendingRequestNotifier` 与 `PendingRequestNotificationPort`：仅 Android 显示待处理请求系统通知，独立通道与 payload 命名空间（`0x60000000`） |
| [app_notification_service.dart](../../../missionbook-flutter/lib/application/notifications/app_notification_service.dart) | 提醒对账编排、通知动作执行、UI 有界队列 |
| [proactive_notifications.dart](../../../missionbook-flutter/lib/application/notifications/proactive_notifications.dart) | 主动通知投递策略与 `ProactiveNotifier` |
| [notification_models.dart](../../../missionbook-flutter/lib/domain/notifications/notification_models.dart) | `ReminderRequest` / `ReminderKind` / `ProactiveNotification` 投影与 payload |
| [reminder_store.dart](../../../missionbook-flutter/lib/data/notifications/reminder_store.dart) | 送达偏好与稳定通知编号的 JSON 持久化 |
| [android_notification_dispatcher.dart](../../../missionbook-flutter/lib/data/notifications/android_notification_dispatcher.dart) | fln 调度/显示/撤销、澎湃 OS 3 计时模板、主动通知通道 |
| [windows_notification_dispatcher.dart](../../../missionbook-flutter/lib/data/notifications/windows_notification_dispatcher.dart) | C++/WinRT Toast 直发与撤销降级 |
| [android_planned_mission_background.dart](../../../missionbook-flutter/lib/data/notifications/android_planned_mission_background.dart) | Android 无界面计划任务后台引擎装配 |
| [close_resources.dart](../../../missionbook-flutter/lib/application/lifecycle/close_resources.dart) | 按声明顺序释放全部资源、逐项吸收失败 |
| **桌面小组件** | |
| [today_widget_bridge.dart](../../../missionbook-flutter/lib/data/notifications/today_widget_bridge.dart) | 今日任务只读快照协议与外观通道转发 |
| [android_widget_bridges.dart](../../../missionbook-flutter/lib/data/notifications/android_widget_bridges.dart) | 计划闹钟桥、今日/使用统计小组件无界面入口与使用组件通道 |
| [TodayWidgetProvider.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/TodayWidgetProvider.kt) | 三种 `AppWidgetProvider`、RemoteViews 渲染、缓存、日期轮换、通道 |
| [TodayWidgetLayoutPlanner.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/TodayWidgetLayoutPlanner.kt) | 不依赖 View 的纯布局规划器与预览回执 |
| [TodayWidgetAppearance.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/TodayWidgetAppearance.kt) | 外观 v2 模型、校验、AtomicFile 持久化与 v1 迁移 |
| [UsageWidgetProvider.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/UsageWidgetProvider.kt) | 使用统计三档 provider、缓存、预览与 JobScheduler 刷新 |
| [UsageWidgetPlanner.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/UsageWidgetPlanner.kt) / [UsageChartRenderer.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/UsageChartRenderer.kt) | 使用统计纯排版规划器、24 小时 Canvas 位图 |
| **使用感知** | |
| [app_usage_service.dart](../../../missionbook-flutter/lib/application/usage/app_usage_service.dart) | 感知开关/授权校验与查询入口 |
| [usage_widget_snapshot.dart](../../../missionbook-flutter/lib/application/usage/usage_widget_snapshot.dart) | 使用统计小组件快照生成 |
| [file_app_usage_repository.dart](../../../missionbook-flutter/lib/data/usage/file_app_usage_repository.dart) | 只读 JSONL 区间合并/求交/聚合 |
| [app_usage_platform.dart](../../../missionbook-flutter/lib/data/usage/app_usage_platform.dart) / [unsupported_app_usage_repository.dart](../../../missionbook-flutter/lib/data/usage/unsupported_app_usage_repository.dart) | 平台条件装配、Web/不支持平台降级 |
| [AssistantUsageMonitorService.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantUsageMonitorService.kt) / [UsageLogWriter.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/UsageLogWriter.kt) / [UsageRules.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/UsageRules.kt) | 原生采样、JSONL 写入、排除包集合与事件规则 |
| **悬浮与语音** | |
| [AssistantOverlayService.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantOverlayService.kt) / [AssistantOverlayQuickMenu.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantOverlayQuickMenu.kt) / [AssistantOverlayPanel.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantOverlayPanel.kt) | Android 跨应用悬浮球、圆形动作层、聊天面板 |
| [AssistantOverlayVoiceActivity.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantOverlayVoiceActivity.kt) | 票据化录音面板与 beginVoice/voice/cancelVoice 调用 |
| [AssistantBubbleHint.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantBubbleHint.kt) / [OverlayGeometry.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/OverlayGeometry.kt) | 悬浮球旁唯一短时提示窗口（语音进度优先于截图提示）、`OverlayVoiceStatus` 投影与提示几何计算 |
| [AssistantScreenCaptureService.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantScreenCaptureService.kt) | 屏幕捕获与悬浮几何 |
| [assistant_workspace_bridge.dart](../../../missionbook-flutter/lib/data/assistant/assistant_workspace_bridge.dart) / [AssistantWorkspaceHost.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantWorkspaceHost.kt) | 悬浮宿主通道：快照/待处理摘要/语音阶段推送与查询、代次校验 |
| [AssistantNativeTheme.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantNativeTheme.kt) | 原生自绘表面共用的设计令牌 |
| [MainActivity.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/MainActivity.kt) | 系统桥、外部入口、设备能力、通道注册 |
| [assistant_speech.dart](../../../missionbook-flutter/lib/application/assistant/assistant_speech.dart) | 语音控制器：录音会话、超时、watchdog、generation 隔离 |
| [speech_model_store.dart](../../../missionbook-flutter/lib/data/speech/speech_model_store.dart) / [local_speech_io.dart](../../../missionbook-flutter/lib/data/speech/local_speech_io.dart) / [sherpa_speech_engine.dart](../../../missionbook-flutter/lib/data/speech/sherpa_speech_engine.dart) | 模型安装/下载、离线后端、常驻 worker isolate |
| [windows_assistant_overlay.cpp](../../../missionbook-flutter/windows/runner/windows_assistant_overlay.cpp) / [windows_system_tray.cpp](../../../missionbook-flutter/windows/runner/windows_system_tray.cpp) / [windows_usage_monitor.cpp](../../../missionbook-flutter/windows/runner/windows_usage_monitor.cpp) | Windows 悬浮窗、系统托盘、使用监控 |

## 数据流概览

```
任务事实（MissionService）
  ├→ AppNotificationService ── 对账/动作 ──→ NotificationDispatcher ──→ Android fln / Windows Toast
  ├→ TodayWidgetBridge ── 只读快照 ──→ TodayWidgetProvider(RemoteViews) ──→ Launcher
  └→ 使用统计快照（复用 AppUsageService 只读 JSONL）──→ UsageWidgetProvider(RemoteViews)

原生采集（UsageStatsManager / GetForegroundWindow）
  └→ filesDir|APPDATA usage/*.jsonl ──只读聚合──→ FileAppUsageRepository
       └→ usage_query 工具 / 应用使用页 / 今天页屏幕使用卡 / 使用统计小组件

悬浮动作
  └→ AssistantOverlayService ── beginVoice/voice/cancelVoice ──→ ConfiguredAssistantSpeech（离线/远程）

语音状态同步
  └→ AssistantVoicePhase 统一阶段 ── AssistantWorkspaceBridge 去重推送 voiceState(phase/seconds/managed/error) ──→ Android 悬浮球旁提示 / Windows 悬浮窗提示与面板；原生就绪经 getVoiceState 补查

设置/外观
  └→ getAppearance / setAppearance / redrawWidgets / previewAppearance（今日任务与应用使用各自独立外观文件）
```

录音期间切后台只在存在可见悬浮入口时保留麦克风：Android 需悬浮球已开启且获得悬浮权限，悬浮服务作为前台服务保活引擎；Windows 需 `assistantOverlayEnabled` 为真且主引擎桥接在线，由悬浮球/贴边把手旁的 `voiceHint` 或聊天面板持续展示进度；Linux/Web 没有悬浮入口，切后台即取消。`targetSdk = 28` 不受 Android 11+ 后台麦克风限制。语音阶段由 [assistant_speech.dart](../../../missionbook-flutter/lib/application/assistant/assistant_speech.dart) 的 `AssistantVoicePhase` 统一投影（`starting/listening/transcribing/cancelling/idle`），[AssistantWorkspaceBridge](../../../missionbook-flutter/lib/data/assistant/assistant_workspace_bridge.dart) 去重后经 `voiceState` 推送（载荷含 `phase/seconds/managed/error`），并在就绪时补发；原生在气泡/悬浮窗就绪、宿主就绪与重新启用时通过 `getVoiceState` 主动查询，避免推送早于已接入。`starting` 显示“正在准备麦克风”，`listening` 显示“正在录音 m:ss”，`transcribing` 显示“正在识别语音”；悬浮球移除、引擎失效或阶段回落到空闲/取消时提示消失。`managed=true` 仅标记悬浮窗发起的桌面语音（可完成/取消），`managed=false` 的应用内语音只读展示，`voiceCancel` 不会误取消主窗口录音。

主动通知只携带队列编号、交互请求编号/版本和通知动作编号，不复制问题或选项正文进持久 payload。Android 通知与 Android/Windows 悬浮入口按 `optionId` 调用 `AssistantController.submitInteraction`；点击时重新读取当前待办并核对版本，旧动作只打开当前内容。通知更新按请求版本撤回旧通知，仍执行原有静默和频控。主动模型生成依赖前台进程，`Timer` 不保证进程被系统回收后继续运行；启动及回前台会对账，Web 无系统通知/悬浮。
待处理请求通知由 [pending_request_notifications.dart](../../../missionbook-flutter/lib/application/notifications/pending_request_notifications.dart) 的 `PendingRequestNotifier` 监听 `PendingRequestService` 变化：仅对 `status == pending` 且 `kind ∈ {operationApproval, planReview, question, dshApproval, dshQuestion}` 的请求在 Android 发送，同 `id`/`version` 覆盖、终态取消。payload 仅含 `requestId`/`version`/`action`，默认只提供“打开审查/回答”，仅 `fromNotification == true` 的动作允许通知内直接执行；通知 id 命名空间 `0x60000000` 不与主动通知（`0x50000000`）冲突，`supported == false` 时整体 no-op。

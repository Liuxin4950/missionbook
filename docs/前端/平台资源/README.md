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
| 离线语音 | SenseVoice（sherpa-onnx，支持包内安装/下载） | SenseVoice（sherpa-onnx，完整安装包从 data/speech/sensevoice 校验并复制） | 不支持 |
| 系统托盘 | 无 | `WindowsSystemTray` | 无 |

## 文件地图

按子领域分组（Flutter 侧统一在 `missionbook-flutter/lib` 下）：

| 文件 | 职责 |
|---|---|
| **通知与提醒** | |
| [notification_ports.dart](../../../missionbook-flutter/lib/application/notifications/notification_ports.dart) | 分发器/主动通知端口契约，`executionReminder` 执行通知投影 |
| [pending_request_notifications.dart](../../../missionbook-flutter/lib/application/notifications/pending_request_notifications.dart) | `PendingRequestNotifier` 与 `PendingRequestNotificationPort`：仅 Android 显示待处理请求系统通知，独立通道与 payload 命名空间（`0x60000000`） |
| [app_notification_service.dart](../../../missionbook-flutter/lib/application/notifications/app_notification_service.dart) | 提醒对账编排、通知动作执行、UI 有界队列 |
| [device_capability_service.dart](../../../missionbook-flutter/lib/application/settings/device_capability_service.dart) / [device_capability_ports.dart](../../../missionbook-flutter/lib/application/settings/device_capability_ports.dart) | 当前系统通知、提醒渠道、准时闹钟与悬浮能力的统一快照和待处理能力请求 |
| [proactive_notifications.dart](../../../missionbook-flutter/lib/application/notifications/proactive_notifications.dart) | 主动通知偏好、静默和频率策略 |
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
| [AssistantOverlayService.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantOverlayService.kt) / [AssistantOverlayQuickMenu.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantOverlayQuickMenu.kt) / [AssistantOverlayPanel.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantOverlayPanel.kt) | Android 跨应用悬浮球、圆形动作层、紧凑输入、Markdown 聊天与可折叠工具记录 |
| [AssistantOverlayVoiceActivity.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantOverlayVoiceActivity.kt) | 票据化录音面板与 beginVoice/voice/cancelVoice 调用 |
| [AssistantOverlayCallPanel.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantOverlayCallPanel.kt) / [AssistantVoiceCallStartActivity.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantVoiceCallStartActivity.kt) | Android 通话面板（阶段/消息/静音/免提/挂断，标题与角色名跟随人格）及可见启动与录音授权 |
| [AssistantVoiceCallAudio.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantVoiceCallAudio.kt) / [AssistantVoiceCallService.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantVoiceCallService.kt) | Android 音频采集与通话音频路由（MODE_IN_COMMUNICATION、AudioFocus、免提/听筒）、系统 TTS（中文校验、语速、通话流）与麦克风前台服务（通知栏静音/挂断/打开应用、划掉任务挂断） |
| [AssistantBubbleHint.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantBubbleHint.kt) / [OverlayGeometry.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/OverlayGeometry.kt) | 悬浮球旁唯一短时提示窗口（语音进度优先于截图提示）、`OverlayVoiceStatus` 投影与提示几何计算 |
| [AssistantScreenCaptureService.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantScreenCaptureService.kt) | 屏幕捕获与悬浮几何 |
| [assistant_workspace_bridge.dart](../../../missionbook-flutter/lib/data/assistant/assistant_workspace_bridge.dart) / [AssistantWorkspaceHost.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantWorkspaceHost.kt) | 悬浮宿主通道：快照/待处理摘要/语音阶段推送与查询、代次校验 |
| [AssistantNativeTheme.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/AssistantNativeTheme.kt) | 原生自绘表面共用的设计令牌 |
| [MainActivity.kt](../../../missionbook-flutter/android/app/src/main/kotlin/chat/liuxin/mission_book/MainActivity.kt) | 系统桥、外部入口、设备能力、通道注册 |
| [assistant_speech.dart](../../../missionbook-flutter/lib/application/assistant/assistant_speech.dart) | 语音控制器：录音会话、超时、watchdog、generation 隔离 |
| [assistant_voice_call.dart](../../../missionbook-flutter/lib/application/assistant/assistant_voice_call.dart) / [android_voice_call_audio.dart](../../../missionbook-flutter/lib/data/assistant/android_voice_call_audio.dart) / [assistant_call_transcriber.dart](../../../missionbook-flutter/lib/data/assistant/assistant_call_transcriber.dart) | 通话状态与音频端口、Android 音频桥及复用现有配置的转写适配 |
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

Android 悬浮通话
  └→ AssistantVoiceCallStartActivity ── callStart ──→ AssistantVoiceCall
       ├→ 设置（AssistantCallSettings）：停顿判停 / 插话打断 / 口语提示 / 默认免提 / 语速 / 附词停令词表
       ├→ 前台服务/原生采集（VOICE_COMMUNICATION + AEC/NS、MODE_IN_COMMUNICATION、AudioFocus、免提/听筒路由）── PCM、能量判停 ──→ 既有语音转写 ──→ AssistantController.sendVoiceMessage
       ├→ 助手正文分句 ──→ Android 系统 TTS（中文校验、语速、通话音频流）；回声消除效果未验证时暂停语音插话，用户可停止朗读，规划任务继续

       ├→ AssistantWorkspaceBridge ── phase / assistantRunning / assistantName / muted / speaker / messages ──→ AssistantOverlayCallPanel
       └→ 通知栏静音/挂断/打开应用 + onTaskRemoved ── callMuted/callEnded ──→ Bridge ──→ AssistantVoiceCall / AssistantOverlayCallPanel

Android 普通聊天朗读由工作区级 `AssistantChatReadAloud` 订阅助手流式回复，复用通话分句规则与系统 TTS。通话准备时等待聊天朗读停止，并用代次隔离挂断后的迟到启动；通话结束后恢复开关。停止失败时禁止另一方接管，重新启用前需成功停止播放。当前仅 Android 装配，开关不跨工作区持久化。

悬浮快捷菜单保留「通话」入口；单次语音输入仍在文字聊天输入区。通话窗把麦克风阶段、助手处理状态、错误提示和带稳定编号的用户/助手消息分别呈现；消息按角色左右对齐、独立滚动，最近 40 条用于悬浮窗展示；通话结束（非面板挂断）自动收起面板。收起消息区不结束通话，关闭小窗也不挂断；挂断才释放麦克风与 TTS。底部静音、免提/听筒、挂断按钮图形保持紧凑，点击热区仍为至少 48dp。

语音状态同步
  └→ AssistantVoicePhase 统一阶段 ── AssistantWorkspaceBridge 去重推送 voiceState(phase/seconds/managed/error) ──→ Android 悬浮球旁提示 / Windows 悬浮窗提示与面板；原生就绪经 getVoiceState 补查

设置/外观
  └→ getAppearance / setAppearance / redrawWidgets / previewAppearance（今日任务与应用使用各自独立外观文件）
```

[AssistantVoiceAccess](../../../missionbook-flutter/lib/application/assistant/assistant_speech.dart) 在一个工作区内协调聊天、开发模式、语音试用和 Android 悬浮录音。Android 票据在预检前申请独占权，持有至转写完成、失败、取消或工作区释放。只有当前持有者可以归还，旧票据的回调不能解除新一轮占用。

Android 通话期间同样通过 `AssistantVoiceAccess` 独占麦克风，挂断或异常时释放；通话代次用于隔离迟到回调。前台服务与通知支持通话在切换应用及锁屏期间继续，启动仍受 Android 录音权限与前台服务限制；通知提供静音/挂断/打开应用，划掉任务即挂断，静音状态与面板双向同步。采集期间切换通话音频模式并申请 AudioFocus，免提/听筒按设置与耳机优先路由，结束时恢复；不同设备的录音、回声和后台行为需真机验证。系统 TTS 使用通话音频流并校验中文可用性，语速来自通话设置，是否离线取决于引擎与音色；无清晰语音时只提示再说一次，不误导为设置错误。

[AssistantOverlayVoice](../../../missionbook-flutter/lib/data/assistant/assistant_overlay_voice.dart) 结合应用前后台状态和原生 `voiceFeedback` 决定是否保留应用内录音。Android 上报悬浮球挂载和移除，Windows 上报窗口显示和隐藏。工作区默认无可见入口，后台失去入口即取消，前台关闭入口保留应用内录音。Linux/Web 切后台直接取消。语音试用和 Android 原生录音页按各自页面生命周期结束录音。

[AssistantWorkspaceBridge](../../../missionbook-flutter/lib/data/assistant/assistant_workspace_bridge.dart) 按工作区代次校验事件，去重推送 `voiceState`，就绪时补发。原生通过 `getVoiceState` 补查。应用内语音只读展示，桌面悬浮录音的完成和取消按会话编号处理。

## 助手提问与快捷回复

[PendingRequestNotifier](../../../missionbook-flutter/lib/application/notifications/pending_request_notifications.dart) 按请求编号和版本统一记录投递。对应会话可见时在会话内处理，其他前台页面显示底部气泡。后台优先请求悬浮窗展示，忙碌时延后，无法展示才尝试 Android 系统通知。Windows 沿用应用内和悬浮入口。系统通知受设备权限和渠道设置约束。

Android 使用 `assistant_requests` 渠道和 `0x60000000` 编号空间。快捷动作必须允许通知内提交且无需完整审查，文字由 RemoteInput 收集。所有入口都由实时来源复核版本与动作。提交中保留原提醒，失效或完成后撤销。本机投递记录和监督状态不进入工作区备份。进程退出后监督问句失效，重启保留去重记录。

## Android 连续截图

截图胶囊独立于聊天面板。一次授权复用同一虚拟显示器，每次点击时隐藏胶囊并接入新的取图表面。截图批次绑定原草稿，预览中可以调整顺序和删除，完成时统一提交。长图由用户手动滚动并选择「接下一屏」，先粗定位再逐行复核，保留至少 10% 重叠。匹配不确定时保留已确认的画面，可预览、撤销或重新采集。退出时释放投影并清理临时文件。

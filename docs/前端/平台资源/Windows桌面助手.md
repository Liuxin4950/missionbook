# Windows 桌面助手

> Windows 端跨应用悬浮球、系统托盘与前台上台采集；悬浮小窗只渲染界面，业务会话由主 Flutter 引擎持有。悬浮窗语音控制走 `voiceStart/voiceFinish/voiceCancel`，语音状态与 Android 共用 `voiceState/getVoiceState` 统一协议（`phase/seconds/managed/error`）；Android 票据化录音 `beginVoice/voice/cancelVoice` 仍独立。

## 悬浮窗

- 实现类 `WindowsAssistantOverlay`（[windows_assistant_overlay.cpp](../../../missionbook-flutter/windows/runner/windows_assistant_overlay.cpp)），由主 `FlutterWindow` 持有（`assistant_overlay_`），管理非主窗口、圆形动作区、贴边、DPI 与开关。
- 悬浮小窗拥有独立 `FlutterEngine`，只渲染 `windows_assistant_overlay.dart`；草稿、回复、录音、附件、操作快照由主引擎经 `AssistantWorkspaceBridge` 提供。
- 圆形动作层：一级 `text / voice / capture / more`；更多层 `main / usage / close / back`，与 Android 一致。
- 尺寸常量统一按逻辑像素命名并经当前显示器 DPI 缩放（`kOverlayReferenceDpi=96`）：

| 常量 | 值 | 用途 |
|---|---|---|
| `kAssistantBallDiameterDp` | 56 | 主球直径 |
| `kToolDiameterDp` / `kToolGapDp` | 50 / 7 | 动作球直径与间隔 |
| `kChatPanelMaxWidthDp` / `kChatPanelMaxHeightDp` | 368 / 478 | 聊天面板上限 |
| `kChatPanelMinWidthDp` / `kChatPanelMinHeightDp` | 280 / 230 | 展开最小阈值 |
| `kOverlaySafeInsetDp` | 10 | 安全区内缩 |
| `kDockHandleWidthDp` / `kDockHandleHeightDp` | 4 / 42 | 贴边把手 |
| `kImageBadgeCornerRadiusDp` / `kVoiceHintCornerRadiusDp` / `kDockHandleCornerRadiusDp` / `kOverlayToolCornerRadiusDp` | 20 / 16 / 4 / 10 | 附件徽标 / 语音提示 / 贴边把手 / 工具球圆角（聊天面板圆角不由本文件常量定义） |

- 开关 `SetEnabled(bool)`：读/写本机偏好 `AssistantOverlay`；关闭时先保存本机开关，再隐藏窗口、取消监听与录音。下次启动保持关闭，可在助手设置重新开启。
- `closeOverlay` 由主引擎调用，等价 `SetEnabled(false)`；点头像或 Esc 只收起菜单/聊天，贴边只收起头像，均不改变开关。
- 双击/上下文菜单通过原生消息处理；图片徽标显示待发附件数量，附件与主会话共用同一草稿。

## 系统托盘

- 实现类 `WindowsSystemTray`（[windows_system_tray.cpp](../../../missionbook-flutter/windows/runner/windows_system_tray.cpp)），由主 `FlutterWindow` 持有（`system_tray_`），创建主窗口后登记 Shell 图标，销毁前删除图标与重试定时器。
- 回调消息 `kCallbackMessage = WM_APP + 73`；优先协商 `NOTIFYICON_VERSION_4`，失败兼容旧回调；Explorer 重建时重新登记。
- 登记失败每 5 秒重试（`SetTimer`），成功即清定时器。
- 右键菜单：`打开主窗口(&O)`（默认项）与 `退出 MissionBook(&X)`；退出只向主窗口 `PostMessage(WM_CLOSE)`，沿用窗口销毁、退出消息循环、释放单实例 mutex 的既有路径，不强杀进程。

## 语音通道协议

悬浮小窗经 `AssistantWorkspaceBridge` 使用受限方法白名单（原生 `Allowed` 校验），语音控制相关为：

| 方法 | 方向 | 语义 |
|---|---|---|
| `voiceStart` | 小窗 → 主引擎 | 校验草稿原文，绑定草稿键与选区，分配本轮 `session` |
| `voiceFinish` | 小窗 → 主引擎 | 请求结束录音，返回主引擎草稿快照 |
| `voiceCancel` | 小窗 → 主引擎 | 取消当前悬浮录音或关闭错误提示，忽略过期的 `session` |
| `voiceFeedback` | 原生 → 主引擎 | 上报窗口可见性，工作区就绪时补报 |
| `getVoiceState` | 原生 → 主引擎 | 主动查询统一语音状态 |
| `voiceState` | 主引擎 → 原生 | 阶段变化时去重推送，就绪时补发；载荷 `{generation, phase, seconds, managed, session?, error?}` |

- 语音只产生文字，业务统一交 `AssistantController`；录音采集与权限在原生持有，识别后端（离线 SenseVoice / 远程转写）由 Dart 决定。
- 统一阶段来自 [assistant_speech.dart](../../../missionbook-flutter/lib/application/assistant/assistant_speech.dart) 的 `AssistantVoicePhase`（`starting/listening/transcribing/cancelling/idle`）。Windows 主窗口与悬浮窗共用同一个 `AssistantVoiceController`，桥接监听后投影；`managed=true` 表示悬浮窗自身发起的会话，聊天面板提供完成/取消；`managed=false` 表示主窗口应用内语音，在悬浮球旁提示与聊天面板中只读展示，不会因悬浮窗收起或模式切换被 `voiceCancel` 误取消。
- 原生 `Host` 缓存 `voiceState` 并转发给小窗 Flutter；除 `ready`/`voiceState` 推送外，在小窗就绪、宿主就绪与重新启用悬浮时通过 `getVoiceState` 补查，代次切换或工作区不可用时清空缓存。
- 无聊天面板时（含贴边把手状态）原生布局增加 `voiceHint` 部件，在球/把手旁展示“正在准备麦克风 / 正在录音 m:ss / 正在识别语音”；进入聊天面板后由面板内状态条与共享动作条展示。
- [AssistantOverlayVoice](../../../missionbook-flutter/lib/data/assistant/assistant_overlay_voice.dart) 统一处理手动完成、超时停止和后端自行结束。主引擎在终态先释放会话归属，再写一次草稿。原文未变时替换选区，原文变化时追加文字。小窗只消费快照。切换草稿或离开聊天时撤销未完成的悬浮录音。
- 主窗口在后台且原生窗口不可见时取消录音。窗口显示、隐藏和工作区就绪都会重新上报可见性。

## 与 Flutter 主进程通信

```text
主 Flutter 引擎 ── mission_book/device ──→ FlutterWindow
  · 查询/切换悬浮开关（assistantOverlayEnabled / toggleAssistantOverlay）
  · observationStatus / configureObservation / usageLogDirectory / clearUsageLogs

主 Flutter 引擎 ── mission_book/assistant_workspace ──→ Host
  · 推送 ready/unavailable/state/pendingSummary/proactiveNotice/voiceState/error
Host ──→ 主 Flutter 引擎 AssistantWorkspaceBridge
  · 调用 watch/getVoiceState/voiceCancel/附件与待处理动作等（受限请求）

悬浮小窗 Flutter 引擎 ── mission_book/windows_overlay ──→ Host
  · 受限 workspace 转发：draft/send/stop/image/removeImage/stageRecord/confirm/reject/
    checkOutcome/newSession/voiceStart/voiceFinish/voiceCancel/answerProactive/
    openPendingRequest/主动通知操作
Host ──→ 悬浮小窗 Flutter 引擎
  · 发布 layout/state/pendingSummary/persona/motion/voiceState/reset/error

悬浮小窗 Flutter 引擎 ←─ mission_book/assistant_overlay ── Host
  · consumePendingOpen / consumeAssistantSession / consumePendingMission / consumeAssistantRecord
```

- 原生 `mission_book/windows_overlay` 只允许 `Allowed` 白名单内的助手 UI 动作，不透传任意平台调用。主动悬浮提示携带 `requestId`、`requestVersion` 与选项 ID，经主引擎 `AssistantController.submitInteraction` 重读核验；回答、应用、撤销和忽略使用同一版本化请求。
- 小窗按桥快照的 `pendingRequests`（最多 8 条 + 总数）渲染待处理条，`reviewRequired == true` 的操作显示“查看完整审查”按钮；点击条目经 `_openPendingRequest(requestId)` 调用 `_workspace('openPendingRequest', {'requestId': requestId})`，主引擎转发 `AssistantWorkspaceBridge` 的 `openPendingRequest`。白名单外方法仍返回 `NotImplemented`，Dart `_perform` 捕获 `PlatformException`/`MissingPluginException` 后显示 `无法完成：<method>`。
- 主窗口 `FlutterWindow` 持有 `assistant_overlay_`、`system_tray_`、`usage_monitor_`，窗口销毁时按逆序 `usage_monitor_.reset()` → `system_tray_.reset()` → `assistant_overlay_.reset()`。
- 使用监控 `WindowsUsageMonitor` 与 Android 同构，见[应用使用感知](应用使用感知.md)；`granted` 恒为 true，`enabled` 由本机开关控制。
- 完整对话仍在主窗口工作区显示：原生“会话”入口恢复主窗口并通知 AppShell，经统一助手入口打开固定身份的助手页；宽屏右栏足够时显示会话侧栏，不足时由 AssistantPage 隐藏。
- `pendingSummary` 只同步列表，`presentPendingRequest` 才能主动打开卡片。关闭时回传版本以释放展示位置。监督与使用记录共用小写可执行文件名，过滤桌面和任务栏，保留普通资源管理器窗口。

## 桌面拖放与剪贴板输入

- 实现类 `WindowsDesktopInput`（[windows_desktop_input.h](../../../missionbook-flutter/windows/runner/windows_desktop_input.h) / [windows_desktop_input.cpp](../../../missionbook-flutter/windows/runner/windows_desktop_input.cpp)），由 `FlutterWindow` 持有（`desktop_input_`），并在 `main.cpp` 使用 `OleInitialize`/`OleUninitialize` 初始化 OLE 环境；`OnDestroy` 先 `reset()` 撤销注册再销毁 `flutter_controller_`。
- 通道 `mission_book/desktop_input`：
  - 原生 → Dart：向 `flutter_view_hwnd` 注册 OLE `IDropTarget`（若遇 `DRAGDROP_E_ALREADYREGISTERED` 则回退至顶层 `HWND`），将屏幕坐标换算为逻辑像素坐标并推送 `dragEnter` / `dragOver` / `dragLeave` / `drop`（含 `x`、`y`、`shiftPressed`、`hasFiles`、`hasText`、`paths`、`text`）。
  - Dart → 原生：`readClipboard` 按 `CF_HDROP` 文件列表 → `"PNG"` 原始字节 → `CF_DIB`（拼装 14 字节 `BITMAPFILEHEADER` 成 BMP）优先级读取，上限 25 MiB；Dart 侧（[desktop_input_channel.dart](../../../missionbook-flutter/lib/data/platform/desktop_input_channel.dart)）在 isolate 将 BMP 转为 PNG。
- Flutter 侧 `DesktopDropOverlay` 按 `ModalRoute.of(context)?.isCurrent` 隔离后台页面，聊天页与开发模式提供双区落点（上方存入资料库/附加，底部输入框或按住 Shift 直接提取文件文字粘贴入输入框），资料库页支持拖放批量导入。

# Windows 桌面助手

> Windows 端跨应用悬浮球、系统托盘与前台上台采集；悬浮小窗只渲染界面，业务会话由主 Flutter 引擎持有。语音走 `voiceStart/voiceFinish/voiceCancel` 协议，与 Android 的 `beginVoice/voice/cancelVoice` 各自独立。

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
| `kChatPanelCornerRadiusDp` | 22 | 面板圆角 |

- 开关 `SetEnabled(bool)`：读/写本机偏好 `AssistantOverlay`；关闭时先保存本机开关，再隐藏窗口、取消监听与录音。下次启动保持关闭，可在助手设置重新开启。
- `closeOverlay` 由主引擎调用，等价 `SetEnabled(false)`；点头像或 Esc 只收起菜单/聊天，贴边只收起头像，均不改变开关。
- 双击/上下文菜单通过原生消息处理；图片徽标显示待发附件数量，附件与主会话共用同一草稿。

## 系统托盘

- 实现类 `WindowsSystemTray`（[windows_system_tray.cpp](../../../missionbook-flutter/windows/runner/windows_system_tray.cpp)），由主 `FlutterWindow` 持有（`system_tray_`），创建主窗口后登记 Shell 图标，销毁前删除图标与重试定时器。
- 回调消息 `kCallbackMessage = WM_APP + 73`；优先协商 `NOTIFYICON_VERSION_4`，失败兼容旧回调；Explorer 重建时重新登记。
- 登记失败每 5 秒重试（`SetTimer`），成功即清定时器。
- 右键菜单：`打开主窗口(&O)`（默认项）与 `退出 MissionBook(&X)`；退出只向主窗口 `PostMessage(WM_CLOSE)`，沿用窗口销毁、退出消息循环、释放单实例 mutex 的既有路径，不强杀进程。

## 语音通道协议

悬浮小窗经 `AssistantWorkspaceBridge` 使用受限方法白名单（原生 `Allowed` 校验），语音相关为：

| 方法 | 方向 | 语义 |
|---|---|---|
| `voiceStart` | 小窗 → 主引擎 | 开始一轮语音，绑定当前草稿身份 |
| `voiceFinish` | 小窗 → 主引擎 | 提交 PCM，文字回填到绑定草稿，不自动发送 |
| `voiceCancel` | 小窗 → 主引擎 | 幂等取消本轮，携带 `key`（即 `draft_key`）失效票据 |

- 语音只产生文字，业务统一交 `AssistantController`；录音采集与权限在原生持有，识别后端（离线 SenseVoice / 远程转写）由 Dart 决定。
- 离开聊天或模式切换（`Mode` 离开 `chat`）时 `CancelVoice()` 兜底调用 `voiceCancel`；`~Host` 释放时先取消截图、注销通道 handler 再销毁窗口。

## 与 Flutter 主进程通信

```text
主 Flutter 引擎 ── mission_book/device ──→ FlutterWindow
  · 查询/切换悬浮开关（overlayEnabled / setOverlay）
  · observationStatus / configureObservation / usageLogDirectory / clearUsageLogs

悬浮小窗引擎 ── mission_book/assistant_workspace ──→ Host → 主引擎 AssistantWorkspaceBridge
  · 受限方法：draft/send/stop/image/removeImage/stageRecord/confirm/reject/
    checkOutcome/newSession/voiceStart/voiceFinish/voiceCancel/answerProactive/
    openPendingRequest/主动通知操作

悬浮小窗引擎 ←─ mission_book/assistant_overlay ── Host
  · consumePendingOpen / consumeAssistantSession / consumePendingMission / consumeAssistantRecord

主引擎 ── mission_book/windows_overlay ──→ Host
  · closeOverlay / openMain / usage / workspace 转发
```

- 原生 `mission_book/windows_overlay` 只允许 `Allowed` 白名单内的助手 UI 动作，不透传任意平台调用。主动悬浮提示携带 `requestId`、`requestVersion` 与选项 ID，经主引擎 `AssistantController.submitInteraction` 重读核验；回答、应用、撤销和忽略使用同一版本化请求。
- 小窗按桥快照的 `pendingRequests`（最多 3 条 + 总数）渲染待处理条，`reviewRequired == true` 的操作显示“查看完整审查”按钮；点击条目经 `_openPendingRequest(requestId)` 调用 `_workspace('openPendingRequest', {'requestId': requestId})`，主引擎转发 `AssistantWorkspaceBridge` 的 `openPendingRequest`。白名单外方法仍返回 `NotImplemented`，Dart `_perform` 捕获 `PlatformException`/`MissingPluginException` 后显示 `无法完成：<method>`。
- 主窗口 `FlutterWindow` 持有 `assistant_overlay_`、`system_tray_`、`usage_monitor_`，窗口销毁时按逆序 `usage_monitor_.reset()` → `system_tray_.reset()` → `assistant_overlay_.reset()`。
- 使用监控 `WindowsUsageMonitor` 与 Android 同构，见[应用使用感知](应用使用感知.md)；`granted` 恒为 true，`enabled` 由本机开关控制。
- 完整对话仍在主窗口工作区显示：原生“会话”入口恢复主窗口并通知 AppShell，经统一助手入口打开固定身份的助手页；宽屏右栏足够时显示会话侧栏，不足时由 AssistantPage 隐藏。

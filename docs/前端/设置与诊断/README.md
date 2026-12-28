# 设置与诊断架构

> 承载本机偏好（外观/动效/界面比例/小组件外观）、首次体验状态、用户错误提示与全局错误诊断日志，并按 native/web 分平台提供设备信息、文件选择与联网能力；只描述本机 UI 偏好与能力边界，不持有任务、目标或账号业务事实。

## 目录

| 文档 | 内容 |
|---|---|
| README.md（本文件） | 设置域、诊断日志、用户错误提示、平台/Web 适配的架构摘要 |

## 模块职责

- **全局配置与安全存储（`core/config`）**：通过 `AppRuntimeConfig`、`AppStorageKeys` 与 `defaultAppSecureStorage` 统一收口编译期环境变量、超时/体积上限、安全端点校验及全项目 SQLite/安全存储/偏好文件/Web 键命名空间，消除平行硬编码并隔离非聊天模型凭据（转写、搜索、TTS）。
- **设置域（`application/settings`）**：定义外观、动效、界面比例等本机偏好模型（`ChangeNotifier`），保存成功后才切换、读取失败保持默认并记录 `error`；通过 `appSettingsCatalog` / `searchAppSettings` 提供覆盖全局与 AI 助手子页的统一设置搜索索引；首次体验与资料是应用偏好，不是账号。不负责任务/目标状态机，不写业务数据库。
- **诊断（`core/diagnostics`）**：全局捕获同步/异步错误并写入脱敏日志（覆盖 PEM 私钥、云商与代码托管密钥、JWT、URL 账号密码/查询密钥、Bearer/键值与数据库绑定参数）；只记录时间、来源、类型/文本与堆栈，绝不因写日志失败打断启动或业务。不提供 UI 查看/导出入口，日志仅落盘（native）或 console（web）。
- **用户错误提示（`application/errors`）**：把异常映射为可展示文案——仅保留业务拒绝的中文原因，其余一律用操作级 `fallback`；不泄露路径、URL、响应正文与凭据。
- **平台/Web 适配（`application/platform`、`data/platform`、`application/web`、`data/web`）**：把设备信息、文件选择、备份保存、联网搜索/抓取封装为端口；native 走文件/MethodChannel（Android 备份放开 4 GiB，Windows 通知设置直达 `ms-settings:notifications` 并支持 `WindowsPendingRequestNotificationPort`），web 走 localStorage/Blob 下载（含同步基线 `mission_book.sync_baseline.*`）、网页端提示自动更新、语音设置页引导在线转写，并统一隐藏原生拍照入口。设置页与全局搜索按真实可用能力（`voiceOutput`/`voiceCall`/`development`/`planningSchedules`）过滤。
- **边界**：`application/platform/*` 只定义抽象端口与纯类型，绝不 `import`/`export` 任何 `lib/data/**`；具体实现在 data 层按平台条件导入，只由 `lib/app_services.dart` 构造为 `PlatformPorts` 并经 `PlatformPortsScope` 下发，presentation 不直接引用 data。

## 权限效果与能力请求

- 助手设置按模型与工具、语音、记忆与自动化、权限、设备与扩展分组。语音通话复用输入和朗读设置，应用感知、白名单、监督策略与免打扰集中在监督页。
- 系统能力请求由该摘要条目与 `AppDevice.capabilities()` 探针登记，不做系统设置轮询；返回应用或打开系统设置后刷新。

## 文件地图

按子领域分组（Flutter 侧统一在 `missionbook-flutter/lib` 下）。

| 文件 | 职责 |
|---|---|
| **全局配置与设置索引** | |
| [app_config.dart](../../../missionbook-flutter/lib/core/config/app_config.dart) / [app_secure_storage.dart](../../../missionbook-flutter/lib/core/config/app_secure_storage.dart) | `AppRuntimeConfig`（环境变量、超时/上限、安全端点校验）、`AppStorageKeys`（跨存储层键命名空间与凭据隔离）与统一 `defaultAppSecureStorage` |
| [app_settings_index.dart](../../../missionbook-flutter/lib/application/settings/app_settings_index.dart) | 全项目设置单一搜索索引（支持全角半角归一化、中英文与同义词模糊匹配及平台/能力过滤） |
| **设置模型与存储** | |
| [appearance_settings.dart](../../../missionbook-flutter/lib/application/settings/appearance_settings.dart) | `ThemeSettings`/`UiScaleSettings`/`MotionSettings` 及枚举；读写注入、generation 防竞态；动效以 JSON 线格式兼容旧版单枚举值 |
| [local_settings_stores.dart](../../../missionbook-flutter/lib/data/settings/local_settings_stores.dart) | 条件导出 native/web 工厂（`createThemeSettings` 等） |
| [local_settings_stores_native.dart](../../../missionbook-flutter/lib/data/settings/local_settings_stores_native.dart) | 应用支持目录 `page_theme.txt`/`page_motion.txt`/`page_ui_scale.txt`、`onboarding_v1.txt`/`onboarding_permissions_v1.txt`；临时文件+rename 原子写 |
| [local_settings_stores_web.dart](../../../missionbook-flutter/lib/data/settings/local_settings_stores_web.dart) | localStorage `mission_book.page_theme`/`page_motion`/`page_ui_scale`/`onboarding_v1`/`onboarding_permissions_v1` |
| **端口与设备信息** | |
| [device_settings_ports.dart](../../../missionbook-flutter/lib/application/settings/device_settings_ports.dart) | `OnboardingStore`、`LocalProfile`、`ObservationController`（进程内单例）、`DeviceCapabilities`、`AppDevice` 端口契约 |
| [app_device_platform.dart](../../../missionbook-flutter/lib/data/settings/app_device_platform.dart) | 设备信息实现的条件导出 |
| [app_device_native.dart](../../../missionbook-flutter/lib/data/settings/app_device_native.dart) | `NativeAppDevice`：`local_profile.json` 独立偏好文件；`capabilities` 经 `mission_book/device` 通道，架构由 `Abi.current()` 映射；Android/Windows 打开系统设置；备份落临时文件后走通道/文件对话框 |
| [app_device_web.dart](../../../missionbook-flutter/lib/data/settings/app_device_web.dart) | `WebAppDevice`：资料存 `mission_book.local_profile`；版本取编译期环境变量；备份用 Blob+a[download]，仅确认交接不确认保存；`openSettings`/`saveBackupFile` 抛 `UnsupportedError` |
| **小组件外观设置** | |
| [application/platform/today_widget_appearance.dart](../../../missionbook-flutter/lib/application/platform/today_widget_appearance.dart) | 今日小组件外观 v2 的纯模型/枚举/取值域 `TodayWidgetAppearanceLimits`、读取·保存·预览结果，以及 `TodayWidgetAppearanceStore` 抽象端口 |
| [application/platform/usage_widget_appearance.dart](../../../missionbook-flutter/lib/application/platform/usage_widget_appearance.dart) | 使用统计外观 v1 的模型、取值域与 `UsageWidgetAppearanceStore` 抽象端口 |
| [data/settings/today_widget_appearance.dart](../../../missionbook-flutter/lib/data/settings/today_widget_appearance.dart) | `PlatformTodayWidgetAppearanceStore`：经 `TodayWidgetBridge` 实现 `load()/save()/redrawWidgets()/preview()`，并转发 application 模型 |
| [data/settings/usage_widget_appearance.dart](../../../missionbook-flutter/lib/data/settings/usage_widget_appearance.dart) | `PlatformUsageWidgetAppearanceStore`：经 `UsageWidgetBridge` 实现读取/保存/重绘/预览 |
| **诊断日志** | |
| [diagnostic_log.dart](../../../missionbook-flutter/lib/core/diagnostics/diagnostic_log.dart) | `DiagnosticReporter` 安装全局处理器、串行写队列；`formatDiagnosticRecord` UTC+来源+类型；`redactDiagnosticText` 脱敏；512 KiB 上限与消息/堆栈截断 |
| [diagnostic_log_platform.dart](../../../missionbook-flutter/lib/core/diagnostics/diagnostic_log_platform.dart) | 写入端条件导出 |
| [diagnostic_log_io.dart](../../../missionbook-flutter/lib/core/diagnostics/diagnostic_log_io.dart) | 应用支持目录 `diagnostics/missionbook-diagnostic.log`，超限轮转为单份 `.1` 备份 |
| [diagnostic_log_web.dart](../../../missionbook-flutter/lib/core/diagnostics/diagnostic_log_web.dart) | 无应用支持目录，降级 `debugPrint`（console），不保留本地文件 |
| **用户错误提示** | |
| [user_error_message.dart](../../../missionbook-flutter/lib/application/errors/user_error_message.dart) | `userErrorMessage`：仅保留中文业务原因（≤240 字、含中文、无路径/URL/凭据），否则返回 `fallback` |
| **平台端口与文件选择** | |
| [application/platform/platform_ports.dart](../../../missionbook-flutter/lib/application/platform/platform_ports.dart) | `PlatformPorts` 端口集合 + `PlatformPortsScope`（InheritedWidget）；未装配时 `of` 抛 `StateError('PlatformPorts 未装配')` |
| [application/platform/file_source.dart](../../../missionbook-flutter/lib/application/platform/file_source.dart) | 纯类型 `PickedFileSource`（name/length/openRead） |
| [application/platform/assistant_attachment_picker.dart](../../../missionbook-flutter/lib/application/platform/assistant_attachment_picker.dart) | `AssistantAttachmentPicker` 抽象端口（`pickImage`/`pickAttachments`/`pickDevelopmentFiles`） |
| [application/platform/backup_file_picker.dart](../../../missionbook-flutter/lib/application/platform/backup_file_picker.dart) | `BackupFileSource` 别名与 `BackupFilePicker` 抽象端口 |
| [application/platform/speech_model_store.dart](../../../missionbook-flutter/lib/application/platform/speech_model_store.dart) | `SpeechModelStore`/`LocalSpeechBackend` 等纯契约（含 `pcm16ToFloat32`、`senseVoiceFiles`） |
| [data/assistant/assistant_attachment_picker.dart](../../../missionbook-flutter/lib/data/assistant/assistant_attachment_picker.dart) | `PlatformAssistantAttachmentPicker`：按扩展名/MIME 与大小上限校验 |
| [data/backup/backup_file_picker.dart](../../../missionbook-flutter/lib/data/backup/backup_file_picker.dart) | `PlatformBackupFilePicker`：选 ZIP 并校验 ≤ `maxBackupBytes`（与 `maxBackupArchiveBytes` 同源，原生 4 GiB） |
| [data/speech/speech_model_store.dart](../../../missionbook-flutter/lib/data/speech/speech_model_store.dart) | 条件导入 native/stub 的 `createSpeechModelStore`/`createLocalSpeechBackend` 工厂 |
| [file_picker.dart](../../../missionbook-flutter/lib/data/platform/file_picker.dart) | `pickPlatformFiles`/`pickPlatformFile`、`readPickedFileBytes` 按上限读并抛 `FormatException`，转出 `PickedFileSource` |
| [file_picker_native.dart](../../../missionbook-flutter/lib/data/platform/file_picker_native.dart) | `FileSelectorPlatform.openFile/openFiles` 实现 |
| [file_picker_web.dart](../../../missionbook-flutter/lib/data/platform/file_picker_web.dart) | 动态 `input[type=file]`，`Blob.slice` 64 KiB 分块 `openRead`，`oncancel` 返回空 |
| **Web 适配** | |
| [web_service.dart](../../../missionbook-flutter/lib/application/web/web_service.dart) | `WebService`：`WebSettingsStore`/`SearchQuotaStore` 端口、`configuration`/`search`（Tavily，额度与 432/433/429 处理）/`fetch`（仅公开 HTTP(S)、≤3 重定向、2 MB、正文抽取与分页） |
| [public_http_client.dart](../../../missionbook-flutter/lib/data/web/public_http_client.dart) | 抓取客户端条件导出 |
| [public_http_client_io.dart](../../../missionbook-flutter/lib/data/web/public_http_client_io.dart) / [public_http_client_stub.dart](../../../missionbook-flutter/lib/data/web/public_http_client_stub.dart) | 自定义 `connectionFactory`：DNS 校验公网地址（排除私网/保留/Fake-IP）并与实际连接同 IP，防 SSRF；Web stub 抛 `UnsupportedError` |
| [web_settings_store.dart](../../../missionbook-flutter/lib/data/web/web_settings_store.dart) | `SecureWebSettings`：Tavily Key 存安全存储、月度上限 0~1000；`DriftSearchQuota`：`search_usage(month,credits)` 原子 reserve/exhaust/used |

[settings_page.dart](../../../missionbook-flutter/lib/presentation/me/settings_page.dart) 按应用偏好、账号与数据、提醒与权限、桌面小组件、帮助与关于分组。目录和搜索复用可用设置行与操作，先按平台、服务和作用域过滤，再限制结果数量。动效强度、曲线与转场共用弹层，搜索可直达对应标签。开关行与开关本身共用一个回调。[app_settings_scopes.dart](../../../missionbook-flutter/lib/presentation/theme/app_settings_scopes.dart) 经 `ThemeSettingsScope`/`UiScaleSettingsScope` 把偏好下发整棵导航树；备份细节见数据备份与恢复模块。

## 数据流概览

```
启动装配（app.dart）
  ├→ createThemeSettings / createMotionSettings / createUiScaleSettings（local_settings_stores 条件导出）
  │     native: 应用支持目录 page_*.txt（临时文件 + rename 原子写）；web: localStorage mission_book.page_*
  ├→ *.load()：成功取保存值，失败保默认并置 error（不阻塞启动）
  └→ ThemeSettingsScope / UiScaleSettingsScope（InheritedNotifier）→ 页面 Theme.of / 缩放消费

小组件外观（settings_page → widget_appearance_editor 共享草稿、预览和保存 → widget_appearance_forms 分别绘制今日与使用统计字段）
  → PlatformPortsScope.of(context).todayWidgetAppearance / usageWidgetAppearance
  → store.load()/save(appearance)/redrawWidgets()/preview(...)
  → TodayWidgetBridge / UsageWidgetBridge（MethodChannel）
  → 原生负责默认值、持久化与 RemoteViews 渲染回执 renderedPng

诊断写入（main.bootstrapMissionBook，先于装配）
  → DiagnosticReporter.install()（FlutterError.onError + PlatformDispatcher.onError + runZonedGuarded）
  → formatDiagnosticRecord（UTC/来源/类型 + 脱敏 + 长度截断）→ 串行队列
  → DiagnosticLogWriter：native 512 KiB 轮转 .1 文件；web debugPrint(console)

联网（app_services 装配）
  → WebService(settings: SecureWebSettings, quota: DriftSearchQuota, fetchClient: publicHttpClient)
  → search/fetch：native 校验公网地址后请求；web client stub 抛 UnsupportedError

错误提示（页面 catch）
  → userErrorMessage(error, fallback) → 保留中文业务原因，否则操作级兜底文案
```
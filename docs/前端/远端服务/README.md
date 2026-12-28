# 远端服务架构

> 提供可选的「云端账号与设备授权」「版本更新检查」和「整库快照多端同步」三项远端能力；未配置服务地址时整体禁用，全部业务数据仍在本机离线运行。

## 目录

| 文档 | 内容 |
| --- | --- |
| [术语](../../术语.md) | 跨模块领域术语（任务、排期、回执等） |

## 版本更新

主界面首次显示后，Android 和 Windows 按平台、架构和渠道检查一次。设置中的检查可重新查看被忽略的版本，更新日志从 `/api/v1/releases/history` 读取。离线启动静默跳过。低于最新版本 minimumBuild 时，成功检查后隐藏稍后和忽略操作。

`ReleaseManager` 协调启动与手动检查，`NativeReleaseStore` 在缓存目录限量下载、校验 SHA-256，安装前复核。Android 交由系统确认，Windows 使用 Inno Setup 安装并重启，旧 ZIP 由用户解压。Web 沿用网页链接。

## 整库快照同步

- **范围与细分选择**：底层仍传输完整账号快照（gzip JSON 行快照 + 附件清单，附件按 sha256 内容寻址），但每台设备可通过 `SyncScope`（`SyncScopeCategory`）细分勾选 **目标与大纲 / 任务与执行 / 独立记录 / AI 会话 / AI 记忆 / 分析与总结**（提供「全部同步 / 仅任务与目标 / 仅 AI 会话 / 暂不同步业务」快捷预设；勾选任务/记录/记忆时因 SQLite 外键自动包含目标与大纲，AI 会话与分析总结完全独立）。
  - 合并时以「上次同步基线 / 本机 / 云端」做逐行逐字段三方合并；范围外类别**本机保原样、云端保原样、不产生冲突、不下载不上传对应附件、不触发静默变更检测**。
  - `StoredBaseline` 记录 `syncedScopes`（兼容旧版无该字段基线）；取消勾选某类别后立刻缩减跟踪范围，再次勾选走无基线安全并集合并，杜绝离线删除误同步。
  - 隔离校验在细分模式下同时校验本机合并视图（`M_en ∪ L_dis`）与云端目标视图（`M_en ∪ R_dis`），防止破坏云端其他设备的外键约束。
  - 始终不同步设备本机状态：`proactive_inbox`、`analysis_jobs`、`memory_usage`、`search_usage`、同步元数据、凭据、偏好与权限设置。
- **冲突**：字段冲突逐字段选择；删改冲突、合并后结构/隔离校验不成立的聚合整体选择；会话双端续聊自动另存“（另一设备）”会话。存在待处理冲突期间不自动应用远端也不自动上传，再次进入冲突页按最新本机状态重新合并。
- **可靠性**：应用前先在隔离内存库执行备份恢复的全部校验（外键、JSON、会话序号、任务阶段推导、附件引用、记录/任务归属与节点环路/快照列集合）加“全局最多一个运行中任务”；不通过的聚合按跨聚合依赖无关的最小回退集合转为冲突。应用在单事务内只写变化行，写入期间暂停触发器后再恢复（不产生 `analysis_jobs`，并清理失去引用的本机 `memory_usage` 计数行）；应用前保存同步前快照（最近 5 份，可一键还原，还原清空基线并按最新状态重新合并）；本机指纹排除 `cloud.snapshotSync.*` 同步元数据键；服务端保留 20 个版本、409 重新合并、`uploadId` 幂等（客户端按内容摘要复用待确认上传编号）。同步附件写入与启动清理共用 `AttachmentCoordinator` 互斥队列，已下载待应用附件键纳入清理保护。
- **触发**：本机自动同步默认开启，可在同步中心关闭；关闭后仅手动同步，设置不随快照或备份迁移。开启时启动/回前台/登录态恢复后拉取 head（版本未变跳过下载）；本地改动通过聚合摘要对比检测（订阅表更新并定期轮询本地摘要），静默 90 秒后同步；切后台尽力上传一次；网络异常按退避间隔重试。轮询不检查云端，当前不提供双向实时同步。
- **绑定**：首次成功访问云端后把 `server + account` 写入 `app_settings` 的 `cloud.snapshotSync.` 命名空间；换账号需在同步中心解除绑定（不删本机数据，清空基线）。启动时清理旧 v1 `cloud.missionSync.v1.` 设置。

## 模型配置同步

模型配置独立于业务快照，通过 `/api/v1/sync/model-config` 保存账号级单份当前配置，默认关闭；打开需要明确确认上传模型服务、模型目录、默认选择和相应 API Key。服务端可读取内容，并非端到端加密；语音转写、搜索与扩展 TTS 音色的独立凭据均不属于此范围。开启时尝试同步一次，随后须在同步中心手动同步模型配置。

每次先读取云端和版本，再按安全存储中的账号绑定摘要比较双方；新设备未修改过默认配置时可拉取云端，双方均有修改或首次都有不同配置时要求用户整体选择，不显示密钥。上传采用版本比较避免覆盖其他设备的新版本；本机应用前校验账号、等待工作区停止并再次核对本地摘要，完成后重建工作区。模型配置写入与快照应用共用串行队列，账号会话在模型写入期间保持稳定。本机仅在安全存储中保存目录、密钥和同步摘要，不将密钥写入 SQLite、普通快照或日志。

关闭该账号的模型同步会删除服务端当前模型配置及密钥并阻止其他设备继续上传，不删除各设备本机配置；已有服务器数据库备份或 WAL 可能仍保留此前内容，需要通过服务器备份保留策略另行处理。

## 模块职责

- **负责**：
  1. 通过统一 HTTP 客户端 `MissionBookApi` 对接后端 `/api/v1/auth/**`、`/api/v1/users/me/**`、`/api/v1/sync/**` 与 `/api/v1/releases/check`。
  2. 通过 `CloudAccountController` 管理双 Token 会话持久化（`SecureCloudSessionStore`，独立于 SQLite 备份）、单飞自动刷新、个人资料改密、多设备列表、`sync_enabled` 显式授权开关与远程踢出。
  3. 通过 `SnapshotSyncService` + `DriftSnapshotSyncStore` 在登录且本机开启同步授权后，自动/手动同步完整业务数据、助手会话与正式附件；在同步中心管理冲突、同步前快照与绑定。
- **不负责**：核心业务事实存储（所有任务、执行事件、材料、记录、目标、总结、记忆全部在本机 SQLite 完成，登录绝不自动上传）；服务端 v1 `/api/v1/sync/missions` 客户端已退役，仅服务端保留一个版本。

## 文件地图

**应用层（`lib/application/cloud/`）**

| 文件 | 职责 |
| --- | --- |
| [cloud_account_models.dart](../../../missionbook-flutter/lib/application/cloud/cloud_account_models.dart) | `CloudApiException`、`CloudServiceException`、`CloudDeviceIdentity`、`CloudUserProfile`、`CloudDevice`、`CloudAuthSession` 与统一协议解析 |
| [cloud_account_ports.dart](../../../missionbook-flutter/lib/application/cloud/cloud_account_ports.dart) | `CloudAuthRemote`、`CloudSessionStore` 纯抽象端口 |
| [cloud_account_controller.dart](../../../missionbook-flutter/lib/application/cloud/cloud_account_controller.dart) | `CloudAccountController`：双 Token 状态、单飞防重放自动刷新 `withValidAccessToken`（含会话变更竞态防护）、登录/注册/改密/设备授权/登出编排 |
| [release_check.dart](../../../missionbook-flutter/lib/application/cloud/release_check.dart) | `ReleaseChecker` 契约、`ReleaseCheckResult`、`AvailableRelease` |
| [sync_catalog.dart](../../../missionbook-flutter/lib/application/cloud/sync_catalog.dart) | 同步聚合类型 `SyncAggregateKind`、聚合到 `SyncScopeCategory` 唯一映射、表元信息 `SyncTableSpec`、`SyncCatalog` 与设置键分类 |
| [sync_snapshot.dart](../../../missionbook-flutter/lib/application/cloud/sync_snapshot.dart) | 快照模型/JSON/gzip 编解码、规范化 JSON 摘要、`SyncDataset`、附件引用闭包 |
| [three_way_merge.dart](../../../missionbook-flutter/lib/application/cloud/three_way_merge.dart) | 纯 Dart 细分范围三方合并 `threeWayMerge`：范围内行/字段合并、范围外本机/云端双视图保留（`merged` / `remoteMerged` / `enabledMerged`）、字段与删改冲突、执行结构校验、会话分叉另存、分析取较新、回执并集与按范围聚合摘要 |
| [snapshot_sync_ports.dart](../../../missionbook-flutter/lib/application/cloud/snapshot_sync_ports.dart) | 远端端口 `SnapshotSyncRemote`、本机存储端口 `SnapshotSyncStore`、`StoredBaseline`（含 `syncedScopes`）与同步模型/异常 |
| [snapshot_sync_service.dart](../../../missionbook-flutter/lib/application/cloud/snapshot_sync_service.dart) | `SnapshotSyncService` 编排：细分范围拉取/合并/双侧校验/选择性附件传输/应用/上传、409 重试、uploadId 幂等、静默上传、绑定与冲突会话、同步前快照还原 |
| [sync_preferences.dart](../../../missionbook-flutter/lib/application/cloud/sync_preferences.dart) | `SyncScopeCategory`、`SyncScope`（外键依赖闭合与快捷预设）与本机自动同步偏好及存储端口 |
| [model_config_sync_service.dart](../../../missionbook-flutter/lib/application/cloud/model_config_sync_service.dart) / [model_config_sync_ports.dart](../../../missionbook-flutter/lib/application/cloud/model_config_sync_ports.dart) | 账号级模型配置开关、先拉后比、整体冲突选择、版本竞争与安全存储端口 |
| [sync_conflict_view.dart](../../../missionbook-flutter/lib/application/cloud/sync_conflict_view.dart) | 冲突页展示模型与中文字段标签/值格式化、任务执行时间线摘要、会话最后消息摘要 |

**数据层（`lib/data/cloud/`）**

| 文件 | 职责 |
| --- | --- |
| [missionbook_api.dart](../../../missionbook-flutter/lib/data/cloud/missionbook_api.dart) | `MissionBookApi`：实现 `ReleaseSource`、`CloudAuthRemote`、`SnapshotSyncRemote`（快照 head/下载/上传、附件 HEAD/PUT/GET），统一解析后端 `ApiErrorResponse` |
| [secure_cloud_session_store.dart](../../../missionbook-flutter/lib/data/cloud/secure_cloud_session_store.dart) | `SecureCloudSessionStore`：经 `FlutterSecureStorage` 按服务地址隔离保存会话与稳定 `deviceId` |
| [secure_model_config_sync_store.dart](../../../missionbook-flutter/lib/data/cloud/secure_model_config_sync_store.dart) | 安全存储模型目录与对应凭据的采集、校验、应用和同步摘要；拒绝语音与搜索专用凭据引用 |
| [sync_aggregate_catalog.dart](../../../missionbook-flutter/lib/data/cloud/sync_aggregate_catalog.dart) | `SyncAggregateCatalog` 唯一映射：22 张同步表到聚合的主键/归属列，4 张明确不同步表及原因 |
| [drift_snapshot_sync_store.dart](../../../missionbook-flutter/lib/data/cloud/drift_snapshot_sync_store.dart) | 本机采集（复用备份行采集与稳定附件键）、基线/同步前快照、隔离校验与最多一个运行中任务检查、单事务增量应用（触发器暂停恢复）、同步前快照还原、绑定与待确认上传元数据、本机摘要 |
| [sync_snapshot_storage_base.dart](../../../missionbook-flutter/lib/data/cloud/sync_snapshot_storage_base.dart) | 基线/同步前快照文件编解码与存储契约 |
| [sync_snapshot_storage_io.dart](../../../missionbook-flutter/lib/data/cloud/sync_snapshot_storage_io.dart) | 原生应用支持目录 `cloud_sync/base.json.gz` 与 `cloud_sync/pre-sync/`（保留 5 份、临时文件改名、提供附件保留键） |
| [sync_snapshot_storage_web.dart](../../../missionbook-flutter/lib/data/cloud/sync_snapshot_storage_web.dart) | 浏览器内存版基线/同步前快照存储（刷新后重新同步） |
| [sync_snapshot_storage.dart](../../../missionbook-flutter/lib/data/cloud/sync_snapshot_storage.dart) | 平台条件导出 |
| [sync_local_settings.dart](../../../missionbook-flutter/lib/data/cloud/sync_local_settings.dart) | `cloud.snapshotSync.` 与旧 `cloud.missionSync.v1.` 本机同步元数据前缀判断（备份/快照排除） |

**表现层（`lib/presentation/me/`）**

| 文件 | 职责 |
| --- | --- |
| [me_page.dart](../../../missionbook-flutter/lib/presentation/me/me_page.dart) | 我的页：顶部单行身份卡（云端模式下以纯文本展示账号状态或昵称与邮箱，代替本机名称；胶囊「仅本机使用 / 云端同步」与助手侧栏切换同款样式，点击云端同步在未登录时进入登录页；未登录隐藏编辑，已登录点编辑修改账号昵称）；纯本机模式不显示编辑与胶囊 |
| [cloud_account_page.dart](../../../missionbook-flutter/lib/presentation/me/cloud_account_page.dart) | 云端账号与设备页：登录/注册切换、改昵称/改密码、本机同步红线开关、打开同步中心、解除本机同步绑定、已登录设备列表与远程下线、单端/全端登出 |
| [sync_center_page.dart](../../../missionbook-flutter/lib/presentation/me/sync_center_page.dart) | 同步中心：登录/授权引导、自动同步开关、同步范围预设与 6 项业务类别联动开关、模型同步、最近成功时间、待处理冲突、立即同步、同步前快照还原与解除绑定 |
| [sync_model_config_card.dart](../../../missionbook-flutter/lib/presentation/me/sync_model_config_card.dart) | 账号级模型同步启停、密钥上传确认、手动同步与整体冲突选择 |
| [sync_conflict_page.dart](../../../missionbook-flutter/lib/presentation/me/sync_conflict_page.dart) | 冲突页：字段冲突逐字段选择、聚合冲突整体选择、全部保留本机/全部保留云端、全部选完才可应用，选择校验失败时刷新展示 |
| [settings_page.dart](../../../missionbook-flutter/lib/presentation/me/settings_page.dart) | 设置页聚合「云端账号与设备」「云端同步」与「检查更新」入口 |

## 数据流概览

```text
启动装配（app_services.dart）
└── MissionBookApi.configured()（读取 MISSIONBOOK_API_BASE_URL；发布版强制 HTTPS，
    非发布版仅允许 localhost / 127.0.0.1 / ::1 的 HTTP）
    ├── 未配置 → _cloudAccount = null, _snapshotSync = null（功能完全隐藏，纯本地运行）
    └── 已配置
        ├── CloudAccountController(remote: api, store: SecureCloudSessionStore)..initialize()
        └── SnapshotSyncService(
              remote: api,
              store: DriftSnapshotSyncStore(db, AttachmentStore, cloud_sync 文件存储),
              catalog: SyncAggregateCatalog,
              applyGuard: 停止旧工作区后台服务（保留数据库与同步服务），
              onReloadRequested: runtime.reload() 重建工作区)

账号登录与授权（CloudAccountPage，入口：我的页账号卡片 / 设置页）
└── CloudAccountController.register/login → 保存双 Token（新设备 syncEnabled 默认 false）
    └── 用户显式打开开关 → PATCH /api/v1/users/me/devices/{deviceId}/sync

同步一次（手动；自动同步开启时亦在启动/回前台/静默 90s/切后台触发）
└── SnapshotSyncService.syncNow()
    ├── 绑定校验（cloud.snapshotSync. binding 与服务地址/账号一致，否则需解除绑定）
    ├── GET /sync/snapshots/head；schemaVersion/Fingerprint 不一致 → 提示升级、不写入
    ├── 本机采集（复用备份行采集：仅同步表 + 业务设置/会话文件夹 + 稳定附件键清单）
    ├── 基线 base.json.gz + 云端 head：版本未变跳过下载，否则下载并校验 sha256/size
    ├── threeWayMerge（基线/本机/云端）：聚合摘要快速跳过，行字段合并，会话/执行增量
    ├── 构建合并附件清单（key -> sha256）→ 隔离内存库全量校验 + 最多一个运行中任务；
    │   校验失败聚合转为冲突
    ├── 有冲突 → 记录待处理数、不写入不上传；ConflictPage 重新计算后逐项选择
    └── 无冲突
        ├── 附件：本机缺失先下载并复核 sha256 后按稳定键写入；上传前补传服务端缺失附件
        ├── 需要时经 applyGuard 停止旧工作区，单事务只写变化行（暂停/恢复触发器、
           核对本机指纹、保存同步前快照）→ runtime.reload() 重建工作区
        ├── 需要时 PUT /sync/snapshots（X-Base-Version 当前 head、X-Upload-Id 幂等）
        │   409 → 重新下载 head 再合并；响应丢失后重试复用/识别已提交版本
        └── 保存 base.json.gz（新版本号）与最近成功时间，清除待确认上传
```

## 错误翻译与失败降级

| 情形 | 行为 |
| --- | --- |
| 401（刷新后仍失败） | `SnapshotSyncException('请先登录，或重新登录后再同步')` |
| 403 `SYNC_NOT_AUTHORIZED` | `SnapshotSyncException('当前设备尚未开启云端同步，请先开启本机同步授权')` |
| 403 `ACCOUNT_DISABLED` | `SnapshotSyncException('当前账号已被停用，无法同步')` |
| `schemaVersion` / `schemaFingerprint` 不一致 | `SnapshotSyncSchemaMismatchException('两台设备应用版本不一致，请先把两台设备升级到同一版本')`，不写入 |
| 绑定其他账号 | `SnapshotSyncBindingConflictException`，提示在同步中心解除绑定 |
| 上传 409 | 重新拉取 head 合并再上传（最多 3 次）；附件与本地变更已应用时不回退，基线待上传成功后更新 |
| 应用前本机数据变化 | `SnapshotSyncLocalChangedException`，重新采集/合并；冲突选择页提示重新计算冲突 |
| 前台助手/导入进行中 | `SnapshotSyncDeferredException`，不停止工作区，稍后自动重试 |
| 网络失败 / 超时 / 503 | 保留本机状态与待确认上传编号，按退避间隔重试；弹层/同步中心展示中文提示 |
| 运行期关闭 | `close()` 取消定时器与订阅，等待在途同步结束 |

## 备份与附件边界

- 备份与恢复过滤 `cloud.snapshotSync.` 与旧 `cloud.missionSync.v1.` 同步元数据；同步快照与云端同步同样排除设备本机状态。
- 启动附件清理会额外保留同步前快照清单引用的附件键，保证一键还原时原件仍在；同步应用只新增文件、不删除原件。
- 附件下载先校验字节数与 sha256 再以稳定键原子写入，不换新键、不重映射行内引用。

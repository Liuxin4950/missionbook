# 远端服务架构

> 提供可选的「云端账号与设备授权」「版本更新检查」和「统一分域多端同步（`/api/v2/sync`）」三项远端能力；未配置服务地址时整体禁用，全部业务数据仍在本机离线运行。

## 目录

| 文档 | 内容 |
| --- | --- |
| [术语](../../术语.md) | 跨模块领域术语（任务、排期、回执等） |

## 版本更新

主界面首次显示后，Android 和 Windows 按平台、架构和渠道检查一次。设置中的检查可重新查看被忽略的版本，更新日志从 `/api/v1/releases/history` 读取。离线启动静默跳过。低于最新版本 minimumBuild 时，成功检查后隐藏稍后和忽略操作。

`ReleaseManager` 协调启动与手动检查，`NativeReleaseStore` 在缓存目录限量下载、校验 SHA-256，安装前复核。Android 交由系统确认，Windows 使用 Inno Setup 安装并重启，旧 ZIP 由用户解压。Web 沿用网页链接。

## 统一分域快照同步（`/api/v2/sync`）

- **按域独立版本链与零浪费带宽**：业务数据在云端按 6 个域独立存储版本链与分域快照（`mission-book-domain-snapshot` v2，gzip JSON + 附件清单，附件共用 `sync_files` 按 sha256 内容寻址）：**目标与大纲（`goals`）/ 任务与执行（`tasks`）/ 独立记录（`records`）/ AI 会话（`sessions`）/ AI 记忆（`memory`）/ 分析与总结（`analysis`）**。
  - 每台设备通过 `SyncScope`（`SyncScopeCategory`）细分勾选同步范围（快捷预设：全部同步 / 仅任务与目标 / 仅 AI 会话 / 暂不同步业务；勾选任务/记录/记忆时因 SQLite 外键自动包含 `goals`，`sessions` 与 `analysis` 完全独立）。
  - 每次同步仅调用一次 `GET /api/v2/sync/head` 获取 6 域最新版本号、体积、历史占用与附件总字节；**仅下载已勾选且云端版本变化的分域快照**，未勾选类别零下载、零解析、零上传、零本机基线占用。
  - 提交采用 `PUT /api/v2/sync/commit` 单事务多域原子提交：仅提交本次发生变化的域。正交域（如电脑高频提交 `sessions`、手机提交 `tasks`）**永不互撞 409**；有外键关系的域（如 `goals` + `tasks`）在同一 PostgreSQL 事务内原子生效，杜绝外键撕裂读。
  - 本机按域维护独立基线 `cloud_sync/domains/<domain>.json.gz`（取消勾选某域立即删除该域本地基线；后续重新勾选走无基线安全并集合并，杜绝离线删除误传）。
  - 始终不同步设备本机状态：`proactive_inbox`、`analysis_jobs`、`memory_usage`、`search_usage`、同步元数据、凭据、偏好与权限设置。
- **冲突与可靠性**：
  - 字段冲突逐字段选择；删改冲突、合并后结构/隔离校验不成立的聚合整体选择；会话双端续聊自动另存“（另一设备）”会话。
  - 应用前在隔离内存库执行单侧全量校验（外键、JSON、会话序号、任务阶段推导、附件引用、记录/任务归属与节点环路/列集合）加“全局最多一个运行中任务”；不通过的聚合按最小回退集合转为冲突。
  - 应用在单事务内只写变化行（暂停/恢复触发器，不产生 `analysis_jobs`，清理失引用 `memory_usage`），应用前保留最近 5 份整库同步前快照支持一键还原；`commitId` 保证响应丢失后幂等重试。
- **云端与双端数据管理**：`DataManagementService` 直接复用 `SnapshotSyncRemote`（`headDomains` + `commitDomains(..., cleanup: true, pruneDomains: ...)`），支持**本机 / 云端 / 双端（`DataLocation.both`）**三种清理模式：可按类别细分删除或一键全选统一清空；双端清理采用“先双侧隔离校验 → 先更新云端 → 再清理本机”顺序，云端并发冲突时立即中止且不触碰本机数据；服务端联合全部 6 域保留快照回收无引用附件。
- **触发与绑定**：默认开启自动同步（可在同步中心关闭）；开启时启动/回前台拉取 head，本地改动经按范围聚合摘要静默 90 秒后同步，切后台尽力上传一次。同步中心同时展示各域实时云端版本与体积（`云端 vN · 大小` / `本机不同步`）。

## 模型配置同步（`/api/v2/sync/model-config`）

模型配置收口在同一后端统一同步控制器（`/api/v2/sync/model-config`），仍保持账号级单份当前配置、零历史版本、关闭即擦除且全路径 `Cache-Control: no-store`；语音转写、搜索与扩展 TTS 音色的独立凭据（`MISSIONBOOK_TTS_*`）严格排除。开启时尝试同步一次，随后在同步中心手动同步；密钥仅存于本机 `FlutterSecureStorage` 与云端专用表，绝不落盘到 SQLite、业务快照或日志。

## 模块职责

- **负责**：
  1. 通过统一 HTTP 客户端 `MissionBookApi` 对接后端 `/api/v1/auth/**`、`/api/v1/users/me/**`、`/api/v1/releases/**` 与 `/api/v2/sync/**`。
  2. 通过 `CloudAccountController` 管理双 Token 会话持久化（`SecureCloudSessionStore`）、单飞自动刷新、个人资料改密、多设备列表与 `sync_enabled` 显式授权开关。
  3. 通过 `SnapshotSyncService` + `DriftSnapshotSyncStore` + `DataManagementService` 管理分域业务同步、冲突解决、同步前快照还原与本机/云端数据清理。
- **不负责**：核心业务事实存储（所有业务数据在本机 SQLite 完成，登录绝不自动上传）。

## 文件地图

**应用层（`lib/application/cloud/`）**

| 文件 | 职责 |
| --- | --- |
| [cloud_account_models.dart](../../../missionbook-flutter/lib/application/cloud/cloud_account_models.dart) | `CloudApiException`、`CloudServiceException`、`CloudDeviceIdentity`、`CloudUserProfile`、`CloudDevice`、`CloudAuthSession` 与统一协议解析 |
| [cloud_account_ports.dart](../../../missionbook-flutter/lib/application/cloud/cloud_account_ports.dart) | `CloudAuthRemote`、`CloudSessionStore` 纯抽象端口 |
| [cloud_account_controller.dart](../../../missionbook-flutter/lib/application/cloud/cloud_account_controller.dart) | `CloudAccountController`：双 Token 状态、单飞自动刷新 `withValidAccessToken`、登录/注册/改密/设备授权/登出编排 |
| [release_check.dart](../../../missionbook-flutter/lib/application/cloud/release_check.dart) | `ReleaseChecker` 契约、`ReleaseCheckResult`、`AvailableRelease` |
| [sync_catalog.dart](../../../missionbook-flutter/lib/application/cloud/sync_catalog.dart) | `SyncAggregateKind`、聚合到 `SyncScopeCategory` 映射、分域表清单 `tablesForCategory`、`SyncTableSpec`、`SyncCatalog` 与设置键分类 |
| [sync_snapshot.dart](../../../missionbook-flutter/lib/application/cloud/sync_snapshot.dart) | 整库 v1 / 分域 v2 快照编解码、规范化 JSON、`SyncDataset.unionAll` 与附件引用闭包 |
| [three_way_merge.dart](../../../missionbook-flutter/lib/application/cloud/three_way_merge.dart) | 纯 Dart 范围三方合并 `threeWayMerge`、单域提取 `extractDomainDataset`、单域摘要 `domainAggregateDigest`、冲突与会话分叉合并 |
| [snapshot_sync_ports.dart](../../../missionbook-flutter/lib/application/cloud/snapshot_sync_ports.dart) | v2 统一远端端口 `SnapshotSyncRemote`、`RemoteSyncHead`/`RemoteDomainHead`、`DomainCommitPayload`/`PendingDomainCommit` 与按域本机存储端口 `SnapshotSyncStore` |
| [snapshot_sync_service.dart](../../../missionbook-flutter/lib/application/cloud/snapshot_sync_service.dart) | `SnapshotSyncService`：按域拉取/复用基线/单侧校验/多域原子提交、`commitId` 幂等、409 重试、静默上传、`refreshHead` 缓存与冲突会话 |
| [data_management.dart](../../../missionbook-flutter/lib/application/cloud/data_management.dart) | `DataManagementService`：本机、云端与双端（`DataLocation.both`）按类别/统一清理与空间统计（云端优先提交、冲突安全中止） |
| [sync_preferences.dart](../../../missionbook-flutter/lib/application/cloud/sync_preferences.dart) | `SyncScopeCategory`、`SyncScope`（外键依赖闭合与快捷预设）与本机自动同步偏好 |
| [model_config_sync_service.dart](../../../missionbook-flutter/lib/application/cloud/model_config_sync_service.dart) / [model_config_sync_ports.dart](../../../missionbook-flutter/lib/application/cloud/model_config_sync_ports.dart) | 账号级模型配置开关、先拉后比、整体冲突选择与安全存储端口 |
| [sync_conflict_view.dart](../../../missionbook-flutter/lib/application/cloud/sync_conflict_view.dart) | 冲突页展示模型与中文字段标签/值格式化 |

**数据层（`lib/data/cloud/`）**

| 文件 | 职责 |
| --- | --- |
| [missionbook_api.dart](../../../missionbook-flutter/lib/data/cloud/missionbook_api.dart) | `MissionBookApi`：实现 `ReleaseSource`、`CloudAuthRemote`、`SnapshotSyncRemote`（`/api/v2/sync` 分域头/下载/原子提交/附件）与 `ModelConfigRemote`（`/api/v2/sync/model-config`） |
| [secure_cloud_session_store.dart](../../../missionbook-flutter/lib/data/cloud/secure_cloud_session_store.dart) | `SecureCloudSessionStore`：经 `defaultAppSecureStorage` 按服务地址隔离保存会话与稳定 `deviceId` |
| [secure_model_config_sync_store.dart](../../../missionbook-flutter/lib/data/cloud/secure_model_config_sync_store.dart) | 安全存储模型目录与凭据的采集、校验、应用和同步摘要；排除语音、搜索与扩展 TTS 专用凭据 |
| [sync_aggregate_catalog.dart](../../../missionbook-flutter/lib/data/cloud/sync_aggregate_catalog.dart) | `SyncAggregateCatalog` 唯一映射：22 张同步表与 4 张明确不同步表 |
| [drift_snapshot_sync_store.dart](../../../missionbook-flutter/lib/data/cloud/drift_snapshot_sync_store.dart) | 本机采集、按域基线存取、单侧隔离校验、单事务增量应用、同步前快照还原、待确认提交与本机清理 |
| [sync_snapshot_storage_base.dart](../../../missionbook-flutter/lib/data/cloud/sync_snapshot_storage_base.dart) / [sync_snapshot_storage_io.dart](../../../missionbook-flutter/lib/data/cloud/sync_snapshot_storage_io.dart) / [sync_snapshot_storage_web.dart](../../../missionbook-flutter/lib/data/cloud/sync_snapshot_storage_web.dart) | 按域基线 `cloud_sync/domains/<domain>.json.gz` 与同步前快照 `cloud_sync/pre-sync/`（保留 5 份）存储 |
| [sync_local_settings.dart](../../../missionbook-flutter/lib/data/cloud/sync_local_settings.dart) | `cloud.snapshotSync.` 与旧 `cloud.missionSync.v1.` 本机同步元数据前缀判断 |

**表现层（`lib/presentation/me/`）**

| 文件 | 职责 |
| --- | --- |
| [me_page.dart](../../../missionbook-flutter/lib/presentation/me/me_page.dart) | 我的页顶部账号身份卡与云端同步状态入口 |
| [cloud_account_page.dart](../../../missionbook-flutter/lib/presentation/me/cloud_account_page.dart) | 云端账号与设备页：响应式登录/注册、资料改密、跨账号绑定冲突提示、本机同步授权闭环引导、设备管理与登出 |
| [sync_center_page.dart](../../../missionbook-flutter/lib/presentation/me/sync_center_page.dart) | 同步中心：未登录/未授权一键闭环引导、自动同步、同步范围预设与 6 域联动开关（含各域云端版本/大小展示）、模型同步、冲突处理、数据管理直达、同步前快照还原与解绑 |
| [data_management_page.dart](../../../missionbook-flutter/lib/presentation/me/data_management_page.dart) | 数据管理页：本机/云端/双端用量统计、细分勾选与一键全选统一清空、未登录/未授权闭环引导与备份/同步中心联动 |
| [sync_model_config_card.dart](../../../missionbook-flutter/lib/presentation/me/sync_model_config_card.dart) | 账号级模型同步启停、手动同步与冲突选择 |
| [sync_conflict_page.dart](../../../missionbook-flutter/lib/presentation/me/sync_conflict_page.dart) | 冲突页：字段与聚合冲突选择与校验反馈 |
| [settings_page.dart](../../../missionbook-flutter/lib/presentation/me/settings_page.dart) | 设置页统一搜索及云端账号、云端同步、数据管理与检查更新入口 |

## 数据流概览

```text
同步一次（SnapshotSyncService.syncNow）
├── 绑定校验（cloud.snapshotSync.binding 与 server/account 一致）
├── GET /api/v2/sync/head → 获取 6 域版本/大小/历史与 modelConfig 摘要
├── 仅检查已勾选域的 schemaVersion / schemaFingerprint 一致性
├── 对每个已勾选域 d：
│   ├── 云端无版本 → remote[d]=empty, base[d]=empty
│   ├── 本地基线 domains/<d>.json.gz 版本 == 云端版本 → 零下载复用本地基线
│   └── 否则 → GET /api/v2/sync/domains/<d>/snapshots/<v>（复核 size/sha256/domain）
├── 拼合已勾选域数据集 → threeWayMerge(base, local, remote, scope)
├── 单侧隔离内存库校验（外键/JSON/会话序号/单运行任务/附件闭包）
├── 有冲突 → 记录冲突数并停写停传，进入 SyncConflictPage 选择
└── 无冲突
    ├── 按需下载本机缺失附件 / 上传脏域缺失附件（/api/v2/sync/files/{sha256}）
    ├── 需要时经 applyGuard 单事务写入本机变化行 + 留存同步前快照 → 重建工作区
    ├── 仅把内容变化的已勾选域打包 → PUT /api/v2/sync/commit（单事务原子提交 + commitId 幂等）
    │   409 → 仅重拉版本变化域并重合并（最多 3 次）
    └── 分别写入各已勾选域基线 cloud_sync/domains/<d>.json.gz，清除待确认提交
```

## 错误翻译与失败降级

| 情形 | 行为 |
| --- | --- |
| 401（刷新后仍失败） | `SnapshotSyncException('请先登录，或重新登录后再同步')` |
| 403 `SYNC_NOT_AUTHORIZED` / `ACCOUNT_DISABLED` | 明确提示开启本机同步授权或账号已停用 |
| `schemaVersion` / `schemaFingerprint` 不一致 | `SnapshotSyncSchemaMismatchException`，不写入 |
| 绑定其他账号 | `SnapshotSyncBindingConflictException`，提示先在同步中心解除绑定 |
| 提交 409 | 仅重拉版本落后的域重合并再提交（最多 3 次）；正交域互不 409 |
| 应用前本机变化 / 前台操作进行中 | `SnapshotSyncLocalChangedException` / `SnapshotSyncDeferredException`，安全延后或重算 |
| 网络失败 / 超时 / 503 | 保留待确认 `commitId` 与退避重试，响应丢失后幂等识别 |

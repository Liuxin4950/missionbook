# 远端服务架构

> 提供可选的「云端账号与设备授权」「版本更新检查」和「任务多端同步」三项远端能力；未配置服务地址时整体禁用，全部业务数据仍在本机离线运行。

## 版本更新

主界面首次显示后，Android 和 Windows 按平台、架构和渠道检查一次。设置中的检查可重新查看被忽略的版本，更新日志从 `/api/v1/releases/history` 读取。离线启动静默跳过。低于最新版本 minimumBuild 时，成功检查后隐藏稍后和忽略操作。

`ReleaseManager` 协调启动与手动检查，`NativeReleaseStore` 在缓存目录限量下载、校验 SHA-256，安装前复核。Android 交由系统确认，Windows 使用 Inno Setup 安装并重启，旧 ZIP 由用户解压。Web 沿用网页链接。

## 目录

| 文档 | 内容 |
| --- | --- |
| [术语](../../术语.md) | 跨模块领域术语（任务、排期、回执等） |

## 模块职责

- **负责**：
  1. 通过统一 HTTP 客户端 `MissionBookApi` 对接后端 `/api/v1/auth/**`、`/api/v1/users/me/**`、`/api/v1/sync/missions` 与 `/api/v1/releases/check`。
  2. 通过 `CloudAccountController` 管理双 Token 会话持久化（`SecureCloudSessionStore`，独立于 SQLite 备份）、单飞自动刷新、个人资料改密、多设备列表、`sync_enabled` 显式授权开关与远程踢出。
  3. 通过 `MissionSyncService` + `DriftMissionSyncReplica` 在当前设备显式开启同步授权后，手动比对并同步**尚未执行的自选计划**。
- **不负责**：核心业务事实存储（所有任务、执行事件、材料、记录、目标、总结、记忆全部在本机 SQLite 完成，登录绝不自动上传）。

## 文件地图

**应用层（`lib/application/cloud/`）**

| 文件 | 职责 |
| --- | --- |
| [cloud_account_models.dart](../../../missionbook-flutter/lib/application/cloud/cloud_account_models.dart) | `CloudApiException`、`CloudDeviceIdentity`、`CloudUserProfile`、`CloudDevice`、`CloudAuthSession` 与统一协议解析 |
| [cloud_account_ports.dart](../../../missionbook-flutter/lib/application/cloud/cloud_account_ports.dart) | `CloudAuthRemote`、`CloudSessionStore` 纯抽象端口 |
| [cloud_account_controller.dart](../../../missionbook-flutter/lib/application/cloud/cloud_account_controller.dart) | `CloudAccountController`：双 Token 状态、单飞防重放自动刷新 `withValidAccessToken`（含会话变更竞态防护）、登录/注册/改密/设备授权/登出编排 |
| [release_check.dart](../../../missionbook-flutter/lib/application/cloud/release_check.dart) | `ReleaseChecker` 契约、`ReleaseCheckResult`、`AvailableRelease` |
| [mission_sync_service.dart](../../../missionbook-flutter/lib/application/cloud/mission_sync_service.dart) | `MissionSyncService`：经 `AuthorizedCloudRunner` 自动携有效 Access Token 发起多页比对同步，`resetBinding()` 重置本机同步绑定，不再依赖手输 43 位静态凭据 |
| [mission_sync_task.dart](../../../missionbook-flutter/lib/application/cloud/mission_sync_task.dart) | `MissionSyncTask` v1 协议模型、范围判定 `tryFromDetail`、内容摘要 `fingerprint` |

**数据层（`lib/data/cloud/`）**

| 文件 | 职责 |
| --- | --- |
| [missionbook_api.dart](../../../missionbook-flutter/lib/data/cloud/missionbook_api.dart) | `MissionBookApi`：实现 `ReleaseChecker`、`CloudAuthRemote`、`MissionSyncRemote`，统一解析后端 `ApiErrorResponse` |
| [secure_cloud_session_store.dart](../../../missionbook-flutter/lib/data/cloud/secure_cloud_session_store.dart) | `SecureCloudSessionStore`：经 `FlutterSecureStorage` 按服务地址隔离保存会话与稳定 `deviceId` |
| [drift_mission_sync_replica.dart](../../../missionbook-flutter/lib/data/cloud/drift_mission_sync_replica.dart) | `DriftMissionSyncReplica`：本机副本、账号绑定/解除绑定 `unbind()`、版本基线/未确认写入（`app_settings` 的 `cloud.missionSync.v1.` 命名空间） |

**表现层（`lib/presentation/me/`）**

| 文件 | 职责 |
| --- | --- |
| [me_page.dart](../../../missionbook-flutter/lib/presentation/me/me_page.dart) | 我的页：顶部单行身份卡（云端模式下以纯文本展示账号状态或昵称与邮箱，代替本机名称；胶囊「仅本机使用 / 云端同步」与助手侧栏切换同款样式，点击云端同步在未登录时进入登录页；未登录隐藏编辑，已登录点编辑修改账号昵称）；纯本机模式不显示编辑与胶囊 |
| [cloud_account_page.dart](../../../missionbook-flutter/lib/presentation/me/cloud_account_page.dart) | 云端账号与设备页：登录/注册切换、改昵称/改密码、本机同步红线开关、重置本机同步绑定、已登录设备列表与远程下线、单端/全端登出 |
| [mission_sync_sheet.dart](../../../missionbook-flutter/lib/presentation/me/mission_sync_sheet.dart) | 任务同步弹层：打开时刷新设备授权状态，按登录态与本机同步授权态引导，已授权时一键同步并展示上传/应用/跳过/冲突结果 |
| [settings_page.dart](../../../missionbook-flutter/lib/presentation/me/settings_page.dart) | 设置页聚合「云端账号与设备」「任务同步」与「检查更新」入口 |

## 数据流概览

```text
启动装配（app_services.dart）
└── MissionBookApi.configured()（读取 MISSIONBOOK_API_BASE_URL；发布版强制 HTTPS，
    非发布版仅允许 localhost / 127.0.0.1 / ::1 的 HTTP）
    ├── 未配置 → _cloudAccount = null, _missionSync = null（功能完全隐藏，纯本地运行）
    └── 已配置
        ├── CloudAccountController(remote: api, store: SecureCloudSessionStore)..initialize()
        └── MissionSyncService(api, DriftMissionSyncReplica, runAuthorized: account.withValidAccessToken)

登录 / 注册（CloudAccountPage，入口：我的页账号卡片 / 设置页）
└── CloudAccountController.register/login
    ├── SecureCloudSessionStore.readOrCreateDeviceIdentity (稳定 UUID + 平台)
    ├── POST /api/v1/auth/{register,login} → 保存双 Token 会话（新设备 syncEnabled 默认 false）
    └── 用户显式打开开关 → PATCH /api/v1/users/me/devices/{deviceId}/sync

任务同步（MissionSyncSheet）
└── MissionSyncService.sync()
    └── CloudAccountController.withValidAccessToken
        ├── 临近过期（60s 内）或遇 401 → 单飞 POST /api/v1/auth/refresh 轮换双 Token 并自动重试一次
        ├── 刷新返回 401/403 → 仅当会话未变化时清空本地失效会话；登出/换号后的旧刷新结果直接丢弃
        ├── 403 SYNC_NOT_AUTHORIZED → 提示当前设备尚未开启云端同步授权
        ├── 403 ACCOUNT_DISABLED → 提示当前账号已被停用，无法同步
        └── 正常 → GET/PUT /api/v1/sync/missions 增量比对、应用远端变更、冲突保留本机
```

## 错误翻译与失败降级

| 情形 | 行为 |
| --- | --- |
| 401（刷新后仍失败） | `MissionSyncException('请先登录，或重新登录后再同步')` |
| 403 `SYNC_NOT_AUTHORIZED` | `MissionSyncException('当前设备尚未开启云端同步，请先开启本机同步授权')` |
| 403 `ACCOUNT_DISABLED` | `MissionSyncException('当前账号已被停用，无法同步')` |
| 409（PUT 版本冲突） | `writeMission` 返回 null，保留本机，计入 `conflicts` |
| 413 / 400 / 503 | 采用后端 `ApiErrorResponse.message`（413 为「请求体过大」、503 为「服务暂不可用，请稍后重试」） |
| 超时 / 网络异常 | `MissionSyncException('连接服务超时，可以重试')` / `('无法连接服务，请检查网络或服务地址')` |
| 运行期关闭 | `close()` 等待在途操作结束，避免半途释放数据库 |

## 同步绑定、幂等与备份

- 首次同步把 `server + account(userId)` 写入 `app_settings` 的 `cloud.missionSync.v1.account`；之后若登录了其他账号会提示「此工作区已关联其他同步账号，请在『云端账号与设备』中重置本机同步绑定后重试」。
- 云端账号页提供「重置本机同步绑定」：清空 `cloud.missionSync.v1.` 命名空间下的绑定、版本基线与未确认写入，任务本身不删除，下次同步按当前账号重新比对。
- 写入远端前记录提交内容摘要（`pending`），响应丢失后按基线摘要识别已提交更新；应用远端版本与保存基线在同一事务提交。远端删除遇本机存在依赖（来源任务、助手会话、撤销归档）时保留本机任务。
- 备份文件过滤同步状态，恢复后需用户主动重新连接比对（见[数据备份与恢复](../数据备份与恢复/README.md)）。

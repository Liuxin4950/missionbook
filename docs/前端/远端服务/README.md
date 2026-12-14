# 远端服务架构

> 仅提供“检查更新”和“任务同步”两项可选远端能力；未配置服务地址时整体禁用，全部业务数据仍在本机运行。

## 目录

| 文档 | 内容 |
| --- | --- |
| [术语](../../术语.md) | 跨模块领域术语（任务、排期、回执等） |

> 本模块暂无细分文档；API、边界与降级见下文。

## 模块职责

负责：通过单一 HTTP 客户端 `MissionBookApi` 提供①版本发布检查（`ReleaseChecker`），②任务同步 v1（`MissionSyncRemote` + 本机副本 `MissionSyncReplica`）。任务同步只同步**尚未执行的自选计划**（可含未执行即取消），由用户在设置页手动发起。

不负责：任何核心业务事实的存储——任务、排期、执行事件、材料、记录、目标、总结、记忆全部在本机 SQLite 完成，离线可用。固定排期、强制材料、执行事件、材料/记录、附件、目标关联与撤销归档都不进入 v1 同步范围。

## 文件地图

**应用层（`lib/application/cloud/`）**

| 文件 | 职责 |
| --- | --- |
| [release_check.dart](../../../missionbook-flutter/lib/application/cloud/release_check.dart) | `ReleaseChecker` 契约、`ReleaseCheckResult`、`AvailableRelease` |
| [mission_sync_service.dart](../../../missionbook-flutter/lib/application/cloud/mission_sync_service.dart) | `MissionSyncService` 同步编排、`MissionSyncRemote`/`MissionSyncReplica` 契约、`MissionSyncException` 与结果类型 |
| [mission_sync_task.dart](../../../missionbook-flutter/lib/application/cloud/mission_sync_task.dart) | `MissionSyncTask` v1 协议模型、范围判定 `tryFromDetail`、内容摘要 `fingerprint` |

**数据层（`lib/data/cloud/`）**

| 文件 | 职责 |
| --- | --- |
| [missionbook_api.dart](../../../missionbook-flutter/lib/data/cloud/missionbook_api.dart) | `MissionBookApi`：HTTP 客户端，实现 `ReleaseChecker` 与 `MissionSyncRemote`；`configured()` 读取编译期配置 |
| [drift_mission_sync_replica.dart](../../../missionbook-flutter/lib/data/cloud/drift_mission_sync_replica.dart) | `DriftMissionSyncReplica`：本机副本、账号绑定、版本基线/未确认写入，存于 `app_settings`；写回远端变更时经 `MissionRepository.edit(MissionEditInput)`，`operationId = 'sync:<missionId>:<revision>'` |

**表现层（`lib/presentation/me/`）**

| 文件 | 职责 |
| --- | --- |
| [settings_page.dart](../../../missionbook-flutter/lib/presentation/me/settings_page.dart) | 关于页的检查更新入口 |
| [mission_sync_sheet.dart](../../../missionbook-flutter/lib/presentation/me/mission_sync_sheet.dart) | 任务同步弹层：输入凭据、发起、展示结果与冲突 |

## 数据流概览

```text
检查更新：关于页 → MissionBookApi.check(device)
  → GET {base}/api/v1/releases/check?platform&arch&channel&buildNumber
  → 校验平台/构建号/下载地址与 sha256 → 返回 AvailableRelease 或“无更新”

任务同步：设置 → 同步弹层（用户输入 43 位 token，手动发起）
  → MissionSyncService.sync(token)
    → MissionSyncRemote.listMissions 分页拉取同账号快照
    → MissionSyncReplica.bind(account)（首次绑定服务+账号）
    → 每批最多 100 个编号，同一事务读任务和同步进度，按原顺序比对基线、未确认写入与云端版本
        → 本机新改：PUT 提交 baseRevision + 摘要 → 记录回执（acknowledge）
        → 云端新版本：事务内重读本机版本 → 校验一致后 apply → onCommitted 通知页面重查
        → 两端都改 / 版本落后：计入 conflicts，保留本机，不静默覆盖
        → 本机已执行/改归属（退出 v1 范围）：skipped，不等于删除
    → 剩余本机独有且无基线的任务：上传
```

## API 与客户端

- API 前缀：`{MISSIONBOOK_API_BASE_URL}/api/v1`。
  - `GET /releases/check`，查询参数 `platform`、`arch`、`channel`、`buildNumber`。
  - `GET /sync/missions?after=<cursor>` 分页拉取；返回 `account`、`missions`、`nextAfter`。
  - `PUT /sync/missions/{id}`，请求体 `{ baseRevision, task }`；`409` 表示比较并写入时版本冲突（返回 null）。
- 鉴权：`Authorization: Bearer <token>`；`MissionSyncService` 校验 token 为 `^[A-Za-z0-9_-]{43}$`。
- 请求 18 秒超时，响应按需设字节上限；`MissionBookApi` 对响应结构做严格校验（顺序、字段、下载 sha256）。

## 能力边界

- **本地优先**：所有核心事实在本机完成，无配置或不联网都能正常使用；同步仅复制“自选计划”，v1 不承载执行、材料、附件、目标。
- **依赖远端**：检查更新与任务同步需装配 `MISSIONBOOK_API_BASE_URL`（发布版必须 HTTPS；非 release 仅允许 `localhost`/`127.0.0.1`/`::1` 的 HTTP）与 `MISSIONBOOK_RELEASE_CHANNEL`（默认 `stable`）。未配置或格式无效时 `MissionBookApi.configured()` 返回 `null`，入口不装配，功能整体不可用。
- **手动触发**：同步由用户在弹层输入凭据后手动发起，凭据原文不落盘；工作区首次同步即绑定服务与账号，之后不可改绑（`bind`）。

## 配置与失败降级

| 情形 | 行为 |
| --- | --- |
| 未配置 / 地址或渠道非法 | `configured()` 返回 null，功能禁用 |
| 401 | `MissionSyncException('同步凭据无效或已停用')` |
| 503 | `MissionSyncException('服务暂不可用，请稍后重试')` |
| 400 / 413 | `MissionSyncException('服务未接受本次请求…')` |
| 409（PUT 版本冲突） | `writeMission` 返回 null，保留本机，计入 `conflicts` |
| 超时 / 网络异常 | `MissionSyncException('连接服务超时…')` / `('无法连接服务…')`，可重试 |
| 运行期关闭 | `close()` 等待在途操作结束，避免半途释放数据库 |

同步幂等与一致性：写入远端前在 `app_settings` 的 `cloud.missionSync.v1.` 命名空间记录提交内容摘要（`pending`），响应丢失后按基线摘要识别已提交更新；应用远端版本与保存基线在同一事务提交（`DriftMissionSyncReplica.apply`）。远端删除遇本机存在依赖（来源任务、助手会话、撤销归档）时保留本机任务。备份文件过滤同步状态，恢复后需用户主动重新连接比对（见[数据备份与恢复](../数据备份与恢复/README.md)）。
已关联目标或已有执行事件的任务在初筛时保留存在标记，跳过详情装配。写入意图和下载应用均在锁内复查当前任务与进度。上传确认只读进度，保留其他未确认意图。

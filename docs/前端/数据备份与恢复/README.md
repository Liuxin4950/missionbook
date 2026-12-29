# 数据备份与恢复架构

> 软件设置与助手设置共用同一备份页：导出一致快照，恢复先隔离校验、再按分区原子替换，最后重建工作区。

## 目录

| 文档 | 内容 |
| --- | --- |
| [术语](../../术语.md) | 跨模块领域术语（任务、材料、阶段、回执等） |

> 本模块暂无细分文档；范围、格式、流程与边界见下文。

## 模块职责

负责：把本机业务库全部业务表、正式引用的附件原件，以及用户勾选的本机资源打包为 ZIP；导入时先隔离校验、预览替换范围，再原子恢复到目标设备。业务数据与材料原件是恢复必需整体，始终一起导出；助手设置（不含凭据）、本机资料与偏好、离线语音模型由用户勾选，默认带助手设置与本机偏好、不带体积最大的语音模型。

不负责：与云端的上传/下载（见[远端服务](../远端服务/README.md)）；数据库结构定义（唯一来源是 `AppDatabase`）；凭据迁移（API Key 等凭据始终排除，恢复后需重新填写）。

## 文件地图

**应用层（`lib/application/backup/`）**

| 文件 | 职责 |
| --- | --- |
| [backup_service.dart](../../../missionbook-flutter/lib/application/backup/backup_service.dart) | 导出/恢复契约 `BackupExporter`/`BackupRestorer`、`BackupResource`、`RestorePreview`、`ManagedBackupService`、`BackupRestoreCommittedException` |
| [backup_models.dart](../../../missionbook-flutter/lib/application/backup/backup_models.dart) | `BackupSection` 分区枚举、`BackupScope`/`AssistantScope`/`DevelopmentScope`、`DevelopmentSessionSource` |

**数据层（`lib/data/backup/`）**

| 文件 | 职责 |
| --- | --- |
| [database_backup_service.dart](../../../missionbook-flutter/lib/data/backup/database_backup_service.dart) | 导出：事务内捕获一致快照（行/会话/附件引用），附件逐项流式写入；内存路径编码 `database.json`、清单与 ZIP |
| [database_row_capture.dart](../../../missionbook-flutter/lib/data/backup/database_row_capture.dart) | 共享行采集：调用方事务内按表集合读取全部行并计算 `schemaFingerprint`，备份与云端快照共用同一行格式 |
| [database_backup_restorer.dart](../../../missionbook-flutter/lib/data/backup/database_backup_restorer.dart) | 恢复：隔离校验、目标快照指纹、附件换新键重映射、按分区事务替换 |
| [backup_manifest.dart](../../../missionbook-flutter/lib/data/backup/backup_manifest.dart) | `BackupManifestV3`、包内条目白名单、单条目/总量大小与校验值约束 |
| [backup_schema.dart](../../../missionbook-flutter/lib/data/backup/backup_schema.dart) | `schemaFingerprint` 当前结构指纹、`replaceBackupRows` 参数化写行 |
| [backup_zip.dart](../../../missionbook-flutter/lib/data/backup/backup_zip.dart) | ZIP 中央目录/条目白名单校验与只读解析（`readBackupZipEntries`） |
| [backup_archive_v3.dart](../../../missionbook-flutter/lib/data/backup/backup_archive_v3.dart) | v3 分区解析与校验，产出恢复器使用的统一解码结果（`prepareBackupArchive` 只接受 v3） |
| [backup_writer.dart](../../../missionbook-flutter/lib/data/backup/backup_writer.dart) | 按平台分派的流式 ZIP 写入（`_native`/`_web`） |
| [backup_file_picker.dart](../../../missionbook-flutter/lib/data/backup/backup_file_picker.dart) | 原生/Web 文件选择的编译期入口 |
| [local_resources_base.dart](../../../missionbook-flutter/lib/data/backup/local_resources_base.dart) | 本机资源收集/写回契约与包内固定入口名 |
| [local_resources_io.dart](../../../missionbook-flutter/lib/data/backup/local_resources_io.dart) | 安全存储整份替换、偏好文件原子写回、模型按清单落盘 |
| [local_resources_web.dart](../../../missionbook-flutter/lib/data/backup/local_resources_web.dart) | 浏览器仅带走助手设置 |
| [development_backup.dart](../../../missionbook-flutter/lib/data/backup/development_backup.dart) | 开发会话 ZIP 归档采集 |

**表现层（`lib/presentation/me/`）**

| 文件 | 职责 |
| --- | --- |
| [data_backup_page.dart](../../../missionbook-flutter/lib/presentation/me/data_backup_page.dart) | 统一范围说明、导出与导入入口 |
| [backup_scope_page.dart](../../../missionbook-flutter/lib/presentation/me/backup_scope_page.dart) | 导出前勾选本机资源，说明业务数据不可取消 |
| [backup_restore_card.dart](../../../missionbook-flutter/lib/presentation/me/backup_restore_card.dart) | 选择、校验、数量预览、替换确认与失败反馈 |
| [restore_scope_page.dart](../../../missionbook-flutter/lib/presentation/me/restore_scope_page.dart) | 恢复时选择要替换的分区 |

## 数据流概览

```text
导出：数据备份页 → 勾选本机资源
  → DatabaseBackupService.exportToDevice / createScoped
    → AttachmentCoordinator.synchronized
    → database.transaction 捕获全部业务表行 + 会话 + 附件引用 → 提交释放锁
    → 事务外生成 database.json / manifest.json（+ assistant-conversations.json）
      读取附件原件与本机资源 → ZIP 流式写入系统保存接口

导入恢复：选择 ZIP → prepareRestore（隔离内存库校验）
  → 按 manifest sections 展示可替换/保留分区
  → 外键 / JSON / 附件引用 / 完整任务阶段 / 会话序号校验 → RestorePreview + 目标快照指纹
  → 用户确认 → AttachmentCoordinator.synchronized
     → 附件写入全新键并重映射
     → database.transaction：空更新取写锁 → 指纹比对 → 参数化替换选中表/设置 → 清空 proactive_inbox → 外键检查
     → 提交后写回本机资源与开发归档
  → App 暂停旧工作区，以新 Key 重建数据库、导航与助手服务
```

## 格式与校验

- 导出格式 `formatVersion = 3`（`BackupManifestV3`，`backupFormatVersion = 3`）是唯一基线，非 v3 包在解析阶段明确拒绝，不写目标库。`manifest.json` 含：`format = mission-book-backup`、`formatVersion`、`databaseVersion`（= `schemaVersion`）、`schemaFingerprint`、`exportedAt`、`sections`、`attachments`（key/bytes/sha256）、`credentialPolicy = excluded`、`excludes`。
- 分区 `BackupSection`：`business`（业务表行，写入 `database.json`，不含 DDL/SQL）、`memory`（可选独立分区：`assistant_notes`、`assistant_skills`、`assistant_skill_applications` 及学习偏好设置键，可在导出/恢复前按需排除）、`assistant`、`assistantReadable`、`developmentSettings`、`developmentSessions`、`assistantSettings`、`localPreferences`、`speechModel`。
- 技能采纳记录随笔记与技能保存。任务编号只用于关联，同步范围不含任务时保留编号，缺少本地执行事实时禁止评价技能效果。
- 排除：`proactive_inbox`（本机待办队列，不备份、恢复时清空）、未发送草稿、临时文件、通知元数据、凭据。
- 上限：最多 20000 条目，单附件 20 MiB，数据库/会话日志 512 MiB，模型 512 MiB，展开总量原生 4 GiB、Web 768 MiB。
- 校验：`schemaFingerprint` 由版本 + 表列集合 + 索引/触发器名称组成（非 SQL 全文哈希）；恢复只接受当前全新 1.0 基线 `schemaVersion = 1`，其余版本在准备阶段明确拒绝，目标库零写入。
- 解码前先只读 ZIP 中央目录，拒绝目录项、符号链接、路径穿越与嵌套异常条目；附件逐项校验 sha256。

## 恢复冲突与失败边界

- **预览后目标数据变化**：`_fingerprint` 与 `prepareRestore` 时的快照指纹比对，不一致则整批拒绝，要求重新校验（`analysis_jobs`、`proactive_inbox` 不计入）。
- **附件换新键**：恢复附件写入全新键并重映射行内引用，失败或断电不覆盖当前库正在引用的文件；未包含的附件按“缺失附件”保留原键提示。
- **只替换选中分区**：未选表与设置键保留目标设备当前值；`app_settings` 按业务/助手/文件夹/开发等前缀分治。
- **提交后本机资源失败**：抛 `BackupRestoreCommittedException`，提示“业务数据已恢复、本机资源写回失败”，不谎报原数据已保留。
- 数据库写入失败整体回滚原数据与触发器，并回收本次新写入附件；中途退出留下的无引用附件由附件协调器下次启动清理。

## 与云端的边界

- 备份是纯本机 ZIP，不涉及任何远端上传或下载。
- 导出与恢复都过滤本机同步元数据（`app_settings` 中 `cloud.snapshotSync.` 与旧 `cloud.missionSync.v1.` 命名空间）；恢复后由用户主动重新连接并比对版本，详见[远端服务](../远端服务/README.md)。
- 备份恢复与云端快照应用共用按表写入、触发器暂停/恢复、外键检查与隔离校验路径：写入期间不触发 `analysis_*`，不产生新的 `analysis_jobs`。同步应用额外检查“全局最多一个运行中任务”，并且只写变化行；同步前快照与恢复共用同一隔离校验与 `restoreSnapshot` 本机指纹口径。

## 个人资料库独立备份分区

资料库作为独立可选 ZIP（`planning-library.json`，`missionbook-planning-library` v1）与主业务备份隔离，由 [planning_library_backup.dart](../../../missionbook-flutter/lib/data/assistant/planning_library_backup.dart) 与 [planning_backup_card.dart](../../../missionbook-flutter/lib/presentation/me/planning_backup_card.dart) 实现。默认仅含目录、阅读进度和引用位置，可分别勾选“带上原件”与“带上解析结果”（提示未加密且可能含教材全文），排除临时目录与可重新下载的 OCR 模型。

- **四种恢复组合**：仅元数据（清除无效 `parts` 并标注原件缺失、可按哈希重关联）、另带原件、另带解析结果（标明无法核对原页）、原件与解析结果同时带（复用同版本缓存，避免重复识别和模型调用）。
- **大文件与安全边界**：统一导出/选择/校验上限至 4 GiB（`MainActivity.kt`、`backup_writer_native.dart`、`backup_file_picker.dart`）；导出与解压均在可取消的 `Isolate.spawn` 中以数据记录消息执行，原件使用 `ZipFileEncoder.store` 零压缩；导出/解压前经 `mission_book/device.availableDiskSpace` 校验 1.2× 可用空间；清单经 `_BoundedOutput` 限容读取并防 int64 溢出；Android 拷贝到暂存后立即释放选择器缓存避免 3 倍磁盘峰值；主备份恢复 `BackupRestoreCard` 增加 256 MiB 内存读取上限保护并提示误选的资料库备份。

## 分区恢复边界

导出到内存与设备共用同一份快照和文件清单。会话附件选项只控制会话单独引用的文件，业务原件始终随业务表导出。隔离库验证与写入库共用按表写入、触发器恢复及外键检查。操作结束后释放已消费的包，提交前失败可用同一预览重试。

只有勾选的设置分区会写回。助手设置排除凭据、其他应用键和全部开发键，开发偏好只写白名单。语音模型和偏好文件分别按勾选处理。开发会话只归档，同名归档保留旧目录，新的副本在完整写入后改名。

### 范围与预览一致性

导出、会话细化与恢复共用 [范围页布局](../../../missionbook-flutter/lib/presentation/me/backup_scope_widgets.dart)。AssistantScope.includes 统一列表估算与快照内的会话筛选，最终以数据库快照为准。清单只保留实际分区。

RestorePreview 从已校验分区推导可替换项，keptAfter 根据勾选即时计算保留项。可读日志只供查看，开发会话由恢复器单独归档。restoreSnapshot 在同一事务内统计当前行数并按表生成摘要，提交前在写锁内重新核对。摘要仅在当前恢复流程使用，不改变 ZIP v3 格式。

### 附件范围

记录、材料与执行归档的正式原件必须齐全。助手日志只认 data 根对象的 attachment_storage_key，消息内嵌图文随正文导出，不受独立文件开关影响。校验拒绝无引用文件，保留业务与会话各自的文件键集合。恢复按勾选分区取并集，共享文件只写一次。重映射只改正式引用位置，保留工具参数和正文。

# 服务端架构

> 纯业务 HTTP 服务：Spring Boot 父工程聚合 9 个 Maven 模块，对外提供「用户认证与设备管理」「软件更新检查」「统一分域云端同步（`/api/v2/sync`）」三项核心能力，其余模块为骨架。

## 目录

| 文档 | 内容 |
|---|---|
| [用户认证与设备.md](用户认证与设备.md) | 注册登录、HS256 Access Token、Refresh Token 轮换与重放检测、资料改密、设备与同步授权契约 |
| [版本发布.md](版本发布.md) | `ReleaseController` 的 `/api/v1/releases/check` 契约、清单校验与查询逻辑、测试覆盖 |
| [快照同步.md](快照同步.md) | 统一分域同步（`/api/v2/sync`）：6 域独立版本链、单事务多域原子提交、跨域附件 GC、按域清理与模型配置同步 |

## 模块职责

app 负责启动与打包，common 提供错误契约，user 基于 PostgreSQL + Flyway 提供注册登录、双 Token 会话、资料与设备同步授权，release 读本地 JSON 清单回答更新检查，sync 统一提供 `/api/v2/sync` 分域快照版本链、单事务多域原子提交、去重附件存储与零历史模型配置同步（历史 `/api/v1/sync/missions` 与整库 `/api/v1/sync/snapshots` 已彻底退役下线）。对象存储、官网内容、公告、云备份目前为包骨架。

### 模块导航

| 模块 | 包名 | 职责 | 状态 |
|---|---|---|---|
| [missionbook-app](../../../missionbook-app/pom.xml) | `chat.liuxin.missionbook` | 唯一启动入口、`ApiExceptionHandler`、`RequestTraceIdFilter`、`SyncNoStoreFilter`、`application.yaml`、可执行 Jar | 已实现 |
| [missionbook-common](../../../missionbook-common/pom.xml) | `chat.liuxin.missionbook.common` | `ApiErrorCode` / `ApiErrorResponse` / `ApiException` 错误契约，纯 Java 无 Spring 依赖 | 已实现 |
| [missionbook-release](../../../missionbook-release/pom.xml) | `chat.liuxin.missionbook.release` | `GET /api/v1/releases/check` 查询平台/架构/渠道的最新构建 | 已实现 |
| [missionbook-sync](../../../missionbook-sync/pom.xml) | `chat.liuxin.missionbook.sync` | 统一分域云端同步（`/api/v2/sync`）：6 业务域快照链、多域原子提交、去重附件与模型配置 | 已实现 |
| [missionbook-storage](../../../missionbook-storage/pom.xml) | `chat.liuxin.missionbook.storage` | 规划：文件与对象存储上传/读取/删除/临时授权，供应商未接入 | 骨架 |
| [missionbook-user](../../../missionbook-user/pom.xml) | `chat.liuxin.missionbook.user` | `/api/v1/auth/**` 与 `/api/v1/users/me/**` 注册登录、双 Token 会话、资料与设备同步授权 | 已实现 |
| [missionbook-site](../../../missionbook-site/pom.xml) | `chat.liuxin.missionbook.site` | 规划：官网配置、产品介绍、帮助页、FAQ | 骨架 |
| [missionbook-notification](../../../missionbook-notification/pom.xml) | `chat.liuxin.missionbook.notification` | 规划：公共公告、账号系统消息、已读状态 | 骨架 |
| [missionbook-backup](../../../missionbook-backup/pom.xml) | `chat.liuxin.missionbook.backup` | 规划：备份快照上传、核验、查询、删除 | 骨架 |

### 模块依赖

父工程 `dependencyManagement` 只统一内部版本，不引入实际依赖；各模块显式声明所需依赖。

```text
missionbook-app ──► common, user, site, notification, release, backup, sync
                   + spring-boot-starter-webmvc / validation / actuator / jdbc / flyway
                   + flyway-database-postgresql + postgresql(runtime) + lombok(provided)

missionbook-release ──► common, storage, spring-web, spring-context, jackson-databind
missionbook-sync    ──► common, user, storage, spring-web, spring-context,
                        spring-jdbc, jackson-databind
missionbook-user    ──► common, spring-web, spring-webmvc, spring-context,
                        spring-jdbc, jackson-databind, jakarta.validation-api,
                        spring-security-crypto, slf4j-api, lombok(provided)
missionbook-common  ──► （无依赖）
```

## 文件地图

### 父工程与数据库迁移

| 文件 | 职责 |
|---|---|
| [pom.xml](../../../pom.xml) | 9 模块聚合、Spring Boot 4.2.0 父 POM、Java 25、内部依赖与漏洞覆盖版本 |
| [application.yaml](../../../missionbook-app/src/main/resources/application.yaml) | 应用名、数据源、Flyway、Actuator 健康检查 |
| [MissionBookApplication.java](../../../missionbook-app/src/main/java/chat/liuxin/missionbook/MissionBookApplication.java) | `@SpringBootApplication` 扫描 `chat.liuxin.missionbook` 根包 |
| [SyncNoStoreFilter.java](../../../missionbook-app/src/main/java/chat/liuxin/missionbook/SyncNoStoreFilter.java) | 为所有 `/api/v2/sync/**` 请求（含 401/403/500 等非控制器响应）强制写入 `Cache-Control: no-store` |
| [V1__init_user_tables.sql](../../../missionbook-app/src/main/resources/db/migration/V1__init_user_tables.sql) | Flyway V1：`users` / `user_devices` / `refresh_tokens` |
| [V3__bind_tokens_to_session.sql](../../../missionbook-app/src/main/resources/db/migration/V3__bind_tokens_to_session.sql) | Flyway V3：`refresh_tokens` 会话绑定与索引 |
| [V4__init_sync_snapshots.sql](../../../missionbook-app/src/main/resources/db/migration/V4__init_sync_snapshots.sql) | Flyway V4：`sync_files` 内容寻址附件表（旧 `sync_snapshots` 已由 V6 下线） |
| [V5__init_sync_model_config.sql](../../../missionbook-app/src/main/resources/db/migration/V5__init_sync_model_config.sql) | Flyway V5：`sync_model_config` 账号级模型配置表 |
| [V6__unified_domain_sync.sql](../../../missionbook-app/src/main/resources/db/migration/V6__unified_domain_sync.sql) | Flyway V6：清理下线 `mission_sync_v1` / `sync_snapshots` 并重置 `sync_files` / `sync_model_config`，建立 `sync_domain_snapshots` 分域快照版本链 |

### 统一错误与追踪

| 文件 | 职责 |
|---|---|
| [ApiErrorCode.java](../../../missionbook-common/src/main/java/chat/liuxin/missionbook/common/error/ApiErrorCode.java) | 错误码枚举，每项绑定 HTTP 状态与中文消息 |
| [ApiErrorResponse.java](../../../missionbook-common/src/main/java/chat/liuxin/missionbook/common/error/ApiErrorResponse.java) | 错误响应 JSON 结构（record） |
| [ApiException.java](../../../missionbook-common/src/main/java/chat/liuxin/missionbook/common/error/ApiException.java) | 携带 `ApiErrorCode` 的业务异常 |
| [ApiExceptionHandler.java](../../../missionbook-app/src/main/java/chat/liuxin/missionbook/exception/ApiExceptionHandler.java) | `@RestControllerAdvice` 统一错误映射 |
| [RequestTraceIdFilter.java](../../../missionbook-app/src/main/java/chat/liuxin/missionbook/web/RequestTraceIdFilter.java) | 生成 `X-Trace-Id` 并写入响应头/MDC |

### 已实现业务模块

| 文件 | 职责 |
|---|---|
| [ReleaseController.java](../../../missionbook-release/src/main/java/chat/liuxin/missionbook/release/ReleaseController.java) | 读取发布清单，按 `platform/arch/channel` 取最大 `buildNumber` 判断更新 |
| [SyncDomain.java](../../../missionbook-sync/src/main/java/chat/liuxin/missionbook/sync/SyncDomain.java) | 6 个业务同步域枚举（`goals`/`tasks`/`records`/`sessions`/`memory`/`analysis`）与严格解析 |
| [DomainSyncController.java](../../../missionbook-sync/src/main/java/chat/liuxin/missionbook/sync/DomainSyncController.java) | `/api/v2/sync` 统一同步控制器：头视图、按域下载、单事务多域原子提交/清理、内容寻址附件与模型配置 |
| [DomainSyncStore.java](../../../missionbook-sync/src/main/java/chat/liuxin/missionbook/sync/DomainSyncStore.java) | 账号级事务锁、按域版本乐观并发、`commitId` 幂等、跨域联合附件 GC 与模型配置擦除存储 |
| [AuthController.java](../../../missionbook-user/src/main/java/chat/liuxin/missionbook/user/controller/AuthController.java) / [UserController.java](../../../missionbook-user/src/main/java/chat/liuxin/missionbook/user/controller/UserController.java) / [UserDeviceController.java](../../../missionbook-user/src/main/java/chat/liuxin/missionbook/user/controller/UserDeviceController.java) | 认证会话、资料改密、多设备授权管理 |

### 测试

| 文件 | 职责 |
|---|---|
| [MissionBookApplicationTests.java](../../../missionbook-app/src/test/java/chat/liuxin/missionbook/MissionBookApplicationTests.java) | 启动上下文与错误/追踪契约 |
| [ReleaseApiTests.java](../../../missionbook-app/src/test/java/chat/liuxin/missionbook/ReleaseApiTests.java) | 更新检查测试 |
| [AccessTokenServiceTests.java](../../../missionbook-app/src/test/java/chat/liuxin/missionbook/AccessTokenServiceTests.java) / [AuthRegisterApiTests.java](../../../missionbook-app/src/test/java/chat/liuxin/missionbook/AuthRegisterApiTests.java) / [UserAuthFlowIntegrationTests.java](../../../missionbook-app/src/test/java/chat/liuxin/missionbook/UserAuthFlowIntegrationTests.java) | 认证、JWT 与设备授权单测/集成测试 |
| [DomainSyncControllerTests.java](../../../missionbook-app/src/test/java/chat/liuxin/missionbook/DomainSyncControllerTests.java) | 统一分域同步控制器校验、多域提交、纯历史裁剪、模型配置委托与 `SyncNoStoreFilter` 单测（无需数据库） |
| [DomainSyncIntegrationTests.java](../../../missionbook-app/src/test/java/chat/liuxin/missionbook/DomainSyncIntegrationTests.java) | 真实 PostgreSQL 全链路集成测试：鉴权、多域原子提交、幂等重试、正交域零冲突、按域清理与跨域附件 GC、模型配置擦除与旧 v1 404 |

## 数据流概览

```text
HTTP 请求
└── SyncNoStoreFilter（/api/v2/sync/** 强制 Cache-Control: no-store）
    └── RequestTraceIdFilter（生成 X-Trace-Id）
        ├── AuthController / UserController / UserDeviceController  /api/v1/auth/**, /api/v1/users/me/**
        ├── ReleaseController  GET /api/v1/releases/check
        └── DomainSyncController  /api/v2/sync/**
            ├── @CurrentUser → UserDeviceService.requireSyncAuthorizedAccountId
            ├── GET  /head → 6 域最新版本/大小/历史统计 + fileBytes + modelConfig 摘要
            ├── GET  /domains/{domain}/snapshots/{version} → 单域 gzip 快照
            ├── PUT  /commit → 单事务多域原子提交（支持 cleanup=true 按域清空与 pruneDomains 历史裁剪）
            ├── HEAD/GET/PUT /files/{sha256} → 内容寻址去重附件（20 MiB 上限）
            └── GET/PUT /model-config, PATCH /model-config/settings → 零历史、关闭即擦除的模型配置
```

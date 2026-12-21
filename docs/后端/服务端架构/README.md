# 服务端架构

> 纯业务 HTTP 服务：Spring Boot 父工程聚合 9 个 Maven 模块，对外提供「用户认证与设备管理」「软件更新检查」「整库快照与附件同步」及保留的 v1 任务同步接口，其余模块为骨架。

## 目录

| 文档 | 内容 |
|---|---|
| [用户认证与设备.md](用户认证与设备.md) | 注册登录、HS256 Access Token、Refresh Token 轮换与重放检测、资料改密、设备与同步授权契约 |
| [版本发布.md](版本发布.md) | `ReleaseController` 的 `/api/v1/releases/check` 契约、清单校验与查询逻辑、测试覆盖 |
| [任务同步.md](任务同步.md) | 保留的 v1 `MissionSyncController`/`MissionSyncStore`/`MissionSyncTask` 真实链路、`mission_sync_v1` 表结构与幂等/冲突策略 |
| [快照同步.md](快照同步.md) | `SnapshotSyncController`/`SnapshotSyncStore` 的整库快照版本链、内容寻址附件、并发锁、幂等、保留 20 版本与集成测试 |

## 模块职责

app 负责启动与打包，common 提供错误契约，user 基于 PostgreSQL + Flyway 提供注册登录、双 Token 会话、资料与设备同步授权，release 读本地 JSON 清单回答更新检查，sync 直接连 PostgreSQL 做整库快照版本链与内容寻址附件同步，并保留 v1 任务同步接口一个版本。对象存储、官网内容、公告、云备份目前为包骨架。

### 模块导航

| 模块 | 包名 | 职责 | 状态 |
|---|---|---|---|
| [missionbook-app](../../../missionbook-app/pom.xml) | `chat.liuxin.missionbook` | 唯一启动入口、`ApiExceptionHandler`、`RequestTraceIdFilter`、`application.yaml`、可执行 Jar | 已实现 |
| [missionbook-common](../../../missionbook-common/pom.xml) | `chat.liuxin.missionbook.common` | `ApiErrorCode` / `ApiErrorResponse` / `ApiException` 错误契约，纯 Java 无 Spring 依赖 | 已实现 |
| [missionbook-release](../../../missionbook-release/pom.xml) | `chat.liuxin.missionbook.release` | `GET /api/v1/releases/check` 查询平台/架构/渠道的最新构建 | 已实现 |
| [missionbook-sync](../../../missionbook-sync/pom.xml) | `chat.liuxin.missionbook.sync` | `/api/v1/sync/snapshots/**` 与 `/api/v1/sync/files/{sha256}` 整库快照/附件同步；保留 v1 `/api/v1/sync/missions` | 已实现 |
| [missionbook-storage](../../../missionbook-storage/pom.xml) | `chat.liuxin.missionbook.storage` | 规划：文件与对象存储上传/读取/删除/临时授权，供应商未接入 | 骨架 |
| [missionbook-user](../../../missionbook-user/pom.xml) | `chat.liuxin.missionbook.user` | `/api/v1/auth/**` 与 `/api/v1/users/me/**` 注册登录、双 Token 会话、资料与设备同步授权 | 已实现 |
| [missionbook-site](../../../missionbook-site/pom.xml) | `chat.liuxin.missionbook.site` | 规划：官网配置、产品介绍、帮助页、FAQ | 骨架 |
| [missionbook-notification](../../../missionbook-notification/pom.xml) | `chat.liuxin.missionbook.notification` | 规划：公共公告、账号系统消息、已读状态 | 骨架 |
| [missionbook-backup](../../../missionbook-backup/pom.xml) | `chat.liuxin.missionbook.backup` | 规划：备份快照上传、核验、查询、删除 | 骨架 |

骨架模块的判定依据是每个模块只有 `package-info.java`，无任何实现类。

### 模块依赖

父工程 `dependencyManagement` 只统一内部版本，不引入实际依赖；各模块显式声明所需依赖。

```text
missionbook-app ──► common, user, site, notification, release, backup, sync
                   + spring-boot-starter-webmvc / validation / actuator / jdbc / flyway
                   + flyway-database-postgresql + postgresql(runtime) + lombok(provided)
                   （不直接依赖 storage，经 release/sync/site/backup 传递获得）

missionbook-release ──► common, storage, spring-web, spring-context, jackson-databind
missionbook-sync    ──► common, user, storage, spring-web, spring-context,
                        spring-jdbc, jackson-databind
missionbook-site    ──► common, storage, spring-web, spring-context, spring-jdbc
missionbook-backup  ──► common, storage, spring-web, spring-context
missionbook-user    ──► common, spring-web, spring-webmvc, spring-context,
                        spring-jdbc, jackson-databind, jakarta.validation-api,
                        spring-security-crypto, slf4j-api, lombok(provided)
missionbook-notification ──► common, spring-web, spring-context
missionbook-storage ──► common
missionbook-common  ──► （无依赖）
```

依赖是单向的：common 不依赖任何人，业务模块只依赖 common/storage，app 才聚合业务模块并引入运行时环境。父工程统一 `java.version=25`、`tomcat.version=11.0.30`、`postgresql.version=42.7.15`，`maven-compiler-plugin` 以 `release=25` 编译并挂载 Lombok 注解处理器；`spring-boot-maven-plugin` 只在 app 启用。

## 文件地图

### 父工程与配置

| 文件 | 职责 |
|---|---|
| [pom.xml](../../../pom.xml) | 9 模块聚合、Spring Boot 4.2.0 父 POM、Java 25、内部依赖与漏洞覆盖版本 |
| [application.yaml](../../../missionbook-app/src/main/resources/application.yaml) | 应用名、数据源、Flyway、Actuator 健康检查 |
| [MissionBookApplication.java](../../../missionbook-app/src/main/java/chat/liuxin/missionbook/MissionBookApplication.java) | `@SpringBootApplication` 扫描 `chat.liuxin.missionbook` 根包，装配所有已依赖模块 |
| [V1__init_user_tables.sql](../../../missionbook-app/src/main/resources/db/migration/V1__init_user_tables.sql) | Flyway V1 迁移：`users` / `user_devices` / `refresh_tokens` 建表 |
| [V2__init_mission_sync_table.sql](../../../missionbook-app/src/main/resources/db/migration/V2__init_mission_sync_table.sql) | Flyway V2 迁移：`mission_sync_v1` 建表 |
| [V3__bind_tokens_to_session.sql](../../../missionbook-app/src/main/resources/db/migration/V3__bind_tokens_to_session.sql) | Flyway V3 迁移：`refresh_tokens` 增加 `session_id` 与活跃会话部分索引 |
| [V4__init_sync_snapshots.sql](../../../missionbook-app/src/main/resources/db/migration/V4__init_sync_snapshots.sql) | Flyway V4 迁移：`sync_snapshots` 版本链与 `sync_files` 内容寻址附件表 |

### 统一错误与追踪

| 文件 | 职责 |
|---|---|
| [ApiErrorCode.java](../../../missionbook-common/src/main/java/chat/liuxin/missionbook/common/error/ApiErrorCode.java) | 错误码枚举，每项绑定 HTTP 状态与中文消息 |
| [ApiErrorResponse.java](../../../missionbook-common/src/main/java/chat/liuxin/missionbook/common/error/ApiErrorResponse.java) | 错误响应 JSON 结构（record） |
| [ApiException.java](../../../missionbook-common/src/main/java/chat/liuxin/missionbook/common/error/ApiException.java) | 携带 `ApiErrorCode` 的业务异常 |
| [ApiExceptionHandler.java](../../../missionbook-app/src/main/java/chat/liuxin/missionbook/exception/ApiExceptionHandler.java) | `@RestControllerAdvice`，把 6 类异常映射为统一响应 |
| [RequestTraceIdFilter.java](../../../missionbook-app/src/main/java/chat/liuxin/missionbook/web/RequestTraceIdFilter.java) | 每请求生成 `X-Trace-Id`，写入 attribute/响应头/MDC |

### 已实现业务模块

| 文件 | 职责 |
|---|---|
| [ReleaseController.java](../../../missionbook-release/src/main/java/chat/liuxin/missionbook/release/ReleaseController.java) | 读取发布清单，按 `platform/arch/channel` 取最大 `buildNumber` 判断更新 |
| [MissionSyncController.java](../../../missionbook-sync/src/main/java/chat/liuxin/missionbook/sync/MissionSyncController.java) | `@CurrentUser` 鉴权、`sync_enabled` 与活跃会话守卫、分页/写入端点与统一 `ApiException` 出口 |
| [MissionSyncStore.java](../../../missionbook-sync/src/main/java/chat/liuxin/missionbook/sync/MissionSyncStore.java) | 复用统一 `DataSource` 的 `JdbcTemplate` 实现 `mission_sync_v1` 读写、版本推进与幂等读回 |
| [MissionSyncTask.java](../../../missionbook-sync/src/main/java/chat/liuxin/missionbook/sync/MissionSyncTask.java) | v1 任务快照 record 与字段级校验（长度、日期、时区、时间戳） |
| [SnapshotSyncController.java](../../../missionbook-sync/src/main/java/chat/liuxin/missionbook/sync/SnapshotSyncController.java) | 快照 head/下载/上传与附件 HEAD/PUT/GET 端点、鉴权、头部与 gzip JSON/附件清单校验 |
| [SnapshotSyncStore.java](../../../missionbook-sync/src/main/java/chat/liuxin/missionbook/sync/SnapshotSyncStore.java) | 账号锁与 head 行锁、uploadId 幂等、临时文件原子写、保留 20 版本与无引用附件清理 |
| [AuthController.java](../../../missionbook-user/src/main/java/chat/liuxin/missionbook/user/controller/AuthController.java) | `/api/v1/auth/{register,login,refresh,logout,logout-all}` 认证与会话端点 |
| [UserController.java](../../../missionbook-user/src/main/java/chat/liuxin/missionbook/user/controller/UserController.java) | `/api/v1/users/me` 资料查询/更新与 `/me/password` 改密端点 |
| [UserDeviceController.java](../../../missionbook-user/src/main/java/chat/liuxin/missionbook/user/controller/UserDeviceController.java) | `/api/v1/users/me/devices` 设备列表、同步开关与远程吊销端点 |
| [AuthService.java](../../../missionbook-user/src/main/java/chat/liuxin/missionbook/user/service/AuthService.java) | 注册、登录、Refresh Token 轮换/重放检测与单端/全端登出编排 |
| [AccessTokenService.java](../../../missionbook-user/src/main/java/chat/liuxin/missionbook/user/security/AccessTokenService.java) | HS256 JWT 签发与验签，配合 `@CurrentUser` 注入当前用户身份 |
| [UserRepository.java](../../../missionbook-user/src/main/java/chat/liuxin/missionbook/user/repository/UserRepository.java) | `JdbcClient` 读写 `users` 表（配套 `UserDeviceRepository` / `RefreshTokenRepository`） |

### 测试

| 文件 | 职责 |
|---|---|
| [MissionBookApplicationTests.java](../../../missionbook-app/src/test/java/chat/liuxin/missionbook/MissionBookApplicationTests.java) | 启动上下文、业务错误/校验/404/未知异常/401/403 与 `X-Trace-Id` 契约 |
| [ReleaseApiTests.java](../../../missionbook-app/src/test/java/chat/liuxin/missionbook/ReleaseApiTests.java) | 更新检查的精确匹配、清单热刷新、空清单、坏清单 |
| [AccessTokenServiceTests.java](../../../missionbook-app/src/test/java/chat/liuxin/missionbook/AccessTokenServiceTests.java) | HS256 Access Token 签发、过期、篡改与 `alg=none` 防护单测 |
| [AuthRegisterApiTests.java](../../../missionbook-app/src/test/java/chat/liuxin/missionbook/AuthRegisterApiTests.java) | 认证接口切片测试（注册归一化、BCrypt、参数校验、409 冲突、72 字节上限、未登录 401） |
| [UserAuthFlowIntegrationTests.java](../../../missionbook-app/src/test/java/chat/liuxin/missionbook/UserAuthFlowIntegrationTests.java) | 真实 PostgreSQL 全链路集成测试（注册/登录/多设备同步红线/轮换重放/改密踢端/禁用拦截/跨用户隔离） |
| [MissionSyncIntegrationTests.java](../../../missionbook-app/src/test/java/chat/liuxin/missionbook/MissionSyncIntegrationTests.java) | 真实 PostgreSQL v1 同步集成测试（未登录 401、未授权/踢出设备/停用账号 403 细分、上传/拉取/幂等/409/墓碑/413/分页/跨用户隔离） |
| [SnapshotSyncIntegrationTests.java](../../../missionbook-app/src/test/java/chat/liuxin/missionbook/SnapshotSyncIntegrationTests.java) | 真实 PostgreSQL 快照同步集成测试（401/403、空 head、附件/快照上传下载、跨账号隔离、并发 409、uploadId 幂等、附件缺失/sha/gzip 拒绝、保留 20 版本与附件清理） |

## 统一错误约定

### 错误码

| code | HTTP | message | 触发 |
|---|---|---|---|
| `BAD_REQUEST` | 400 | 请求无效 | 请求体不可读、缺少请求参数、参数类型不匹配 |
| `VALIDATION_FAILED` | 400 | 请求参数校验失败 | Bean Validation 字段校验失败 |
| `UNAUTHENTICATED` | 401 | 请先登录 | 业务代码抛 `ApiException` |
| `FORBIDDEN` | 403 | 无权执行此操作 | 业务代码抛 `ApiException` |
| `ACCOUNT_DISABLED` | 403 | 当前账号已被停用 | 账号非 ACTIVE（同步守卫、改密） |
| `SYNC_NOT_AUTHORIZED` | 403 | 当前设备尚未开启云端同步授权 | 设备未登记或 `sync_enabled=false`；会话失效（踢出/登出/改密/重登）由 `@CurrentUser` 返回 401 `UNAUTHENTICATED` |
| `INVALID_CURRENT_PASSWORD` | 403 | 当前密码不正确 | 改密时当前密码校验失败 |
| `NOT_FOUND` | 404 | 请求的资源不存在 | 无对应 Controller 或静态资源 |
| `METHOD_NOT_ALLOWED` | 405 | 不支持该请求方法 | 请求方法不在映射内 |
| `CONFLICT` | 409 | 请求与当前资源状态冲突 | 业务代码抛 `ApiException`（邮箱重复、v1 同步版本冲突、快照 `X-Base-Version` 落后） |
| `PAYLOAD_TOO_LARGE` | 413 | 请求体过大 | v1 请求体超过 2 MiB、快照超过 64 MiB 或单附件超过 20 MiB |
| `NOT_FOUND` | 404 | 请求的资源不存在 | 无对应 Controller/路由，或快照版本、附件不存在 |
| `UNSUPPORTED_MEDIA_TYPE` | 415 | 不支持的媒体类型 | `Content-Type` 不被接口接受 |
| `INTERNAL_ERROR` | 500 | 服务器内部错误 | 未预期异常（堆栈只进日志） |
| `SERVICE_UNAVAILABLE` | 503 | 服务暂不可用，请稍后重试 | 同步存储临时不可用 |

### 响应结构

`ApiErrorResponse(code, message, traceId, fieldErrors)`：`code` 为枚举 `name()`，`message` 为枚举消息（不暴露异常文本），`traceId` 取自 Filter attribute，`fieldErrors` 为 `字段名 → 校验消息`，构造时 `Map.copyOf` 保证不可变、无字段时为 `{}`。

### 映射规则

| 异常 | 结果 |
|---|---|
| `ApiException` | 按其 `errorCode()` 输出，`fieldErrors={}` |
| `MethodArgumentNotValidException` | `VALIDATION_FAILED`，按字段聚合首个错误消息，默认消息为 `null` 时填「参数无效」，重复字段用 `putIfAbsent` 保留首个 |
| `HttpMessageNotReadableException` / `MissingServletRequestParameterException` / `MethodArgumentTypeMismatchException` | `BAD_REQUEST` |
| `HttpRequestMethodNotSupportedException` | `METHOD_NOT_ALLOWED` |
| `HttpMediaTypeNotSupportedException` | `UNSUPPORTED_MEDIA_TYPE` |
| `NoResourceFoundException` | `NOT_FOUND` |
| 其他 `Exception` | `INTERNAL_ERROR`，`log.error` 记录 traceId 与堆栈 |

所有出口都经 `createErrorResponse` 统一构造 `ResponseEntity`，业务代码不应自行拼装错误 JSON。

### 请求追踪

`RequestTraceIdFilter` 是 `OncePerRequestFilter` + `@Component`：每个请求用 `UUID.randomUUID()` 生成 traceId（不读取客户端传入的 `X-Trace-Id`），写 `request` attribute（`RequestTraceIdFilter.class.getName() + ".traceId"`）、响应头 `X-Trace-Id`、日志 MDC key `traceId`，`finally` 中移除 MDC 避免线程复用串号。`ApiExceptionHandler` 只读取该 attribute，不重新生成，因此错误响应头与 JSON 中的 traceId 一致。

## 配置项

| 配置 | 值 | 说明 |
|---|---|---|
| `spring.application.name` | `missionbook` | 应用名 |
| `spring.datasource.url/username/password` | `${MISSIONBOOK_DB_URL}` / `${MISSIONBOOK_DB_USERNAME}` / `${MISSIONBOOK_DB_PASSWORD}` | 由环境变量注入（生产经 `backend.env`，本机经 shell / IDE 运行配置），应用不导入本地配置文件 |
| `spring.flyway.enabled` | `true` | 启动迁移 |
| `spring.flyway.locations` | `classpath:db/migration` | 迁移脚本目录 |
| `missionbook.auth.token-secret` | `${MISSIONBOOK_AUTH_SECRET:}` | Access Token HS256 签名密钥（≥32 字节；未配时生成临时随机密钥并告警） |
| `missionbook.auth.access-token-ttl` / `refresh-token-ttl` | `15m` / `30d` | 短效 Access Token 与长效 Refresh Token 有效期 |
| `management.endpoints.web.exposure.include` | `health` | 仅暴露健康检查 |
| `management.endpoint.health.show-details` | `never` | 不对外展示组件详情 |

代码里另外读取未写入 `application.yaml` 的配置，缺省即「功能关闭」：

| 配置 | 读取方 | 缺省行为 |
|---|---|---|
| `missionbook.release.manifest` | `ReleaseController` | 空 → 清单视作空数组，一律返回 `updateAvailable=false` |
| `missionbook.sync.storage-dir` | `SnapshotSyncStore`（`MISSIONBOOK_SYNC_STORAGE_DIR`） | 空 → `~/.missionbook-sync`，快照与附件字节按账号存于该目录 |

Flyway 目录 `classpath:db/migration` 当前包含 [V1__init_user_tables.sql](../../../missionbook-app/src/main/resources/db/migration/V1__init_user_tables.sql)、[V2__init_mission_sync_table.sql](../../../missionbook-app/src/main/resources/db/migration/V2__init_mission_sync_table.sql)、[V3__bind_tokens_to_session.sql](../../../missionbook-app/src/main/resources/db/migration/V3__bind_tokens_to_session.sql) 与 [V4__init_sync_snapshots.sql](../../../missionbook-app/src/main/resources/db/migration/V4__init_sync_snapshots.sql)，应用启动时会自动维护全部已实现模块的数据库表结构。

## 构建与测试

| 目的 | 命令 |
|---|---|
| 编译全部模块 | `mvn compile` |
| 跑全部测试 | `mvn test` |
| 只跑 app 模块 | `mvn test -pl missionbook-app` |
| 单类执行 | `mvn test -pl missionbook-app -Dtest=ReleaseApiTests -Dsurefire.useFile=false` |
| 本地启动 | `mvn -pl missionbook-app spring-boot:run`（需先注入 `MISSIONBOOK_DB_*`） |

## 数据流概览

```text
HTTP 请求
└── RequestTraceIdFilter
    ├── 生成 traceId → request attribute / 响应头 X-Trace-Id / MDC
    ├── AuthController / UserController / UserDeviceController  /api/v1/auth/**, /api/v1/users/me/**
    │   └── @CurrentUser (Bearer HS256 JWT) → Service → JdbcClient → users / user_devices / refresh_tokens
    └── ReleaseController  GET /api/v1/releases/check
        │   └── readManifest(missionbook.release.manifest)
        │       读取 JSON → 逐条 valid() + 唯一性校验 → 过滤 platform/arch/channel
        │       → max(buildNumber) → UpdateCheck(updateAvailable, release)
        ├── MissionSyncController  /api/v1/sync/missions（保留 v1）
        │   ├── @CurrentUser → UserDeviceService.requireSyncAuthorizedAccountId
        │   ├── GET  ?after=<cursor> → MissionSyncStore.list → Page(missions, nextAfter)
        │   └── PUT  /{id} {baseRevision, task} → mission_sync_v1 → Snapshot | null(→409)
        └── SnapshotSyncController  /api/v1/sync/snapshots/**、/api/v1/sync/files/{sha256}
            ├── @CurrentUser → UserDeviceService.requireSyncAuthorizedAccountId
            ├── GET  /snapshots/head → Head | 204
            ├── GET  /snapshots/{version} → gzip 字节
            ├── PUT  /snapshots（X-Base-Version / X-Upload-Id / sha256 头部）
            │   → 校验头部与 gzip JSON/附件清单 → SnapshotSyncStore.upload
            │     账号锁 + head 行锁 → 409 / 幂等返回 / 落文件+元数据 → 保留 20 版本并清理附件
            └── HEAD/PUT/GET /files/{sha256} → sync_files + 账号目录文件（20 MiB 上限，复核 sha256）

异常出口
└── ApiExceptionHandler → ApiErrorResponse(code, message, traceId, fieldErrors)
```

`user` 与 `sync` 模块的所有失败路径均统一经 `ApiException` → `ApiExceptionHandler` 输出 `ApiErrorResponse`；`release` 的失败路径仍抛 `ResponseStatusException`。三类模块的成功响应均带 `Cache-Control: no-store`。
# 服务端架构

> 纯业务 HTTP 服务：Spring Boot 父工程聚合 9 个 Maven 模块，只对外提供「软件更新检查」与「任务多端同步」两类接口，其余模块仅有包骨架。

## 目录

| 文档 | 内容 |
|---|---|
| [版本发布.md](版本发布.md) | `ReleaseController` 的 `/api/v1/releases/check` 契约、清单校验与查询逻辑、测试覆盖 |
| [任务同步.md](任务同步.md) | `MissionSyncController`/`MissionSyncStore`/`MissionSyncTask` 的真实链路、`mission_sync_v1` 表结构与幂等/冲突策略 |

## 模块职责

服务端只做「装配 + 少量无状态接口」：app 负责启动与打包，common 提供错误契约，release 读本地 JSON 清单回答更新检查，sync 直接连 PostgreSQL 做版本化任务快照同步。账号体系、对象存储、官网内容、公告、云备份均未实现，只有包声明。

### 模块导航

| 模块 | 包名 | 职责 | 状态 |
|---|---|---|---|
| [missionbook-app](../../../missionbook-app/pom.xml) | `chat.liuxin.missionbook` | 唯一启动入口、`ApiExceptionHandler`、`RequestTraceIdFilter`、`application.yaml`、可执行 Jar | 已实现 |
| [missionbook-common](../../../missionbook-common/pom.xml) | `chat.liuxin.missionbook.common` | `ApiErrorCode` / `ApiErrorResponse` / `ApiException` 错误契约，纯 Java 无 Spring 依赖 | 已实现 |
| [missionbook-release](../../../missionbook-release/pom.xml) | `chat.liuxin.missionbook.release` | `GET /api/v1/releases/check` 查询平台/架构/渠道的最新构建 | 已实现 |
| [missionbook-sync](../../../missionbook-sync/pom.xml) | `chat.liuxin.missionbook.sync` | `GET|PUT /api/v1/sync/missions` 版本化任务快照上传与分页拉取 | 已实现 |
| [missionbook-storage](../../../missionbook-storage/pom.xml) | `chat.liuxin.missionbook.storage` | 规划：文件与对象存储上传/读取/删除/临时授权，供应商未接入 | 骨架 |
| [missionbook-user](../../../missionbook-user/pom.xml) | `chat.liuxin.missionbook.user` | 规划：注册登录、资料、会话、设备、角色权限 | 骨架 |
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
missionbook-sync    ──► common, storage, spring-web, spring-context, spring-jdbc,
                        HikariCP, jackson-databind
missionbook-site    ──► common, storage, spring-web, spring-context, spring-jdbc
missionbook-backup  ──► common, storage, spring-web, spring-context
missionbook-user    ──► common, spring-web, spring-context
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
| [MissionSyncController.java](../../../missionbook-sync/src/main/java/chat/liuxin/missionbook/sync/MissionSyncController.java) | Bearer token 认证、请求校验、分页/写入端点，自建 Hikari 连接池 |
| [MissionSyncStore.java](../../../missionbook-sync/src/main/java/chat/liuxin/missionbook/sync/MissionSyncStore.java) | `JdbcTemplate` 实现 `mission_sync_v1` 读写、版本推进与幂等读回 |
| [MissionSyncTask.java](../../../missionbook-sync/src/main/java/chat/liuxin/missionbook/sync/MissionSyncTask.java) | 任务快照 record 与字段级校验（长度、日期、时区、时间戳） |
| [mission-sync-v1.sql](../../../missionbook-sync/src/main/resources/db/mission-sync-v1.sql) | `mission_sync_v1` 建表语句 |

### 测试

| 文件 | 职责 |
|---|---|
| [MissionBookApplicationTests.java](../../../missionbook-app/src/test/java/chat/liuxin/missionbook/MissionBookApplicationTests.java) | 启动上下文、业务错误/校验/404/未知异常/401/403 与 `X-Trace-Id` 契约 |
| [ReleaseApiTests.java](../../../missionbook-app/src/test/java/chat/liuxin/missionbook/ReleaseApiTests.java) | 更新检查的精确匹配、清单热刷新、空清单、坏清单 |

## 统一错误约定

### 错误码

| code | HTTP | message | 触发 |
|---|---|---|---|
| `BAD_REQUEST` | 400 | 请求无效 | 请求体不可读、缺少请求参数、参数类型不匹配 |
| `VALIDATION_FAILED` | 400 | 请求参数校验失败 | Bean Validation 字段校验失败 |
| `UNAUTHENTICATED` | 401 | 请先登录 | 业务代码抛 `ApiException` |
| `FORBIDDEN` | 403 | 无权执行此操作 | 业务代码抛 `ApiException` |
| `NOT_FOUND` | 404 | 请求的资源不存在 | 无对应 Controller 或静态资源 |
| `METHOD_NOT_ALLOWED` | 405 | 不支持该请求方法 | 请求方法不在映射内 |
| `CONFLICT` | 409 | 请求与当前资源状态冲突 | 业务代码抛 `ApiException` |
| `UNSUPPORTED_MEDIA_TYPE` | 415 | 不支持的媒体类型 | `Content-Type` 不被接口接受 |
| `INTERNAL_ERROR` | 500 | 服务器内部错误 | 未预期异常（堆栈只进日志） |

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
| `spring.datasource.url/username/password` | `${MISSIONBOOK_DB_URL}` / `${MISSIONBOOK_DB_USERNAME}` / `${MISSIONBOOK_DB_PASSWORD}` | 必须由环境变量注入，否则启动失败 |
| `spring.flyway.enabled` | `true` | 启动迁移 |
| `spring.flyway.locations` | `classpath:db/migration` | 迁移脚本目录 |
| `management.endpoints.web.exposure.include` | `health` | 仅暴露健康检查 |
| `management.endpoint.health.show-details` | `never` | 不对外展示组件详情 |

代码里另外读取两类未写入 `application.yaml` 的配置，缺省即「功能关闭」：

| 配置 | 读取方 | 缺省行为 |
|---|---|---|
| `missionbook.release.manifest` | `ReleaseController` | 空 → 清单视作空数组，一律返回 `updateAvailable=false` |
| `missionbook.sync.accounts-file` / `missionbook.sync.jdbc-url` / `missionbook.sync.username` / `missionbook.sync.password` | `MissionSyncController` | 前两者都空 → store 为 null，所有同步请求 503 `mission_sync_disabled` |

Flyway 目录 `classpath:db/migration` 在仓库中并不存在对应脚本，`mission-sync-v1.sql` 也不符合 `V<版本>__<描述>.sql` 命名，因此「自动建表」当前不成立，表需按 [任务同步.md](任务同步.md) 手工初始化。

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
    └── ReleaseController  GET /api/v1/releases/check
        │   └── readManifest(missionbook.release.manifest)
        │       读取 JSON → 逐条 valid() + 唯一性校验 → 过滤 platform/arch/channel
        │       → max(buildNumber) → UpdateCheck(updateAvailable, release)
        └── MissionSyncController  /api/v1/sync/missions
            ├── authenticate(Bearer token) → token SHA-256 → accounts file → accountId
            ├── GET  ?after=<cursor> → MissionSyncStore.list → Page(missions, nextAfter)
            └── PUT  /{id} {baseRevision, task}
                → Write 校验 → MissionSyncStore.write → mission_sync_v1
                → Snapshot(revision) | null(→409)

异常出口
└── ApiExceptionHandler → ApiErrorResponse(code, message, traceId, fieldErrors)
```

release 与 sync 的失败路径抛 `ResponseStatusException`（`invalid_release_target`、`mission_version_conflict` 等），不经过 `ApiExceptionHandler`，因此不产出 `ApiErrorResponse` 结构；两者的成功响应都带 `Cache-Control: no-store`。
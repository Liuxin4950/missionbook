# 项目架构

> MissionBook 是本地优先的个人目标与任务执行应用：Flutter 跨端客户端持有全部业务事实，Spring Boot 后端提供可选的软件更新与任务同步，Vue 官网是独立静态产品站点。

跨模块领域概念先读[术语](术语.md)。

## 模块导航

| 领域 | 模块 | 职责 |
| --- | --- | --- |
| 开发 | [规划助手改造计划](开发/规划助手改造计划.md) | 统一人格、规划工具、任务复盘、资料库和换机恢复的开发与验收范围 |
| 开发 | [跨日跟进与交互式规划实施计划](开发/跨日跟进与交互式规划实施计划.md) | 跨日待办、主动跟进和交互式规划的实施记录及剩余边界 |
| 开发 | [独立接手重构计划](开发/独立接手重构计划.md) | 开发电脑接手入口、原版与候选版对照、任务编辑试点、验证记录 |
| 开发 | [Flutter 1.0 完整重构方案](开发/Flutter%201.0%20完整重构方案.md) | 原团队方案、全项目功能范围与验收依据 |
| 设计 | [全局样式](设计/全局样式/README.md) | 颜色 / 尺寸 / 动效 / 字体与响应式令牌，页面 100% 宽度与多列自适应 |
| 前端 | [任务与材料](前端/任务与材料/README.md) | 任务、阶段派生、执行与报告事务、记录独立维护、材料快照 |
| 前端 | [目标计划导入](前端/目标计划导入/README.md) | 外部 JSON 目标包的协议校验、独立暂存、预览与原子导入为任务 |
| 前端 | [助手与总结](前端/助手与总结/README.md) | AI 助手的上下文 / 工具 / 会话、主动规划、长期记忆与分层总结 |
| 前端 | [数据备份与恢复](前端/数据备份与恢复/README.md) | 一致快照导出、隔离校验、分区原子恢复与工作区重建 |
| 前端 | [远端服务](前端/远端服务/README.md) | 可选的更新检查与任务同步客户端，未配置即整体本地可用 |
| 前端 | [平台资源](前端/平台资源/README.md) | Android / Windows 提醒、桌面小组件、使用感知、悬浮与离线语音 |
| 前端 | [应用装配与导航](前端/应用装配与导航/README.md) | 客户端启动、单工作区服务装配、生命周期、导航壳与页面路由 |
| 前端 | [智能体内核](前端/智能体内核/README.md) | `agent_core` 智能体运行时与 `dsh_client` DSH 客户端协议层 |
| 前端 | [设置与诊断](前端/设置与诊断/README.md) | 本机偏好、诊断日志、错误提示与 native/web 适配 |
| 后端 | [服务端架构](后端/服务端架构/README.md) | Spring Boot 9 模块：用户认证与设备管理、发布检查、任务同步已实现，其余为骨架 |
| 官网 | [产品站点](官网/产品站点/README.md) | Vite + Vue 3 静态产品介绍站，同源解析发布清单提供最新安装包下载 |
| 运维 | [构建与运行](运维/构建与运行/README.md) | 后端 Maven、Flutter 三端、官网构建与验证命令 |

## 全局架构

MissionBook 由三端组成，业务事实只有客户端一份权威来源：

- **Flutter 客户端**（`missionbook-flutter/`，Dart / Flutter）：按 `domain → application → data → presentation` 分层，本地 Drift / SQLite 持久化（`schemaVersion = 21`，26 表）；任务阶段由执行事件、材料、失败与排期即时派生、不落库。覆盖 Android / Windows / Web 三平台，助手基于 `agent_core` + DSH，平台能力（提醒、桌面小组件、使用感知、悬浮、离线语音）由 Kotlin / C++ 原生实现并经 MethodChannel 暴露。
- **Spring Boot 后端**（`missionbook-*/`，Java 25 / Spring Boot 4.2.0）：父工程聚合 9 个 Maven 模块；`missionbook-user` 基于 PostgreSQL + Flyway 提供 `/api/v1/auth/**` 与 `/api/v1/users/me/**` 注册登录、双 Token 会话、资料与设备同步授权，`missionbook-release` 提供 `GET /api/v1/releases/check` 更新检查，`missionbook-sync` 基于 PostgreSQL 提供 `/api/v1/sync/missions` 版本化任务快照同步；`missionbook-app` 统一装配并提供 `X-Trace-Id` 与统一错误契约；其余模块为包骨架。后端不持有核心业务事实，只承担账号设备会话、更新分发与可选计划同步。
- **Vue 官网**（`missionbook-website/`，Vite + Vue 3 + TypeScript）：独立静态产品介绍站点，不接入客户端数据；下载区在同源下读取公开版本发布接口，解析最新 stable 安装包地址与校验值。

三端关系：客户端默认完全本地可用；仅当装配 `MISSIONBOOK_API_BASE_URL` 时才向后端发起更新检查与手动任务同步。官网只读取后端公开的发布清单接口展示最新安装包，与客户端数据、账号和同步无运行时交互。细节见各模块入口。

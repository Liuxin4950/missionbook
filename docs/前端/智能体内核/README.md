# 智能体内核架构

> Flutter 客户端的两块内核底座：`agent_core` 是纯 Dart 的智能体运行时（模型循环、工具协议、会话日志、上下文压缩），`dsh_client` 是与本地/远端 DSH Host 通信的客户端（连接、RPC、复用流与各业务 API）。

## 目录

| 文档 | 内容 |
|---|---|
| [技能与开发互通](技能与开发互通.md) | 规划技能与 DSH 调用应用的边界及验收 |
| [模块职责](#模块职责) | 两个包的定位与边界、与应用层的分工 |
| [文件地图](#文件地图) | 按子领域分组的两包代表性文件 |
| [数据流概览](#数据流概览) | 模型循环、SSE 流、工具调用、RPC 调用链与应用层边界 |

## 模块职责

- **agent_core**：不依赖 Flutter 的智能体内核。负责一轮工作的准备—请求—工具—结算循环（`AgentLoop`）、多会话与日志式持久化（`AgentRuntime`/`AgentSession`）、模型协议编解码与 HTTP/SSE 适配、工具协议与授权、上下文压缩与 token 估算。业务工具的真实实现由宿主注入，内核只持有说明与执行回调。
- **dsh_client**：不依赖 Flutter 的 DSH Host 客户端。负责物理连接与登录（`DshConnection`）、一元 RPC（`DshRpc`）、单 socket 多路复用流（`DshMux`），并在其上提供会话、代理团队、工作区、插件/MCP、模型设置、companion 等业务子领域 API；不承载 UI，也不决定业务规则。
- **与应用层分工**：`application/assistant` 用 `agent_core` 组装本机助手（见 `assistant_configuration.dart` 构造 `AgentRuntime`）；`development_mode_controller.dart` 连接本机启动的 DSH Host，通过 `dsh_client` 驱动开发模式会话。业务写入统一回调领域服务，内核与客户端都不直接改业务库。
- **不负责**：界面渲染、任务/目标/记录等业务事务、工具的具体业务实现、会话日志的数据库表结构。

## 文件地图

### agent_core — 主循环与工具协议

| 文件 | 职责 |
|---|---|
| [agent_loop.dart](../../../missionbook-flutter/packages/agent_core/lib/src/agent_loop.dart) | 一轮控制器：准备上下文（含视图层旧工具输出裁剪与锚定用量估算）→ 请求模型 → 执行工具 → 接收 `takeSteering` 轮中引导 → 3 阶段自动压缩与非致命预压缩降级 → 结算 |
| [tool_progress.dart](../../../missionbook-flutter/packages/agent_core/lib/src/tool_progress.dart) | 分级无进展重复提醒（`reminderThresholds`）、可配置熔断阈值（`pauseThreshold` 可为空）与重复写入保护 |
| [tool.dart](../../../missionbook-flutter/packages/agent_core/lib/src/tool.dart) | 工具协议：`AgentTool`（含 `maxOutputBytes`/`foldableInputKeys`/`foldRecoveryHint`/`preservedOutputKeys`/`historyOutputKeys` 声明式扩展）、`ToolContext.maxOutputBytes` 本轮回执预算、`ToolDefinition`/`ToolOutput`（`bounded()` 截断）、Schema 校验与 `ToolAuthorizer` 授权 |
| [agent_event.dart](../../../missionbook-flutter/packages/agent_core/lib/src/agent_event.dart) / [agent_result.dart](../../../missionbook-flutter/packages/agent_core/lib/src/agent_result.dart) | 运行过程事件（含 `ContextCompactionFailed`、`ToolRepeatReminderIssued`）与一轮结果快照、停止原因、持久化异常 |
| [cancellation.dart](../../../missionbook-flutter/packages/agent_core/lib/src/cancellation.dart) | 取消令牌与截止时间取消 |

### agent_core — 会话与状态

| 文件 | 职责 |
|---|---|
| [sessions/agent_runtime.dart](../../../missionbook-flutter/packages/agent_core/lib/src/sessions/agent_runtime.dart) | `AgentRuntime` 管理多会话与模型注册表；`AgentSession` 持有输入、配置、压缩投影与事件流 |
| [sessions/session_state.dart](../../../missionbook-flutter/packages/agent_core/lib/src/sessions/session_state.dart) | 从已提交日志推导会话状态；维护原始 transcript 与模型可见的压缩投影。失效规则叠加时保留已清理状态，读结果标为 `stale`，写回执标为 `write_archived` 并保留结算结果 |
| [sessions/session_store.dart](../../../missionbook-flutter/packages/agent_core/lib/src/sessions/session_store.dart) | `SessionRecord`/`SessionHandle`/`SessionStore` 契约与 `MemorySessionStore` |
| [sessions/session_usage.dart](../../../missionbook-flutter/packages/agent_core/lib/src/sessions/session_usage.dart) / [message_codec.dart](../../../missionbook-flutter/packages/agent_core/lib/src/sessions/message_codec.dart) / [copy_on_write.dart](../../../missionbook-flutter/packages/agent_core/lib/src/sessions/copy_on_write.dart) | 会话级用量累计、消息序列化、写时复制集合 |
| [message.dart](../../../missionbook-flutter/packages/agent_core/lib/src/message.dart) / [content_block.dart](../../../missionbook-flutter/packages/agent_core/lib/src/content_block.dart) / [model.dart](../../../missionbook-flutter/packages/agent_core/lib/src/model.dart) | 消息与内容块模型、`ModelRequest`/`ModelResponse`/`TokenUsage` |

### agent_core — 模型协议与 HTTP

| 文件 | 职责 |
|---|---|
| [models/configuration.dart](../../../missionbook-flutter/packages/agent_core/lib/src/models/configuration.dart) | `AgentConfiguration`/`ModelProfile`/`ContextPolicy`/`RetryPolicy`，凭据只存标识不存明文 |
| [models/model_registry.dart](../../../missionbook-flutter/packages/agent_core/lib/src/models/model_registry.dart) | 按配置快照复用 `HttpAgentModel` 连接池，支持覆盖注入 |
| [models/http_agent_model.dart](../../../missionbook-flutter/packages/agent_core/lib/src/models/http_agent_model.dart) | HTTP 请求执行：凭据解析、超时/中止、HTTP 错误归类 |
| [models/request_runner.dart](../../../missionbook-flutter/packages/agent_core/lib/src/models/request_runner.dart) | 一次逻辑请求的有限重试与增量/结束事件派发 |
| [models/sse_reader.dart](../../../missionbook-flutter/packages/agent_core/lib/src/models/sse_reader.dart) / [stream_decoder.dart](../../../missionbook-flutter/packages/agent_core/lib/src/models/stream_decoder.dart) | SSE 帧解析；Messages / Chat Completions / Responses 三套流式协议组装 |
| [models/wire_codec.dart](../../../missionbook-flutter/packages/agent_core/lib/src/models/wire_codec.dart) / [deepseek_files.dart](../../../missionbook-flutter/packages/agent_core/lib/src/models/deepseek_files.dart) | 协议字段编解码与用量归一化；DeepSeek 图片文件上传/引用 |

### agent_core — 上下文与 IO

| 文件 | 职责 |
|---|---|
| [context/context_compactor.dart](../../../missionbook-flutter/packages/agent_core/lib/src/context/context_compactor.dart) | 3 阶段弹性摘要压缩：关闭摘要推理（`ReasoningEffort.off`）、`maxTokens` 截断加倍重试、大窗口 15% 安全余量与超大单组副本缩容、溢出时本地兜底摘要；自动压缩返回 `null` 时清理已报告 token 计数防止死循环，`AgentSession.compact()` 先执行 `foldHistoricalContextForRequest` 再压缩 |
| [context/token_estimator.dart](../../../missionbook-flutter/packages/agent_core/lib/src/context/token_estimator.dart) | 本地 token 估算（覆盖 Chat/Messages 与 Responses `instructions`/`input`，配合服务端 `observedTokens` 锚定） |
| [io/file_session_store.dart](../../../missionbook-flutter/packages/agent_core/lib/src/io/file_session_store.dart) | JSONL 日志会话存储，SQLite 负责跨进程写租约，尾帧修复与校验 |
| [io/configuration_file.dart](../../../missionbook-flutter/packages/agent_core/lib/src/io/configuration_file.dart) | 配置文件读写（原子改名落盘） |

### dsh_client — 传输与 RPC

| 文件 | 职责 |
|---|---|
| [connection.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/connection.dart) | 单 Host 物理连接：launch token 登录、会话 cookie、HTTP 与 WebSocket 升级 |
| [carrier.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/carrier.dart) / [rpc.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/rpc.dart) / [rpc_envelope.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/rpc_envelope.dart) | 可插拔载体、一元 RPC 调用与 HTTP 响应信封解析 |
| [mux.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/mux.dart) | `/api/remote.mux` 多路复用：`$events` 握手、代际重连、逻辑流重开 |
| [errors.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/errors.dart) / [endpoint_compat.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/endpoint_compat.dart) | 类型化异常（Host 决策 vs 管道问题）与端点兼容判定 |

### dsh_client — 会话与消息

| 文件 | 职责 |
|---|---|
| [session_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/session_api.dart) | `DshClient`：`connect`、`prompt`、`history`、`watch` 等核心会话入口 |
| [session_activation.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/session_activation.dart) / [session_auto_resume_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/session_auto_resume_api.dart) / [session_deletion_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/session_deletion_api.dart) | 会话激活、重启后自动恢复决策、永久删除能力 |
| [messages_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/messages_api.dart) / [conversation_continuation_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/conversation_continuation_api.dart) | 分支与反馈、失败轮次的继续请求 |
| [transcript.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/transcript.dart) / [timeline_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/timeline_api.dart) / [models.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/models.dart) | 事件折叠为聊天项（`ChatTranscript`）、时间线编辑、`DshEvent` 线格式模型 |

### dsh_client — 代理与团队

| 文件 | 职责 |
|---|---|
| [agents_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/agents_api.dart) | 子代理目录/时序/身份投影与经父级路由的子代理会话 |
| [agent_team_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/agent_team_api.dart) | 团队共享任务板投影（根会话所有）与团队消息 |

### dsh_client — 工作区与文件

| 文件 | 职责 |
|---|---|
| [workspace_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/workspace_api.dart) / [workspaces_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/workspaces_api.dart) | 会话工作区的列表/读取/变更流，工作区注册表与目录选择器 |
| [files_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/files_api.dart) / [references_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/references_api.dart) | 文件 stat/字节窗口/Office 预览，按名称搜索文件引用 |
| [terminal_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/terminal_api.dart) / [exec_hosts_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/exec_hosts_api.dart) | 会话交互终端（unary + duplex 流）与执行主机选择 |

### dsh_client — 插件与 MCP

| 文件 | 职责 |
|---|---|
| [plugins_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/plugins_api.dart) / [plugin_config_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/plugin_config_api.dart) | 插件安装/启停/市场索引与单条目完整配置（schemastery 表单） |
| [mcp_servers_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/mcp_servers_api.dart) / [mcp_stream.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/mcp_stream.dart) / [mcp_server_draft.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/mcp_server_draft.dart) / [mcp_trace.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/mcp_trace.dart) | MCP 服务状态/清理、可选快照流、草稿与敏感追踪脱敏 |
| [connectors_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/connectors_api.dart) / [custom_mcp_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/custom_mcp_api.dart) | 官方连接器目录与自定义 MCP 服务 |

### dsh_client — 模型与设置

| 文件 | 职责 |
|---|---|
| [providers_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/providers_api.dart) | 自定义模型供应商路由（OpenAI/Anthropic 兼容）与 Key 引用 |
| [engine_settings_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/engine_settings_api.dart) | 引擎设置命名空间的 Schema 驱动表单与插件清单 |
| [features_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/features_api.dart) | 定时任务、后台作业、技能、代理预设等官方特性面 |

### dsh_client — companion

| 文件 | 职责 |
|---|---|
| [companion_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/companion_api.dart) / [companion_auxiliary_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/companion_auxiliary_api.dart) | 伙伴小屋的 Host 状态、互动事件、记忆读写与辅助接口 |
| [companion_memory_store.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/companion_memory_store.dart) / [companion_memory_rules.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/companion_memory_rules.dart) / [companion_local_store.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/companion_local_store.dart) | 手机本地记忆库、记忆规则与无引擎本地状态存储 |
| [companion_signals.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/companion_signals.dart) / [companion_signals_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/companion_signals_api.dart) / [companion_usage_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/companion_usage_api.dart) / [companion_recall_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/companion_recall_api.dart) | 只读信号、用量观察与显式自动召回 |
| [companion_host_tasks_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/companion_host_tasks_api.dart) / [dsh_go_api.dart](../../../missionbook-flutter/packages/dsh_client/lib/src/dsh_go_api.dart) | Host 侧持久任务、dsh-go 桥接能力 |

## 数据流概览

长 JSON 回执在历史请求中投影为 `contentState=evicted`，只保留状态与工具声明的定位字段，原日志不变。主动失效的结果使用 `status=stale` 并清理相关派生内容。模型通信按重试策略处理，轮次恢复由宿主按停止原因调度。工具分片按索引合并，空编号或名称占位不能覆盖非空身份，冲突则停止。工具参数必须完整解码成对象，失败时整批不执行，当前步骤最多请求模型纠正一次，仍须通过参数和授权校验。截断响应中的工具不执行。续接时沿用历史和已提交写入的防重检查，未知结果必须先核对。

```text
agent_core（本机助手）
  用户输入 → AgentSession._run（校验/组装）→ AgentLoop.run（step 循环）
    → ModelRequestRunner.run（有限重试）
    → HttpAgentModel.stream（_requestBytes → SSE → wire_codec/stream_decoder）
    → 校验响应 → 工具：validateInput → authorize → execute（ToolContext 提供本轮回执字节预算）→ ToolOutput.bounded()
    → SessionState.copy().apply → SessionHandle.append（日志追加成功才公布新状态）
    → ContextCompactor.prepare（超预算时摘要旧历史，仅换模型投影）
    → AgentRunFinished（轮次结束）→ transcript / sessionUsage / activity 快照

dsh_client（开发模式 / DSH Host）
  应用层 → DshClient.prompt / watch / history
    → DshRpc.call（一元）或 DshMux.open（逻辑流）
    → DshCarrier（默认 DshHttpCarrier over DshConnection；远端可换加密隧道）
    → POST /api/<endpoint> 或 WS /api/remote.mux
    → rpc_envelope / mux 帧解析 → models.DshEvent → ChatTranscript 折叠为聊天项

边界
  应用层持有 AgentRuntime / DshClient 与工具实现；内核/客户端只发事件与外流（events / changes / watch），
  UI 订阅这些流渲染，不反向改动内核内部状态。
```

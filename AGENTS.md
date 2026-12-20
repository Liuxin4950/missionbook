# MissionBook 编码与架构准则（AGENTS.md）

> 面向所有在本仓库协作的 AI 代理与开发者。先读 [docs/README.md](docs/README.md) 了解模块边界，严禁只顾局部跑通的“最小修复”破坏分层与单一来源。

---

## 1. 严格分层与包边界

Flutter 客户端（`missionbook-flutter/`）遵循单向依赖：`domain → application → data → presentation`。

- **`lib/domain/`**：纯业务实体与规则，禁止依赖 Flutter、Drift、`application`、`data`、`presentation`。
- **`lib/application/`**：用例、状态编排、端口接口、单一来源解析器与领域工厂；禁止依赖 `presentation` 或直接依赖/转导出 `data`。
- **`lib/data/`**：持久化、原生桥接与端口实现；禁止依赖 `presentation` 或 `lib/core/theme/`。
- **`lib/presentation/`**：仅负责展示、交互与轻量表单输入状态：
  - 禁止直接依赖 `lib/data/`。
  - 禁止在业务页面直接声明 `MethodChannel` 或引入 `dart:io`（必须走 `PlatformPorts` 或 `application/settings/device_settings_ports.dart` 等应用层桥接；仅原生 WebView / 桌面悬浮窗 / 导航壳 / 权限网关白名单除外）。
  - 禁止在 UI 层做复杂的业务对象归一化（如一串 `raw*` 临时变量推导默认值/上下文余量），必须下沉到领域/应用层工厂方法（如 `ProviderModel.fromDiscovered(...)`）。
  - 禁止在 UI 层直接 `jsonDecode` 解析业务/工具回执，统一调用 `application/` 提供的解析函数。
- **`packages/agent_core/`**：通用纯 Dart 智能体内核，**严禁反向污染**：
  - 禁止硬编码业务工具名（如 `createPlanningFile`、`executeMission`）或业务实体主键（如 `missionId`、`goalId`、`nodeId`、`selectionId`）。
  - 工具特有的折叠策略、回看提示、截断保留键等扩展能力，必须通过 `AgentTool` 的声明式字段由业务侧注入。

---

## 2. 单一来源原则（杜绝平行实现与漂移）

同一概念全项目只允许存在一份权威定义，禁止在主会话、桌面小窗、开发模式或不同页面各自复制一份：

- **模型默认参数与校验**：复用 `ProviderModel.defaultContextWindowTokens`、`defaultMaxOutputTokens`、`minContextHeadroomTokens` 及 `ProviderModel.fromDiscovered(...)`；禁止在页面层硬编码 `64000`、`16384`、`512` 或引用厂商常量 `DeepSeekFlash`。
- **厂商特判收敛**：供应商协议差异仅允许存在于模型目录预设与协议适配边界，禁止扩散到页面层，禁止留下两端结果相同的无效死分支。
- **工具元信息与资料库解析**：
  - 工具中文动作标签统一走 `assistantToolActionLabel(...)`（`lib/application/assistant/assistant_tool_router.dart`）。
  - 资料库交付回执与引用解析统一走 `parseLibraryDeliveryOutput(...)`、`libraryDeliveryToolNames`、`parseLibraryReferenceText(...)`（`lib/application/assistant/planning_library.dart`）。
  - 代码文件扩展名与字数/字节格式化统一走 `planningCodeExtensions`、`planningFileExtension(...)`、`formatPlanningCharCount(...)`、`formatPlanningBytes(...)`。

---

## 3. 全局主题与设计令牌（不让全局样式成摆设）

所有视觉属性必须走 `lib/core/theme/`，禁止在页面局部硬编码绕过全局主题：

- **颜色**：通过 `context.appColors` 使用语义色板，不写裸 `Color(0x...)` 或非语义 `Colors.*`。
- **字号与圆角**：使用 `Theme.of(context).textTheme` / `AppTypography` 和 `AppMetrics.radius*`，禁止 `fontSize: <数字>` 与 `BorderRadius.circular(<数字>)`。
- **图标与尺寸**：标准图标尺寸（`14`/`16`/`18`/`20`/`24`/`32`/`40`）统一使用 `AppMetrics.iconXs` / `iconSm` / `iconMd` / `iconLg` / `iconDisplay` / `iconXl`；常用操作图标保持统一语义。
- **按钮与触控热区**：
  - 保留 `48dp`（`AppMetrics.touchTargetMin`）触控命中区约定，不随意用 `fixedSize` 缩小常规按钮热区。
  - 扩展全局 `iconButtonTheme` 或按钮样式时，必须兼顾 `IconButton` 标准 / `filled` / `filledTonal` / `outlined` 及紧凑按钮（如 `AppHelpLabel`），避免内嵌双圆或撑大尺寸抢占父级点击区；带底色/描边的 `IconButton` 复用 `AppTheme.surfaceIconButtonStyle(...)`。
- **动效**：优先使用 `AppMotion` 时长、曲线与 `AppMotion.resolve(context, ...)`，尊重系统减少动效设置。

---

## 4. 健壮性与工程纪律

- **杜绝脆弱 `clamp` 与隐性崩溃**：所有 `.clamp(low, high)` 必须保证运行时 `low <= high`（例如先校验上限或处理 `<= 1` 边界），不允许把低于下限的硬上限“抬高”后再触发构造函数断言失败。
- **拒绝补丁叠加**：修改既有 Bug 时先查根因与全部调用点，不要只在单个页面/分支打补丁；若同类逻辑出现在多处，应先抽取共享实现再修复。
- **架构文档同步**：若模块边界、端口契约或核心数据流发生变化，按 `docs-architecture` 规范同步更新 `docs/` 下对应模块 `README.md`。

---

## 5. 变更前必跑验证门禁

提交或结束任务前，在 `missionbook-flutter/` 至少执行并确保通过：

```bash
# 1. 静态分析（至少覆盖修改模块与核心目录）
flutter analyze lib/ packages/agent_core/ test/core/

# 2. 架构分层与设计令牌契约门禁（不可绕过、不可随意加白名单）
flutter test test/core/presentation_layering_test.dart test/core/design_token_contract_test.dart

# 3. 修改到 agent_core 时必跑内核单测
cd packages/agent_core && dart test
```

若修改了具体业务域（如助手、资料库、设置页、桌面小窗），需同步运行对应目录下的 `flutter test` 回归用例。

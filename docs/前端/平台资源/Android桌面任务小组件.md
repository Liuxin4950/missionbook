# Android 桌面任务小组件

> Launcher 只展示由 MissionBook 真实排期事实派生的只读快照，原生层不复制任务状态机。外观为设备级 v2 配置，桌面渲染与设置内预览共用同一份原生布局计划；使用统计另有独立组件，见[应用使用感知](应用使用感知.md)。

## 真实类与刷新链路

| 类 | 职责 |
|---|---|
| `TodayWidgetProvider`（抽象） | `AppWidgetProvider` 基类：`onUpdate`/`onAppWidgetOptionsChanged`/`onEnabled`/`onDisabled`、`publish`、原子缓存、`AtomicFile(noBackupFilesDir/today-widget-v1.json)`、`MAX_CACHE_BYTES = 256 * 1024` |
| `TodayWidgetBar` / `TodayWidgetSmall` / `TodayWidgetMedium` | 三个 provider 子类，尺寸类别 BAR/SMALL/MEDIUM，默认 110×40 / 109×109 / 220×109 |
| `TodayWidgetLayoutPlanner` | 纯 Kotlin、不依赖 View：先算 `WidgetPlan` 再交 `RemoteViews` 渲染 |
| `TodayWidgetTwoColumnPlanner` | 平板宽实例的两栏计划（左今日时间线、右明日+完成统计） |
| `TodayWidgetAppearanceStore` | 外观 v2 模型校验、`AtomicFile(noBackupFilesDir/today-widget-appearance-v2.json)` 持久化、v1 迁移 |
| `TodayWidgetChannel` | `MethodChannel("mission_book/today_widget")`：外观与快照方法 |
| `TodayWidgetRefreshJob` / `TodayWidgetRefreshJobService` | `JobScheduler`（JOB_ID 7032）无界面读取缺日快照 |
| `TodayWidgetDateReceiver` | 响应 `BOOT_COMPLETED` / `MY_PACKAGE_REPLACED` / `TIME_CHANGED` / `TIMEZONE_CHANGED` / `DATE_CHANGED` |

刷新链路：

```text
MissionService.changes / App 恢复 / 组件首次添加 / 上海日期轮换
  → TodayWidgetBridge（前台）或 runAndroidTodayWidgetBackground（无界面）
    → MissionService.findScheduledOn(YYYY-MM-DD)（唯一排期查询入口）
    → 只投影今日+明日、每日 ≤20 条、id/title/location/start/end/phase + completed + featured
      → MethodChannel mission_book/today_widget（beginSnapshot → publish）
        → AtomicFile 缓存 → 规划器 → RemoteViews（Bar/Small/Medium）
```

- `onUpdate`/`onEnabled`：`refreshDate` + `TodayWidgetRefreshJob.request`；`onAppWidgetOptionsChanged` 按新尺寸重规划；`onDisabled`（无实例）删除私有快照并取消午夜闹钟。
- 午夜用不精确 `AlarmManager`（`Asia/Shanghai` 次日零点，ALARM_REQUEST 7031）触发 `MIDNIGHT_ACTION`；不承诺毫秒级。
- `beginSnapshot` 只在有实例时返回递增 token，`publish` 校验 token 与实例存在才写缓存，避免无实例时的空读取。
- 缓存写入受字节上限约束，读取失败显示“等待同步，点按打开”，不把旧日期冒充今天；快照与外观都不进入应用备份。

## 尺寸档位与布局元素

| 入口 | 尺寸 | 可调整 | 内容 |
|---|---|---|---|
| 条 Bar | 2×1（110×40dp） | 固定 | 日期 / 当前任务 / 剩余数 |
| 小 Small | 2×2（109×109dp） | 固定 | 焦点任务（阶段/标题/时间/地点/进度）+ 底部“另有 N 项” |
| 中 Medium | 4×2（220×109dp） | 水平/垂直，最小 2×2（`minResizeWidth=110dp`） | 手机：焦点 + “接下来”双栏；平板：两列网格或放大后两栏 |

- **4×4 入口已移除**：HyperOS 平板选择器把 4×4 换算成 4×2 落地。`WidgetSizeClass` 仍保留 LARGE，规划器按实例真实尺寸自适应，中号实例放大后由真实宽高触发大尺寸版式。
- 双栏阈值：宽 ≥ 420dp、高 ≥ 280dp、宽高比 ≤ 2.35 且左栏可容纳时间列+标题+状态；否则单栏。
- 任一等缩到宽、高均 ≤ 160dp 时按小号焦点规则（一条焦点任务、标题最多两行），判定取实例真实尺寸而非 provider 类型。
- 行内时间列：手机/网格/窄栏 76dp；平板左栏 ≥ 210dp 用 100dp（`today_widget_row_wide.xml`）。`timeMode=range` 放不下先降级为开始时间，仍不足优先保留阶段。
- 地点第二行：列表行、焦点块与放大单栏焦点行在 `showDetails` 开启且有地点时显示次文字色单行省略；明日预览固定“时间+任务名”不带地点。
- 已完成行用单一 `Spannable` 删除线，标题与状态用次文字色；行高只做有限补白（上下 padding 合计上限 16dp），不无限摊开。

## 外观契约 v2 核心

设备级一份外观，作用于本机全部小/中实例。原生是默认值、取值域、持久化与回执的权威：

| 键 | 取值 | 默认 | 说明 |
|---|---|---|---|
| `version` | `2` | `2` | 缺失或非 2 整体拒绝 |
| `style` | `paper` / `index` / `minimal` / `timeline` | `paper` | 纸页清单 / 课程卡片 / 极简 / 任务时间轴 |
| `theme` | `system` / `light` / `dark` | `system` | 不跟随宿主动态取色 |
| `headerSp` / `taskSp` / `metaSp` | 11–17 / 11–20 / 10–16 | 12 / 12 / 11 | 标题 / 任务名 / 元信息字号 |
| `horizontalPaddingDp` / `verticalPaddingDp` / `rowPaddingDp` / `rowGapDp` | 8–16 / 4–12 / 3–9 / 0–8 | 10 / 6 / 4 / 4 | 外侧与行内留白、行间隔 |
| `radiusDp` | `8` / `12` / `16` | `16` | 外框圆角 |
| `showDetails` / `showStatus` / `showDate` / `showMore` | bool | `true` | 详情/阶段/题头日期/尾部计数开关 |
| `timeMode` | `none` / `start` / `range` | `range` | 放不下才降级，不改保存值 |
| `rowLimit` | 1–20 | `10` | 实际取 rowLimit、容量、快照条数最小值 |

- 非法写入一律拒绝（未知枚举、非整数、越界、`version≠2`/缺失），通道返回 `PlatformException(code: "invalidAppearance")`；Dart 提交前用同一取值域校验，被拒时保留草稿。
- 迁移：v2 文件不存在时读旧 `SharedPreferences("today_widget_appearance")` 的 `theme`/`textSize`，旧 `standard`→默认 12/12/11、`large`→15/15/13，迁移结果立即写成 v2。
- 文件损坏或不可解析：用默认值、`recovered=true` 并重写合法文件；`version>2` 只读默认不覆盖。
- 语义色角色：`statusTone` = `active`（进行中，文字强调）/ `attention`（暂停、待确认、待补材料，`warn`）/ `muted`（已结束、已取消，次文字）/ `neutral`（待开始，次文字）。头部 `+N` 是唯一使用柑橘强调面 `#D9F28B` 的元素，文字固定 `onAccent`。

通道 `mission_book/today_widget` 四个外观方法：

| 方法 | 行为 | 返回 |
|---|---|---|
| `getAppearance` | 读归一化外观 | `{version, appearance, defaults, recovered, source}` |
| `setAppearance` | 校验 → 原子保存 → 以同快照重绘 | `{appearance, widgets: noInstances/requested/partialFailure/failed}` |
| `redrawWidgets` | 只用已保存外观与缓存快照重绘 | `{widgets}` |
| `previewAppearance` | 纯计算，用同一规划器+示例快照 | `{sizeClass, sizeSource, widthDp, heightDp, colors, metrics, rows, ...renderedPng}` |

`requested` 只表示 `updateAppWidget` 已交给系统，不代表 Launcher 已绘制；`partialFailure`/`failed` 显示“已保存，桌面暂未更新”并提供 `redrawWidgets`，不回退旧值。

## 点击意图

- 快照 `phase` / 任务 id 由原生写入点击意图：`OPEN_ACTION = "chat.liuxin.mission_book.OPEN_TODAY_WIDGET"`，`MISSION_ID = "missionId"` 作为 extra。
- 点击正文打开今日页或对应任务详情，由 `MainActivity` 消费意图后交给 Flutter 外壳路由，不在原生改任务状态。
- 行触控：桌面紧凑行目标 32dp，可用高度足够时补到 48dp（不减少行数、不隐藏尾部）；整行可点。

## 数据来源与限制

- 快照 JSON `schemaVersion=1`：`days[]` 每项含 `date` / `total` / `rows[]`（id/title/location/start/end/phase）/ `completed` / 可选 `featured`；`rows` 上限 20 条/日，仅今日+明日。
- 日期按 `defaultScheduleTimeZone`（`Asia/Shanghai`）日界；取消任务不进列表，`closed`/`reportPending` 只作为派生显示文字。
- 外观的读取/保存/预览是独立通道方法，不触发任务查询、维护或写入；原生不按墙钟重算执行阶段。
- 缓存 `today-widget-v1.json` 与外观 `today-widget-appearance-v2.json` 均在 `noBackupFilesDir`，不进入应用备份。
- 布局只可用 Launcher 支持的视图（FrameLayout/LinearLayout/ImageView/TextView 等）；分隔线用 `ImageView` 或带背景 `LinearLayout`，24 小时类图由 Canvas 位图渲染，不依赖 `<View>` 或 ClipDrawable level。
- API 31+ 提供 `previewLayout`（`today_widget_preview_layout_bar/small/medium`），`previewImage` 作为低版本回退；设置页三档预览使用原生同一份 RemoteViews 渲染 PNG。
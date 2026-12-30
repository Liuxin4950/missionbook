# 全局样式架构

> 暖白表面、深灰内容、小面积森林绿；页面只按共享语义令牌选择颜色、字号、尺寸、动效曲线与响应式布局，不写裸色值、裸字号或裸弹层。

## 目录

| 文档 | 内容 |
|---|---|
| [字体规范](字体规范.md) | 字体家族、字号层级、字重、行高与使用场景 |
| [设计令牌](#设计令牌) | `AppColors` / `AppMetrics` / `AppLayout` / `AppMotion` / `AppMotionSpec` / `AppTypography` 真实字段 |
| [100% 宽度与多列自适应](#100-宽度与多列自适应) | `AdaptiveColumns`、响应式断点与 `pageContentMaxWidth` 铺满规则 |

## 模块职责

全局样式是颜色、尺寸、动效与响应式的唯一来源：

- **负责**：定义语义色板与 `ThemeExtension`、视觉尺寸 token、窗口分档与限宽规则、全局动画曲线与节奏规格、统一输入/选择/弹层组件与文字角色。
- **不负责**：业务组件自身的缩略图尺寸、相机比例、执行圆环留白等局部常量由组件管理。
- 边界：`core/theme` 管颜色/文字/尺寸/动效基础 token 与 `AppTheme`；`core/layout` 管限宽、导航占宽、分栏几何与 `AppScaledTextScaler`；`presentation/motion` 管转场绘制、曲线注入与偏好装配；`presentation/widgets` 管 `AdaptiveColumns`/`AppSettingsGrid`/限宽解析及统一输入、选择与弹层入口。

页面通过 `context.appColors` 读取当前主题色板；通过 `theme.copyWith` 扩展，主题切换时依赖 `Theme` 自动重建。系统状态栏与导航栏图标随明暗取反；相机取景与图片全屏查看保持 `mediaBackground` / `onMedia` 高对比。

## 设计令牌

### 颜色 AppColors

`AppColors` 是 `ThemeExtension<AppColors>`，浅色/深色两套同语义角色（`AppColors.light` / `AppColors.dark`），页面禁止自造颜色。字段：

`background`、`card`、`surfaceMuted`、`onPrimary`、`primary`、`primarySoft`、`accent`、`accentSoft`、`onAccent`、`textPrimary`、`textSecondary`、`hairline`、`primaryPressed`、`outline`、`disabled`、`onDisabled`、`error`、`errorSoft`、`warning`、`warningSoft`、`scheduleMint/scheduleBlue/scheduleLilac/scheduleOlive`（含 `scheduleBlueAccent/scheduleLilacAccent/scheduleOliveAccent`）、`shadow`、`inverseSurface`、`onInverseSurface`、`mediaBackground`、`onMedia`、`launchFar`、`launchMid`、`launchNear`。

浅色关键值：`background #F7F8F5`、`card #FFFFFF`、`surfaceMuted #F0F2EE`、`primary #244D3D`（品牌森林绿，来自 `BrandColors.forestGreenArgb`）、`primarySoft #EEF2EC`、`accent #D9F28B`、`onAccent #282E2A`、`textPrimary #282E2A`、`textSecondary #626A64`、`hairline #E0E5DD`。深色：`background #121513`、`card #1B211D`、`primary #A8CFB8`、`textPrimary #E7EBE6`。柑橘 `accent` 仅用于小面积当前状态，`onAccent` 在两种主题都固定深色。

### 尺寸 AppMetrics

- 圆角：`radiusXxs 2` / `radiusXs 4` / `radiusSm 8`（常规按钮、芯片、标签、紧凑搜索框） / `radiusMd 12`（输入框、通栏主操作、选项行、代码块） / `radiusLg 16`（弹出菜单、提示横幅、分段外框、聊天气泡） / `radiusXl 20`（卡片、对话框） / `radiusXxl 24`（底部弹层） / `radiusPill 999`。
- 间距（4 的倍数）：`spaceXs 4` / `spaceSm 8` / `spaceMd 12` / `spaceLg 16` / `spaceXl 20` / `spaceXxl 24` / `space3Xl 32`；`sectionGap = spaceLg`。
- 对话框布局令牌：`dialogMaxWidth 460` / `dialogCompactMaxWidth 360` / `dialogDatePickerMaxWidth 400`、`dialogHorizontalPadding 20`、`dialogTopPadding 16`（与 24dp 行高标题叠加约 20dp 视觉顶距）、`dialogBottomPadding 16`、`dialogTitleGap 12`、`dialogSectionGap 12`、`dialogActionsGap 20`；同时通过 `dialogButtonPaddedInset`（6dp）与 `dialogHeaderButtonInset`（12dp）在保持 48dp `padded` 命中区不缩小的前提下抵消隐形触控留白，避免标题/关闭按钮/底部按钮留白叠加。
- 结构高度：`touchTargetMin 48`、`actionMinHeight 52`、`topBarHeight 64`、`searchFieldHeight 36`、`dashboardScheduleMinHeight 560`、`inlinePreviewHeight 400`（聊天内嵌预览）。
- 描边/阴影：`strokeThin 1`、`strokeFocus 1.5`、`shadowBlur 24`、`shadowOffsetY 4`。
- 行内元信息用 `iconXs 14`，行内操作与菜单用 `iconSm 18`，普通操作与返回用 `iconMd 20`，主导航与重点状态用 `iconLg 24`。空态与插画可用 `iconDisplay 32` 和 `iconXl 40`。
- 常用图标变体统一：`chevron_right_rounded`、`refresh_rounded`、`expand_more_rounded`、`expand_less_rounded`、`delete_outline_rounded`、`check_rounded`、`add_rounded`、`close_rounded`、`search_rounded`、`more_horiz`、`arrow_back`（由 `design_token_contract_test.dart` 守护）。

### 按钮和菜单

| 场景 | 可见尺寸和间距 | 交互规则 |
|---|---|---|
| 常规图标按钮与返回 | 20dp 图标，悬停/选中圆面直径 36dp | 普通 `IconButton` 与 `AppBackButton` 共用 36dp `CircleBorder` 视觉面与 48dp `padded` 命中区。自定义底色或描边的按钮（`filled` / `filledTonal` / `outlined` / 选中态）使用 `AppTheme.surfaceIconButtonStyle` |
| 常规实心、描边、文字按钮 | 36dp 可见面、8dp 圆角、12px 字号（实心 `w600`，描边/文字 `w500`）、18dp 图标，水平留白统一 16dp、垂直 8dp | `FilledButton` / `OutlinedButton` / `TextButton` 共用 `VisualDensity.standard` 与 `padded` 48dp 触控高度，同行居中对齐（跨桌面与移动端一致）。自定义颜色分别用 `AppTheme.outlinedActionStyle` / `AppTheme.textActionStyle` |
| 52dp 通栏主操作 / 双按钮确认 | 52dp（或 48dp）可见面、12dp 圆角、14px `labelLarge` 字号、20dp 图标 | 通栏主操作统一用 `AppTheme.primaryActionStyle`；`AppConfirmDialog` / `MissionActionPair` 同样使用 12dp 圆角与 `padded` 标准密度 |
| 芯片与紧凑搜索框 | 8dp 圆角（与 36dp 按钮同比例） | `chipTheme` 与 `AppSearchField(dense: true)` 共享 `AppMetrics.radiusSm`；`AppSearchField(dense: true)` 使用 `AppTheme.compactIconButtonStyle` 清空按钮，输入前后总高稳定为 36dp，文字/提示/图标/清空按钮垂直居中；常规 52dp 输入框共享 `AppMetrics.radiusMd` |
| 操作行与菜单 | 常规行最小高度 48dp，图文间距 8dp，菜单相邻项间隔 4dp，菜单四边视觉留白统一 8dp | 用 `AppInteractiveSurface`、`AppMenuButton`、`AppMenuItem`、`AppSelectionOption` 或 `showAppActions`。选中底色和勾标常驻，悬停与按下限制在各自圆角内；`menuTheme` 与 `popupMenuTheme` 垂直 6dp 叠加选项上下各 2dp 间距凑齐 8dp |
| 行内紧凑图标按钮 | 18dp 图标，28dp 独立圆面 | `AppHelpLabel`、`AppMenuButton(compact: true)`、会话分组新建与紧凑搜索清空统一复用 `AppTheme.compactIconButtonStyle`，避免占用父行点击区 |

主窗口与 Windows 助手小窗通过 `AppTheme.withMotion` 注入动效偏好。切换曲线或减少动效时保留按钮的形状、留白与状态颜色。相机快门、头像和装饰图形按各自用途定尺寸。

尺寸和页面调用约束见 [design_token_contract_test.dart](../../../missionbook-flutter/test/core/design_token_contract_test.dart)。实际命中、鼠标悬停、键盘和禁用态见 [icon_button_theme_test.dart](../../../missionbook-flutter/test/core/icon_button_theme_test.dart) 与 [app_menu_test.dart](../../../missionbook-flutter/test/presentation/widgets/app_menu_test.dart)。

### 布局 AppLayout

- 限宽：`maxPageWidth 792`（详情/阅读）、`dashboardMaxWidth double.infinity`（全屏/整窗工作区铺满 100% 可用宽度）、`assistantPaneMaxWidth 1180`、`formMaxWidth 1080`、`settingsMaxWidth 1160`、`settingsFormMaxWidth 760`、`widgetSettingsMaxWidth 960`、`detailPaneMaxWidth 640`、`assistantReadingMaxWidth 820`、`dashboardSplitWidth 840`。
- 断点：`mediumBreakpoint 600`、`expandedBreakpoint 840`、`extendedRailBreakpoint 1200`、`compactHeight 480`。`WindowClass` = `compact`（宽<600 或高<480）/ `medium`（600–839）/ `expanded`（≥840）；`windowClassOf(context)` 已接入 `windowClassForSize(width, height)`，`windowClassForWidth` 用于 `AppShell` 导航形态（横屏矮窗口 ≥600px 保留可滚动侧栏以让出纵向阅读空间）与纯宽测试；分栏（`canShowSplitPaneForSize(size)`）、常驻助手侧栏与自适应弹层（`windowClassOf` / `windowClassForSize`）在手机横屏（高<480）强制收起为单列或底部弹层。
- 分栏几何：`paneLeftMin 480` + `paneGap 24` + `paneRightMin 360` = `paneMinContentWidth 864`；`canSplitPane(contentWidth)` 按内容区实际宽判定，不按设备型号强制。`splitDoorWidth 24` / `splitDoorTrackWidth 8`；`railWidthCompact 89` / `railWidthExtended 177`；`formTwoColumnMinWidth 560`；`assistantSidebarBreakpoint 1000`；`workbenchSplitMinWidth 1000`（按 `textScale` 放大）。
- 边距：`horizontalPadding` = 24（宽<360 为 16）×`UiScaleScope.factor`；`pagePadding` / `scrollablePagePadding` 复用同一水平边距。
- 非线性字号缩放：`AppScaledTextScaler`（`ui_scale_scope.dart`）在保留 Android 14+ 非线性系统字体曲线的前提下叠加界面比例系数。

### 动效 AppMotion 与 AppMotionSpec

- 语义基础时长：`quick 180ms`（轻反馈/展开）、`standard 240ms`（状态过渡）、`navigation 280ms`、`exit 200ms`、`entrance 420ms`。
- 曲线与节奏规格 `AppMotionSpec`（`ThemeExtension<AppMotionSpec>`，4 套 `MotionCurveStyle` 预设）：
  - `standard`（柔和顺滑）：`durationScale 1.0`，`curve Cubic(0.22, 0.8, 0.24, 1)`，`exitCurve Curves.easeInCubic`。
  - `snappy`（轻快利落）：`durationScale 0.72`，更短时长、干脆即时。
  - `expressive`（弹性灵动）：`durationScale 1.08`，`spatialCurve Cubic(0.22, 1.12, 0.34, 1.0)` 空间微过冲（`curve` / `exitCurve` 严格限定在 `[0.0, 1.0]`，透明度必须 `.clamp(0.0, 1.0)`）。
  - `gentle`（舒缓沉稳）：`durationScale 1.30`，稍缓过渡、柔和沉浸。
- 12 种页面切换风格 `PageMotionStyle`：`platform`、`fade`、`slide`、`zoom`、`lift`、`push`、`fadeThrough`、`sharedAxisX`、`sharedAxisY`、`depth`、`sheetRise`、`bloom`。
- 上下文入口：`AppMotion.specOf(context)`、`curveOf(context)`、`spatialCurveOf(context)`、`exitCurveOf(context)`、`resolve(context, duration)`（减少动效归零，否则按 `durationScale` 缩放）、`overlayStyle(context)`。
- 共享动效包装：`AppAnimatedSwitcher`、`AppAnimatedSize`（默认 `curveOf(context)`）、`AppPageMotion`（正反向分别使用入场/退场曲线）。

### 字体 AppTypography

文字角色（`brandTitle`、`executionTimer`、`pageTitle`、`dialogTitle`、`sectionTitle`、`itemTitle`、`readingBody`、`metadata`、`calendarLabel`、`primaryAction`、`secondaryAction` 等）与 `textThemeFor(AppColors)` 的 Material 档位映射见[字体规范](字体规范.md)。

### 全局控件主题与通用组件

- 应用内短提示统一调用 [showAppNotice](../../../missionbook-flutter/lib/presentation/widgets/app_notice.dart)。每个窗口的根 Overlay 只保留一条提示，位于顶部安全区，跨双栏与弹层复用。新消息直接替换，重复消息重置计时。需要跨异步操作或关闭弹层后提示时，先取得 `AppNotice.maybeOf(context)`。系统通知仍由平台服务派发。

- `AppTheme` 统一配置：`inputDecorationTheme`（标准密度 `VisualDensity.standard`、状态化 `fillColor`、禁用/聚焦/错误描边、标签与图标状态色、轻透明度 `hintStyle` 与 `TextLeadingDistribution.even` 垂直居中）、`switchTheme`、`checkboxTheme`、`radioTheme`、`sliderTheme`、`tabBarTheme`、`datePickerTheme`、`timePickerTheme`、`progressIndicatorTheme`、`chipTheme`、`dialogTheme`、`bottomSheetTheme`、`menuTheme`、`popupMenuTheme`、`iconButtonTheme`（标准 36dp 圆面 + 单层 `_feedback` 反馈 + 48dp 命中区），并提供 `surfaceIconButtonStyle`（带底色/描边/选中态）与 `compactIconButtonStyle`（28dp 行内紧凑图标按钮）。
- 统一输入与选择组件（`app_inputs.dart`）：`AppLabeledField`、`AppTextField`、`AppSearchField`（支持 `dense` 36dp / 常规 52dp，直接继承 `inputDecorationTheme.hintStyle`）、`AppDropdownFormField`、`AppSelectorField`（52dp 与单行输入框等高，支持自定义内容与语义属性）、`AppSelectionTile`、`AppSelectionOption`、`AppSegmentedControl`（支持 `enabled`）。
- 统一弹层与选择器入口（`app_sheets.dart` / `app_date_picker.dart`）：`AppDialog`、`AppDialogHeader`、`AppDialogActions`、`showAppDialog`、`showAppBottomSheet`、`showAppTextInputDialog`、`showAdaptiveSheet`、`AppConfirmDialog`（支持 `destructive`、`confirmKey`）、`showAppDatePicker`、`AppCalendar`（按当月实际周数 4/5/6 行自适应高度）、`showAppTimePicker`。业务页面禁止直接调用裸 `AlertDialog` / `DialogRoute` / `showDialog` / `showModalBottomSheet` / `showDatePicker` / `showTimePicker` / `CalendarDatePicker` / `DropdownButtonFormField` / `ExpansionTile` / `Switch.adaptive`（由 `design_token_contract_test.dart` 与 `dialog_layout_contract_test.dart` 守护）。

### 跨端原生同步

- **Windows**：主窗口通过 `syncAssistantOverlayTheme`、`syncAssistantOverlayUiScale`、`syncAssistantOverlayMotion`（含 `preference` 与 `curveStyle`）同步给 Win32 标题栏（`DWMWA_USE_IMMERSIVE_DARK_MODE`）及 `WindowsAssistantOverlayApp`（在 `MaterialApp.builder` 注入主题、`UiScaleScope`、`AppScaledTextScaler`、减少动效与 `AppMotionSpec`）。
- **Android**：Flutter 保存偏好后用 `refreshAssistantOverlayAppearance` 通知悬浮窗刷新，原生侧不回写。 `AssistantNativeTheme.kt` 与桌面小组件 `TodayWidgetLayoutPlanner.kt` 的浅深色板均由 `design_token_contract_test.dart` 与 `AppColors` 逐项校验同源。快捷入口与面板操作使用 20dp 图标、12sp 标签。标题 14sp，角标和辅助标注 11sp。图文行、单图标和收起动作分别复用 `AssistantOverlayAction`、`panelIcon` 和 `minimizeButton`。

## 100% 宽度与多列自适应

页面内容必须铺满 100% 可用宽度，不用未撑满的受限宽度容器：

- 限宽统一走 `pageContentMaxWidth(context, preferred)`（[app_chrome.dart](../../../missionbook-flutter/lib/presentation/widgets/app_chrome.dart)）：`preferred` 为无穷大时直接铺满；全屏/整窗模式（`PageSurfaceScope.fullWidth == true`）统一扩展到 `dashboardMaxWidth`（`double.infinity`）；并排右栏或无宿主作用域的独立预览保留页面传入的 `preferred` 限宽。禁止 `Center + ConstrainedBox` 式未撑满的固定限宽。
- 多列统一用 `AdaptiveColumns`（[adaptive_columns.dart](../../../missionbook-flutter/lib/presentation/widgets/adaptive_columns.dart)）：默认 `minColumnWidth 320`、`maxColumns 3`、`spacing = AppMetrics.sectionGap`、`flow = rows`；列数 = `floor((maxWidth + spacing) / (minColumnWidth × textScale + spacing))` 再 `clamp(1, min(children, maxColumns))`，列宽 = `(maxWidth − spacing × (columns − 1)) / columns`。`rows` 用 `Wrap` 顶对齐、行高取最高卡；`masonry` 用自定义 RenderObject 最短列优先，避免短卡下方大块空白。缩放时保留同一子树，字段与展开状态不丢。
- 设置分区容器 `AppSettingsGrid`（[app_settings_widgets.dart](../../../missionbook-flutter/lib/presentation/widgets/app_settings_widgets.dart)）默认 `minColumnWidth 380`、`maxColumns 2`、`flow = masonry`；设置首页按 `minColumnWidth 420`、`maxColumns 2` 双列，窄屏回落单列。
- 分栏（双栏工作区）按内容区实际宽度 864 且高度 ≥480 判断，手机或横屏矮窗口全屏呈现；表单两列按自身面板 560 判断，与窗口分档解耦。

## 文件地图

| 文件 | 职责 |
|---|---|
| [colors.dart](../../../missionbook-flutter/lib/core/theme/colors.dart) | `AppColors` 语义色板与 `context.appColors` 入口 |
| [app_tokens.dart](../../../missionbook-flutter/lib/core/theme/app_tokens.dart) | `AppMetrics` 尺寸、`AppMotionSpec` / `AppMotion` 动效与曲线、`AppTypography` 文字角色 |
| [app_theme.dart](../../../missionbook-flutter/lib/core/theme/app_theme.dart) | `AppTheme.light/dark` 全局组件主题、标准 `IconButton` 反馈与 `surfaceIconButtonStyle`，注入 `[palette, AppMotionSpec.standard]` |
| [brand_colors.dart](../../../missionbook-flutter/lib/core/brand/brand_colors.dart) | `BrandColors.forestGreenArgb` 稳定品牌色值 |
| [app_layout.dart](../../../missionbook-flutter/lib/core/layout/app_layout.dart) | `AppLayout` 限宽、`WindowClass` 分档（含 `compactHeight`）、分栏与边距规则 |
| [ui_scale_scope.dart](../../../missionbook-flutter/lib/core/layout/ui_scale_scope.dart) | `UiScaleScope` 界面比例系数与 `AppScaledTextScaler` 非线性缩放包装 |
| [app_settings_scopes.dart](../../../missionbook-flutter/lib/presentation/theme/app_settings_scopes.dart) | `ThemeSettingsScope` / `UiScaleSettingsScope` 与 `ThemePreference → ThemeMode` |
| [app_motion_widgets.dart](../../../missionbook-flutter/lib/presentation/motion/app_motion_widgets.dart) | `MotionSettingsHost` / `MotionSettingsScope` / `AppPageMotion` / `AppAnimatedSwitcher` / `AppContentTransition` / `AppPageTransitionsBuilder` |
| [appearance_preferences_sheets.dart](../../../missionbook-flutter/lib/presentation/me/appearance_preferences_sheets.dart) | 外观、界面比例、动效强度、动画曲线（含实时曲线图预览）与 12 种页面切换设置弹层 |
| [app_inputs.dart](../../../missionbook-flutter/lib/presentation/widgets/app_inputs.dart) | `AppLabeledField` / `AppTextField` / `AppSearchField` / `AppDropdownFormField` / `AppSelectorField` / `AppSelectionTile` / `AppSegmentedControl` |
| [app_sheets.dart](../../../missionbook-flutter/lib/presentation/widgets/app_sheets.dart) / [app_date_picker.dart](../../../missionbook-flutter/lib/presentation/widgets/app_date_picker.dart) | 统一 `AppDialog` / `AppDialogHeader` / `AppDialogActions` / `showAppDialog` / `showAppBottomSheet` / `showAppTextInputDialog` / `showAdaptiveSheet` / `AppConfirmDialog` / `showAppDatePicker` / `AppCalendar` / `showAppTimePicker` |
| [app_top_bar.dart](../../../missionbook-flutter/lib/presentation/widgets/app_top_bar.dart) | `AppTopBar` 和 `AppBackButton` 统一顶栏、返回入口与操作图标 |
| [app_common_widgets.dart](../../../missionbook-flutter/lib/presentation/widgets/app_common_widgets.dart) | `AppInteractiveSurface` 交互行、`AppPillButton` 胶囊按钮、`AppStatusBadge` 状态标签、`AppEmptyState` 空态 |
| [app_menu.dart](../../../missionbook-flutter/lib/presentation/widgets/app_menu.dart) | `AppMenuButton`、`AppMenuItem`、`AppMenuLabel` 与跨平台操作入口 `showAppActions` |
| [adaptive_columns.dart](../../../missionbook-flutter/lib/presentation/widgets/adaptive_columns.dart) / [app_settings_widgets.dart](../../../missionbook-flutter/lib/presentation/widgets/app_settings_widgets.dart) | `AdaptiveColumns` / `AppSettingsGrid` 等响应式容器 |
| [app_chrome.dart](../../../missionbook-flutter/lib/presentation/widgets/app_chrome.dart) | `pageContentMaxWidth`、`PageContentFrame`、`PageFooterBar`、`PageSurfaceScope`、`AppAnimatedSize` |

## 数据流概览

```
主题偏好 → ThemeSettings → AppTheme.light/dark（extensions:[AppColors, AppMotionSpec]）→ context.appColors
界面比例 → UiScaleSettings → UiScaleScope(factor) + AppScaledTextScaler → AppLayout 边距/字号/AdaptiveColumns
动效偏好+曲线+系统 → MotionSettingsHost → MediaQuery.disableAnimations + AppMotionSpec 注入
                                       + Theme 按钮/展开动画 + PageTransitionsTheme → AppPageMotion
窗口宽 → AppLayout.windowClassForWidth（AppShell 导航栏；≥600 矮窗口保留可滚动侧栏）
窗口宽高 → WindowClass(compact/medium/expanded，高<480 强制 compact) → 弹层位置与常驻助手侧栏
内容区实际宽 → canSplitPane(≥864 && 高≥480) / AdaptiveColumns → 单栏或双栏
文字角色 → AppTypography → AppTheme.textThemeFor(AppColors)
主窗口偏好变更 → Windows（Win32 标题栏 + 悬浮球隔离引擎） / Android（AssistantNativeTheme.kt 同源文件）
```

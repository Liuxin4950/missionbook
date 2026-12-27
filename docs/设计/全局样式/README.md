# 全局样式架构

> 暖白表面、深灰内容、小面积森林绿；页面只按共享语义令牌选择颜色、字号、尺寸、动效与响应式布局，不写裸色值或裸字号。

## 目录

| 文档 | 内容 |
|---|---|
| [字体规范](字体规范.md) | 字体家族、字号层级、字重、行高与使用场景 |
| [设计令牌](#设计令牌) | `AppColors` / `AppMetrics` / `AppLayout` / `AppMotion` / `AppTypography` 真实字段 |
| [100% 宽度与多列自适应](#100-宽度与多列自适应) | `AdaptiveColumns`、响应式断点与 `pageContentMaxWidth` 铺满规则 |

## 模块职责

全局样式是颜色、尺寸、动效与响应式的唯一来源：

- **负责**：定义语义色板与 `ThemeExtension`、视觉尺寸 token、窗口分档与限宽规则、动效节奏与减少动效、文字角色。
- **不负责**：业务组件自身的缩略图尺寸、相机比例、执行圆环留白等局部常量由组件管理。
- 边界：`core/theme` 管颜色/文字/尺寸/动效基础 token；`core/layout` 管限宽、导航占宽、分栏几何；`presentation/motion` 管转场绘制与偏好装配；`presentation/widgets` 管 `AdaptiveColumns`/`AppSettingsGrid`/限宽解析。

页面通过 `context.appColors` 读取当前主题色板；通过 `theme.copyWith` 扩展，主题切换时依赖 `Theme` 自动重建。系统状态栏图标随明暗取反；相机取景与图片全屏查看保持固定黑/高对比白。

## 设计令牌

### 颜色 AppColors

`AppColors` 是 `ThemeExtension<AppColors>`，浅色/深色两套同语义角色（`AppColors.light` / `AppColors.dark`），页面禁止自造颜色。字段：

`background`、`card`、`surfaceMuted`、`onPrimary`、`primary`、`primarySoft`、`accent`、`accentSoft`、`onAccent`、`textPrimary`、`textSecondary`、`hairline`、`primaryPressed`、`outline`、`disabled`、`onDisabled`、`error`、`errorSoft`、`warning`、`warningSoft`、`scheduleMint/scheduleBlue/scheduleLilac/scheduleOlive`（含 `scheduleBlueAccent/scheduleLilacAccent/scheduleOliveAccent`）、`shadow`、`inverseSurface`、`onInverseSurface`、`mediaBackground`、`onMedia`、`launchFar`、`launchMid`、`launchNear`。

浅色关键值：`background #F7F8F5`、`card #FFFFFF`、`surfaceMuted #F0F2EE`、`primary #244D3D`（品牌森林绿，来自 `BrandColors.forestGreenArgb`）、`primarySoft #EEF2EC`、`accent #D9F28B`、`onAccent #282E2A`、`textPrimary #282E2A`、`textSecondary #626A64`、`hairline #E0E5DD`。深色：`background #121513`、`card #1B211D`、`primary #A8CFB8`、`textPrimary #E7EBE6`。柑橘 `accent` 仅用于小面积当前状态，`onAccent` 在两种主题都固定深色。

### 尺寸 AppMetrics

- 圆角：`radiusXxs 2` / `radiusXs 4` / `radiusSm 8` / `radiusMd 12` / `radiusLg 16` / `radiusXl 20` / `radiusXxl 24` / `radiusPill 999`。
- 间距（4 的倍数）：`spaceXs 4` / `spaceSm 8` / `spaceMd 12` / `spaceLg 16` / `spaceXl 20` / `spaceXxl 24` / `space3Xl 32`；`sectionGap = spaceLg`。
- 结构高度：`touchTargetMin 48`、`actionMinHeight 52`、`topBarHeight 64`、`searchFieldHeight 36`、`dashboardScheduleMinHeight 560`、`inlinePreviewHeight 400`（聊天内嵌预览）。
- 描边/阴影：`strokeThin 1`、`strokeFocus 1.5`、`shadowBlur 24`、`shadowOffsetY 4`。
- 图标：`iconXs 14` / `iconSm 18` / `iconMd 20` / `iconLg 24` / `iconXl 40` / `iconDisplay 32`。图标尺寸不代表触控区域，触控最小 48。

### 布局 AppLayout

- 限宽：`maxPageWidth 792`（详情/阅读）、`dashboardMaxWidth 1920`（宽屏工作区）、`assistantPaneMaxWidth 1180`、`formMaxWidth 1080`、`settingsMaxWidth 1160`、`settingsFormMaxWidth 760`、`detailPaneMaxWidth 640`、`assistantReadingMaxWidth 820`、`dashboardSplitWidth 840`。
- 断点：`mediumBreakpoint 600`、`expandedBreakpoint 840`、`extendedRailBreakpoint 1200`、`compactHeight 480`。`WindowClass` = `compact`（宽<600 或高<480）/ `medium`（600–839）/ `expanded`（≥840）；`windowClassForWidth` 与 `windowClassForSize` 分开保留。
- 分栏几何：`paneLeftMin 480` + `paneGap 24` + `paneRightMin 360` = `paneMinContentWidth 864`；`canSplitPane(contentWidth)` 按内容区实际宽判定，不按设备型号强制。`splitDoorWidth 24` / `splitDoorTrackWidth 8`；`railWidthCompact 89` / `railWidthExtended 177`；`formTwoColumnMinWidth 560`；`assistantSidebarBreakpoint 1000`；`workbenchSplitMinWidth 1000`（按 `textScale` 放大）。
- 边距：`horizontalPadding` = 24（宽<360 为 16）×`UiScaleScope.factor`；`pagePadding` / `scrollablePagePadding` 复用同一水平边距。

### 动效 AppMotion

- 语义时长：`quick 180ms`（轻反馈/展开）、`standard 240ms`（状态过渡）、`navigation 280ms`、`exit 200ms`、`entrance 420ms`。
- 曲线：`curve = Cubic(0.22, 0.8, 0.24, 1)`、`exitCurve = Curves.easeInCubic`。
- `overlayStyle(context)` 供弹层/菜单统一进出；`resolve(context, duration)` 在 `MediaQuery.disableAnimations=true` 时归零，调用方无需重复判断。

### 字体 AppTypography

文字角色（`brandTitle`、`executionTimer`、`pageTitle`、`dialogTitle`、`sectionTitle`、`itemTitle`、`readingBody`、`metadata`、`calendarLabel`、`primaryAction`、`secondaryAction` 等）与 `textThemeFor(AppColors)` 的 Material 档位映射见[字体规范](字体规范.md)。

## 100% 宽度与多列自适应

页面内容必须铺满 100% 可用宽度，不用未撑满的受限宽度容器：

- 限宽统一走 `pageContentMaxWidth(context, preferred, {useDashboardWidthWhenFullScreen = true})`（[app_chrome.dart](../../../missionbook-flutter/lib/presentation/widgets/app_chrome.dart)）：`preferred` 为无穷大时直接铺满；否则全屏子页/主导航页扩展到 `dashboardMaxWidth`（1920），设置页显式传 `useDashboardWidthWhenFullScreen=false` 保留 `settingsMaxWidth`（1160）。禁止 `Center + ConstrainedBox` 式未撑满的固定限宽。
- 多列统一用 `AdaptiveColumns`（[adaptive_columns.dart](../../../missionbook-flutter/lib/presentation/widgets/adaptive_columns.dart)）：默认 `minColumnWidth 320`、`maxColumns 3`、`spacing = AppMetrics.sectionGap`、`flow = rows`；列数 = `floor((maxWidth + spacing) / (minColumnWidth × textScale + spacing))` 再 `clamp(1, min(children, maxColumns))`，列宽 = `(maxWidth − spacing × (columns − 1)) / columns`。`rows` 用 `Wrap` 顶对齐、行高取最高卡；`masonry` 用自定义 RenderObject 最短列优先，避免短卡下方大块空白。缩放时保留同一子树，字段与展开状态不丢。
- 设置分区容器 `AppSettingsGrid`（[app_settings_widgets.dart](../../../missionbook-flutter/lib/presentation/widgets/app_settings_widgets.dart)）默认 `minColumnWidth 380`、`maxColumns 2`、`flow = masonry`；设置首页按 `minColumnWidth 520`、`maxColumns 2` 双列，窄屏回落单列。
- 分栏（双栏工作区）按内容区实际宽度 864 判断，手机或内容不足时页面全屏呈现；表单两列按自身面板 560 判断，与窗口分档解耦。

## 文件地图

| 文件 | 职责 |
|---|---|
| [colors.dart](../../../missionbook-flutter/lib/core/theme/colors.dart) | `AppColors` 语义色板与 `context.appColors` 入口 |
| [app_tokens.dart](../../../missionbook-flutter/lib/core/theme/app_tokens.dart) | `AppMetrics` 尺寸、`AppMotion` 动效、`AppTypography` 文字角色 |
| [app_theme.dart](../../../missionbook-flutter/lib/core/theme/app_theme.dart) | `AppTheme.light/dark` 组件主题、标准 `IconButton` 32dp 紧凑态反馈（自动跳过 `filled`/`filledTonal`/`outlined` 自身容器）与 `surfaceIconButtonStyle`，注入 `extensions: [palette]` |
| [brand_colors.dart](../../../missionbook-flutter/lib/core/brand/brand_colors.dart) | `BrandColors.forestGreenArgb` 稳定品牌色值 |
| [app_layout.dart](../../../missionbook-flutter/lib/core/layout/app_layout.dart) | `AppLayout` 限宽、`WindowClass` 分档、分栏与边距规则 |
| [ui_scale_scope.dart](../../../missionbook-flutter/lib/core/layout/ui_scale_scope.dart) | `UiScaleScope` 界面比例系数，仅向布局层提供数值 |
| [app_settings_scopes.dart](../../../missionbook-flutter/lib/presentation/theme/app_settings_scopes.dart) | `ThemeSettingsScope` / `UiScaleSettingsScope` 与 `ThemePreference → ThemeMode` |
| [app_motion_widgets.dart](../../../missionbook-flutter/lib/presentation/motion/app_motion_widgets.dart) | `MotionSettingsHost` / `MotionSettingsScope` / `AppPageMotion` / `AppContentTransition` / `AppPageTransitionsBuilder` |
| [adaptive_columns.dart](../../../missionbook-flutter/lib/presentation/widgets/adaptive_columns.dart) | `AdaptiveColumns` 与 `AdaptiveColumnsFlow`（rows / masonry） |
| [app_settings_widgets.dart](../../../missionbook-flutter/lib/presentation/widgets/app_settings_widgets.dart) | `AppSettingsGrid` 等响应式设置分区容器 |
| [app_menu.dart](../../../missionbook-flutter/lib/presentation/widgets/app_menu.dart) / [app_sheets.dart](../../../missionbook-flutter/lib/presentation/widgets/app_sheets.dart) | AppMenuLabel 统一图标、文字、勾选和危险操作配色。短菜单就近弹出，showAppActions 在桌面锚定按钮、手机使用底部面板。复杂表单按需启用 adaptToPlatform，保留关闭限制。 |
| [app_chrome.dart](../../../missionbook-flutter/lib/presentation/widgets/app_chrome.dart) | `pageContentMaxWidth` 限宽解析、`PageFooterBar`、`PageSurfaceScope` |

## 数据流概览

```
主题偏好 → ThemeSettings → AppTheme.light/dark（extensions:[AppColors]）→ context.appColors
界面比例 → UiScaleSettings → UiScaleScope(factor) → AppLayout 边距/AdaptiveColumns 列宽（阅读限宽不缩放）
动效偏好+系统 → MotionSettingsHost → MediaQuery.disableAnimations + Theme 按钮/展开动画
                                   + PageTransitionsTheme → AppPageTransitionsBuilder → AppPageMotion（减少动效归零）
窗口宽度/高度 → WindowClass(compact/medium/expanded) → 导航形态
内容区实际宽 → canSplitPane(≥864) / AdaptiveColumns → 单栏或双栏
文字角色 → AppTypography → AppTheme.textThemeFor(AppColors)
```

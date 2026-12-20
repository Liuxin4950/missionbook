# 产品站点架构

> 独立的静态产品介绍站点（`missionbook-website`），把 MissionBook 的定位、工作方法与获取边界呈现给访客，并提供最新稳定版 Android / Windows 安装包下载；不承载 Flutter 客户端运行时或业务数据。

## 目录

| 文档 | 内容 |
| --- | --- |
| [Web浏览器预览](../../运维/构建与运行/Web浏览器预览.md) | 官网 `npm run dev` / `preview` 与 Flutter Web 预览的本地端口、跨域注意点 |

## 模块职责

MissionBook 官网是一个 Vite + Vue 3 + TypeScript 单页项目，位于仓库根的 `missionbook-website/`。它负责静态内容展示和页内导航：说明“目标 → 任务 → 执行事实 → 材料 → 总结”的使用方法，展示本地优先、助手上下文、行动留痕等当前能力，提供最新稳定版 Android / Windows 安装包的真实下载入口，并保留 GitHub 源码、构建指南、反馈和客户端许可证链接。

技术栈与版本（固定于 `package.json`）：

| 项 | 版本 |
| --- | --- |
| 框架 | Vue `3.5.46` |
| 构建 | Vite `8.4.0`、`@vitejs/plugin-vue` `6.0.11` |
| 语言 | TypeScript `5.9.3`，`vue-tsc` `3.3.14` 类型检查 |
| 运行时 | Node.js `>=22.12.0` |

scripts：

| 命令 | 作用 |
| --- | --- |
| `npm run dev` | `vite --host 127.0.0.1`，默认 http://127.0.0.1:5173 |
| `npm run typecheck` | `vue-tsc --noEmit` |
| `npm run build` | 先 `typecheck` 再 `vite build`，输出 `dist/` |
| `npm run preview` | `vite preview --host 127.0.0.1`，预览构建产物 |

官网是独立静态站点，获取区提供 Android APK 与 Windows 安装程序下载，以及源码、构建指南、反馈和客户端许可证入口。下载地址、版本、构建号和 SHA-256 均来自同源 `/api/v1/releases/check` 返回的最新 stable 发布记录；发布新构建后无需重建官网。本地开发或预览没有同源后端时下载区显示不可用提示并保留源码入口。仓库首页与官网分享预览共用 1200 × 630 封面。发布时设置 `MISSIONBOOK_SITE_ORIGIN`，由 Vite 写入 canonical、`og:url` 和绝对封面地址。

## 部署

生产构建以 `MISSIONBOOK_SITE_ORIGIN=https://3.106.247.74` 执行 `npm run build`，将 `dist/` 内容部署到服务器的 `/var/www/missionbook/site`。Nginx 在根路径提供静态站点，同时保留 `/api/v1/`、`/actuator/health` 与 `/releases/` 入口；步骤与缓存策略见 [后端部署](../../运维/构建与运行/后端部署.md)。

## 文件地图

| 文件 | 职责 |
| --- | --- |
| [missionbook-website/index.html](../../../missionbook-website/index.html) | 页面元信息、主题色、图标、首屏图预加载与 `#app` 挂载点 |
| [missionbook-website/src/main.ts](../../../missionbook-website/src/main.ts) | `createApp(App).mount('#app')`，加载全局样式 |
| [missionbook-website/src/App.vue](../../../missionbook-website/src/App.vue) | 单文件组件：页头导航、hero、journey 步骤、feature 卡片、quote、get 区（加载并展示最新 stable 安装包与 SHA-256）、页尾；菜单开合与 `IntersectionObserver` 滚动显现 |
| [missionbook-website/src/releases.ts](../../../missionbook-website/src/releases.ts) | 同源请求 `/api/v1/releases/check`，校验并解析 Android arm64 / Windows x64 的 stable 发布记录 |
| [missionbook-website/src/style.css](../../../missionbook-website/src/style.css) | 和纸/墨绿视觉令牌、布局、响应式、焦点样式与减少动效 |
| [missionbook-website/public/images/](../../../missionbook-website/public/images/) | 站点标识、WebP 正文插画和 `missionbook-cover.jpg` 分享封面 |
| [missionbook-website/vite.config.ts](../../../missionbook-website/vite.config.ts) | Vue 插件与分享元信息配置 |
| [missionbook-website/tsconfig.json](../../../missionbook-website/tsconfig.json) | TypeScript 编译配置 |
| [missionbook-website/package.json](../../../missionbook-website/package.json) | 依赖版本固定与 scripts |
| [missionbook-website/README.md](../../../missionbook-website/README.md) | 官网自身运行与设计边界说明 |

## 数据流概览

```text
浏览器请求 missionbook-website/index.html
  → Vite 开发服务器（dev）或静态部署文件（build 产物 dist/，Nginx 根路径）
  → src/main.ts: createApp(App).mount('#app')
  → App.vue 用本地 steps / features 数据渲染章节，IntersectionObserver 渐进显示
  → releases.ts 同源 GET /api/v1/releases/check?platform=android|windows&arch=arm64|x64&channel=stable&buildNumber=1
  → 校验发布记录并渲染安装包下载链接、版本构建号与 SHA-256；失败时回退到源码入口
  → public/images/*.webp 提供静态插画
  → 页内锚点滚动 / /releases/ 安装包下载 / 跳转 GitHub 源码外链

与 Flutter 客户端：无运行时调用、无共享数据库、无自动同步；后端仅通过公开发布清单接口提供安装包元信息。
```

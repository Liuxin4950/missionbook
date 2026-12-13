# 产品站点架构

> 独立的静态产品介绍站点（`missionbook-website`），把 MissionBook 的定位、工作方法与获取边界呈现给访客；不承载 Flutter 客户端运行时或业务数据。

## 目录

| 文档 | 内容 |
| --- | --- |
| [Web浏览器预览](../../运维/构建与运行/Web浏览器预览.md) | 官网 `npm run dev` / `preview` 与 Flutter Web 预览的本地端口、跨域注意点 |

## 模块职责

MissionBook 官网是一个 Vite + Vue 3 + TypeScript 单页项目，位于仓库根的 `missionbook-website/`。它只负责静态内容展示和页内导航：说明“目标 → 任务 → 执行事实 → 材料 → 总结”的使用方法，展示本地优先、助手上下文、行动留痕等当前能力，并把访客引导到 GitHub 源码。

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

边界：官网是纯静态站点，**无运行时后端依赖**——不调用 Flutter 客户端、不读写 Drift 数据库、不复用 Flutter Web 入口、不伪造安装包下载或云同步；无公开安装包时“获取”区只给源码链接。`vite.config.ts` 仅注册 Vue 插件，未自定义端口或代理。

## 文件地图

| 文件 | 职责 |
| --- | --- |
| [missionbook-website/index.html](../../../missionbook-website/index.html) | 页面元信息、主题色、图标、首屏图预加载与 `#app` 挂载点 |
| [missionbook-website/src/main.ts](../../../missionbook-website/src/main.ts) | `createApp(App).mount('#app')`，加载全局样式 |
| [missionbook-website/src/App.vue](../../../missionbook-website/src/App.vue) | 单文件组件：页头导航、hero、journey 步骤、feature 卡片、quote、get 区、页尾；菜单开合与 `IntersectionObserver` 滚动显现 |
| [missionbook-website/src/style.css](../../../missionbook-website/src/style.css) | 和纸/墨绿视觉令牌、布局、响应式、焦点样式与减少动效 |
| [missionbook-website/public/images/](../../../missionbook-website/public/images/) | `mark.svg` 与 `hero-path` / `journey-garden` / `memory-notebook` 等 WebP 插画 |
| [missionbook-website/vite.config.ts](../../../missionbook-website/vite.config.ts) | Vite + `@vitejs/plugin-vue` 配置 |
| [missionbook-website/tsconfig.json](../../../missionbook-website/tsconfig.json) | TypeScript 编译配置 |
| [missionbook-website/package.json](../../../missionbook-website/package.json) | 依赖版本固定与 scripts |
| [missionbook-website/README.md](../../../missionbook-website/README.md) | 官网自身运行与设计边界说明 |

## 数据流概览

```text
浏览器请求 missionbook-website/index.html
  → Vite 开发服务器（dev）或静态部署文件（build 产物 dist/）
  → src/main.ts: createApp(App).mount('#app')
  → App.vue 用本地 steps / features 数据渲染章节，IntersectionObserver 渐进显示
  → public/images/*.webp 提供静态插画
  → 页内锚点滚动 / 跳转 GitHub 源码外链

与 Flutter 客户端 / 后端：无运行时调用、无共享数据库、无自动同步。
```
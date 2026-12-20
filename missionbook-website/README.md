# MissionBook 官网

静态产品站点，使用 Vite、Vue 3 和 TypeScript。沿用和纸与墨绿的视觉设计，提供最新稳定版 Android / Windows 安装包下载，并链接到 GitHub 源码、构建指南、反馈和客户端许可证。

## 安装包下载区

下载区在同源下请求 `GET /api/v1/releases/check`，解析 Android arm64 与 Windows x64 最新 stable 发布记录，展示版本、构建号、下载地址与 SHA-256。生产环境中官网与后端由同一 Nginx 提供，因此无需跨域配置；本地 `npm run dev` / `npm run preview` 没有同源后端，下载区显示不可用提示并保留源码入口。

## 环境

- Node.js 22.12 或更新版本（Vite 8 要求）
- npm
- Vite 8.4.0、Vue 3.5.46、@vitejs/plugin-vue 6.0.11、vue-tsc 3.3.14
- TypeScript 固定为 5.9.3：当前 vue-tsc 在 TypeScript 7.0.2 下会访问未导出的 TypeScript 内部入口，等语言工具链兼容后再升级

## 开发与构建


```powershell
npm ci
npm run dev
```

本机开发服务器默认运行在 http://127.0.0.1:5173。生产构建前会运行 Vue/TypeScript 类型检查：

```powershell
npm run typecheck
npm run build
npm run preview
```

构建结果写入 `dist/`，适合部署到站点根路径。线上站点位于 `https://3.106.247.74/`，构建时设置 `MISSIONBOOK_SITE_ORIGIN`，产物部署到服务器 `/var/www/missionbook/site`，步骤见 [后端部署](../docs/运维/构建与运行/后端部署.md)。

## 分享封面

[MissionBook 封面](public/images/missionbook-cover.jpg)为 1200 × 630 JPEG，仓库 README 和官网分享预览共用这一份图片。网页图标继续使用 [mark.svg](public/images/mark.svg)。

正式构建时设置 `MISSIONBOOK_SITE_ORIGIN` 为实际站点的 HTTPS 源地址。Vite 使用它生成 canonical、`og:url` 和绝对的 `og:image`。本地预览可省略该变量，封面仍可通过本地路径访问。

```powershell
$env:MISSIONBOOK_SITE_ORIGIN = 'https://missionbook.example'
npm run build
```

官网正文插画和封面均由站点提供，正文图提供中文替代文本。滚动显现遵守系统的减少动态效果偏好。

# Web 浏览器预览

> Flutter Web 与官网的本地预览方式、端口与跨域注意点，以真实配置为准。

## Flutter Web

在 `missionbook-flutter/` 目录执行：

```bash
flutter pub get
flutter run -d chrome
flutter build web
```

- `-d chrome` 直接启动 Chrome 调试；也可用 `flutter run -d web-server --web-hostname 127.0.0.1 --web-port 8085`，手动在浏览器打开 http://127.0.0.1:8085。
- 需要浏览器文件存储与 Worker 时加 `--cross-origin-isolation` 提供隔离响应头；`--no-web-resources-cdn` 从本地加载 Flutter 渲染资源，减少对外部 CDN 的依赖。
- 构建产物：`build/web/`（可用 `flutter build web --no-web-resources-cdn`）。
- 数据：浏览器中使用 `web/drift_worker.js` 与 `web/sqlite3.wasm`，落盘到 OPFS/IndexedDB，**按来源隔离**（协议 + 主机 + 端口）。`localhost:8085` 与 `127.0.0.1:8085` 是不同来源，换端口或浏览器可能看到另一份数据；无后端数据库、不读原生 SQLite、不跨端同步。清理站点存储、隐私模式会影响数据，预览数据不应作为唯一副本。
- 部署到其他服务器时，需正确提供 `application/wasm` MIME 与跨源隔离响应头，并把 `drift_worker.js`、`sqlite3.wasm` 放在相同路径下。

## 官网

在 `missionbook-website/` 目录执行：

```bash
npm ci
npm run dev
npm run preview
```

- `npm run dev`（`vite --host 127.0.0.1`）默认 http://127.0.0.1:5173。
- `npm run preview`（`vite preview --host 127.0.0.1`）默认 http://127.0.0.1:4173，用于检查 `npm run build` 的产物。
- 官网是静态站点。生产环境中站点与后端同源部署，下载区通过同源 `GET /api/v1/releases/check` 解析最新 stable 安装包地址与 SHA-256，不存在跨域请求问题；本地 `dev` / `preview` 没有同源后端，下载区会显示不可用提示并保留源码入口。它与 Flutter Web 属不同来源，数据互不共享。

## 端口与跨域注意点

- `vite.config.ts` 未自定义 `server` / `preview` 端口，使用默认 `5173`（dev）与 `4173`（preview）；`--host 127.0.0.1` 仅绑定本机。
- Flutter Web 若要浏览器持久化与 Worker，必须带跨源隔离（`--cross-origin-isolation` 或部署侧配置 COOP/COEP 响应头），否则可能无法使用所需存储能力。
- Flutter Web 与官网相互独立，预览时不要混用端口或来源，以免误判数据读写。
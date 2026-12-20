# 构建与运行

> MissionBook 后端 Maven、Flutter 四端（Android / Windows / Linux / Web）与官网的构建、验证命令总览与排错入口。

## 目录

| 文档 | 内容 |
| --- | --- |
| [后端部署.md](后端部署.md) | Lightsail 上的后端服务、官网站点、HTTPS、数据库与安装包发布 |
| [Android打包.md](Android打包.md) | Flutter Android 真实构建方式、签名配置现状、产物与注意点 |
| [LinuxDeb打包.md](LinuxDeb打包.md) | Linux ARM64/AMD64 DEB 一键打包、安装、校验及 Android APK 本地交付流程 |
| [Windows运行排错.md](Windows运行排错.md) | Windows 桌面构建前提（Visual Studio C++ 工具链）、命令与常见错误排查 |
| [Linux桌面.md](Linux桌面.md) | Linux 桌面构建依赖、构建运行命令、本机 Mali/Zink GPU（run-gpu）启动与平台能力边界 |
| [Web浏览器预览.md](Web浏览器预览.md) | Flutter Web 与官网本地预览方式、端口与跨域注意点 |
| [性能审查.md](性能审查.md) | 主机性能套件与设备帧时间采样的运行方式、就绪条件与产物 |

## 构建矩阵

后端为 Maven 聚合工程（父工程 `pom.xml` 统一 Spring Boot `4.2.0`、Java `25`，含 9 个子模块）；Flutter 工程位于 `missionbook-flutter/`；官网位于 `missionbook-website/`。

| 端 | 构建 / 运行命令 | 产物 |
| --- | --- | --- |
| 后端（全量） | `mvn clean verify` | `missionbook-app/target/missionbook-app-0.0.1-SNAPSHOT.jar` |
| 后端（测试） | `mvn test`（仅 `missionbook-app` 含测试） | Surefire 报告 |
| 后端（单模块单测） | `mvn test -pl missionbook-app -Dtest=ClassName -Dsurefire.useFile=false` | 控制台测试输出 |
| Flutter Android | `flutter build apk --release --target-platform android-arm64` | `build/app/outputs/flutter-apk/app-release.apk` |
| Flutter Windows | `flutter build windows --release` | `build/windows/x64/runner/Release/mission_book.exe` |
| Flutter Linux | `flutter build linux --release` | `build/linux/<arch>/release/bundle/mission_book` |
| Flutter Linux DEB | `tool/package_linux_deb.sh`（在 Flutter 工程根执行） | `build/packages/missionbook_<版本>_<架构>.deb` |
| Flutter Web | `flutter build web` | `build/web/` |
| 官网 | `npm ci && npm run build` | `missionbook-website/dist/` |

命令均在各自工程根目录执行（后端在仓库根，Flutter 在 `missionbook-flutter/`，官网在 `missionbook-website/`）。

## 验证与排错

- **后端**：`mvn clean verify` 编译并测试后，`java -jar missionbook-app/target/missionbook-app-0.0.1-SNAPSHOT.jar` 启动，默认 `8080` 端口，`GET /actuator/health` 做健康检查。
- **Flutter 通用**：`flutter pub get` 恢复依赖与插件元数据后，`flutter analyze` 静态检查、`flutter test` 运行测试。
- **平台特有问题**：Android 签名与产物见 [Android打包.md](Android打包.md)；Windows 工具链与运行报错见 [Windows运行排错.md](Windows运行排错.md)；Linux 依赖、GPU 启动与能力边界见 [Linux桌面.md](Linux桌面.md)；浏览器预览、端口与跨域见 [Web浏览器预览.md](Web浏览器预览.md)。

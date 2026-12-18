# Android 打包

> Flutter Android 的真实构建方式、签名配置现状、产物路径与常见注意点。

## 工程与工具链

- 工程目录：`missionbook-flutter/`，版本 `0.2.34+2036`（`pubspec.yaml`）。
- Flutter `>=3.44.0`、Dart `>=3.12.0`（`pubspec.lock` 的 `sdks`）。
- Android Gradle Plugin `9.1.1`、Kotlin `2.3.21`（`android/settings.gradle.kts`）；Java `17`（`compileOptions` / `jvmTarget`）。
- `compileSdk`、`minSdk` 跟随 Flutter（`flutter.compileSdkVersion` / `flutter.minSdkVersion`）；`targetSdk = 28`，`applicationId` 与 `namespace` 均为 `chat.liuxin.mission_book`（`android/app/build.gradle.kts`）。

`targetSdk = 28` 是刻意配置：Android 10+ 会限制高 targetSdk 应用执行私有目录中的 Linux guest 文件，而 PRoot 需要在应用私有目录运行解压后的 Node 与工具链。对应 `lint { checkReleaseBuilds = false; abortOnError = false }`，避免过期 target 告警在 release 构建时致命。

## 构建命令

在 `missionbook-flutter/` 目录执行。首次构建或依赖变化后先恢复依赖（会重建插件元数据）：

```bash
flutter pub get
flutter analyze
```

构建 ARM64 release 包：

```bash
flutter build apk --release --target-platform android-arm64
```

- 产物：`build/app/outputs/flutter-apk/app-release.apk`。
- `android/build.gradle.kts` 将 Gradle 构建目录重定向到工程根的 `build/`，因此产物位于 `missionbook-flutter/build/app/outputs/flutter-apk/`。
- debug 包：`flutter build apk --debug` → `build/app/outputs/flutter-apk/app-debug.apk`；连接设备可用 `flutter run -d <deviceId>` 直接调试。
- 安装到设备：`adb install -r build/app/outputs/flutter-apk/app-release.apk`。

不得只看“进程退出”判断成功，应同时确认命令成功、日志出现 `Built ...app-release.apk` 且产物存在。

## 签名配置现状

`android/app/build.gradle.kts` 的 `buildTypes.release` 显式使用 debug 证书：

```kotlin
release {
    signingConfig = signingConfigs.getByName("debug")
}
```

工程内**没有** `key.properties`，也没有自定义正式 `signingConfigs` 块。因此 release APK 实际使用 debug 签名，只能作为本地预览包，**不代表正式发布签名已配置**。需要正式发布时，新增 `signingConfigs { create("release") { ... storeFile / storePassword / keyAlias / keyPassword } }` 并把 `release.signingConfig` 指向它；同时 `manifestPlaceholders["xiaomiBuildTypeDebug"]` 应改为 `false`（当前默认 `true`）。

## 内置 rootfs 归档

`tool/development_runtime/build_rootfs_r16.sh` 在上游镜像生成后重打包：`tar -xzf` 解到临时目录，再 `tar -czf <final> -C <tmp> .`，使归档首条目为 `./`（toybox `tar --restrict` 以首个条目作为解压锚点，缺 `./` 时只能普通模式解压）；随后 `cp` 与 manifest 生成均基于最终归档。

- 运行时安装前跑 `/system/bin/toybox tar -tvzf <archive>` 预检（90 秒超时，312 MiB 归档解压后约 955 MiB，平板列表耗时可达数十秒），由 `DevelopmentArchivePolicy` 拒绝条目绝对路径与 `..` 逃逸、校验符号/硬链接目标；guest root 内绝对符号链接仅在其目标确实是归档内条目时接受，越界目标拒绝；不通过抛 `运行环境归档不兼容：<reason>`。首条目是否为 `./` 不再作为拒绝条件，由 `isRootAnchored` 单独判断。
- 解压按首条目分支：`./` 锚定的归档带 `--restrict` 解压；线上 `development-runtime` tag 的 rootfs 首条目为 `bin`（未重打包），此时候选条目已通过预检，改用普通模式解压，否则 `--restrict` 会把 `bin` 当作锚点并拒绝其它顶层目录。
- `rg` 通过构建钩子直接复制到 `/usr/local/bin/rg`，不再生成绝对或上跳符号链接；首条目检查先完整写出 `tar -tzf` 列表再读取，避免 `pipefail` 下 `head` 触发 SIGPIPE 141。
- 解压命令等待上限 10 分钟，超时 `destroyForcibly` 并清理 staging；非安装状态恢复只在未安装且无活动解压时进行，空间估算计入旧 rootfs 实际占用与新解压峰值，失败保留 `.part` 与旧 rootfs。

## 常见注意点

- **插件注册缺失**：报 `FlutterLocalNotificationsPlugin` 等插件类找不到，通常是缺少 `.flutter-plugins-dependencies`。执行 `flutter pub get` 恢复插件元数据即可，不要手改 `GeneratedPluginRegistrant.java` 或删插件注册。
- **开发依赖注册**：`integration_test` 是 dev 依赖，AGP 9 的 release 不把 dev 插件加入类路径，故 `build.gradle.kts` 显式 `implementation(project(":integration_test"))`；release 构建应串行执行、让本次构建自行生成注册文件，避免与其他 Flutter 命令并发重建。
- **可选离线资源**：设置环境变量 `MISSIONBOOK_OFFLINE_ASSETS` 时，其目录必须含 `speech/sensevoice/model.int8.onnx`，否则构建直接失败；该目录会作为 assets 加入并 `noCompress += "onnx"`。
- **打包行为**：`packaging.jniLibs.useLegacyPackaging = true`（PRoot 从 `nativeLibraryDir` 执行、加载器在旁解析），`androidResources.noCompress += "bin"`（内置 rootfs 归档已 gzip，避免 aapt 二次压缩）。
- **签名一致性**：debug 证书与构建主机绑定，跨主机打包仍需沿用原密钥库才能保留数据覆盖安装。遇到 `INSTALL_FAILED_UPDATE_INCOMPATIBLE` 应先获取原签名私钥；不得通过卸载旧包绕过，以免丢失应用数据。
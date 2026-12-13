# 本地开发运行环境清单工具

Android 原生 `DevelopmentRuntime` 只接受与 `parseManifest`/`ManifestSignature` 兼容的清单。这三个
PowerShell 脚本负责生成密钥、按归档计算清单，并给清单写入发布者签名。

## 前置条件

- `openssl` 在 `PATH` 中（OpenSSL 1.1+/3.x；Git for Windows 也自带 `openssl.exe`）。
- 缺少 `openssl` 时脚本以退出码 2 结束并打印明确错误，不会静默跳过签名。
- 推荐同一条命令里同时提供 `arm64-v8a` 与 `x86_64` 两套清单和归档。

## 第一步：生成密钥（只需一次）

```powershell
powershell -ExecutionPolicy Bypass -File new_keypair.ps1 -OutDir ..\keys
```

产物：

- `manifest-private.pem`：ECDSA P-256 私钥，**不要提交到仓库**，也不要放进 APK。
- `manifest-public.pem`：X.509 SubjectPublicKeyInfo 公钥，复制为
  `android/app/src/main/assets/development_runtime/manifest-public.pem`。
- 输出的 `keyId` 是公钥 SPKI DER 的 SHA-256 前 16 位小写十六进制；运行时用同一规则核对清单里的
  `keyId`。

## 构造 rootfs 压缩包（Linux / WSL2）

项目随附了可复现的 `r16` 构建脚本：

```bash
chmod +x build_rootfs_r16.sh
./build_rootfs_r16.sh ./out arm64   # 或 x64
```

脚本会在 `arm64`/`x64`（可选）Ubuntu 24.04.5 rootfs 中安装 Node.js 24.x、`@deepseek-ai/dsh@0.3.0-rc.1` 以及 `git`、`python3`（含 `pip`/`venv` + `python` 软链）、`curl`、`ca-certificates`、`ripgrep`、`openssh-client`、`build-essential`、`pnpm`、`MissionBook` 桥接脚本与 `git`/`node`/`python`/`pnpm` 工具链清单。

## 第二步：生成清单

```powershell
powershell -ExecutionPolicy Bypass -File build_manifest.ps1 `
  -Archive ..\release\rootfs-arm64-v8a.tar.gz `
  -Version r16-dsh0.3.0-rc.1-node24.22.3 `
  -Abi arm64-v8a `
  -OutFile ..\release\manifest-arm64-v8a.json `
  -DshVersion 0.3.0-rc.1 -NodeVersion 24.22.3 -UbuntuVersion 24.04.5 `
  -GitVersion 2.43.0 -PythonVersion 3.12.3 -PnpmVersion 10.0.0
```

- `-ArgvTemplate` 省略时读取脚本目录的 `launch-argv.json`（PRoot 启动参数模板）；也可传文件路径或
  一段 JSON 数组字符串。
- 脚本计算 `rootfsBytes` 与 `rootfsSha256`，写出 `schema=1`、`abi`、`runtimeVersion`、`rootfs`、
  `launch.argv/env/tokenLine` 等字段。`rootfs` 文件名必须匹配 `rootfs-[a-z0-9_-]+\.tar\.gz`，
  否则 `parseManifest` 会拒绝；脚本会提前报错。
- 归档放入 `assets/development_runtime/` 时改名为 `<archive>.bin`（例如
  `rootfs-arm64-v8a.tar.gz.bin`），因为 aapt2 会解压 `.gz` 并去掉扩展名。

## 第三步：签名清单

```powershell
powershell -ExecutionPolicy Bypass -File sign_manifest.ps1 `
  -Manifest ..\release\manifest-arm64-v8a.json `
  -PrivateKey ..\keys\manifest-private.pem
```

签名 payload 固定为以下 UTF-8 文本（无 BOM、LF 换行），运行时按相同规则重建：

```
dsh-runtime-v1
<abi>
<runtimeVersion>
<rootfsSha256>
<rootfsBytes>
```

脚本使用 `openssl dgst -sha256 -sign`（ECDSA P-256），把 base64 DER 写入 `signature`，把公钥指纹
写入 `keyId`。`-KeyId` 如显式提供，必须与公钥指纹一致，否则脚本报错。

## 放入安装包

每个 ABI 都要放齐：

```
android/app/src/main/assets/development_runtime/
  manifest-<abi>.json
  rootfs-<abi>.tar.gz.bin
  manifest-public.pem
```

## 运行时行为

- **未配置公钥**（`manifest-public.pem` 不存在）：不校验签名，`status` 返回
  `signature=unverified` 并在 logcat 记录可读告警；安装与升级保持现状可用。
- **配置了公钥**：安装与更新检查强制校验；`signature` 缺失、`keyId` 与公钥指纹不符、签名与
  payload 不匹配、或签名不是合法 base64 时失败，错误消息包含期望/实际 `keyId` 与清单/载荷的
  sha256 前缀。
- **已安装用户**：`status` 与 `start` 不重新验签，升级时才校验新清单。
- **内置 / 远端优先级**：内置清单与归档齐全时完全离线安装；内置缺失且发布地址为空或仍是未发布的
  `development-runtime` tag 时，安装/更新检查返回中文错误（指出缺少
  `assets/development_runtime/manifest-<abi>.json`、需由本目录脚本放入），不发起网络请求；配置了
  可用地址（或该 tag 已发布后从 `unpublishedReleaseTags` 移除）才走远端下载。
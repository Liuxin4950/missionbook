# MissionBook

![MissionBook 封面，摊开的笔记本和穿过里程碑的路径](missionbook-website/public/images/missionbook-cover.jpg)

**本地优先的目标、任务与执行记录应用。** 把长期目标拆成节点和任务，安排到日程里，记录实际执行和过程中积累的材料。需要时，可以让「书祺」协助规划、总结和复盘。

[快速开始](#快速开始) · [项目架构](docs/README.md) · [反馈问题](https://github.com/Liuxin4950/missionbook/issues) · [客户端 MIT 许可证](missionbook-flutter/LICENSE)

## 能做什么

- **目标与排期**：用目标、节点和任务梳理计划，在日历与今日页面查看接下来的行动。
- **执行与复盘**：用执行时间线回看开始、暂停与结束，把文字、代码、图片和文件关联到记录或任务。
- **可配置的 AI 助手**：自行配置模型、助手角色和操作权限，使用规划提案、任务总结和长期记忆。
- **主动监督与快捷入口**：Android 可在任务执行时按应用使用情况提醒，支持免提醒名单和单独授权的智能监督。支持的悬浮入口可快捷提问和截图。
- **本地数据管理**：主要数据保存在当前设备或浏览器，支持按范围导出 ZIP 备份和恢复。启用远程模型时，相关请求会发送给所配置的服务。

## 快速开始

客户端支持 Android、Windows、Linux 和 Web，系统提醒、悬浮窗和语音等能力随平台而异。可以先从仓库根目录运行 Web 客户端：

```sh
cd missionbook-flutter
flutter pub get
flutter run -d chrome
```

本机原生运行时可用 `flutter devices` 查看可用目标。各平台依赖、构建命令和打包产物见[构建与运行](docs/运维/构建与运行/README.md)。

## 仓库结构

| 模块 | 职责 |
| --- | --- |
| [Flutter 客户端](missionbook-flutter/) | Android、Windows、Linux 和 Web 应用，本地保存目标、任务和记录 |
| [Spring Boot 服务](docs/后端/服务端架构/README.md) | 可选的版本检查和手动任务同步，按后端配置启用 |
| [Vue 官网](missionbook-website/) | 独立的静态产品介绍页 |

本地使用无需启动后端。配置远端服务后，可使用版本检查或按需手动同步任务与计划。完整备份、执行历史、助手会话与本地凭据由客户端各自管理。相关行为见[远端服务](docs/前端/远端服务/README.md)。

## 许可证与反馈

Flutter 客户端采用 [MIT License](missionbook-flutter/LICENSE)，第三方组件以各自的许可证为准。应用「关于 MissionBook」也提供了项目介绍、隐私政策和依赖许可证入口。

欢迎通过 [GitHub Issues](https://github.com/Liuxin4950/missionbook/issues) 提交问题和功能建议。报告问题时请附上应用版本、运行平台和复现步骤。

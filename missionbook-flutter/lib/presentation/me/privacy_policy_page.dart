import 'package:flutter/material.dart';

import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_top_bar.dart';

/// 以应用当前实际能力为准的隐私政策页面。
class PrivacyPolicyPage extends StatelessWidget {
  const PrivacyPolicyPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const AppTopBar(
      title: '隐私政策',
      maxContentWidth: AppLayout.settingsMaxWidth,
      useDashboardWidthWhenFullScreen: false,
    ),
    body: SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppLayout.settingsMaxWidth,
          ),
          child: ListView(
            padding: AppLayout.pagePadding(context),
            children: [
              Text(
                '最后更新：2026 年 12 月 18 日',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.appColors.textSecondary,
                ),
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              Text(
                'MissionBook 是一款本地优先的任务、记录与助手应用。本政策说明应用怎样保存和处理信息。核心业务数据保存在当前设备或浏览器，远程模型和手动任务同步按相应功能启用。',
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              const SizedBox(height: AppMetrics.spaceXl),
              _PolicySection(
                title: '1. 我们处理哪些信息',
                paragraphs: const [
                  '你在应用中创建的目标、任务、排期、执行事件、报告、文字和图片材料、独立记录、长期记忆、助手会话、个人资料和界面偏好，会按功能保存在当前设备或当前浏览器的本地存储中。',
                  '应用也会读取完成对应功能所必需的系统状态，例如通知、准时提醒、摄像头、麦克风、屏幕捕获和应用使用情况权限。应用不会因为安装或打开就自动读取这些内容。',
                ],
              ),
              _PolicySection(
                title: '2. 本地保存与云端边界',
                paragraphs: const [
                  '日常使用无需注册。清除应用数据、卸载应用、清理浏览器站点存储或设备故障，可能导致本地内容丢失。请使用应用内的数据备份功能保存重要内容。',
                  '配置可选远端服务的版本可检查更新或手动同步任务。检查更新时会发送平台、架构、发布渠道和构建号。手动同步需要输入凭据，会向配置的服务发送符合条件的独立自选任务计划，包含标题、排期、步骤和备注等计划信息。执行历史、附件、目标与助手会话不属于任务同步范围。原始同步凭据不落盘。',
                  '备份文件由你主动选择保存位置和导出范围。备份 ZIP 未加密，请勿公开分享或上传到不受控的位置。API Key 等凭据不随备份导出或恢复，恢复后需重新填写；已导出的旧备份无法追溯加密或清除。备份文件包含哪些内容，以导出时的选择和页面提示为准。记忆的彻底清除只清除本地记忆表、版本、派生数据与含正文的记忆操作回执，不改写原始会话日志、对话简报、模型服务商日志或已生成的回复。',
                ],
              ),
              _PolicySection(
                title: '3. AI 模型和远程服务',
                paragraphs: const [
                  '配置模型后，聊天、总结或已启用的助手功能会按功能向所选模型服务发送完成请求所需的数据。发送范围由请求和助手设置决定。模型服务提供方对请求内容的保存、处理和跨境传输适用其自身的隐私政策。',
                  '如果你配置了远程语音转写服务，停止录音后，录音数据会发送到你填写的服务地址进行转写。在支持离线语音的平台，可使用本机已安装的离线模型。远程语音转写不会自动使用聊天模型的 API Key。',
                  '助手的应用感知功能只有在你开启功能并授予系统权限后，才会读取系统提供的当前应用名称和使用时长等摘要信息。它不读取其他应用的画面内容，也不会代替你自动操作其他应用。应用使用明细只在本机保留约 90 天，不进入备份或云同步；桌面、系统界面和 MissionBook 自身不会计入其他应用时长，你加入免提醒白名单的应用仍保留使用统计。',
                  '智能监督默认关闭，需要单独授权。授权后仅在任务实际执行期间，将当前任务标题摘要、前台应用显示名称、连续使用时长和助手角色与回复风格发送给你配置的文本分析模型，用于判断是否值得提醒；不会上传截图、完整应用列表、原始使用日志或应用内内容。未授权、模型不可用或超时、输出异常时回退到本地规则。',
                ],
              ),
              _PolicySection(
                title: '4. 相机、麦克风和屏幕捕获',
                paragraphs: const [
                  '拍照、选择图片、录音和屏幕捕获都由你发起，并受操作系统权限和确认界面控制。图片和录音在本地处理或按你选择的模型服务发送。屏幕捕获只在系统授权的采集会话中进行，采集结果由你决定是否保存为记录或发送给助手。Android 连续截图和长截图复用同一次授权的系统投影，截图暂存在本机缓存中，确认加入助手草稿后才转为附件。取消或完成后会释放投影并清理缓存。',
                ],
              ),
              _PolicySection(
                title: '5. 通知和诊断',
                paragraphs: const [
                  '提醒和执行通知用于展示你创建的计划任务状态。应用会读取通知相关权限来显示设置状态，不会把通知权限当作任务事实。应用当前没有独立的广告标识、广告 SDK 或基于行为的广告追踪。',
                  '当前客户端没有集成独立的远程分析或广告 SDK。设备系统、模型服务和发行渠道各自的数据处理规则由相应服务提供方说明。',
                ],
              ),
              _PolicySection(
                title: '6. 你的控制方式',
                paragraphs: const [
                  '你可以使用应用内已有的编辑和删除功能管理内容，关闭助手能力，撤销系统权限，或移除已保存的模型服务和凭据。清除应用数据、卸载应用或清理浏览器站点存储也会移除相应的本地数据。已发送给外部模型服务或远程转写服务的内容，需按照相应服务提供方的删除和保留规则处理。',
                  '如果你通过 GitHub Issues 反馈问题，内容会进入公开的问题列表。请不要在公开反馈中填写密码、API Key、完整备份文件或其他敏感资料。',
                ],
              ),
              _PolicySection(
                title: '7. 联系方式和政策更新',
                paragraphs: const [
                  '项目源码、问题反馈入口和客户端 MIT 许可证可在「关于 MissionBook」页面打开。',
                ],
              ),
              AppSectionCard(
                child: Text(
                  '这份页面说明的是当前客户端实际提供的能力，不替代你选择的模型服务、系统平台或第三方服务的隐私政策。',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _PolicySection extends StatelessWidget {
  const _PolicySection({required this.title, required this.paragraphs});

  final String title;
  final List<String> paragraphs;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppMetrics.spaceXl),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSectionHeader(title, subtle: true),
        const SizedBox(height: AppMetrics.spaceSm),
        AppSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var index = 0; index < paragraphs.length; index++) ...[
                if (index > 0) const SizedBox(height: AppMetrics.spaceMd),
                Text(
                  paragraphs[index],
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_settings_widgets.dart';
import '../widgets/app_top_bar.dart';
import '../widgets/detail_pane.dart';

import 'privacy_policy_page.dart';

const _repositoryUrl = 'https://github.com/Liuxin4950/MissionBook';
const _introductionUrl = '$_repositoryUrl#readme';
const _licenseUrl = '$_repositoryUrl/blob/main/missionbook-flutter/LICENSE';
const _issuesUrl = '$_repositoryUrl/issues';

/// 展示应用身份、安装版本、政策入口和可核对的公开项目地址。
class AboutPage extends StatelessWidget {
  const AboutPage({super.key, this.version});

  final String? version;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const AppTopBar(
      title: '关于 MissionBook',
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
              AppSectionCard(
                child: Column(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
                      child: Image.asset(
                        'assets/branding/mission_book_logo_v4.png',
                        width: 72,
                        height: 72,
                        fit: BoxFit.cover,
                        semanticLabel: 'MissionBook 标识',
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceMd),
                    Text(
                      'MissionBook',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: AppMetrics.spaceXs),
                    Text(
                      '安排目标与任务，记录执行过程，用 AI 助手协助规划和复盘。',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: AppMetrics.spaceSm),
                    Text(
                      '版本 ${version ?? '暂不可用'}',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.appColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppMetrics.spaceXl),
              const AppSectionHeader('开源项目', subtle: true),
              const SizedBox(height: AppMetrics.spaceSm),
              AppSectionCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    AppSettingsRow(
                      key: const Key('about-introduction'),
                      icon: Icons.menu_book_outlined,
                      title: '项目介绍',
                      subtitle: '功能说明和构建指南',
                      onTap: () => _openExternalLink(context, _introductionUrl),
                    ),
                    const _AboutDivider(),
                    AppSettingsRow(
                      key: const Key('about-source'),
                      icon: Icons.code_outlined,
                      title: '开源代码',
                      subtitle: 'github.com/Liuxin4950/MissionBook',
                      onTap: () => _openExternalLink(context, _repositoryUrl),
                    ),
                    const _AboutDivider(),
                    AppSettingsRow(
                      key: const Key('about-license'),
                      icon: Icons.description_outlined,
                      title: '客户端许可证',
                      subtitle: 'MIT License',
                      onTap: () => _openExternalLink(context, _licenseUrl),
                    ),
                    const _AboutDivider(),
                    AppSettingsRow(
                      key: const Key('about-dependency-licenses'),
                      icon: Icons.article_outlined,
                      title: '第三方许可证',
                      onTap: () => showLicensePage(
                        context: context,
                        applicationName: 'MissionBook',
                        applicationVersion: version,
                      ),
                    ),
                    const _AboutDivider(),
                    AppSettingsRow(
                      key: const Key('about-feedback'),
                      icon: Icons.feedback_outlined,
                      title: '问题反馈',
                      subtitle: '通过 GitHub Issues 联系项目维护者',
                      onTap: () => _openExternalLink(context, _issuesUrl),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppMetrics.spaceXl),
              const AppSectionHeader('数据与隐私', subtle: true),
              const SizedBox(height: AppMetrics.spaceSm),
              AppSectionCard(
                padding: EdgeInsets.zero,
                child: AppSettingsRow(
                  key: const Key('about-privacy-policy'),
                  icon: Icons.privacy_tip_outlined,
                  title: '隐私政策',
                  subtitle: '本地保存、权限和远程服务',
                  onTap: () => openDetailPane<void>(
                    context,
                    label: '隐私政策',
                    builder: (_) => const PrivacyPolicyPage(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _AboutDivider extends StatelessWidget {
  const _AboutDivider();

  @override
  Widget build(BuildContext context) => const Divider(
    height: 1,
    indent: AppMetrics.spaceLg,
    endIndent: AppMetrics.spaceLg,
  );
}

Future<void> _openExternalLink(BuildContext context, String value) async {
  final uri = Uri.tryParse(value);
  var opened = false;
  if (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty) {
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // Browser registration differs by platform, so a failed launch stays visible.
    }
  }
  if (opened || !context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: const Text('无法打开链接，可以复制后查看'),
      action: SnackBarAction(
        label: '复制链接',
        onPressed: () => Clipboard.setData(ClipboardData(text: value)),
      ),
    ),
  );
}

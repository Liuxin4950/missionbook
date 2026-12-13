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
const _licenseUrl = '$_repositoryUrl/blob/main/LICENSE';
const _issuesUrl = '$_repositoryUrl/issues';

/// 展示应用身份、安装版本、政策入口和可核对的公开项目地址。
class AboutPage extends StatelessWidget {
  const AboutPage({super.key, this.version});

  final String? version;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const AppTopBar(
      title: '关于 MissionBook',
      maxContentWidth: AppLayout.settingsFormMaxWidth,
      useDashboardWidthWhenFullScreen: false,
    ),
    body: SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppLayout.settingsFormMaxWidth,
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
                      '把目标落到行动，让记录忠于事实。',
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
              const AppSectionHeader('项目与政策', subtle: true),
              const SizedBox(height: AppMetrics.spaceSm),
              AppSectionCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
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
                      title: '开源许可',
                      subtitle: 'MIT License',
                      onTap: () => _openExternalLink(context, _licenseUrl),
                    ),
                    const _AboutDivider(),
                    AppSettingsRow(
                      key: const Key('about-feedback'),
                      icon: Icons.feedback_outlined,
                      title: '问题反馈',
                      subtitle: '通过 GitHub Issues 联系项目维护者',
                      onTap: () => _openExternalLink(context, _issuesUrl),
                    ),
                    const _AboutDivider(),
                    AppSettingsRow(
                      key: const Key('about-privacy-policy'),
                      icon: Icons.privacy_tip_outlined,
                      title: '隐私政策',
                      onTap: () => openDetailPane<void>(
                        context,
                        label: '隐私政策',
                        builder: (_) => const PrivacyPolicyPage(),
                      ),
                    ),
                  ],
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

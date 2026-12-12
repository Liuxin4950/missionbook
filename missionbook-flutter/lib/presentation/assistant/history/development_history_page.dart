import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../application/assistant/development_mode_controller.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_metrics.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/adaptive_columns.dart';
import '../../widgets/app_empty_state.dart';
import '../../widgets/app_interactive_surface.dart';
import '../../widgets/app_search_field.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/page_surface.dart';
import '../shared/assistant_session_list.dart' show showAssistantRenameDialog;

/// 历史页保持 960dp 的阅读上限；更宽时用两列排列会话卡片。
const double _historyMaxWidth = 960;

/// 开发模式的会话历史；打开后仍回到同一个共用聊天页。
class DevelopmentHistoryPage extends StatefulWidget {
  const DevelopmentHistoryPage({super.key, required this.controller});

  final DevelopmentModeController controller;

  @override
  State<DevelopmentHistoryPage> createState() => _DevelopmentHistoryPageState();
}

class _DevelopmentHistoryPageState extends State<DevelopmentHistoryPage> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const AppTopBar(title: '开发会话记录', maxContentWidth: _historyMaxWidth),
    body: SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: pageContentMaxWidth(context, _historyMaxWidth),
          ),
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  AppLayout.assistantReadingPadding(context),
                  12,
                  AppLayout.assistantReadingPadding(context),
                  8,
                ),
                child: AppSearchField(
                  fieldKey: const Key('development-history-search'),
                  hintText: '搜索开发会话',
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  onClear: _search.text.isEmpty
                      ? null
                      : () => setState(_search.clear),
                ),
              ),
              Expanded(
                child: ListenableBuilder(
                  listenable: widget.controller,
                  builder: (context, _) => _buildList(context),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _buildList(BuildContext context) {
    final sessions = widget.controller.sessionsMatching(_search.text);
    if (sessions.isEmpty) {
      return Center(
        child: AppEmptyState(
          title: _search.text.trim().isEmpty ? '还没有开发会话' : '没有匹配的会话',
          asset: 'assets/illustrations/chat-history-empty.png',
        ),
      );
    }
    return ListView(
      padding: EdgeInsets.fromLTRB(
        AppLayout.assistantReadingPadding(context),
        AppMetrics.spaceSm,
        AppLayout.assistantReadingPadding(context),
        AppMetrics.spaceXl,
      ),
      children: [
        AdaptiveColumns(
          minColumnWidth: 380,
          maxColumns: 2,
          spacing: AppMetrics.spaceSm,
          children: [
            for (final session in sessions) _sessionCard(context, session),
          ],
        ),
      ],
    );
  }

  Widget _sessionCard(BuildContext context, SessionSummary session) {
    final selected = session.sessionId == widget.controller.currentSessionId;
    final path = widget.controller.sessionPath(session);
    return AppInteractiveSurface(
      key: ValueKey('development-history-${session.sessionId}'),
      selected: selected,
      onTap: () => unawaited(_open(session.sessionId)),
      semanticsLabel: widget.controller.sessionTitle(session),
      selectedColor: context.appColors.card,
      padding: const EdgeInsets.all(AppMetrics.spaceMd),
      child: Row(
        children: [
          Icon(
            Icons.terminal_rounded,
            size: AppMetrics.iconMd,
            color: selected
                ? context.appColors.primary
                : context.appColors.textSecondary,
          ),
          const SizedBox(width: AppMetrics.spaceMd),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.controller.sessionTitle(session),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: selected
                      ? Theme.of(context).textTheme.labelLarge
                      : Theme.of(context).textTheme.bodyLarge,
                ),
                const SizedBox(height: AppMetrics.spaceXs),
                Text(
                  [
                    if (path.isNotEmpty) path,
                    _timeLabel(session.updatedAt),
                    if (session.running) '运行中',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.appColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (selected)
            Icon(
              Icons.check_rounded,
              size: AppMetrics.iconSm,
              color: context.appColors.primary,
            ),
          PopupMenuButton<String>(
            key: ValueKey('development-history-menu-${session.sessionId}'),
            tooltip: '会话操作',
            onSelected: (value) {
              if (value == 'rename') unawaited(_rename(session));
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'rename', child: Text('重命名')),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _rename(SessionSummary session) async {
    final title = await showAssistantRenameDialog(
      context,
      initialTitle: widget.controller.sessionTitle(session),
    );
    if (title == null || !mounted) return;
    try {
      await widget.controller.renameSession(session.sessionId, title);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.controller.describeError(error))),
      );
    }
  }

  Future<void> _open(String sessionId) async {
    try {
      await widget.controller.openSession(sessionId);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.controller.describeError(error))),
      );
    }
  }

  String _timeLabel(DateTime time) {
    final local = time.toLocal();
    return '${local.year}/${local.month}/${local.day} '
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }
}

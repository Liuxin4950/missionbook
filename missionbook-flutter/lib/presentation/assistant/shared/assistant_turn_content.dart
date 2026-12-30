import '../../widgets/app_notice.dart';
import 'dart:async';
import 'dart:convert' show utf8;

import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/assistant_tool_router.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/interaction_entities.dart';
import '../../../domain/rules/interaction_rules.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_sheets.dart';
import '../chat/planning_html_preview_page.dart';
import '../operations/assistant_operation_card.dart';
import 'assistant_interaction_card.dart';
import 'assistant_markdown.dart';
import 'assistant_thinking.dart';
import 'assistant_display_widgets.dart';
import 'assistant_svg.dart';

typedef AssistantReplyBuilder =
    Widget Function(
      AssistantMessage message,
      ContentBlock block,
      String key,
      bool streaming,
      AssistantMarkdownSlice? slice,
      bool first,
      bool last,
      Widget? interaction,
    );

class AssistantTurnContent extends StatelessWidget {
  const AssistantTurnContent({
    super.key,
    required this.identity,
    required this.messages,
    required this.attempts,
    required this.controller,
    required this.onOpenReference,
    this.activity,
    this.running = false,
    this.focusOperationCallId,
    this.replyBuilder,
    this.onOpenOperation,
    this.onOpenLibraryFile,
    this.onExportLibraryFile,
    this.splitReplies = false,
    this.tightJoin,
  });
  final String identity;
  final List<AssistantMessage> messages;
  final List<InterruptedModelAttempt> attempts;
  final AssistantController controller;
  final SessionActivity? activity;
  final bool running;
  final String? focusOperationCallId;
  final void Function(String, String) onOpenReference;
  final AssistantReplyBuilder? replyBuilder;
  final ValueChanged<String>? onOpenOperation;
  final void Function(String fileId, String name)? onOpenLibraryFile;
  final ValueChanged<String>? onExportLibraryFile;
  final bool splitReplies;
  final bool Function(Widget child)? tightJoin;

  @override
  Widget build(BuildContext context) {
    final children = buildEntries(context, splitReplies: splitReplies);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (splitReplies && i > 0 && !(tightJoin?.call(children[i]) ?? false))
            const SizedBox(height: AppMetrics.spaceMd),
          children[i],
        ],
      ],
    );
  }

  List<Widget> buildEntries(BuildContext context, {bool splitReplies = false}) {
    final children = <Widget>[];
    var requestIndex = 0;

    String? pendingKey;
    final pendingContent = <Widget>[];
    final pendingCalls = <String>[];
    var pendingRunning = false;
    var pendingStreaming = false;
    var pendingWaitingModel = false;
    var pendingNeedsAttention = false;
    var pendingWaiting = false;

    void flushPendingProcess() {
      if (pendingContent.isEmpty &&
          pendingCalls.isEmpty &&
          !pendingWaitingModel) {
        return;
      }
      final key = pendingKey ?? '$identity:process';
      final Widget widget;
      if (pendingCalls.isEmpty &&
          pendingContent.length == 1 &&
          pendingContent.single is AssistantThinking) {
        widget = Padding(
          padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
          child: pendingContent.single,
        );
      } else {
        final process = AssistantProcess(
          key: ValueKey(key),
          running: pendingRunning,
          needsAttention: pendingNeedsAttention,
          initiallyExpanded: pendingCalls.contains(focusOperationCallId),
          label: pendingWaiting
              ? '等待确认'
              : pendingNeedsAttention
              ? '操作需要处理'
              : pendingWaitingModel &&
                    pendingContent.isEmpty &&
                    pendingCalls.isEmpty
              ? '正在等待模型响应…'
              : pendingStreaming && pendingCalls.isEmpty
              ? '正在思考'
              : pendingRunning
              ? '正在执行操作'
              : pendingCalls.isNotEmpty
              ? '处理过程 · 已完成'
              : '处理过程',
          operationCount: pendingCalls.length,
          children: List<Widget>.of(pendingContent),
        );
        widget = splitReplies
            ? process
            : Padding(
                key: ValueKey('$key:wrap'),
                padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
                child: process,
              );
      }
      children.add(widget);
      pendingKey = null;
      pendingContent.clear();
      pendingCalls.clear();
      pendingRunning = false;
      pendingStreaming = false;
      pendingWaitingModel = false;
      pendingNeedsAttention = false;
      pendingWaiting = false;
    }

    void addNonProcess(Widget widget, {String? wrapKey}) {
      flushPendingProcess();
      if (splitReplies) {
        children.add(widget);
      } else {
        children.add(
          Padding(
            key: wrapKey == null ? null : ValueKey(wrapKey),
            padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
            child: widget,
          ),
        );
      }
    }

    void collectRequest(
      AssistantMessage message,
      String key, {
      bool streaming = false,
    }) {
      if (streaming && message.content.isEmpty) {
        pendingKey ??= key;
        pendingStreaming = true;
        pendingRunning = true;
        pendingWaitingModel = true;
        if (pendingContent.isNotEmpty || pendingCalls.isNotEmpty) {
          pendingContent.add(
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceSm,
                vertical: AppMetrics.spaceXs,
              ),
              child: Text(
                '正在等待模型响应…',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.appColors.textSecondary,
                ),
              ),
            ),
          );
        }
        return;
      }
      // 协议块可能跨 TextBlock，按完整消息解析，控件只交给最后一个正文分片。
      final views = streaming || message.toolCalls.isNotEmpty
          ? const <AssistantInteractionView>[]
          : controller.interactionsFor(message);
      final interaction = views.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final view in views)
                  AssistantInteractionCard(
                    key: ValueKey((view.request.id, view.request.version)),
                    controller: controller,
                    view: view,
                  ),
              ],
            );
      final structured = message.text.contains('```$interactionBlockInfo');
      var remainingTextBlocks = structured
          ? message.content.whereType<TextBlock>().length
          : 0;
      final sections = assistantTurnSections(message, key);
      for (final section in sections) {
        final content = <Widget>[];
        final calls = <String>[];
        var needsAttention = false;
        for (var partIndex = 0; partIndex < section.parts.length; partIndex++) {
          final block = section.parts[partIndex];
          final blockKey = '${section.key}:block:$partIndex';
          if (block is ThinkingBlock && block.text.trim().isNotEmpty) {
            content.add(
              AssistantThinking(
                key: ValueKey(blockKey),
                text: block.text,
                streaming: streaming && (activity?.text.isEmpty ?? true),
              ),
            );
          } else if (block is ToolCallBlock) {
            calls.add(block.id);
            final operation = controller.operationFor(block.id);
            if (operation == null) {
              content.add(
                Text('${assistantToolLabel(block.name, block.input)} · 状态暂不可用'),
              );
              continue;
            }
            needsAttention |= const [
              AssistantOperationStatus.waitingConfirmation,
              AssistantOperationStatus.failed,
              AssistantOperationStatus.unknown,
            ].contains(operation.status);
            content.add(
              onOpenOperation == null
                  ? AssistantOperationCard(
                      key: ValueKey((controller.currentSessionId, block.id)),
                      controller: controller,
                      operation: operation,
                      initiallyExpanded: block.id == focusOperationCallId,
                      onOpenReference: onOpenReference,
                      onOpenLibraryFile: onOpenLibraryFile,
                      onExportLibraryFile: onExportLibraryFile,
                    )
                  : TextButton.icon(
                      key: ValueKey(block.id),
                      onPressed: () => onOpenOperation!(block.id),
                      icon: Icon(
                        operation.status == AssistantOperationStatus.succeeded
                            ? Icons.check_circle_outline
                            : Icons.receipt_long_outlined,
                        size: AppMetrics.iconSm,
                      ),
                      label: Text(
                        '${assistantToolLabel(block.name, block.input)} · ${assistantOperationStatusLabel(operation.status, compact: true, errorCode: operation.error)}',
                      ),
                    ),
            );
          } else if (block is TextBlock) {
            if (structured && --remainingTextBlocks > 0) continue;
            final displayText = !structured
                ? block.text
                : streaming
                ? streamingReplyText(message.text)
                : controller.displayTextFor(message);
            if (displayText.trim().isEmpty && interaction == null) continue;
            final blockForRender = displayText == block.text
                ? block
                : TextBlock(text: displayText);
            if (!section.process &&
                splitReplies &&
                blockForRender.text.length >= 4000 &&
                replyBuilder != null) {
              final slices = AssistantMarkdown.slices(blockForRender.text);
              for (var index = 0; index < slices.length; index++) {
                content.add(
                  replyBuilder!(
                    message,
                    blockForRender,
                    '$blockKey:slice:$index',
                    streaming,
                    slices[index],
                    index == 0,
                    index == slices.length - 1,
                    index == slices.length - 1 ? interaction : null,
                  ),
                );
              }
            } else {
              content.add(
                section.process
                    ? AssistantMarkdown(
                        key: ValueKey(blockKey),
                        text: blockForRender.text,
                        compact: true,
                        streaming: streaming,
                      )
                    : replyBuilder?.call(
                            message,
                            blockForRender,
                            blockKey,
                            streaming,
                            null,
                            true,
                            true,
                            interaction,
                          ) ??
                          AssistantMarkdown(
                            key: ValueKey(blockKey),
                            text: blockForRender.text,
                            streaming: streaming,
                          ),
              );
            }
          } else if (!section.process && replyBuilder != null) {
            content.add(
              replyBuilder!(
                message,
                block,
                blockKey,
                streaming,
                null,
                true,
                true,
                null,
              ),
            );
          }
        }
        if (section.process) {
          if (content.isEmpty && calls.isEmpty) continue;
          pendingKey ??= section.key;
          pendingContent.addAll(content);
          pendingCalls.addAll(calls);
          pendingNeedsAttention |= needsAttention;
          pendingStreaming |= streaming;
          pendingRunning |=
              streaming ||
              (running &&
                  calls.any(
                    (id) =>
                        controller.operationFor(id)?.status ==
                        AssistantOperationStatus.running,
                  ));
          pendingWaiting |= calls.any(
            (id) =>
                controller.operationFor(id)?.status ==
                AssistantOperationStatus.waitingConfirmation,
          );
        } else {
          for (var i = 0; i < content.length; i++) {
            addNonProcess(content[i], wrapKey: i == 0 ? key : null);
          }
        }
      }
      // 入口小气泡本身就是回复容器，无主聊天消息构造器。
      if (replyBuilder == null && interaction != null) {
        addNonProcess(interaction);
      }
    }

    // 中断尝试属于诊断记录，不是助手答复。只在原位置保留一个折叠入口，
    // 不提供消息操作，也不从未提交的文本创建可点击的链接或交互。
    final byPosition = <int, List<InterruptedModelAttempt>>{};
    for (final attempt in attempts) {
      (byPosition[attempt.messageIndex] ??= []).add(attempt);
    }
    for (var index = 0; index <= messages.length; index++) {
      if (byPosition[index] case final failed?) {
        addNonProcess(
          AssistantProcess(
            key: ValueKey('$identity:interrupted:$index'),
            running: false,
            needsAttention: false,
            label: failed.length == 1
                ? '查看未完成的输出'
                : '查看未完成的输出（${failed.length} 次）',
            operationCount: 0,
            children: [
              for (final attempt in failed)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: AppMetrics.spaceXs,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (attempt.thinking.isNotEmpty)
                        AssistantThinking(
                          text: attempt.thinking,
                          streaming: false,
                        ),
                      if (streamingReplyText(attempt.text) case final partial
                          when partial.isNotEmpty)
                        Text(
                          partial,
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                      Text(
                        attempt.message,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      }
      if (index < messages.length) {
        collectRequest(messages[index], '$identity:request:${requestIndex++}');
      }
    }
    final live = running && (activity?.modelRequestRunning ?? false);
    if (live) {
      collectRequest(
        AssistantMessage(
          content: [
            if (activity!.thinking.isNotEmpty)
              ThinkingBlock(text: activity!.thinking),
            if (activity!.text.isNotEmpty) TextBlock(text: activity!.text),
          ],
          provider: 'streaming',
          model: 'streaming',
        ),
        '$identity:request:$requestIndex',
        streaming: true,
      );
    } else if (running && messages.isEmpty) {
      flushPendingProcess();
      children.add(
        const Padding(
          padding: EdgeInsets.all(AppMetrics.spaceSm),
          child: Text('正在准备请求…'),
        ),
      );
    }
    flushPendingProcess();
    final deliveries = _collectLibraryDeliveries();
    for (final file in deliveries) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
          child: _LibraryDeliveryCard(
            key: ValueKey(file['fileId']),
            file: file,
            controller: controller,
            onOpen: onOpenLibraryFile,
            onExport: onExportLibraryFile,
          ),
        ),
      );
    }
    return children;
  }

  List<Map<String, Object?>> _collectLibraryDeliveries() {
    final byId = <String, Map<String, Object?>>{};
    final order = <String>[];
    for (final message in messages) {
      for (final call in message.toolCalls) {
        final canonical =
            tryResolveToolCall(call.name, call.input)?.legacyName ?? call.name;
        if (!libraryDeliveryToolNames.contains(canonical)) continue;
        final op = controller.operationFor(call.id);
        if (op == null || op.status != AssistantOperationStatus.succeeded) {
          continue;
        }
        final deliveries = parseAllLibraryDeliveries(op.output);
        for (final delivery in deliveries) {
          final fileId = delivery['fileId'] as String;
          if (!byId.containsKey(fileId)) order.add(fileId);
          byId[fileId] = delivery;
        }
      }
    }
    return [for (final id in order) byId[id]!];
  }
}

class _LibraryDeliveryCard extends StatefulWidget {
  const _LibraryDeliveryCard({
    super.key,
    required this.file,
    required this.controller,
    this.onOpen,
    this.onExport,
  });

  final Map<String, Object?> file;
  final AssistantController controller;
  final void Function(String fileId, String name)? onOpen;
  final ValueChanged<String>? onExport;

  @override
  State<_LibraryDeliveryCard> createState() => _LibraryDeliveryCardState();
}

class _LibraryDeliveryCardState extends State<_LibraryDeliveryCard> {
  bool? _previewOpen;

  Future<void> _showActions(
    BuildContext context,
    String fileId,
    String name,
  ) async {
    final file = widget.file;
    final ext = file['extension'] as String?;
    final isHtml = isHtmlLibraryFile(ext, name);
    final choice = await showAdaptiveSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isHtml && widget.controller.library != null)
              ListTile(
                key: Key('library-delivery-action-preview-$fileId'),
                leading: const Icon(Icons.web_outlined),
                title: const Text('预览网页'),
                onTap: () => Navigator.of(context).pop('preview'),
              ),
            if (widget.onExport != null)
              ListTile(
                key: Key('library-delivery-action-export-$fileId'),
                leading: const Icon(Icons.download_outlined),
                title: const Text('下载 / 另存为'),
                onTap: () => Navigator.of(context).pop('export'),
              ),
            if (widget.onOpen != null)
              ListTile(
                key: Key('library-delivery-action-open-$fileId'),
                leading: const Icon(Icons.open_in_new_rounded),
                title: const Text('打开查看'),
                onTap: () => Navigator.of(context).pop('open'),
              ),
            if (widget.controller.library != null && file['kind'] == 'text')
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: const Text('复制文件全文'),
                onTap: () => Navigator.of(context).pop('copy'),
              ),
          ],
        ),
      ),
    );
    if (!context.mounted || choice == null) return;
    switch (choice) {
      case 'preview':
        final library = widget.controller.library;
        if (library != null) {
          unawaited(
            openPlanningHtmlPreview(
              context,
              library: library,
              fileId: fileId,
              title: name,
            ),
          );
        }
      case 'export':
        widget.onExport?.call(fileId);
      case 'open':
        widget.onOpen?.call(fileId, name);
      case 'copy':
        final messenger = AppNotice.maybeOf(context);
        try {
          final bytes = await widget.controller.library!.readOriginalBytes(
            fileId,
            maxBytes: 4 * 1024 * 1024,
          );
          if (bytes == null) {
            messenger?.show('原件缺失，无法复制');
            return;
          }
          await Clipboard.setData(
            ClipboardData(text: utf8.decode(bytes, allowMalformed: true)),
          );
          messenger?.show('已复制「$name」全文');
        } catch (_) {
          messenger?.show('文件过大或读取失败，请直接下载查看');
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final appColors = context.appColors;
    final file = widget.file;
    final fileId = file['fileId'] as String;
    final name = file['name'] as String;
    final ext = file['extension'] as String?;
    final kind = file['kind'] as String? ?? 'text';
    final chars = file['characters'] as int?;
    final lines = file['lines'] as int?;
    final bytes = file['bytes'] as int?;
    final isHtml = isHtmlLibraryFile(ext, name);
    final isSvg = (ext ?? planningFileExtension(name))?.toLowerCase() == 'svg';
    final previewOpen = _previewOpen ?? isSvg;
    final subtitle = [
      planningFileKindLabel(kind, extension: ext),
      if (chars != null) formatPlanningCharCount(chars),
      if (lines != null) '$lines 行',
      if (bytes != null) formatPlanningBytes(bytes),
    ].join(' · ');

    void togglePreview() {
      if (widget.controller.library == null) {
        widget.onOpen?.call(fileId, name);
      } else {
        setState(() => _previewOpen = !previewOpen);
      }
    }

    return Material(
      key: Key('library-delivery-card-$fileId'),
      color: appColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        side: BorderSide(color: appColors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
            onTap: (isHtml || isSvg) && widget.controller.library != null
                ? togglePreview
                : (widget.onOpen != null
                      ? () => widget.onOpen!(fileId, name)
                      : null),
            onLongPress: () => _showActions(context, fileId, name),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceMd,
                vertical: AppMetrics.spaceSm,
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(AppMetrics.spaceSm),
                    decoration: BoxDecoration(
                      color: appColors.primarySoft,
                      borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
                    ),
                    child: Icon(
                      isSvg
                          ? Icons.image_outlined
                          : isHtml
                          ? Icons.web_outlined
                          : isPlanningCodeFile(kind, ext, name)
                          ? Icons.code_outlined
                          : Icons.description_outlined,
                      color: appColors.primary,
                      size: AppMetrics.iconMd,
                    ),
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        if (subtitle.isNotEmpty)
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: appColors.textSecondary),
                          ),
                      ],
                    ),
                  ),
                  if ((isHtml || isSvg) && widget.controller.library != null)
                    IconButton(
                      key: Key('library-delivery-preview-$fileId'),
                      tooltip: previewOpen ? '收起预览' : '在聊天中预览',
                      icon: Icon(
                        previewOpen
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                      onPressed: togglePreview,
                    ),
                  if (widget.onOpen != null)
                    IconButton(
                      key: Key('library-delivery-open-$fileId'),
                      tooltip: '打开查看',
                      icon: const Icon(Icons.open_in_new_rounded),
                      onPressed: () => widget.onOpen!(fileId, name),
                    ),
                  if (widget.onExport != null)
                    IconButton(
                      key: Key('library-delivery-download-$fileId'),
                      tooltip: '下载 / 另存为',
                      icon: const Icon(Icons.download_outlined),
                      onPressed: () => widget.onExport!(fileId),
                    ),
                ],
              ),
            ),
          ),
          AppAnimatedSize(
            duration: AppMotion.standard,
            alignment: Alignment.topCenter,
            child: previewOpen && widget.controller.library != null
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppMetrics.spaceMd,
                      0,
                      AppMetrics.spaceMd,
                      AppMetrics.spaceMd,
                    ),
                    child: isSvg
                        ? LibrarySvgInlinePreview(
                            library: widget.controller.library!,
                            fileId: fileId,
                            revision:
                                file['version'] ??
                                Object.hash(
                                  file['bytes'],
                                  file['characters'],
                                  file['lines'],
                                ),
                          )
                        : PlanningHtmlInlinePreview(
                            library: widget.controller.library!,
                            fileId: fileId,
                            title: name,
                          ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

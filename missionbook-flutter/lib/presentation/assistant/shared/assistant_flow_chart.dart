import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../../../core/theme/app_tokens.dart';
import 'assistant_display_widgets.dart';

const int assistantFlowMaxNodes = 12;
const int assistantFlowMaxEdges = 24;

enum AssistantFlowShape { rect, round, diamond }

@immutable
class AssistantFlowNode {
  const AssistantFlowNode({
    required this.id,
    required this.label,
    required this.shape,
  });

  final String id;
  final String label;
  final AssistantFlowShape shape;
}

@immutable
class AssistantFlowEdge {
  const AssistantFlowEdge({required this.from, required this.to, this.label});

  final String from;
  final String to;
  final String? label;
}

@immutable
class AssistantFlowData {
  const AssistantFlowData({
    required this.nodes,
    required this.edges,
    this.title,
  });

  final List<AssistantFlowNode> nodes;
  final List<AssistantFlowEdge> edges;
  final String? title;

  static final _idPattern = RegExp(r'^[A-Za-z0-9_-]{1,16}$');

  static AssistantFlowData? tryParse(String raw) {
    if (raw.length > 4096) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      final title = decoded['title'];
      if (title != null &&
          (title is! String || title.trim().isEmpty || title.length > 40)) {
        return null;
      }
      final rawNodes = decoded['nodes'];
      final rawEdges = decoded['edges'] ?? const <Object?>[];
      if (rawNodes is! List ||
          rawNodes.isEmpty ||
          rawNodes.length > assistantFlowMaxNodes ||
          rawEdges is! List ||
          rawEdges.length > assistantFlowMaxEdges) {
        return null;
      }
      final nodes = <AssistantFlowNode>[];
      final ids = <String>{};
      for (final item in rawNodes) {
        if (item is! Map<String, dynamic>) {
          return null;
        }
        final id = item['id'];
        final label = item['label'];
        final shape = item['shape'] ?? 'rect';
        if (id is! String ||
            !_idPattern.hasMatch(id) ||
            !ids.add(id) ||
            label is! String ||
            label.trim().isEmpty ||
            label.length > 24 ||
            shape is! String) {
          return null;
        }
        final parsedShape = switch (shape) {
          'rect' => AssistantFlowShape.rect,
          'round' => AssistantFlowShape.round,
          'diamond' => AssistantFlowShape.diamond,
          _ => null,
        };
        if (parsedShape == null) {
          return null;
        }
        nodes.add(
          AssistantFlowNode(id: id, label: label.trim(), shape: parsedShape),
        );
      }
      final edges = <AssistantFlowEdge>[];
      for (final item in rawEdges) {
        if (item is! Map<String, dynamic>) {
          return null;
        }
        final from = item['from'];
        final to = item['to'];
        final label = item['label'];
        if (from is! String ||
            to is! String ||
            !ids.contains(from) ||
            !ids.contains(to) ||
            from == to ||
            (label != null && (label is! String || label.length > 12))) {
          return null;
        }
        edges.add(
          AssistantFlowEdge(
            from: from,
            to: to,
            label: label is String && label.trim().isNotEmpty
                ? label.trim()
                : null,
          ),
        );
      }
      final data = AssistantFlowData(
        nodes: List.unmodifiable(nodes),
        edges: List.unmodifiable(edges),
        title: title is String ? title.trim() : null,
      );
      return assistantFlowLayers(data) == null ? null : data;
    } on FormatException {
      return null;
    }
  }
}

List<List<AssistantFlowNode>>? assistantFlowLayers(AssistantFlowData data) {
  final incoming = <String, int>{for (final node in data.nodes) node.id: 0};
  final outgoing = <String, List<String>>{
    for (final node in data.nodes) node.id: <String>[],
  };
  for (final edge in data.edges) {
    incoming[edge.to] = (incoming[edge.to] ?? 0) + 1;
    outgoing[edge.from]!.add(edge.to);
  }
  final depth = <String, int>{};
  final pending = <String>[
    for (final node in data.nodes)
      if (incoming[node.id] == 0) node.id,
  ];
  var processed = 0;
  while (pending.isNotEmpty) {
    final id = pending.removeAt(0);
    processed++;
    for (final next in outgoing[id]!) {
      depth[next] = math.max(depth[next] ?? 0, (depth[id] ?? 0) + 1);
      incoming[next] = incoming[next]! - 1;
      if (incoming[next] == 0) {
        pending.add(next);
      }
    }
  }
  if (processed != data.nodes.length) {
    return null;
  }
  final layers = <List<AssistantFlowNode>>[];
  for (final node in data.nodes) {
    final index = depth[node.id] ?? 0;
    while (layers.length <= index) {
      layers.add(<AssistantFlowNode>[]);
    }
    layers[index].add(node);
  }
  return layers;
}

class AssistantFlowMarkdownElementBuilder extends MarkdownElementBuilder {
  @override
  bool isBlockElement() => true;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => AssistantFlowChart(raw: element.textContent);
}

class AssistantFlowChart extends StatelessWidget {
  const AssistantFlowChart({super.key, required this.raw});

  final String raw;

  @override
  Widget build(BuildContext context) {
    final data = AssistantFlowData.tryParse(raw);
    if (data == null) {
      return AssistantBlockFrame(
        title: '流程图数据无法显示',
        child: SelectableText(raw, style: AppTypography.codeStyle(context)),
      );
    }
    return AssistantBlockFrame(
      title: data.title ?? '流程',
      child: _FlowCanvas(data: data),
    );
  }
}

class _FlowCanvas extends StatelessWidget {
  const _FlowCanvas({required this.data});

  final AssistantFlowData data;

  static const _horizontalGap = 16.0;
  static const _verticalGap = 34.0;
  static const _padding = 8.0;

  @override
  Widget build(BuildContext context) {
    final layers = assistantFlowLayers(data);
    if (layers == null) {
      return SelectableText(
        data.title ?? '',
        style: Theme.of(context).textTheme.bodyMedium,
      );
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final labelStyle = theme.textTheme.bodyMedium!;
    final boxes = <String, _FlowBox>{};
    final layerHeights = <double>[];
    final layerWidths = <double>[];
    for (final layer in layers) {
      var width = 0.0;
      var height = 0.0;
      for (final node in layer) {
        final box = _measure(node, labelStyle);
        boxes[node.id] = box;
        width += box.width + (width == 0 ? 0 : _horizontalGap);
        height = math.max(height, box.height);
      }
      layerWidths.add(width);
      layerHeights.add(height);
    }
    final contentWidth = layerWidths.fold<double>(0, math.max);
    var top = _padding;
    final positions = <String, Offset>{};
    for (var index = 0; index < layers.length; index++) {
      var left = _padding + (contentWidth - layerWidths[index]) / 2;
      for (final node in layers[index]) {
        final box = boxes[node.id]!;
        positions[node.id] = Offset(
          left,
          top + (layerHeights[index] - box.height) / 2,
        );
        left += box.width + _horizontalGap;
      }
      top += layerHeights[index] + _verticalGap;
    }
    final size = Size(
      contentWidth + _padding * 2,
      top - _verticalGap + _padding,
    );
    final edges = <_FlowEdgePath>[];
    for (final edge in data.edges) {
      final from = positions[edge.from];
      final to = positions[edge.to];
      if (from == null || to == null) {
        continue;
      }
      final fromBox = boxes[edge.from]!;
      final toBox = boxes[edge.to]!;
      edges.add(
        _FlowEdgePath(
          start: Offset(from.dx + fromBox.width / 2, from.dy + fromBox.height),
          end: Offset(to.dx + toBox.width / 2, to.dy),
          label: edge.label,
        ),
      );
    }
    return Semantics(
      label: '流程图，共 ${data.nodes.length} 个步骤',
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _FlowEdgePainter(
                    edges: edges,
                    color: colors.outline,
                  ),
                ),
              ),
              for (final node in data.nodes)
                if (positions[node.id] case final position?)
                  Positioned(
                    left: position.dx,
                    top: position.dy,
                    width: boxes[node.id]!.width,
                    height: boxes[node.id]!.height,
                    child: _FlowNodeView(
                      node: node,
                      style: labelStyle,
                      fill: colors.surface,
                      border: colors.outlineVariant,
                      textColor: colors.onSurface,
                    ),
                  ),
              for (final edge in edges)
                if (edge.label != null)
                  Positioned(
                    left: (edge.start.dx + edge.end.dx) / 2 - 40,
                    top: (edge.start.dy + edge.end.dy) / 2 - 10,
                    width: 80,
                    child: Text(
                      edge.label!,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall,
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }

  _FlowBox _measure(AssistantFlowNode node, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: node.label, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 2,
      ellipsis: '…',
    )..layout(maxWidth: 132);
    final width = (painter.width + 28).clamp(72.0, 168.0);
    final height = (painter.height + 20).clamp(40.0, 96.0);
    painter.dispose();
    return _FlowBox(width: width, height: height);
  }
}

class _FlowBox {
  const _FlowBox({required this.width, required this.height});
  final double width;
  final double height;
}

class _FlowEdgePath {
  const _FlowEdgePath({required this.start, required this.end, this.label});
  final Offset start;
  final Offset end;
  final String? label;
}

class _FlowNodeView extends StatelessWidget {
  const _FlowNodeView({
    required this.node,
    required this.style,
    required this.fill,
    required this.border,
    required this.textColor,
  });

  final AssistantFlowNode node;
  final TextStyle style;
  final Color fill;
  final Color border;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      node.label,
      textAlign: TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: style.copyWith(color: textColor),
    );
    final radius = switch (node.shape) {
      AssistantFlowShape.rect => AppMetrics.radiusSm,
      AssistantFlowShape.round => AppMetrics.radiusLg,
      AssistantFlowShape.diamond => AppMetrics.radiusXs,
    };
    return Semantics(
      label: '步骤：${node.label}',
      child: node.shape == AssistantFlowShape.diamond
          ? Stack(
              alignment: Alignment.center,
              children: [
                Transform.rotate(
                  angle: math.pi / 4,
                  child: Container(
                    width: double.infinity,
                    height: double.infinity,
                    margin: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: fill,
                      border: Border.all(color: border),
                      borderRadius: BorderRadius.circular(radius),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppMetrics.spaceMd,
                  ),
                  child: label,
                ),
              ],
            )
          : Container(
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: fill,
                border: Border.all(color: border),
                borderRadius: BorderRadius.circular(radius),
              ),
              child: label,
            ),
    );
  }
}

class _FlowEdgePainter extends CustomPainter {
  const _FlowEdgePainter({required this.edges, required this.color});

  final List<_FlowEdgePath> edges;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = color
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    for (final edge in edges) {
      final path = Path()..moveTo(edge.start.dx, edge.start.dy);
      final midY = (edge.start.dy + edge.end.dy) / 2;
      path.cubicTo(
        edge.start.dx,
        midY,
        edge.end.dx,
        midY,
        edge.end.dx,
        edge.end.dy - 6,
      );
      canvas.drawPath(path, line);
      final arrow = Path()
        ..moveTo(edge.end.dx, edge.end.dy)
        ..lineTo(edge.end.dx - 5, edge.end.dy - 9)
        ..lineTo(edge.end.dx + 5, edge.end.dy - 9)
        ..close();
      canvas.drawPath(arrow, fill);
    }
  }

  @override
  bool shouldRepaint(covariant _FlowEdgePainter oldDelegate) =>
      oldDelegate.edges != edges || oldDelegate.color != color;
}

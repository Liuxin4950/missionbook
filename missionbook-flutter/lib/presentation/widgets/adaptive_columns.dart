import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../core/theme/app_tokens.dart';

/// 分栏内的排布方式。
enum AdaptiveColumnsFlow {
  /// 按行配对：同一行的卡片顶对齐，行高取最高的一张。
  rows,

  /// 最短列优先：每张卡片放进当前最矮的一列，避免短卡片下方留出大块空白。
  masonry,
}

/// 根据区域实际宽度分列。始终使用同一棵子树，缩放时保留字段与展开状态。
class AdaptiveColumns extends StatelessWidget {
  const AdaptiveColumns({
    super.key,
    required this.children,
    this.minColumnWidth = 320,
    this.maxColumns = 3,
    this.spacing = AppMetrics.sectionGap,
    this.flow = AdaptiveColumnsFlow.rows,
  });
  final List<Widget> children;
  final double minColumnWidth;
  final int maxColumns;
  final double spacing;
  final AdaptiveColumnsFlow flow;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (children.isEmpty) return const SizedBox.shrink();
      final limit = children.length < maxColumns ? children.length : maxColumns;
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final columns =
          ((box.maxWidth + spacing) / (minColumnWidth * scale + spacing))
              .floor()
              .clamp(1, limit);
      final width = (box.maxWidth - spacing * (columns - 1)) / columns;
      if (flow == AdaptiveColumnsFlow.masonry) {
        return _MasonryColumns(
          columns: columns,
          columnWidth: width,
          spacing: spacing,
          children: children,
        );
      }
      return Wrap(
        spacing: spacing,
        runSpacing: spacing,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

class _MasonryColumns extends MultiChildRenderObjectWidget {
  const _MasonryColumns({
    required this.columns,
    required this.columnWidth,
    required this.spacing,
    required super.children,
  });

  final int columns;
  final double columnWidth;
  final double spacing;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMasonryColumns(
    columns: columns,
    columnWidth: columnWidth,
    spacing: spacing,
  );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderMasonryColumns renderObject,
  ) {
    renderObject
      ..columns = columns
      ..columnWidth = columnWidth
      ..spacing = spacing;
  }
}

class _MasonryParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderMasonryColumns extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _MasonryParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _MasonryParentData> {
  _RenderMasonryColumns({
    required int columns,
    required double columnWidth,
    required double spacing,
  }) : _columns = columns,
       _columnWidth = columnWidth,
       _spacing = spacing;

  int _columns;
  int get columns => _columns;
  set columns(int value) {
    if (_columns == value) return;
    _columns = value;
    markNeedsLayout();
  }

  double _columnWidth;
  double get columnWidth => _columnWidth;
  set columnWidth(double value) {
    if (_columnWidth == value) return;
    _columnWidth = value;
    markNeedsLayout();
  }

  double _spacing;
  double get spacing => _spacing;
  set spacing(double value) {
    if (_spacing == value) return;
    _spacing = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _MasonryParentData) {
      child.parentData = _MasonryParentData();
    }
  }

  /// 依次把卡片放进当前最矮的一列；dry 时只取尺寸，不落位。
  double _distribute({required bool dry}) {
    final heights = List<double>.filled(_columns, 0);
    final childConstraints = BoxConstraints.tightFor(width: _columnWidth);
    var child = firstChild;
    while (child != null) {
      final parentData = child.parentData! as _MasonryParentData;
      var column = 0;
      for (var index = 1; index < _columns; index++) {
        if (heights[index] < heights[column]) column = index;
      }
      final double height;
      if (dry) {
        height = child.getDryLayout(childConstraints).height;
      } else {
        child.layout(childConstraints, parentUsesSize: true);
        height = child.size.height;
        parentData.offset = Offset(
          column * (_columnWidth + _spacing),
          heights[column],
        );
      }
      heights[column] += height + _spacing;
      child = parentData.nextSibling;
    }
    var total = 0.0;
    for (final height in heights) {
      if (height > total) total = height;
    }
    return total > 0 ? total - _spacing : 0;
  }

  @override
  void performLayout() {
    final height = _distribute(dry: false);
    size = constraints.constrain(Size(constraints.maxWidth, height));
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(Size(constraints.maxWidth, _distribute(dry: true)));

  @override
  double computeMinIntrinsicWidth(double height) =>
      _columnWidth * _columns + _spacing * (_columns - 1);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      computeMinIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) => _distribute(dry: true);

  @override
  double computeMaxIntrinsicHeight(double width) => _distribute(dry: true);

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

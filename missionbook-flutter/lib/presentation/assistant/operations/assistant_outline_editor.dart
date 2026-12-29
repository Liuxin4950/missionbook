import '../../../core/theme/colors.dart';
import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_goal_outline.dart';
import '../../../core/theme/app_tokens.dart';

class AssistantOutlineEditor extends StatefulWidget {
  const AssistantOutlineEditor({
    super.key,
    required this.input,
    required this.onSave,
    required this.onCancel,
  });
  final Map<String, Object?> input;
  final String? Function(Map<String, Object?>) onSave;
  final VoidCallback onCancel;

  @override
  State<AssistantOutlineEditor> createState() => _AssistantOutlineEditorState();
}

class _AssistantOutlineEditorState extends State<AssistantOutlineEditor> {
  late final _nodes = AssistantGoalOutline.rows(widget.input);
  late final _fields = <String, TextEditingController>{
    for (final field in ['title', 'description', 'why'])
      field: TextEditingController(text: widget.input[field] as String? ?? ''),
    for (final node in _nodes)
      for (final field in ['title', 'description'])
        '${node['key']}:$field': TextEditingController(
          text: node[field] as String? ?? '',
        ),
  };
  final _removed = <String>{};
  String? _error;

  void _remove(String key) {
    setState(() {
      _removed.add(key);
      var changed = true;
      while (changed) {
        changed = false;
        for (final node in _nodes) {
          final nodeKey = node['key'] as String;
          if (!_removed.contains(nodeKey) &&
              _removed.contains(node['parentKey'])) {
            _removed.add(nodeKey);
            changed = true;
          }
        }
      }
    });
  }

  void _save() {
    final input = <String, Object?>{
      // 保留统一资源工具的路由键（method / scope / goalId 等），避免执行前丢失。
      ...widget.input,
      for (final field in ['title', 'description', 'why'])
        field: _fields[field]!.text.trim(),
      'nodes': [
        for (final node in _nodes.where(
          (node) => !_removed.contains(node['key']),
        ))
          {
            ...node,
            for (final field in ['title', 'description'])
              field: _fields['${node['key']}:$field']!.text.trim(),
          },
      ],
    };
    final error = AssistantGoalOutline.validate(input) ?? widget.onSave(input);
    if (error != null) setState(() => _error = error);
  }

  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  Widget _field(String key, String label, {int lines = 1}) => Padding(
    padding: const EdgeInsets.only(bottom: AppMetrics.spaceMd),
    child: TextField(
      key: ValueKey('outline-field-$key'),
      controller: _fields[key],
      minLines: 1,
      maxLines: lines,
      decoration: InputDecoration(labelText: label),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final depths = <String, int>{};
    for (var pass = 0; pass < _nodes.length; pass++) {
      var updated = false;
      for (final node in _nodes) {
        final key = node['key'] as String;
        if (depths.containsKey(key)) continue;
        final parent = node['parentKey'] as String?;
        if (parent == null) {
          depths[key] = 1;
          updated = true;
        } else if (depths.containsKey(parent)) {
          depths[key] = depths[parent]! + 1;
          updated = true;
        }
      }
      if (!updated) break;
    }
    for (final node in _nodes) {
      depths.putIfAbsent(node['key'] as String, () => 1);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _field('title', '目标名称'),
        _field('description', '目标说明', lines: 3),
        _field('why', '为什么要做', lines: 2),
        const Text('移除节点会同时移除其子节点；保存提案后仍需确认执行。'),
        const SizedBox(height: AppMetrics.spaceMd),
        for (final node in _nodes.where(
          (node) => !_removed.contains(node['key']),
        ))
          Padding(
            padding: EdgeInsets.only(
              left: (depths[node['key']]! - 1) * 12.0,
              bottom: 12,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '第${depths[node['key']]}层节点',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    IconButton(
                      key: ValueKey('outline-remove-${node['key']}'),
                      tooltip: '移除该节点及其子节点',
                      onPressed: () => _remove(node['key'] as String),
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                  ],
                ),
                _field('${node['key']}:title', '节点名称'),
                _field('${node['key']}:description', '学习内容或验收方向', lines: 3),
              ],
            ),
          ),
        if (_error != null)
          Text(
            _error!,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.appColors.error,
            ),
          ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.end,
          spacing: AppMetrics.spaceSm,
          children: [
            TextButton(onPressed: widget.onCancel, child: const Text('取消修改')),
            FilledButton(onPressed: _save, child: const Text('保存提案')),
          ],
        ),
      ],
    );
  }
}

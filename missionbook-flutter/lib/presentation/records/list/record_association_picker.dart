part of 'records_page.dart';

class _AssociationDialog extends StatefulWidget {
  const _AssociationDialog({required this.material});
  final bool material;
  @override
  State<_AssociationDialog> createState() => _AssociationDialogState();
}

class _AssociationDialogState extends State<_AssociationDialog> {
  String _kind = 'goal', _search = '';
  bool _initialized = false;
  int _offset = 0;
  Future<Map<String, Object?>>? _data;
  void load() {
    setState(() {
      _data = RecordScope.maybeOf(context)!.service.reader.associationChoices(
        _kind,
        search: _search,
        offset: _offset,
      );
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      _kind = widget.material ? 'mission' : 'goal';
    }
    _data ??= RecordScope.maybeOf(
      context,
    )!.service.reader.associationChoices(_kind);
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    title: widget.material ? '用作任务材料' : '记录归属',
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 440),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!widget.material) ...[
            AppDropdownFormField<String>(
              initialValue: _kind,
              decoration: const InputDecoration(labelText: '关联类型'),
              items: const [
                DropdownMenuItem(value: 'goal', child: Text('目标')),
                DropdownMenuItem(value: 'node', child: Text('目标节点')),
              ],
              onChanged: (v) {
                if (v == null) return;
                _kind = v;
                _offset = 0;
                load();
              },
            ),
            const SizedBox(height: AppMetrics.dialogSectionGap),
          ],
          AppSearchField(
            hintText: '搜索名称',
            onChanged: (value) {
              _search = value;
              _offset = 0;
              load();
            },
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          Flexible(
            child: FutureBuilder<Map<String, Object?>>(
              future: _data,
              builder: (c, s) {
                if (s.hasError) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: AppMetrics.spaceLg,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('关联选项读取失败'),
                        TextButton(onPressed: load, child: const Text('重试')),
                      ],
                    ),
                  );
                }
                if (!s.hasData) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: AppMetrics.spaceXl,
                    ),
                    child: Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: CircularProgressIndicator(),
                    ),
                  );
                }
                final d = s.data!;
                return ListView(
                  shrinkWrap: true,
                  children: [
                    for (final e in d['items'] as List<Map<String, Object?>>)
                      ListTile(
                        title: Text(e['title'] as String),
                        subtitle: Text(e['id'] as String),
                        onTap: () => Navigator.pop(context, {
                          _kind: e['id'] as String,
                          'title': e['title'] as String,
                        }),
                      ),
                    Row(
                      children: [
                        TextButton(
                          onPressed: _offset == 0
                              ? null
                              : () {
                                  _offset -= 20;
                                  load();
                                },
                          child: const Text('上一页'),
                        ),
                        TextButton(
                          onPressed: d['nextOffset'] == null
                              ? null
                              : () {
                                  _offset = d['nextOffset'] as int;
                                  load();
                                },
                          child: const Text('下一页'),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
    actions: [
      if (!widget.material)
        TextButton(
          onPressed: () => Navigator.pop(context, <String, String>{}),
          child: const Text('独立记录'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
    ],
  );
}

import 'package:flutter/material.dart';

import '../../../application/analysis/analysis_service.dart';
import '../../../application/goals/goal_service.dart';
import '../../../domain/repositories/repositories.dart';
import '../../../application/records/record_service.dart';
import '../../../application/web/web_service.dart';
import '../../../domain/entities/record_entities.dart';
import '../../widgets/detail_pane.dart';
import '../list/records_page.dart';

class RecordScope extends InheritedWidget {
  const RecordScope({
    super.key,
    required this.service,
    required this.analysis,
    this.memory,
    this.web,
    this.goals,
    required super.child,
  });
  final RecordService service;
  final MemoryRepository? memory;
  final AnalysisService analysis;
  final WebService? web;
  final GoalService? goals;
  static RecordScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RecordScope>();
  @override
  bool updateShouldNotify(RecordScope oldWidget) =>
      service != oldWidget.service ||
      analysis != oldWidget.analysis ||
      memory != oldWidget.memory ||
      web != oldWidget.web ||
      goals != oldWidget.goals;
}

/// 仅展示材料来源的存续状态；材料正文始终来自已提交快照。
class MaterialRecordSource extends StatefulWidget {
  const MaterialRecordSource({super.key, required this.recordId});
  final String recordId;
  @override
  State<MaterialRecordSource> createState() => _MaterialRecordSourceState();
}

class _MaterialRecordSourceState extends State<MaterialRecordSource> {
  Future<RecordPage>? _source;
  void _load() {
    final service = RecordScope.maybeOf(context)?.service;
    if (service != null) {
      setState(() {
        _source = service.reader.readRecords(id: widget.recordId);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _source ??= RecordScope.maybeOf(
      context,
    )?.service.reader.readRecords(id: widget.recordId);
  }

  @override
  void didUpdateWidget(MaterialRecordSource oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.recordId != widget.recordId) _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_source == null) return const Text('材料已保留提交时的内容');
    return FutureBuilder<RecordPage>(
      future: _source,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return TextButton(onPressed: _load, child: const Text('来源读取失败，重试'));
        }
        if (!snapshot.hasData) return const Text('材料已保留提交时的内容');
        if (snapshot.data!.items.isEmpty) return const Text('来源记录已删除，提交材料仍保留');
        return TextButton(
          onPressed: () async {
            await openDetailPane<void>(
              context,
              label: '来源记录',
              builder: (_) => RecordDetail(id: widget.recordId),
            );
            if (mounted) _load();
          },
          child: const Text('查看来源记录 · 材料保留提交时内容'),
        );
      },
    );
  }
}

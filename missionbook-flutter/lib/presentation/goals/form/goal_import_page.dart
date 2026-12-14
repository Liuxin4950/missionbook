import 'package:flutter/material.dart';

import '../../../application/goals/goal_service.dart';
import '../../../core/layout/app_layout.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/detail_pane.dart';
import 'goal_package_import_section.dart';

/// 独立导入工作区，列表不再混入文件输入和校验表单。
class GoalImportPage extends StatefulWidget {
  const GoalImportPage({super.key, required this.service});
  final GoalService service;

  @override
  State<GoalImportPage> createState() => _GoalImportPageState();
}

class _GoalImportPageState extends State<GoalImportPage> {
  final _section = GlobalKey<GoalPackageImportSectionState>();
  bool _leaving = false;
  bool _allowPop = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    DetailPaneScope.maybeOf(
      context,
    )?.registerTopGuard(_canLeave, route: ModalRoute.of(context));
  }

  Future<bool> _canLeave() async {
    if (_leaving) return false;
    if (_allowPop) return true;
    _leaving = true;
    try {
      final section = _section.currentState;
      return section == null || await section.prepareToCollapse();
    } finally {
      _leaving = false;
    }
  }

  Future<void> _back() async {
    if (await _canLeave() && mounted) _close();
  }

  void _close([String? id]) {
    if (_allowPop) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(id);
    });
  }

  @override
  Widget build(BuildContext context) => PopScope<String>(
    canPop: _allowPop,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _back();
    },
    child: Scaffold(
      appBar: AppTopBar(title: '导入目标与计划', onBack: _back),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: SingleChildScrollView(
              padding: AppLayout.pagePadding(context),
              child: GoalPackageImportSection(
                key: _section,
                goals: widget.service,
                onImported: _close,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

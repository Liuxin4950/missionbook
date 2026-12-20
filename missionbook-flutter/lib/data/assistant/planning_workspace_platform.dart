import '../../application/assistant/planning_workspace.dart';
import 'planning_workspace_stub.dart'
    if (dart.library.io) 'planning_workspace_io.dart'
    as impl;

PlanningWorkspacePort createPlanningWorkspacePort() =>
    impl.createPlanningWorkspacePort();

import '../../application/assistant/planning_html_preview.dart';
import 'local_html_preview_server_stub.dart'
    if (dart.library.io) 'local_html_preview_server_io.dart'
    as impl;

PlanningHtmlPreviewPort createPlanningHtmlPreviewPort() =>
    impl.createPlanningHtmlPreviewPort();

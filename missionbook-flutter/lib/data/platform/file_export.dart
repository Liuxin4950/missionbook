import '../../application/platform/file_export.dart';

import 'file_export_stub.dart'
    if (dart.library.io) 'file_export_io.dart'
    as impl;

PlatformFileExportPort createPlatformFileExportPort() =>
    impl.createPlatformFileExportPort();

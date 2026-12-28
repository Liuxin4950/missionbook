import 'package:web/web.dart' as web;

import 'sync_snapshot_storage_base.dart';
import 'sync_snapshot_storage_memory.dart';

SnapshotSyncFileStorage createSnapshotSyncFileStorage() =>
    WebSnapshotSyncFileStorage(
      readItem: (key) => web.window.localStorage.getItem(key),
      writeItem: (key, value) => web.window.localStorage.setItem(key, value),
      removeItem: (key) => web.window.localStorage.removeItem(key),
    );

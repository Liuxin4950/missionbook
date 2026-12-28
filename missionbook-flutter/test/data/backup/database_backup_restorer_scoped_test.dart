import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/attachments/attachment_coordinator.dart';
import 'package:mission_book/application/attachments/attachment_file_service.dart';
import 'package:mission_book/application/backup/backup_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/backup/backup_manifest.dart';
import 'package:mission_book/data/backup/database_backup_restorer.dart';
import 'package:mission_book/data/backup/database_backup_service.dart';
import 'package:mission_book/data/backup/development_archive_store.dart';
import 'package:mission_book/data/backup/development_backup.dart';
import 'package:mission_book/data/backup/local_resources_base.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/data/repositories/drift_record_repository.dart';
import 'package:mission_book/domain/entities/record_entities.dart';

import '../../support/service_fixtures.dart';

class _Files implements AttachmentStore {
  final values = <String, Uint8List>{};

  @override
  Future<void> writeNew(String key, Uint8List bytes) async {
    if (values.containsKey(key)) throw StateError('重复文件');
    values[key] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List> read(String key) async =>
      values[key] ?? (throw StateError('缺少附件'));

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }

  @override
  Future<Set<String>> listKeys() async => values.keys.toSet();
}

class _Picker implements ImageAttachmentPicker {
  @override
  Future<SelectedAttachment?> pick() async => null;
}

class _Resources implements LocalResourceStore {
  Map<String, Uint8List>? applied;
  Set<BackupSection>? appliedSections;

  @override
  Future<Map<String, Uint8List>> collect(
    Set<BackupResource> resources, {
    DevelopmentScope? development,
  }) async => const <String, Uint8List>{};

  @override
  Future<void> apply(
    Map<String, Uint8List> files, [
    Set<BackupSection>? sections,
  ]) async {
    applied = files;
    appliedSections = sections;
  }

  @override
  Future<int> installedSpeechBytes() async => 0;
}

class _Archives implements DevelopmentArchiveStore {
  @override
  bool get supportsWrite => true;

  final written = <String, Map<String, Uint8List>>{};

  @override
  Future<int> writeArchives(
    DevelopmentArchive archive,
    Map<String, Uint8List> files,
  ) async {
    written[archive.backupId] = files;
    return archive.sessions.length;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase source, target;
  late MissionService sourceMissions, targetMissions;
  late _Files sourceFiles, targetFiles;
  late _Resources resources;
  late _Archives archives;
  late DatabaseBackupRestorer restorer;
  late Uint8List package;
  late String sourceMissionId;
  final now = DateTime.utc(2026, 12, 8, 4);
  const originalKey = 'attachments/origin/photo.png';
  final imageBytes = Uint8List.fromList(List.generate(64, (index) => index));

  MissionService serviceForTest(AppDatabase db, AttachmentStore files) {
    final repository = DriftMissionRepository(db, clock: () => now);
    return MissionService(
      repository,
      clock: () => now,
      attachments: AttachmentCoordinator(
        referencedKeys: repository.referencedAttachmentKeys,
        files: AttachmentFileService(store: files, picker: _Picker()),
      ),
    );
  }

  Future<void> seedSessionForTest(AppDatabase db, String id) async {
    final session = await DriftSessionStore(db, clock: () => now).create(id);
    await session.append('session_created', {'id': id, 'title': id});
    await session.append('message_added', {'id': '$id-message', 'text': id});
    await session.close();
  }

  setUp(() async {
    source = AppDatabase(executor: NativeDatabase.memory());
    target = AppDatabase(executor: NativeDatabase.memory());
    sourceFiles = _Files();
    targetFiles = _Files();
    resources = _Resources();
    archives = _Archives();
    sourceMissions = serviceForTest(source, sourceFiles);
    targetMissions = serviceForTest(target, targetFiles);

    await createMissionForTest(
      sourceMissions,
      title: '源任务',
      scheduledDate: '2026-11-02',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 20,
    );
    sourceMissionId =
        (await sourceMissions.reader.findAllDetails()).single.mission.id;
    await sourceFiles.writeNew(originalKey, imageBytes);
    final records = DriftRecordRepository(
      source,
      materials: DriftMissionRepository(source),
    );
    await records.saveRecord(
      const RecordDraft(
        id: 'photo',
        type: ContentType.image,
        source: ContentSource.fileSystem,
        attachmentStorageKey: originalKey,
        attachmentFileName: '原图.png',
      ),
      missionId: sourceMissionId,
    );
    await source
        .into(source.appSettings)
        .insert(
          AppSettingsCompanion.insert(
            key: 'memory.extraction.enabled',
            value: '1',
            updatedAt: now.millisecondsSinceEpoch,
          ),
        );
    await seedSessionForTest(source, 'source-session');

    await createMissionForTest(
      targetMissions,
      title: '本机任务',
      scheduledDate: '2026-11-03',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 10,
    );
    await target
        .into(target.appSettings)
        .insert(
          AppSettingsCompanion.insert(
            key: 'assistant_permission_mode',
            value: 'full',
            updatedAt: now.millisecondsSinceEpoch,
          ),
        );
    await seedSessionForTest(target, 'target-session');

    package = await DatabaseBackupService(
      database: source,
      readAttachment: sourceFiles.read,
      attachments: sourceMissions.attachments,
    ).createScoped(const BackupScope());
    restorer = DatabaseBackupRestorer(
      database: target,
      files: targetFiles,
      attachments: targetMissions.attachments,
      localResources: resources,
      developmentArchives: archives,
    );
  });

  tearDown(() async {
    await sourceMissions.dispose();
    await targetMissions.dispose();
    await source.close();
    await target.close();
  });

  test('只选 assistant 时业务表、业务设置键与业务附件保持本机原值', () async {
    final preview = await restorer.prepareRestore(package);
    expect(preview.formatVersion, BackupManifestV3.formatVersion);
    expect(
      preview.replaceable,
      containsAll({BackupSection.business, BackupSection.assistant}),
    );

    await restorer.restore(preview, {BackupSection.assistant});

    final missions = await targetMissions.reader.findAllDetails();
    expect(missions.single.mission.title, '本机任务');
    final sessions = await target.select(target.assistantSessions).get();
    expect(sessions.map((row) => row.id), ['source-session']);
    final targetSession = await DriftSessionStore(target).listConversations();
    expect(targetSession.map((item) => item.id), ['source-session']);
    final settings = await target.select(target.appSettings).get();
    expect(
      settings.map((row) => (row.key, row.value)),
      unorderedEquals([('assistant_permission_mode', 'full')]),
    );
    // 业务未选中，本次备份中的业务附件不写盘，业务行也不重映射。
    expect(targetFiles.values, isEmpty);
    expect(resources.appliedSections, {BackupSection.assistant});
  });

  test('只选 business 时任务与业务设置按备份替换，会话与本机设置保留', () async {
    final preview = await restorer.prepareRestore(package);

    await restorer.restore(preview, {BackupSection.business});

    final missions = await targetMissions.reader.findAllDetails();
    expect(missions.single.mission.title, '源任务');
    final sessions = await target.select(target.assistantSessions).get();
    expect(sessions.map((row) => row.id), ['target-session']);
    final settings = await target.select(target.appSettings).get();
    expect(
      settings.map((row) => (row.key, row.value)),
      unorderedEquals([
        ('assistant_permission_mode', 'full'),
        ('memory.extraction.enabled', '1'),
      ]),
    );
    // 附件换新键并重映射：原键不覆盖，新键保存原始字节。
    final references = await DriftMissionRepository(
      target,
    ).referencedAttachmentKeys();
    expect(references, hasLength(1));
    expect(references.single, isNot(originalKey));
    expect(targetFiles.values[references.single], imageBytes);
    expect(resources.appliedSections, {BackupSection.business});
  });

  test('同一预览只能消费一次，重复恢复被拒绝', () async {
    final preview = await restorer.prepareRestore(package);
    await restorer.restore(preview, {BackupSection.business});

    await expectLater(
      restorer.restore(preview, {BackupSection.business}),
      throwsStateError,
    );
  });
}

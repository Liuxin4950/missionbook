import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/data/backup/backup_manifest.dart';

final _fingerprint = 'a' * 64;

BackupManifestV3 _sample() => BackupManifestV3(
  schemaVersion: 21,
  schemaFingerprint: _fingerprint,
  exportedAt: DateTime.utc(2026, 12, 8),
  scope: const BackupScope(
    assistant: AssistantScope(
      mode: AssistantScopeMode.folders,
      folders: {'工作'},
      includeReadableLog: false,
    ),
    development: DevelopmentScope(includeSettings: true),
  ),
  sections: const [
    BackupSectionInfo(
      section: BackupSection.business,
      entry: 'database.json',
      rows: {'missions': 12, 'records': 30},
      bytes: 1234,
    ),
    BackupSectionInfo(
      section: BackupSection.assistant,
      entry: 'database.json',
      rows: {'assistant_sessions': 4, 'assistant_session_records': 96},
    ),
    BackupSectionInfo(
      section: BackupSection.assistantReadable,
      entry: 'assistant-conversations.json',
    ),
    BackupSectionInfo(
      section: BackupSection.developmentSettings,
      entry: 'local-resources.json#developmentSettings',
    ),
    BackupSectionInfo(
      section: BackupSection.developmentSessions,
      entry: 'development/manifest.json',
      sessions: 3,
      bytes: 2048,
    ),
    BackupSectionInfo(
      section: BackupSection.assistantSettings,
      entry: 'local-resources.json#assistantSettings',
    ),
    BackupSectionInfo(
      section: BackupSection.localPreferences,
      entry: 'local-resources.json#localPreferences',
    ),
  ],
  attachments: [
    BackupAttachmentInfo(
      key: 'attachments/owner/id.png',
      bytes: 1024,
      sha256: _fingerprint,
    ),
  ],
);

Map<String, Object?> _jsonOf(BackupManifestV3 manifest) => manifest.toJson();

void main() {
  test('v3 清单编码后可严格解码并保留分区、条数与附件', () {
    final json = _jsonOf(_sample());
    expect(json['format'], 'mission-book-backup');
    expect(json['formatVersion'], 3);
    expect(json['databaseVersion'], 21);
    expect(json['credentialPolicy'], 'excluded');
    expect(json['excludes'], contains('credentials'));
    final sectionJson = (json['sections'] as List)
        .cast<Map<String, Object?>>();
    final developmentJson = sectionJson.firstWhere(
      (section) => section['name'] == 'developmentSessions',
    );
    expect(developmentJson['sessions'], 3);
    expect(developmentJson['bytes'], 2048);

    final decoded = BackupManifestV3.fromJson(json);

    expect(decoded.schemaVersion, 21);
    expect(decoded.schemaFingerprint, _fingerprint);
    expect(decoded.exportedAt, DateTime.utc(2026, 12, 8));
    expect(decoded.sections, hasLength(7));
    expect(decoded.sections.first.section, BackupSection.business);
    expect(decoded.sections.first.rows, {'missions': 12, 'records': 30});
    expect(decoded.sections.first.bytes, 1234);
    final development = decoded.sections.firstWhere(
      (section) => section.section == BackupSection.developmentSessions,
    );
    expect(development.sessions, 3);
    expect(development.bytes, 2048);
    expect(decoded.attachments, hasLength(1));
    expect(decoded.attachments.single.key, 'attachments/owner/id.png');
    expect(decoded.attachments.single.sha256, _fingerprint);
    // 导出范围不写入包；解码时按实际分区重建开发开关。
    expect(decoded.scope.development.includeSettings, isTrue);
    expect(decoded.scope.development.includeSessionLogs, isTrue);
    expect(decoded.scope.business, isTrue);
  });

  test('缺少结构指纹或版本不受支持时拒绝', () {
    final missingFingerprint = _jsonOf(_sample())..remove('schemaFingerprint');
    expect(
      () => BackupManifestV3.fromJson(missingFingerprint),
      throwsFormatException,
    );

    final wrongVersion = _jsonOf(_sample())..['formatVersion'] = 2;
    expect(
      () => BackupManifestV3.fromJson(wrongVersion),
      throwsFormatException,
    );
  });

  test('未知分区名与重复分区被拒绝', () {
    final unknown = _jsonOf(_sample());
    (unknown['sections'] as List)[0] = {
      'name': 'secrets',
      'entry': 'database.json',
    };
    expect(() => BackupManifestV3.fromJson(unknown), throwsFormatException);

    final duplicate = _jsonOf(_sample());
    (duplicate['sections'] as List)[1] = {
      'name': 'business',
      'entry': 'database.json',
    };
    expect(() => BackupManifestV3.fromJson(duplicate), throwsFormatException);
  });

  test('单条目超过分区上限或附件校验无效时拒绝', () {
    final oversized = BackupManifestV3(
      schemaVersion: 21,
      schemaFingerprint: _fingerprint,
      exportedAt: DateTime.utc(2026, 12, 8),
      scope: const BackupScope(),
      sections: const [
        BackupSectionInfo(
          section: BackupSection.business,
          entry: 'database.json',
          bytes: maxBackupDatabaseBytes + 1,
        ),
      ],
      attachments: const [],
    );
    expect(() => oversized.toJson(), throwsFormatException);

    final badAttachment = _jsonOf(_sample());
    ((badAttachment['attachments'] as List).single as Map)['sha256'] = 'x';
    expect(
      () => BackupManifestV3.fromJson(badAttachment),
      throwsFormatException,
    );

    final oversizedAttachment = _jsonOf(_sample());
    ((oversizedAttachment['attachments'] as List).single as Map)['bytes'] =
        maxBackupAttachmentBytes + 1;
    expect(
      () => BackupManifestV3.fromJson(oversizedAttachment),
      throwsFormatException,
    );
  });

  test('总条目数超过上限时在写入前拒绝', () {
    final manifest = BackupManifestV3(
      schemaVersion: 21,
      schemaFingerprint: _fingerprint,
      exportedAt: DateTime.utc(2026, 12, 8),
      scope: const BackupScope(),
      sections: const [
        BackupSectionInfo(
          section: BackupSection.business,
          entry: 'database.json',
        ),
      ],
      attachments: [
        for (var i = 0; i < maxBackupEntries; i++)
          BackupAttachmentInfo(
            key: 'attachments/owner/a$i.png',
            bytes: 1,
            sha256: _fingerprint,
          ),
      ],
    );
    expect(() => manifest.toJson(), throwsFormatException);
  });

  test('开发条目只接受 manifest 与单层会话 ZIP，拒绝路径穿越', () {
    expect(
      () => validateBackupEntryName('development/manifest.json'),
      returnsNormally,
    );
    expect(
      () => validateBackupEntryName('development/sessions/s1.zip'),
      returnsNormally,
    );
    expect(
      () => validateBackupEntryName('development/evil.json'),
      throwsFormatException,
    );
    expect(
      () => validateBackupEntryName('development/sessions/nested/s1.zip'),
      throwsFormatException,
    );
    expect(
      () => validateBackupEntryName('development/sessions/../s1.zip'),
      throwsFormatException,
    );
    expect(
      () => validateBackupEntryName('development/sessions/s1.txt'),
      throwsFormatException,
    );
  });

  test('分区条目必须指向该分区约定入口', () {
    final wrongEntry = _jsonOf(_sample());
    ((wrongEntry['sections'] as List)[2] as Map)['entry'] =
        'local-resources.json#assistantSettings';
    expect(
      () => BackupManifestV3.fromJson(wrongEntry),
      throwsFormatException,
    );
  });
}
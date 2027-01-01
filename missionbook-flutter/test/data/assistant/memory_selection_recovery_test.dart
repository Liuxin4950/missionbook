import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_assistant_knowledge_repository.dart';
import 'package:mission_book/domain/entities/assistant_knowledge.dart';

void main() {
  test('重启后按已确认的编号和版本忘记，清除正文和来源，旧版本不能覆盖', () async {
    final directory = await Directory.systemTemp.createTemp(
      'missionbook-memory-',
    );
    final file = File('${directory.path}/test.sqlite');
    var db = AppDatabase(executor: NativeDatabase(file));
    var repository = DriftAssistantKnowledgeRepository(db);
    Future<void> reopen() async {
      await repository.close();
      await db.close();
      db = AppDatabase(executor: NativeDatabase(file));
      repository = DriftAssistantKnowledgeRepository(db);
    }

    try {
      final created = await repository.upsertNote(
        scopeKind: KnowledgeScopeKind.personal,
        title: '读书习惯',
        contentMd: '清晨读书',
        origin: NoteOrigin.userStated,
        actor: KnowledgeActor.userStated,
        sourceRefs: ['session:one'],
        operationId: 'save',
      );
      await reopen();
      final forgotten = await repository.forgetNote(
        id: created.noteId,
        expectedRevision: created.revision,
        actor: KnowledgeActor.userStated,
        operationId: 'forget',
      );
      expect(forgotten.status, 'forgotten');
      await reopen();
      final row = await db.select(db.assistantNotes).getSingle();
      expect(row.forgotten, true);
      expect(row.title, isEmpty);
      expect(row.contentMd, isEmpty);
      expect(row.sourceRefsJson, '[]');
      expect(await repository.listNotes(), isEmpty);
      await expectLater(
        repository.upsertNote(
          scopeKind: KnowledgeScopeKind.personal,
          title: '读书习惯',
          contentMd: '晚饭后读书',
          origin: NoteOrigin.aiObserved,
          actor: KnowledgeActor.aiAuto,
        ),
        throwsA(
          isA<KnowledgeConflictException>().having(
            (e) => e.code,
            'code',
            'forgotten_note',
          ),
        ),
      );
      await expectLater(
        repository.forgetNote(
          id: created.noteId,
          expectedRevision: created.revision,
          actor: KnowledgeActor.userStated,
        ),
        throwsA(
          isA<KnowledgeConflictException>().having(
            (e) => e.code,
            'code',
            'revision_conflict',
          ),
        ),
      );
    } finally {
      await repository.close();
      await db.close();
      await directory.delete(recursive: true);
    }
  });
}

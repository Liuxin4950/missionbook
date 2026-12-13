import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/notifications/proactive_notifications.dart';
import 'package:mission_book/data/notifications/proactive_preferences_store.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('proactive_preferences');
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  File fileOf(String name) => File('${directory.path}/$name');

  test('缺少文件时使用默认偏好', () async {
    final store = FileProactivePreferencesStore(fileOf('proactive_preferences.json'));
    await store.load();
    expect(store.value.systemNotificationsEnabled, isTrue);
    expect(store.value.quietStartHour, 23);
    expect(store.value.quietEndHour, 7);
    expect(store.value.cooldownMinutes, 30);
    expect(store.value.hourlyLimit, 2);
    expect(store.value.dailyLimit, 6);
  });

  test('保存后重新加载得到同一份偏好并广播变更', () async {
    final file = fileOf('proactive_preferences.json');
    final store = FileProactivePreferencesStore(file);
    var changes = 0;
    final subscription = store.changes.listen((_) => changes++);
    const next = ProactivePreferences(
      systemNotificationsEnabled: false,
      quietStartHour: 22,
      quietEndHour: 8,
      cooldownMinutes: 15,
      hourlyLimit: 1,
      dailyLimit: 3,
    );

    await store.save(next);

    expect(store.value.toJson(), next.toJson());
    final reopened = FileProactivePreferencesStore(file);
    await reopened.load();
    expect(reopened.value.toJson(), next.toJson());
    await Future<void>.delayed(Duration.zero);
    expect(changes, 1);
    await subscription.cancel();
  });

  test('损坏 JSON 回退默认并保留原件', () async {
    final file = fileOf('proactive_preferences.json');
    await file.writeAsString('{not json');
    final store = FileProactivePreferencesStore(file);

    await store.load();

    expect(store.value.toJson(), const ProactivePreferences().toJson());
    final backups = await directory
        .list()
        .where((entry) => entry.path.contains('.corrupt-'))
        .toList();
    expect(backups, hasLength(1));
    expect(await File(backups.single.path).readAsString(), '{not json');
  });
}
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/settings/appearance_settings.dart';
import 'package:mission_book/data/settings/local_settings_stores.dart';

void main() {
  test('原生存储写入后可由新实例读回', () async {
    final directory = await Directory.systemTemp.createTemp('theme_settings');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/page_theme.txt');
    final settings = createThemeSettings(preferencesFile: file);
    addTearDown(settings.dispose);
    await settings.load();
    await settings.select(ThemePreference.dark);
    expect(file.existsSync(), isTrue);
    final reloaded = createThemeSettings(preferencesFile: file);
    addTearDown(reloaded.dispose);
    await reloaded.load();
    expect(reloaded.preference, ThemePreference.dark);
  });
  test('读取已保存的深色选择', () async {
    final settings = ThemeSettings(
      read: () async => 'dark',
      write: (_) async {},
    );
    addTearDown(settings.dispose);
    await settings.load();
    expect(settings.preference, ThemePreference.dark);
    expect(settings.error, isNull);
  });

  test('未知或损坏的保存值回退为跟随系统', () async {
    final settings = ThemeSettings(
      read: () async => 'neon',
      write: (_) async {},
    );
    addTearDown(settings.dispose);
    await settings.load();
    expect(settings.preference, ThemePreference.system);
    expect(settings.error, isNull);
  });

  test('读取失败保留跟随系统并提示原因', () async {
    final settings = ThemeSettings(
      read: () async => throw StateError('io'),
      write: (_) async {},
    );
    addTearDown(settings.dispose);
    await settings.load();
    expect(settings.preference, ThemePreference.system);
    expect(settings.error, '无法读取外观设置，当前跟随系统');
  });

  test('保存成功后才切换到新选择', () async {
    String? saved;
    final settings = ThemeSettings(
      read: () async => saved,
      write: (value) async => saved = value,
    );
    addTearDown(settings.dispose);
    await settings.load();
    await settings.select(ThemePreference.light);
    expect(saved, 'light');
    expect(settings.preference, ThemePreference.light);
    expect(settings.error, isNull);
    expect(settings.saving, isFalse);
  });

  test('保存失败保留原选择并提示重试', () async {
    final settings = ThemeSettings(
      read: () async => 'light',
      write: (_) async => throw StateError('disk'),
    );
    addTearDown(settings.dispose);
    await settings.load();
    await settings.select(ThemePreference.dark);
    expect(settings.preference, ThemePreference.light);
    expect(settings.error, '外观设置未保存，请重试');
    expect(settings.saving, isFalse);
  });

  test('切换期间重复选择不会并发保存', () async {
    var writes = 0;
    final settings = ThemeSettings(
      read: () async => null,
      write: (_) async {
        writes++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      },
    );
    addTearDown(settings.dispose);
    await settings.load();
    final first = settings.select(ThemePreference.dark);
    final second = settings.select(ThemePreference.light);
    await Future.wait([first, second]);
    expect(writes, 1);
    expect(settings.preference, ThemePreference.dark);
  });
}

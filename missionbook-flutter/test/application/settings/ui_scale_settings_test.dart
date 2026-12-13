import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/settings/appearance_settings.dart';

void main() {
  test('三档比例系数为 0.9 / 1.0 / 1.1', () {
    expect(UiScalePreference.small.factor, .9);
    expect(UiScalePreference.medium.factor, 1.0);
    expect(UiScalePreference.high.factor, 1.1);
  });

  test('首次使用默认中档', () async {
    final settings = UiScaleSettings(
      read: () async => null,
      write: (_) async {},
    );
    addTearDown(settings.dispose);
    await settings.load();
    expect(settings.preference, UiScalePreference.medium);
    expect(settings.factor, 1.0);
    expect(settings.error, isNull);
  });

  test('读取已保存的比例', () async {
    final settings = UiScaleSettings(
      read: () async => 'high',
      write: (_) async {},
    );
    addTearDown(settings.dispose);
    await settings.load();
    expect(settings.preference, UiScalePreference.high);
    expect(settings.factor, 1.1);
    expect(settings.error, isNull);
  });

  test('未知或损坏的保存值回退中档', () async {
    final settings = UiScaleSettings(
      read: () async => 'huge',
      write: (_) async {},
    );
    addTearDown(settings.dispose);
    await settings.load();
    expect(settings.preference, UiScalePreference.medium);
    expect(settings.error, isNull);
  });

  test('读取失败保留中档并提示原因', () async {
    final settings = UiScaleSettings(
      read: () async => throw StateError('io'),
      write: (_) async {},
    );
    addTearDown(settings.dispose);
    await settings.load();
    expect(settings.preference, UiScalePreference.medium);
    expect(settings.error, '无法读取界面比例设置，当前使用默认比例');
  });

  test('保存成功后才切换到新比例', () async {
    String? saved;
    final settings = UiScaleSettings(
      read: () async => saved,
      write: (value) async => saved = value,
    );
    addTearDown(settings.dispose);
    await settings.load();
    await settings.select(UiScalePreference.small);
    expect(saved, 'small');
    expect(settings.preference, UiScalePreference.small);
    expect(settings.factor, .9);
    expect(settings.error, isNull);
    expect(settings.saving, isFalse);
  });

  test('保存失败保留原比例并提示重试', () async {
    final settings = UiScaleSettings(
      read: () async => 'medium',
      write: (_) async => throw StateError('disk'),
    );
    addTearDown(settings.dispose);
    await settings.load();
    await settings.select(UiScalePreference.high);
    expect(settings.preference, UiScalePreference.medium);
    expect(settings.error, '界面比例设置未保存，请重试');
    expect(settings.saving, isFalse);
  });

  test('切换期间重复选择不会并发保存', () async {
    var writes = 0;
    final settings = UiScaleSettings(
      read: () async => null,
      write: (_) async {
        writes++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      },
    );
    addTearDown(settings.dispose);
    await settings.load();
    final first = settings.select(UiScalePreference.small);
    final second = settings.select(UiScalePreference.high);
    await Future.wait([first, second]);
    expect(writes, 1);
    expect(settings.preference, UiScalePreference.small);
  });
}

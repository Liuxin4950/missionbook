import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/settings/appearance_settings.dart';
import 'package:mission_book/data/settings/local_settings_stores.dart';

void main() {
  test('原生存储写入后可由新实例读回', () async {
    final directory = await Directory.systemTemp.createTemp(
      'ui_scale_settings',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/page_ui_scale.txt');
    final settings = createUiScaleSettings(preferencesFile: file);
    addTearDown(settings.dispose);
    await settings.load();
    expect(settings.preference, UiScalePreference.medium);
    await settings.select(UiScalePreference.small);
    expect(file.existsSync(), isTrue);
    final reloaded = createUiScaleSettings(preferencesFile: file);
    addTearDown(reloaded.dispose);
    await reloaded.load();
    expect(reloaded.preference, UiScalePreference.small);
  });
}

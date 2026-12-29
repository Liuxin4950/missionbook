import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mission_book/application/cloud/release_check.dart';
import 'package:mission_book/application/settings/device_settings_ports.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/cloud/missionbook_api.dart';
import 'package:mission_book/data/cloud/release_store_native.dart';
import 'package:mission_book/presentation/me/release_dialog.dart';

class _Device extends Fake implements AppDevice {
  @override
  Future<DeviceCapabilities> capabilities() async => const DeviceCapabilities(
    version: '4',
    platform: DevicePlatform.windows,
    architecture: 'x64',
    buildNumber: 20,
  );
}

class _Store extends Fake implements ReleaseStore {
  @override
  Future<bool> ignored(AvailableRelease release) async => true;
}

void main() {
  final server = Uri.parse('https://example.test');
  final bytes = utf8.encode('verified file');
  final hash = sha256.convert(bytes).toString();
  final record = {
    'platform': 'windows',
    'arch': 'x64',
    'channel': 'beta',
    'buildNumber': 21,
    'version': '4.1',
    'sha256': hash,
    'notes': '支持版本更新日志',
    'publishedAt': '2026-12-20T12:00:00Z',
    'downloadUrl': '$server/update.exe',
  };
  ReleaseManager manager({bool mandatory = false}) {
    final source = MissionBookApi(
      server,
      channel: 'beta',
      client: () => MockClient((request) async {
        expect(request.url.queryParameters['channel'], 'beta');
        final response = request.url.path.endsWith('/history')
            ? [
                record,
                {...record, 'buildNumber': 20, 'notes': ''},
              ]
            : {
                'updateAvailable': true,
                'release': {...record, if (mandatory) 'minimumBuild': 21},
              };
        return http.Response.bytes(utf8.encode(jsonEncode(response)), 200);
      }),
    );
    return ReleaseManager(source, _Store());
  }

  test('忽略只影响启动检查，强制升级优先，重复启动不弹窗', () async {
    final device = _Device();
    final optional = manager();
    expect(await optional.startup(device), isNull);
    expect(
      (await optional.check(await device.capabilities())).update?.buildNumber,
      21,
    );
    final required = manager(mandatory: true);
    expect((await required.startup(device))?.mandatory, true);
    expect(await required.startup(device), isNull);
  });

  test('错误摘要清理临时文件，可重试，缓存命中时重新校验', () async {
    final cache = await Directory.systemTemp.createTemp();
    addTearDown(() => cache.delete(recursive: true));
    var requests = 0;
    final store = NativeReleaseStore(
      server,
      'beta',
      cache: () async => cache,
      client: () => MockClient((request) async {
        requests++;
        expect(request.followRedirects, isFalse);
        return http.Response.bytes(requests == 1 ? [1] : bytes, 200);
      }),
    );
    final release = (await manager().check(
      await _Device().capabilities(),
    )).update!;
    final progress = <int>[];
    Future<void> download() =>
        store.download(release, (count, _) => progress.add(count));
    await expectLater(download(), throwsA(isA<UpdateFailure>()));
    final directory = Directory('${cache.path}/missionbook-updates');
    expect(await directory.list().isEmpty, true);
    await store.download(release, (_, _) => store.cancel());
    expect(await directory.list().isEmpty, true);
    await download();
    await download();
    expect(requests, 3);
    expect(progress.last, bytes.length);
    final file = await directory.list().single as File;
    await file.writeAsString('corrupt');
    await expectLater(store.install(release), throwsA(isA<UpdateFailure>()));
    await download();
    expect(requests, 4);
    expect(await file.readAsBytes(), bytes);
  });

  testWidgets('强制更新展示说明并阻止返回和忽略', (tester) async {
    final service = manager(mandatory: true);
    final release = await service.startup(_Device());
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light, home: const Scaffold()),
    );
    unawaited(
      showReleaseDialog(
        tester.element(find.byType(Scaffold)),
        service,
        release!,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('支持版本更新日志'), findsOneWidget);
    expect(find.text('忽略此版本'), findsNothing);
    expect(find.text('稍后'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('下载更新'), findsOneWidget);
  });

  testWidgets('日志展示历史版本、当前构建和缺失说明', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: ReleaseHistoryDialog(source: manager(), device: _Device()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('支持版本更新日志'), findsOneWidget);
    expect(find.textContaining('当前版本'), findsOneWidget);
    expect(find.text('此版本暂无更新说明'), findsOneWidget);
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mission_book/application/cloud/cloud_account_models.dart';
import 'package:mission_book/data/cloud/missionbook_api.dart';

void main() {
  test('模型配置接口传递凭据与版本，并支持开关和删除', () async {
    final requests = <http.Request>[];
    final api = MissionBookApi(
      Uri.parse('https://example.com'),
      channel: 'stable',
      client: () => MockClient((request) async {
        requests.add(request);
        final disabling =
            request.method == 'PATCH' &&
            (jsonDecode(request.body) as Map)['enabled'] == false;
        final payload = request.method == 'PUT'
            ? (jsonDecode(request.body) as Map)['payload']
            : null;
        return http.Response(
          jsonEncode({
            'enabled': !disabling,
            'version': disabling ? 3 : 2,
            'payload': payload,
          }),
          200,
        );
      }),
    );
    const payload = {
      'catalog': {'version': 1},
      'credentials': {'MISSIONBOOK_PROVIDER_TEST': 'test-key'},
    };
    await api.setModelConfigEnabled('token', true);
    final uploaded = await api.putModelConfig('token', 1, payload);
    await api.getModelConfig('token');
    final disabled = await api.setModelConfigEnabled('token', false);
    expect(uploaded.version, 2);
    expect(uploaded.payload, payload);
    expect(requests[0].url.path, '/api/v1/sync/model-config/settings');
    expect(jsonDecode(requests[0].body), {'enabled': true});
    expect(requests[1].url.path, '/api/v1/sync/model-config');
    expect(jsonDecode(requests[1].body), {
      'baseVersion': 1,
      'payload': payload,
    });
    expect(requests[2].method, 'GET');
    expect(requests[2].headers['Authorization'], 'Bearer token');
    expect(disabled.enabled, isFalse);
    expect(disabled.payload, isNull);
    expect(jsonDecode(requests[3].body), {'enabled': false});
  });

  test('模型配置错误和损坏响应不向异常泄露凭据', () async {
    const secret = 'sensitive-test-credential';
    final errorApi = MissionBookApi(
      Uri.parse('https://example.com'),
      channel: 'stable',
      client: () => MockClient(
        (_) async => http.Response(
          jsonEncode({'code': 'CONFLICT', 'message': secret}),
          409,
        ),
      ),
    );
    try {
      await errorApi.putModelConfig('token', 0, const {});
      fail('应返回版本冲突');
    } on CloudApiException catch (error) {
      expect(error.isConflict, isTrue);
      expect(error.toString(), isNot(contains(secret)));
    }

    final invalidApi = MissionBookApi(
      Uri.parse('https://example.com'),
      channel: 'stable',
      client: () =>
          MockClient((_) async => http.Response('{"key":"$secret"', 200)),
    );
    try {
      await invalidApi.getModelConfig('token');
      fail('应拒绝无效响应');
    } on FormatException catch (error) {
      expect(error.toString(), isNot(contains(secret)));
    }
  });
}

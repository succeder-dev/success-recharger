import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sf8x_recharge/api_client.dart';

void main() {
  test('reset requests only UID and selected assay', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final api = ApiClient('http://127.0.0.1:${server.port}');
    final received = server.first.then((r) async {
      expect(r.uri.path, '/reset/plan');
      expect(jsonDecode(await utf8.decoder.bind(r).join()), {
        'uid_hex': 'D1337E19',
        'assay': 'PT',
      });
      r.response.write('{}');
      await r.response.close();
    });
    await api.resetPlan('D1337E19', assay: Assay.pt);
    await received;
    api.close();
    await server.close(force: true);
  });
}

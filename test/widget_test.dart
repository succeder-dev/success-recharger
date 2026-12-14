import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sf8x_recharge/api_client.dart';
import 'package:sf8x_recharge/main.dart';

class FakeApi extends ApiClient {
  FakeApi() : super('http://unused');
  bool? confirmed;
  @override
  Future<Map<String, dynamic>> resetPlan(
    String uid, {
    required Assay assay,
  }) async => {
    'plan_id': 'p',
    'uid_hex': uid,
    'assay': assay.label,
    'writes': [
      for (final b in [13, 16, 17]) {'block': b, 'data_hex': '00' * 16},
    ],
    'sector_keys': [
      for (final s in [3, 4]) {'sector': s, 'key_a_hex': 'FFFFFFFFFFFF'},
    ],
  };
  @override
  Future<Map<String, dynamic>> rechargeConfirm(
    String p,
    String u,
    bool ok, {
    String? detail,
  }) async {
    confirmed = ok;
    return {};
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  for (final verify in [true, false]) {
    testWidgets('production reset verifies outcome $verify', (tester) async {
      const method = MethodChannel('sf8x/mifare');
      const events = EventChannel('sf8x/mifare/events');
      late MockStreamHandlerEventSink sink;
      final calls = <MethodCall>[];
      final api = FakeApi();
      binding.defaultBinaryMessenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(
          onListen: (_, s) {
            sink = s;
          },
        ),
      );
      binding.defaultBinaryMessenger.setMockMethodCallHandler(method, (
        c,
      ) async {
        calls.add(c);
        if (c.method == 'nfcAvailable') return true;
        if (c.method == 'writeBlocks') {
          return {
            'allOk': verify,
            'results': [
              for (final b in [13, 16, 17])
                {'block': b, 'ok': verify, 'readback': '00' * 16},
            ],
          };
        }
        return null;
      });
      await tester.pumpWidget(RechargeApp(api: api));
      await tester.pumpAndSettle();
      expect(find.text('Success Recharger'), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsNothing);
      await tester.ensureVisible(find.text('Start'));
      await tester.tap(find.text('Start'));
      await tester.pumpAndSettle();
      sink.success({'event': 'connected', 'uid': 'D1337E19'});
      await tester.pumpAndSettle();
      expect(api.confirmed, verify);
      expect(
        calls.where((c) => c.method == 'writeBlocks').single.arguments['uid'],
        'D1337E19',
      );
      expect(calls.where((c) => c.method == 'readBlocks'), isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      binding.defaultBinaryMessenger.setMockMethodCallHandler(method, null);
      binding.defaultBinaryMessenger.setMockStreamHandler(events, null);
    });
  }
}

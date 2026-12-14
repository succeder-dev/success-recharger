import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sf8x_recharge/mifare.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('sf8x/mifare');
  test(
    'only exact three-block reset reaches NFC and includes expected UID',
    () async {
      final calls = <MethodCall>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return {'allOk': true};
      });
      final nfc = Mifare();
      List<Map<String, dynamic>> ops(List<int> blocks) => [
        for (final b in blocks)
          {'block': b, 'key_a_hex': 'FFFFFFFFFFFF', 'data_hex': '00' * 16},
      ];
      for (final blocks in [
        [13],
        [13, 16, 16],
        [0, 16, 17],
        [13, 16, 18],
        <int>[],
      ]) {
        await expectLater(
          nfc.writeBlocks(ops(blocks), uid: 'D1337E19'),
          throwsA(isA<PlatformException>()),
        );
      }
      expect(calls, isEmpty);
      await nfc.writeBlocks(ops([13, 16, 17]), uid: 'D1337E19');
      expect(calls.single.arguments['uid'], 'D1337E19');
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    },
  );
}

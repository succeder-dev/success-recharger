import 'package:flutter/services.dart';

/// Dart wrapper over the native MIFARE Classic bridge (MainActivity.kt).
///
/// The native side keeps the tapped tag connected; these methods operate on
/// whatever tag is currently on the reader. If the tag is removed mid-operation
/// a PlatformException is thrown and the caller should ask the user to re-tap.
class Mifare {
  static const _method = MethodChannel('sf8x/mifare');
  static const _events = EventChannel('sf8x/mifare/events');

  Future<bool> nfcAvailable() async =>
      (await _method.invokeMethod<bool>('nfcAvailable')) ?? false;

  Future<void> startSession() => _method.invokeMethod('startSession');
  Future<void> stopSession() => _method.invokeMethod('stopSession');

  /// Stream of tag lifecycle events, e.g.
  /// {event: connected, uid: "D1337E19", sectorCount: 16, blockCount: 64}
  /// {event: incompatible|error, message: "..."}
  Stream<Map<String, dynamic>> get events => _events
      .receiveBroadcastStream()
      .map((e) => Map<String, dynamic>.from(e as Map));

  Future<Map<String, dynamic>> writeBlocks(
    List<Map<String, dynamic>> ops, {
    required String uid,
  }) async {
    // Validate the entire request before any native IO, including mixed plans.
    if (ops.length != 3 ||
        ops.map((op) => op['block']).toSet().length != ops.length ||
        ops.any((op) => !{13, 16, 17}.contains(op['block']))) {
      throw PlatformException(
        code: 'PROTECTED',
        message:
            'Counter reset permits only distinct writes to blocks 13, 16 and 17',
      );
    }
    final res = await _method.invokeMethod('writeBlocks', {
      'ops': ops,
      'uid': uid,
    });
    return Map<String, dynamic>.from(res as Map);
  }
}

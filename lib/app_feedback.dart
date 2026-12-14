import 'dart:async';

import 'package:flutter/services.dart';

enum FeedbackCue { read, server, write, noChange, error }

/// Best-effort Android audio. Feedback must never interrupt NFC or HTTP work.
/// Native playback handles spacing, coalescing, silent mode, and lifecycle.
class AppFeedback {
  static const _channel = MethodChannel('sf8x/feedback');
  bool _enabled = true;
  bool _disposed = false;

  bool get enabled => _enabled;

  void play(FeedbackCue cue) {
    if (_disposed || !_enabled) return;
    unawaited(_send('play', {'cue': cue.name}));
  }

  void setEnabled(bool enabled) {
    if (_disposed) return;
    _enabled = enabled;
    // Also cancel any sound already queued on Android when muting.
    unawaited(_send('setEnabled', {'enabled': enabled}));
  }

  void stop() => unawaited(_send('stop'));

  void dispose() {
    _disposed = true;
    stop();
  }

  Future<void> _send(String method, [Map<String, dynamic>? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      // An unavailable audio device must not change the operation's result.
    } on MissingPluginException {
      // The app's sound implementation is Android-only.
    }
  }
}

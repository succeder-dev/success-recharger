import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sf8x_recharge/app_feedback.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('sf8x/feedback');
  late List<MethodCall> calls;

  setUp(() {
    calls = [];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
  });

  tearDown(
    () =>
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
  );

  test(
    'mute cancels native pending sounds and blocks new cues until unmuted',
    () async {
      final feedback = AppFeedback();
      feedback.setEnabled(false);
      feedback.play(FeedbackCue.read);
      feedback.play(FeedbackCue.error);
      await Future<void>.delayed(Duration.zero);
      expect(calls.map((c) => c.method), ['setEnabled']);
      expect(calls.single.arguments, {'enabled': false});
      feedback.setEnabled(true);
      feedback.play(FeedbackCue.server);
      await Future<void>.delayed(Duration.zero);
      expect(calls.last.arguments, {'cue': 'server'});
    },
  );

  test(
    'disposal stops pending playback and prevents subsequent cues',
    () async {
      final feedback = AppFeedback();
      feedback.play(FeedbackCue.write);
      feedback.dispose();
      feedback.play(FeedbackCue.error);
      await Future<void>.delayed(Duration.zero);
      expect(calls.map((c) => c.method), ['play', 'stop']);
    },
  );

  for (final error in [
    PlatformException(code: 'AUDIO'),
    MissingPluginException(),
  ]) {
    test(
      '${error.runtimeType} never escapes optional audio playback',
      () async {
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (_) async => throw error,
        );
        final feedback = AppFeedback();
        feedback.play(FeedbackCue.read);
        feedback.setEnabled(false);
        feedback.dispose();
        // Unhandled async failures would fail this test.
        await Future<void>.delayed(Duration.zero);
      },
    );
  }
}

import 'dart:async';
import 'package:flutter/material.dart';
import 'api_client.dart';
import 'mifare.dart';

const kServerBaseUrl = String.fromEnvironment(
  'SF8X_SERVER_URL',
  defaultValue: 'https://api.example.com',
);
const kApiToken = String.fromEnvironment('SF8X_API_TOKEN');
void main() => runApp(const RechargeApp());

class RechargeApp extends StatelessWidget {
  const RechargeApp({super.key, this.api});
  final ApiClient? api;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Success Recharger',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF087E8B)),
      scaffoldBackgroundColor: const Color(0xFFF4F7FA),
    ),
    home: HomePage(api: api),
  );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.api});
  final ApiClient? api;
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final _nfc = Mifare();
  late final ApiClient _api;
  StreamSubscription<Map<String, dynamic>>? _subscription;
  Assay _assay = Assay.pt;
  bool _active = false, _busy = false;
  String _status = 'Ready to recharge';
  bool _success = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _api =
        widget.api ??
        ApiClient(
          kServerBaseUrl,
          authToken: kApiToken.isEmpty ? null : kApiToken,
        );
    _subscription = _nfc.events.listen((event) {
      if (!_active || _busy) return;
      if (event['event'] == 'connected') {
        unawaited(_reset(event['uid'] as String));
      } else {
        _update('Unable to read this card. Try again.');
      }
    }, onError: (_) => _update('NFC connection failed. Try again.'));
  }

  void _update(String text) {
    if (mounted) setState(() => _status = text);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _active = false;
      unawaited(_nfc.stopSession().catchError((_) {}));
      if (!_busy) _update('Ready to recharge');
    }
  }

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _success = false;
    });
    try {
      if (!await _nfc.nfcAvailable()) {
        _update('Enable NFC to continue.');
        return;
      }
      await _nfc.startSession();
      _active = true;
      _update('Hold your card against the phone');
    } catch (_) {
      _update('Unable to start NFC. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reset(String uid) async {
    setState(() {
      _busy = true;
      _success = false;
      _status = 'Recharging. Keep the card in place.';
    });
    String? planId;
    bool verified = false;
    try {
      final plan = await _api.resetPlan(uid, assay: _assay);
      planId = plan['plan_id'] as String;
      if (!_active || plan['uid_hex'] != uid || plan['assay'] != _assay.label) {
        throw const FormatException('Invalid reset plan');
      }
      final writes = (plan['writes'] as List).cast<Map<String, dynamic>>();
      final keys = (plan['sector_keys'] as List).cast<Map<String, dynamic>>();
      final ops = writes
          .map(
            (w) => <String, dynamic>{
              'block': w['block'],
              'data_hex': w['data_hex'],
              'key_a_hex': keys.firstWhere(
                (k) => k['sector'] == (w['block'] as int) ~/ 4,
              )['key_a_hex'],
            },
          )
          .toList();
      final response = await _nfc.writeBlocks(ops, uid: uid);
      final results = (response['results'] as List).cast<Map>();
      verified =
          response['allOk'] == true &&
          results.length == 3 &&
          ops.every(
            (op) => results.any(
              (r) =>
                  r['block'] == op['block'] &&
                  r['ok'] == true &&
                  r['readback'] == op['data_hex'],
            ),
          );
      if (mounted) setState(() => _success = verified);
      _update(
        verified
            ? 'Recharge complete'
            : 'Verification failed. Scan the card again.',
      );
    } on ApiException catch (e) {
      _update(
        e.status == 429
            ? 'Card recently recharged. Please try later.'
            : 'Server unavailable or access denied. Try again.',
      );
    } catch (_) {
      _update('Recharge interrupted. Scan the card again.');
    } finally {
      if (planId != null) {
        try {
          await _api.rechargeConfirm(planId, uid, verified);
        } catch (_) {
          if (verified) {
            _update('Recharge complete. Server confirmation pending.');
          }
        }
      }
      _active = false;
      try {
        await _nfc.stopSession();
      } catch (_) {}
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _subscription?.cancel();
    unawaited(_nfc.stopSession().catchError((_) {}));
    _api.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Success Recharger'), centerTitle: true),
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(28),
                  child: Image.asset(
                    'assets/logo.png',
                    width: 112,
                    height: 112,
                  ),
                ),
                const SizedBox(height: 32),
                Text(
                  'Recharge your card',
                  style: Theme.of(context).textTheme.headlineMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Select the card type, then tap Start.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 28),
                SegmentedButton<Assay>(
                  segments: Assay.values
                      .map((a) => ButtonSegment(value: a, label: Text(a.label)))
                      .toList(),
                  selected: {_assay},
                  onSelectionChanged: _busy || _active
                      ? null
                      : (s) => setState(() => _assay = s.single),
                ),
                const SizedBox(height: 32),
                if (_busy)
                  const CircularProgressIndicator()
                else
                  Icon(
                    _success
                        ? Icons.check_circle_outline
                        : Icons.contactless_outlined,
                    size: 48,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                const SizedBox(height: 18),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _status,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const SizedBox(height: 32),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _busy || _active ? null : _start,
                    child: const Padding(
                      padding: EdgeInsets.all(14),
                      child: Text('Start'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

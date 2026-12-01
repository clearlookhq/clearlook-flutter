import 'package:clearlook/clearlook.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(Clearlook.channel, (c) async {
      calls.add(c);
      return c.method == 'isOptedOut' ? false : null;
    });
  });

  test('init once, then track', () async {
    await Clearlook.init('pk_live_test', const ClearlookOptions(crashes: false));
    await Clearlook.init('pk_live_other');
    await Clearlook.track('order_placed', {'value': 5000, 'currency': 'NGN'});
    expect(calls.where((c) => c.method == 'init').length, 1);
    final init = calls.first.arguments as Map;
    expect(init['key'], 'pk_live_test');
    expect(init['wrapper'], 'flutter/$clearlookFlutterVersion');
    expect(calls.last.method, 'track');
    expect((calls.last.arguments as Map)['props'], {'value': 5000, 'currency': 'NGN'});
  });

  test('a missing native side never throws', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(Clearlook.channel, null);
    await Clearlook.track('x');
    expect(await Clearlook.isOptedOut(), false);
  });

  test('errors carry parsed frames', () async {
    await Clearlook.captureError(StateError('Basket is empty'), StackTrace.fromString('''
#0      Checkout.pay (package:shop/checkout.dart:42:7)
#1      _rootRun (dart:async/zone.dart:1399:13)
#2      Widget.build (package:flutter/src/widgets/framework.dart:10:2)'''));
    final a = calls.last.arguments as Map;
    expect(calls.last.method, 'captureError');
    expect(a['type'], 'dart');
    expect(a['exceptionType'], 'StateError');
    expect(a['fatal'], false);
    final frames = (a['frames'] as List).cast<Map>();
    expect(frames.length, 3);
    expect(frames[0], {'module': 'Checkout', 'function': 'pay', 'file': 'package:shop/checkout.dart', 'line': 42, 'in_app': true});
    expect(frames[1]['in_app'], false);
    expect(frames[2]['in_app'], false);
  });

  testWidgets('the observer records named screens, not dialogs', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      navigatorObservers: [ClearlookObserver()],
      routes: {'/': (_) => const Text('home'), '/checkout': (_) => const Text('checkout')},
    ));
    nav.currentState!.pushNamed('/checkout');
    await tester.pumpAndSettle();
    showDialog<void>(context: nav.currentContext!, builder: (_) => const Text('dialog'));
    await tester.pumpAndSettle();
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    final screens = calls.where((c) => c.method == 'screen').map((c) => (c.arguments as Map)['name']).toList();
    expect(screens, ['Home', '/checkout', 'Home']);
  });

  test('contact taps go to the native side, which keeps the channel only', () async {
    await Clearlook.contactTapped('https://wa.me/2348012345678');
    expect(calls.last.method, 'contact');
  });

  test('offset stacks from --split-debug-info builds keep the build ID and offsets', () {
    const t = '''*** *** *** *** *** *** *** *** *** *** *** *** *** *** *** ***
pid: 1234, tid: 5678, name 1.ui
os: android arch: arm64 comp: yes sim: no
build_id: '6a82acfb4d4b4b6c6fc1a4d9a3ac1d7e'
isolate_dso_base: 7b2b3d5000, vm_dso_base: 7b2b3d5000
isolate_instructions: 7b2b3dd000, vm_instructions: 7b2b3d8000
    #00 abs 0000007b2b6c8e9b virt 00000000002f3e9b _kDartIsolateSnapshotInstructions+0x2a0e9b
    #01 abs 0000007b2b5c1f47 _kDartIsolateSnapshotInstructions+0x199f47''';
    final f = parseStack(StackTrace.fromString(t));
    expect(f.length, 2);
    expect(f[0]['address'], '0x2f3e9b');
    expect(f[0]['image_uuid'], '6a82acfb-4d4b-4b6c-6fc1-a4d9a3ac1d7e');
    expect(f[0]['image_addr'], '0x0');
    expect(f[1]['address'], '0x1ecf47'); // from abs minus the base when virt is missing
  });
}

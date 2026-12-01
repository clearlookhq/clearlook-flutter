/// Clearlook for Flutter: who uses your app, where it breaks, and who taps to contact you.
///
/// ```dart
/// void main() async {
///   WidgetsFlutterBinding.ensureInitialized();
///   await Clearlook.init('pk_live_...');
///   runApp(MaterialApp(navigatorObservers: [ClearlookObserver()], home: Home()));
/// }
/// ```
///
/// No advertising ID and no device ID: a random install id that changes every day. Every call is
/// safe to make before init, and none of them can throw into your app.
library clearlook;

import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'src/stack.dart';

export 'src/stack.dart' show parseStack;

const String clearlookFlutterVersion = '0.0.1';

class ClearlookOptions {
  const ClearlookOptions({
    this.host,
    this.autoScreens = true,
    this.crashes = true,
    this.contactTaps = true,
    this.kidsMode = false,
    this.flushIntervalSec = 30,
    this.debug,
    this.hangThresholdMs = 2000,
    this.appPackage,
  });

  /// Your own server when you self-host.
  final String? host;
  final bool autoScreens;
  final bool crashes;
  final bool contactTaps;
  final bool kidsMode;
  final int flushIntervalSec;

  /// null: debug builds count as debug (kept out of the real numbers).
  final bool? debug;

  /// iOS only: a hang is the main thread blocked this long.
  final int hangThresholdMs;

  /// Your Dart package name, to mark which stack frames are your code (pubspec "name").
  final String? appPackage;

  Map<String, Object?> toMap() => {
        if (host != null) 'host': host,
        'autoScreens': autoScreens,
        'crashes': crashes,
        'contactTaps': contactTaps,
        'kidsMode': kidsMode,
        'flushIntervalSec': flushIntervalSec,
        if (debug != null) 'debug': debug,
        'hangThresholdMs': hangThresholdMs,
      };
}

class Clearlook {
  Clearlook._();

  @visibleForTesting
  static const MethodChannel channel = MethodChannel('dev.clearlook/sdk');

  static bool _started = false;
  static String? _appPackage;

  /// Starts Clearlook. Safe to call once; later calls are ignored.
  static Future<void> init(String key, [ClearlookOptions options = const ClearlookOptions()]) async {
    if (_started) return;
    _started = true;
    _appPackage = options.appPackage;
    await _call('init', {'key': key, 'options': options.toMap(), 'wrapper': 'flutter/$clearlookFlutterVersion'});
    if (options.crashes) _hookErrors();
  }

  static Future<void> track(String name, [Map<String, Object?>? props]) => _call('track', {'name': name, 'props': props});

  /// A screen, when the navigator observer can't see it (tabs, sheets, custom routers).
  static Future<void> screen(String name, [Map<String, Object?>? props]) => _call('screen', {'name': name, 'props': props});

  /// Link events to your own user id after login. Off unless you call it.
  static Future<void> identify(String userId) => _call('identify', {'userId': userId});

  static Future<void> reset() => _call('reset');

  static Future<void> setConsent({bool analytics = true, bool replay = false, bool identify = false}) =>
      _call('setConsent', {'analytics': analytics, 'replay': replay, 'identify': identify});

  static Future<void> optOut() => _call('optOut');
  static Future<void> optIn() => _call('optIn');

  static Future<bool> isOptedOut() async {
    try {
      return await channel.invokeMethod<bool>('isOptedOut') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// A handled error, with its stack.
  static Future<void> captureError(Object error, [StackTrace? stack, Map<String, Object?>? props]) =>
      _error(error, stack ?? StackTrace.current, fatal: false, props: props);

  static Future<void> addBreadcrumb(String message, [Map<String, Object?>? props]) =>
      _call('addBreadcrumb', {'message': message, 'props': props});

  static Future<void> purchase(double amount, String currency, String productId) =>
      _call('track', {'name': r'$purchase', 'props': {'amount': amount, 'currency': currency, 'product_id': productId, 'store': 'app'}});

  static Future<void> flush() => _call('flush');

  /// A deliberate native crash, to check setup. Works in debug builds only.
  static Future<void> testCrash() => _call('testCrash');

  /// Call before opening a contact link (wa.me, tel:, sms:, mailto:, t.me, m.me):
  /// Clearlook records the channel and the screen, never the number, address or text.
  static Future<void> contactTapped(String url) => _call('contact', {'url': url});

  static Future<void> _call(String method, [Map<String, Object?>? args]) async {
    try {
      await channel.invokeMethod<void>(method, args);
    } catch (e) {
      if (kDebugMode) debugPrint('Clearlook: $method ignored ($e)');
    }
  }

  static Future<void> _error(Object error, StackTrace stack, {required bool fatal, Map<String, Object?>? props}) {
    final type = error is Error || error is Exception ? error.runtimeType.toString() : 'Error';
    return _call('captureError', {
      'type': 'dart',
      'exceptionType': type,
      'message': error.toString(),
      'frames': parseStack(stack, appPackage: _appPackage),
      'fatal': fatal,
      'props': props,
    });
  }

  static void _hookErrors() {
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      _error(details.exception, details.stack ?? StackTrace.empty, fatal: !details.silent);
      previous?.call(details);
    };
    final platform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      _error(error, stack, fatal: true);
      return platform?.call(error, stack) ?? false;
    };
  }

  /// Runs [body] in a zone whose uncaught errors Clearlook reports (for older apps that don't use
  /// PlatformDispatcher.onError).
  static R? runGuarded<R>(R Function() body) =>
      runZonedGuarded(body, (e, s) => _error(e, s, fatal: true));
}

/// Records screens as the app navigates: add it to MaterialApp.navigatorObservers, or to
/// GoRouter(observers: [...]). A route's name is its settings.name (go_router passes the path name).
class ClearlookObserver extends RouteObserver<ModalRoute<dynamic>> {
  ClearlookObserver({this.nameOf});

  /// Your own naming, for routes without a name.
  final String? Function(Route<dynamic> route)? nameOf;

  String? _name(Route<dynamic>? r) {
    if (r == null || r is PopupRoute) return null; // dialogs and menus are not screens
    final n = nameOf?.call(r) ?? r.settings.name;
    if (n == null || n.isEmpty) return null;
    return n == '/' ? 'Home' : n;
  }

  void _show(Route<dynamic>? r) {
    final n = _name(r);
    if (n != null) Clearlook.screen(n);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    _show(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    _show(newRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    if (route is! PopupRoute) _show(previousRoute);
  }
}

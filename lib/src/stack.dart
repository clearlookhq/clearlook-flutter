/// Turns a Dart stack trace into the crash report's frames, innermost first.
///
///   #0      Checkout.pay (package:shop/checkout.dart:42:7)
///   #1      _rootRun (dart:async/zone.dart:1399:13)
List<Map<String, Object?>> parseStack(StackTrace? stack, {String? appPackage}) {
  if (stack == null) return const [];
  final out = <Map<String, Object?>>[];
  final re = RegExp(r'^#\d+\s+(.+?) \((.+?)(?::(\d+))?(?::(\d+))?\)$');
  for (final raw in stack.toString().split('\n')) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final m = re.firstMatch(line);
    if (m == null) continue;
    final fn = m.group(1)!;
    final file = m.group(2)!;
    var module = '';
    var function = fn;
    final dot = fn.lastIndexOf('.');
    if (dot > 0 && !fn.startsWith('<')) {
      module = fn.substring(0, dot);
      function = fn.substring(dot + 1);
    }
    final inApp = file.startsWith('package:')
        ? (appPackage == null
            ? !_notApp.any((p) => file.startsWith('package:$p/'))
            : file.startsWith('package:$appPackage/'))
        : false;
    out.add({
      'module': module,
      'function': function,
      'file': file,
      'line': int.tryParse(m.group(3) ?? '') ?? 0,
      'in_app': inApp,
    });
    if (out.length >= 200) break;
  }
  return out;
}

const _notApp = ['flutter', 'clearlook', 'go_router', 'provider', 'riverpod', 'bloc', 'flutter_bloc', 'dio', 'http'];

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:octo/watch/sandbox/sandbox_host.dart';

void main() {
  test('assets/sandbox/runtime.js can be inlined and uses the octoSandbox channel', () {
    final file = File('assets/sandbox/runtime.js');
    expect(file.existsSync(), isTrue, reason: 'run npm run build in tool/sandbox');
    final source = file.readAsStringSync();
    expect(source.codeUnits.every((c) => c < 0x80), isTrue, reason: 'ASCII only');
    expect(source.toLowerCase().contains('</script'), isFalse);
    expect(source.contains('<!--'), isFalse);
    expect(source, contains(SandboxHost.channelName));
    expect(source, contains('__sandboxReceive'));
    expect(source.contains('flutter_inappwebview'), isFalse, reason: 'old bridge removed');
    expect(source.length, lessThan(1024 * 1024));
  });
}

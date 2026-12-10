import 'package:flutter_test/flutter_test.dart';
import 'package:virtualmousemobile/push/push_links.dart';

void main() {
  test('support links open Support', () {
    for (final l in ['/support', 'support', '/support/', ' /support ']) {
      expect(parsePushLink(l).kind, PushLinkKind.support, reason: l);
    }
  });

  test('connect links open the connect screen', () {
    for (final l in ['/connect', 'connect', '/connect/', ' /connect ']) {
      expect(parsePushLink(l).kind, PushLinkKind.connect, reason: l);
    }
  });

  test('deebugs.com pages open in the browser', () {
    final t = parsePushLink('https://deebugs.com/mouse');
    expect(t.kind, PushLinkKind.web);
    expect(t.uri.toString(), 'https://deebugs.com/mouse');
    expect(
      parsePushLink('https://mouse.deebugs.com/privacy').kind,
      PushLinkKind.web,
    );
  });

  test('home, unknown, foreign and plain http links open Home', () {
    for (final l in [
      '',
      '/',
      '/nope',
      'https://evil.com/x',
      'http://deebugs.com/mouse',
      'https://deebugs.com.evil.com/',
    ]) {
      expect(parsePushLink(l).kind, PushLinkKind.home, reason: l);
    }
  });
}

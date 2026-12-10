import 'dart:typed_data';

import 'package:virtualmousemobile/push/local_notifier.dart';
import 'package:virtualmousemobile/push/push_messaging.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('only https picture links are used', () {
    expect(
      pushImageUrl('https://ops.deebugs.com/r/a.png'),
      'https://ops.deebugs.com/r/a.png',
    );
    expect(pushImageUrl('http://ops.deebugs.com/r/a.png'), isNull);
    expect(pushImageUrl(null), isNull);
  });

  test('a picture loads only from a 200 image response', () async {
    final png = Uint8List.fromList([137, 80, 78, 71]);
    final ok = MockClient(
      (_) async =>
          http.Response.bytes(png, 200, headers: {'content-type': 'image/png'}),
    );
    expect(await loadPushPicture('https://x/a.png', client: ok), png);
    final html = MockClient(
      (_) async =>
          http.Response('<html>', 200, headers: {'content-type': 'text/html'}),
    );
    expect(await loadPushPicture('https://x/a.png', client: html), isNull);
    final missing = MockClient((_) async => http.Response('', 404));
    expect(await loadPushPicture('https://x/a.png', client: missing), isNull);
    final broken = MockClient((_) async => throw Exception('offline'));
    expect(await loadPushPicture('https://x/a.png', client: broken), isNull);
    expect(await loadPushPicture(null, client: ok), isNull);
  });

  test('every push shows the full-colour app icon, a picture as a big picture', () {
    final withPic = pushDetails(Uint8List.fromList([1, 2, 3])).android!;
    expect(withPic.styleInformation, isA<BigPictureStyleInformation>());
    expect(withPic.icon, pushSmallIcon);
    expect(withPic.color, pushAccentColor);
    final plain = pushDetails(null).android!;
    expect(plain.styleInformation, isNull);
    for (final d in [withPic, plain]) {
      expect(d.largeIcon, isA<DrawableResourceAndroidBitmap>());
      expect((d.largeIcon! as DrawableResourceAndroidBitmap).data, pushLargeIcon);
    }
  });

  test('a data-only push takes its text and picture from the data', () {
    final m = FirebasePushMessaging.map(
      const RemoteMessage(
        messageId: 'm1',
        data: {
          'title': 'Hi',
          'body': 'There',
          'id': 'al_1',
          'image': 'https://ops.deebugs.com/r/a.png',
        },
      ),
    );
    expect(m.title, 'Hi');
    expect(m.body, 'There');
    expect(m.imageUrl, 'https://ops.deebugs.com/r/a.png');
    expect(m.data['id'], 'al_1');
    final sys = FirebasePushMessaging.map(
      const RemoteMessage(
        notification: RemoteNotification(title: 'T', body: 'B'),
        data: {'id': 'al_2'},
      ),
    );
    expect(sys.title, 'T');
    expect(sys.imageUrl, isNull);
    final insecure = FirebasePushMessaging.map(
      const RemoteMessage(data: {'title': 'x', 'image': 'http://x/a.png'}),
    );
    expect(insecure.imageUrl, isNull);
  });
}

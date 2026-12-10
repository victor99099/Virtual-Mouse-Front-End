import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:virtualmousemobile/push/push_router.dart';

void main() {
  testWidgets('a support link opens the support screen from home', (tester) async {
    await tester.pumpWidget(const GetMaterialApp(home: Scaffold(body: Text('home'))));
    final done = openPushLink('/support');
    await tester.pumpAndSettle();
    await done;
    await tester.pumpAndSettle();
    expect(find.text('home'), findsNothing);
  });
}

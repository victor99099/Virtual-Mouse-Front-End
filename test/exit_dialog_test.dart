import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virtualmousemobile/Views/Widgets/ExitDialog.dart';

void main() {
  testWidgets('Back asks first; Cancel stays, Exit closes the app', (tester) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call.method);
      return null;
    });
    await tester.pumpWidget(const MaterialApp(home: ExitGuard(child: Scaffold(body: Text('home')))));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Exit Virtual Mouse?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('exit_cancel')));
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    expect(calls, isNot(contains('SystemNavigator.pop')));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('exit_confirm')));
    await tester.pumpAndSettle();
    expect(calls, contains('SystemNavigator.pop'));
  });
}

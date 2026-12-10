import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

Future<bool> confirmExit(BuildContext context) async {
  final exit = await showDialog<bool>(
    context: context,
    builder: (context) {
      final green = Theme.of(context).primaryColor;
      return AlertDialog(
        title: const Text('Exit Virtual Mouse?'),
        content: const Text('Are you sure you want to close the app?'),
        actions: [
          TextButton(
            key: const Key('exit_cancel'),
            style: TextButton.styleFrom(foregroundColor: green),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('exit_confirm'),
            style: TextButton.styleFrom(foregroundColor: green),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Exit'),
          ),
        ],
      );
    },
  );
  return exit ?? false;
}

class ExitGuard extends StatelessWidget {
  const ExitGuard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await confirmExit(context)) await SystemNavigator.pop();
      },
      child: child,
    );
  }
}

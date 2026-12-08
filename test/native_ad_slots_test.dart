import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeAdWidget extends StatefulWidget {
  final String ad;
  final List<String> log;
  const FakeAdWidget({super.key, required this.ad, required this.log});

  @override
  State<FakeAdWidget> createState() => _FakeAdWidgetState();
}

class _FakeAdWidgetState extends State<FakeAdWidget> {
  static final Set<String> live = {};
  bool duplicate = false;

  @override
  void initState() {
    super.initState();
    duplicate = !live.add(widget.ad);
    widget.log.add('init ${widget.ad}');
  }

  @override
  void dispose() {
    live.remove(widget.ad);
    widget.log.add('dispose ${widget.ad}');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Text(duplicate ? 'DUPLICATE ${widget.ad}' : 'ad ${widget.ad}');
}

class Harness extends StatefulWidget {
  final bool keyed;
  final List<String> log;
  const Harness({super.key, required this.keyed, required this.log});

  @override
  State<Harness> createState() => HarnessState();
}

class HarnessState extends State<Harness> {
  bool ad1 = false;
  bool ad2 = false;

  void load({bool? first, bool? second}) => setState(() {
        ad1 = first ?? ad1;
        ad2 = second ?? ad2;
      });

  Key? k(String v) => widget.keyed ? ValueKey(v) : null;

  Widget mode(String name) => SizedBox(key: k('mode-$name'), height: 100);

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ListView(
        children: [
          mode('touchpad'),
          mode('joystick'),
          if (ad1)
            Padding(
                key: k('native-ad-1'),
                padding: const EdgeInsets.all(8),
                child: FakeAdWidget(ad: 'one', log: widget.log)),
          mode('pointer'),
          mode('presentation'),
          if (ad2)
            Padding(
                key: k('native-ad-2'),
                padding: const EdgeInsets.all(8),
                child: FakeAdWidget(ad: 'two', log: widget.log)),
        ],
      ),
    );
  }
}

void main() {
  setUp(() => _FakeAdWidgetState.live.clear());

  testWidgets('keyed: ad 1 inserted after ad 2 keeps ad 2 state', (t) async {
    final log = <String>[];
    final key = GlobalKey<HarnessState>();
    await t.pumpWidget(Harness(key: key, keyed: true, log: log));
    key.currentState!.load(second: true);
    await t.pump();
    final stateBefore = t.state(find.byType(FakeAdWidget));
    key.currentState!.load(first: true);
    await t.pump();
    expect(find.textContaining('DUPLICATE'), findsNothing);
    expect(log, ['init two', 'init one']);
    final twoState = t.state(find.byWidgetPredicate(
        (w) => w is FakeAdWidget && w.ad == 'two'));
    expect(identical(twoState, stateBefore), isTrue);
  });

  testWidgets('unkeyed control: the same order recreates ad 2', (t) async {
    final log = <String>[];
    final key = GlobalKey<HarnessState>();
    await t.pumpWidget(Harness(key: key, keyed: false, log: log));
    key.currentState!.load(second: true);
    await t.pump();
    key.currentState!.load(first: true);
    await t.pump();
    expect(log.where((e) => e == 'init two').length, 2);
  });

  testWidgets('keyed: ad 1 first, then ad 2 and any order work', (t) async {
    final log = <String>[];
    final key = GlobalKey<HarnessState>();
    await t.pumpWidget(Harness(key: key, keyed: true, log: log));
    key.currentState!.load(first: true);
    await t.pump();
    key.currentState!.load(second: true);
    await t.pump();
    key.currentState!.load(first: false);
    await t.pump();
    expect(find.textContaining('DUPLICATE'), findsNothing);
    expect(log.where((e) => e == 'init two').length, 1);
  });

  test('MainScreen keys every child of the mode list', () {
    final src = File('lib/Views/MainScreen/MainScreen.dart').readAsStringSync();
    for (final k in [
      'mode-touchpad',
      'mode-joystick',
      'mode-pointer',
      'mode-presentation',
      'native-ad-1',
      'native-ad-2',
    ]) {
      expect(src.contains("ValueKey('$k')"), isTrue, reason: k);
    }
    expect(src.contains('nativeAd != null'), isTrue);
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/ui/widgets/route_shown.dart';

class _Probe extends StatefulWidget {
  const _Probe(this.source);

  final Stream<int> Function() source;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with RouteShownState<_Probe> {
  Stream<int>? _values;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _values ??= whileShown(widget.source);
  }

  @override
  Widget build(BuildContext context) =>
      StreamBuilder<int>(stream: _values, builder: (_, snap) => Text('value ${snap.data}'));
}

void main() {
  testWidgets('a covered screen stops listening and reads once when shown again', (tester) async {
    var listens = 0;
    var cancels = 0;
    late StreamController<int> current;
    Stream<int> source() {
      listens++;
      current = StreamController<int>(onCancel: () => cancels++);
      scheduleMicrotask(() => current.add(listens * 10));
      return current.stream;
    }

    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(navigatorKey: navigator, home: _Probe(source)));
    await tester.pumpAndSettle();
    expect(listens, 1);
    expect(find.text('value 10'), findsOneWidget);

    navigator.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('editor'))),
    );
    await tester.pumpAndSettle();
    expect(cancels, 1, reason: 'the covered list stops listening');

    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(listens, 2, reason: 'one fresh read when the list shows again');
    expect(find.text('value 20'), findsOneWidget);
  });
}

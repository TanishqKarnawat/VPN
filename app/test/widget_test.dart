/// App-shell smoke test: the five tabs render and switching works. Pumped
/// against the real [StrataApp] with mocked SharedPreferences — no core, no
/// network (bootstrap() lives in main(), not in the widget).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:strata/main.dart';
import 'package:strata/store.dart';

void main() {
  testWidgets('app shell renders the five tabs and switches between them',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(prefs);
    addTearDown(state.dispose);

    await tester.pumpWidget(StrataApp(state: state));
    await tester.pump();

    // The bottom bar carries exactly the five destinations.
    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(
      bar.destinations
          .whereType<NavigationDestination>()
          .map((d) => d.label)
          .toList(),
      ['Home', 'Nodes', 'Feeds', 'Live', 'Logs'],
    );

    // Home is on top; each other tab builds without throwing.
    for (final label in ['Nodes', 'Feeds', 'Live', 'Logs']) {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
    }

    // Back to Home: the connect control is present again.
    await tester.tap(find.text('Home').last);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
  });
}

/// App-shell smoke test: the five tabs render and switching works. Pumped
/// against the real [StrataApp] with mocked SharedPreferences — no core, no
/// network (bootstrap() lives in main(), not in the widget).
library;

import 'dart:convert';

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

  test('import, pin and return to Auto preserve the selector choice', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(prefs);
    addTearDown(state.dispose);

    await state.addFromLinks('socks5://127.0.0.1:1080#Local');
    final node = state.allNodes.single;
    Map selector() {
      final config = jsonDecode(state.buildCurrentConfigJson()!) as Map;
      return (config['outbounds'] as List).first as Map;
    }

    expect(state.selectedNode, isNull);
    expect(selector()['default'], 'auto');
    await state.selectNode(node.id);
    expect(prefs.getString('selectedNode'), node.id);
    expect(selector()['default'], startsWith('Local#'));
    await state.selectNode(null);
    expect(prefs.getString('selectedNode'), isNull);
    expect(selector()['default'], 'auto');
  });

  test('switchToSystemProxyAndConnect disables TUN and enables system proxy',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(prefs);
    addTearDown(state.dispose);

    await state.updateSettings(
      state.settings.copyWith(tunEnabled: true, systemProxyEnabled: false),
    );
    await state.switchToSystemProxyAndConnect();
    expect(state.settings.tunEnabled, isFalse);
    expect(state.settings.systemProxyEnabled, isTrue);
  });

  test('AppState.dispose is idempotent', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(prefs);
    state.dispose();
    state.dispose();
  });
}

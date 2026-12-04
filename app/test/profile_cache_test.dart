import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:strata/models.dart';
import 'package:strata/parser.dart';
import 'package:strata/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('cached nodes survive restart and failed refresh', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final profile = Profile(id: 'test', name: 'Test', url: 'bad://offline');
    final empty = Profile(id: 'empty', name: 'Empty', url: 'bad://offline');
    final node = parseShareLink(
      'vless://00000000-0000-0000-0000-000000000001@'
      '203.0.113.10:443?encryption=none&security=none&type=tcp#Cached',
    )!;
    await prefs.setStringList('profiles', [
      jsonEncode(profile.toJson()),
      jsonEncode(empty.toJson()),
    ]);
    await prefs.setInt('activeProfile', 0);
    await prefs.setStringList('profileNodes:test', [jsonEncode(node.toJson())]);

    final reopened = AppState(prefs);
    expect(reopened.allNodes.map((n) => n.name), contains('Cached'));
    await reopened.bootstrap();
    expect(reopened.allNodes.map((n) => n.name), contains('Cached'));
    await reopened.setActiveProfile(1);
    expect(reopened.allNodes, isEmpty);
    await reopened.setActiveProfile(0);
    expect(reopened.allNodes.map((n) => n.name), contains('Cached'));
    reopened.dispose();
  });
}

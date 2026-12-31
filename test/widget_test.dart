import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:werewolf_flutter/main.dart';

void main() {
  testWidgets('landing page shows entry actions', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const WerewolfApp());
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('landing_host_button')), findsOneWidget);
    expect(find.byKey(const Key('landing_player_button')), findsOneWidget);
    expect(find.byKey(const ValueKey('landing_bg_slate')), findsOneWidget);
  });

  testWidgets('landing page can switch style and disable stylized mode', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'ww_landing_stylized': '1',
      'ww_landing_style': 'leather',
    });
    await tester.pumpWidget(const WerewolfApp());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('landing_bg_leather')), findsOneWidget);

    SharedPreferences.setMockInitialValues({
      'ww_landing_stylized': '0',
      'ww_landing_style': 'slate',
    });
    await tester.pumpWidget(const WerewolfApp(key: ValueKey('simple')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('landing_bg_slate')), findsNothing);
    expect(find.text('我是上帝'), findsOneWidget);
    expect(find.text('我是玩家'), findsOneWidget);
  });
}

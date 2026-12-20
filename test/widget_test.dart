import 'package:flutter_test/flutter_test.dart';

import 'package:werewolf_flutter/main.dart';

void main() {
  testWidgets('landing page shows entry actions', (WidgetTester tester) async {
    await tester.pumpWidget(const WerewolfApp());

    expect(find.text('狼人杀'), findsOneWidget);
    expect(find.text('我是上帝'), findsOneWidget);
    expect(find.text('我是玩家'), findsOneWidget);
  });
}
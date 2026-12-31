import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:werewolf_flutter/main.dart';

void main() {
  testWidgets('landing page shows entry actions', (WidgetTester tester) async {
    await tester.pumpWidget(const WerewolfApp());

    expect(
      find.byKey(const Key('landing_host_button')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('landing_player_button')),
      findsOneWidget,
    );
  });
}

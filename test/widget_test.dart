import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aniflix/state/home_state.dart';
import 'package:aniflix/theme/material_theme.dart';

void main() {
  testWidgets('AppMaterialTheme and HomeState smoke test', (WidgetTester tester) async {
    final homeState = HomeState();
    expect(homeState.movies, isEmpty);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppMaterialTheme.lightTheme(),
        darkTheme: AppMaterialTheme.darkTheme(),
        home: const Scaffold(
          body: Center(child: Text('AniFlix Windows')),
        ),
      ),
    );

    expect(find.text('AniFlix Windows'), findsOneWidget);
  });
}

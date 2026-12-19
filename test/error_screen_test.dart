import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aniflix/screens/attention/error_screen.dart';

void main() {
  testWidgets('ErrorScreen renders error details and action buttons', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: ErrorScreen(error: 'Sample error'),
      ),
    );

    expect(find.text('Ups!'), findsOneWidget);
    expect(find.text('Telah terjadi crash'), findsOneWidget);
    expect(find.text('Sample error'), findsOneWidget);
    expect(find.text('Reload aplikasi'), findsOneWidget);
    expect(find.text('Laporkan error ke developer'), findsOneWidget);
  });
}

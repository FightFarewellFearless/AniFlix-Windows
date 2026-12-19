import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aniflix/constants/app_config.dart';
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

  group('AppConfig.buildComics1AuthCookieParams', () {
    test('returns null when auth is empty or whitespace', () {
      expect(
        AppConfig.buildComics1AuthCookieParams(
          'https://softkomik.app',
          auth: '   ',
        ),
        isNull,
      );
    });

    test('builds URL-encoded tokkey cookie params for non-empty auth', () {
      final params = AppConfig.buildComics1AuthCookieParams(
        'https://softkomik.app',
        auth: ' Bearer test.token+value ',
      );
      expect(params, isNotNull);
      expect(params!['name'], equals('tokkey'));
      expect(
        params['value'],
        equals(Uri.encodeComponent('Bearer test.token+value')),
      );
      expect(params['url'], equals('https://softkomik.app'));
      expect(params['path'], equals('/'));
      expect(params['secure'], isTrue);
    });
  });
}

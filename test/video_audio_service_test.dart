import 'package:aniflix/screens/watch_read/audio_settings_dialog.dart';
import 'package:aniflix/services/video_audio_service.dart';
import 'package:aniflix/theme/material_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _buildDialogLauncher({
  required ThemeData theme,
  AudioEnhancementMode initialMode = AudioEnhancementMode.filmDialogue,
  AudioEnhancementMode defaultMode = AudioEnhancementMode.filmDialogue,
  double initialVolume = 100.0,
  Future<void> Function(AudioEnhancementMode mode)? onModeChanged,
  Future<void> Function(double volume)? onVolumeChanged,
}) {
  return MaterialApp(
    theme: theme,
    home: Scaffold(
      body: Builder(
        builder: (context) {
          return Center(
            child: ElevatedButton(
              onPressed: () {
                showAudioSettingsDialog(
                  context,
                  initialMode: initialMode,
                  defaultMode: defaultMode,
                  initialVolume: initialVolume,
                  onModeChanged: onModeChanged ?? (_) async {},
                  onVolumeChanged: onVolumeChanged ?? (_) async {},
                );
              },
              child: const Text('Buka Audio'),
            ),
          );
        },
      ),
    ),
  );
}

void main() {
  group('VideoAudioService', () {
    test('clampVolume clamps values to 0..200', () {
      expect(VideoAudioService.clampVolume(-25), 0.0);
      expect(VideoAudioService.clampVolume(0), 0.0);
      expect(VideoAudioService.clampVolume(100), 100.0);
      expect(VideoAudioService.clampVolume(150.5), 150.5);
      expect(VideoAudioService.clampVolume(200), 200.0);
      expect(VideoAudioService.clampVolume(350), 200.0);
    });

    test('parseMode handles valid, invalid, null values and fallback', () {
      expect(
        VideoAudioService.parseMode('off'),
        AudioEnhancementMode.off,
      );
      expect(
        VideoAudioService.parseMode('film_dialogue'),
        AudioEnhancementMode.filmDialogue,
      );
      expect(
        VideoAudioService.parseMode('night_mode'),
        AudioEnhancementMode.nightMode,
      );
      expect(
        VideoAudioService.parseMode('unknown',
            fallback: AudioEnhancementMode.filmDialogue),
        AudioEnhancementMode.filmDialogue,
      );
      expect(
        VideoAudioService.parseMode(null,
            fallback: AudioEnhancementMode.nightMode),
        AudioEnhancementMode.nightMode,
      );
      expect(
        VideoAudioService.parseMode('  film_dialogue  '),
        AudioEnhancementMode.filmDialogue,
      );
    });

    test('serializeMode round-trips with parseMode', () {
      for (final mode in AudioEnhancementMode.values) {
        final serialized = VideoAudioService.serializeMode(mode);
        expect(VideoAudioService.parseMode(serialized), mode);
      }
    });

    test('mpvAudioFilter and shouldNormalizeDownmix return expected config', () {
      expect(VideoAudioService.mpvAudioFilter(AudioEnhancementMode.off), '');
      expect(
        VideoAudioService.mpvAudioFilter(AudioEnhancementMode.filmDialogue),
        'lavfi=[dynaudnorm=f=150:g=15:p=0.9:m=10]',
      );
      expect(
        VideoAudioService.mpvAudioFilter(AudioEnhancementMode.nightMode),
        'lavfi=[dynaudnorm=f=100:g=11:p=0.85:m=15,alimiter=limit=0.92]',
      );

      expect(
        VideoAudioService.shouldNormalizeDownmix(AudioEnhancementMode.off),
        isFalse,
      );
      expect(
        VideoAudioService.shouldNormalizeDownmix(
            AudioEnhancementMode.filmDialogue),
        isTrue,
      );
      expect(
        VideoAudioService.shouldNormalizeDownmix(
            AudioEnhancementMode.nightMode),
        isTrue,
      );
    });
  });

  group('showAudioSettingsDialog', () {
    for (final entry in <String, ThemeData>{
      'light': AppMaterialTheme.lightTheme(),
      'dark': AppMaterialTheme.darkTheme(),
    }.entries) {
      testWidgets('controls work properly in ${entry.key} theme',
          (tester) async {
        final modes = <AudioEnhancementMode>[];
        final volumes = <double>[];

        await tester.pumpWidget(
          _buildDialogLauncher(
            theme: entry.value,
            initialMode: AudioEnhancementMode.filmDialogue,
            defaultMode: AudioEnhancementMode.filmDialogue,
            initialVolume: 100.0,
            onModeChanged: (m) async => modes.add(m),
            onVolumeChanged: (v) async => volumes.add(v),
          ),
        );

        await tester.tap(find.text('Buka Audio'));
        await tester.pumpAndSettle();

        expect(find.text('Pengaturan Audio'), findsOneWidget);
        expect(find.text('Status: Normalisasi Film'), findsOneWidget);
        expect(find.text('Volume: 100%'), findsOneWidget);

        await tester.tap(find.text('Normal'));
        await tester.pumpAndSettle();
        expect(modes.last, AudioEnhancementMode.off);
        expect(find.text('Status: Normal'), findsOneWidget);

        await tester.tap(find.text('Malam'));
        await tester.pumpAndSettle();
        expect(modes.last, AudioEnhancementMode.nightMode);
        expect(find.text('Status: Mode Malam'), findsOneWidget);

        await tester.tap(find.text('Film'));
        await tester.pumpAndSettle();
        expect(modes.last, AudioEnhancementMode.filmDialogue);
        expect(find.text('Status: Normalisasi Film'), findsOneWidget);

        await tester.tap(find.widgetWithText(ChoiceChip, '150%'));
        await tester.pumpAndSettle();
        expect(volumes.last, 150.0);
        expect(find.text('Volume: 150% (Boost)'), findsOneWidget);

        await tester.tap(find.widgetWithText(ChoiceChip, '200%'));
        await tester.pumpAndSettle();
        expect(volumes.last, 200.0);
        expect(find.text('Volume: 200% (Boost)'), findsOneWidget);

        await tester.tap(find.text('Malam'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Reset Default'));
        await tester.pumpAndSettle();
        expect(modes.last, AudioEnhancementMode.filmDialogue);
        expect(volumes.last, 100.0);
        expect(find.text('Status: Normalisasi Film'), findsOneWidget);
        expect(find.text('Volume: 100%'), findsOneWidget);

        await tester.tap(find.text('Selesai'));
        await tester.pumpAndSettle();
        expect(find.text('Pengaturan Audio'), findsNothing);
      });
    }

    testWidgets('shows error banner when onModeChanged throws', (tester) async {
      await tester.pumpWidget(
        _buildDialogLauncher(
          theme: AppMaterialTheme.darkTheme(),
          onModeChanged: (_) async {
            throw Exception('filter gagal');
          },
        ),
      );

      await tester.tap(find.text('Buka Audio'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Malam'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Gagal menerapkan filter audio:'),
        findsOneWidget,
      );
      expect(find.text('Status: Normalisasi Film'), findsOneWidget);
    });

    testWidgets('closes with Escape key', (tester) async {
      await tester.pumpWidget(
        _buildDialogLauncher(
          theme: AppMaterialTheme.lightTheme(),
        ),
      );

      await tester.tap(find.text('Buka Audio'));
      await tester.pumpAndSettle();
      expect(find.text('Pengaturan Audio'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Pengaturan Audio'), findsNothing);
    });
  });
}

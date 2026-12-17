import 'package:aniflix/models/subtitle_settings.dart';
import 'package:aniflix/services/subtitle_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SubtitleParser', () {
    test('parses SRT subtitles in chronological order', () {
      const srt = '''
1
00:00:01,000 --> 00:00:03,500
Halo dunia

2
00:00:04,000 --> 00:00:06,000
Baris kedua
''';
      final items = SubtitleParser.parseSubtitles(srt);
      expect(items.length, 2);
      expect(items[0].startTime, closeTo(1.0, 0.001));
      expect(items[0].endTime, closeTo(3.5, 0.001));
      expect(items[0].text, 'Halo dunia');
      expect(items[1].text, 'Baris kedua');
    });

    test('parses ASS dialogue lines and strips style tags', () {
      const ass = '''
[Script Info]
Title: Test

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:05.00,0:00:08.50,Default,,0,0,0,,{\\i1}Halo{\\i0}\\NDunia
Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,Pertama, dengan koma
''';
      final items = SubtitleParser.parseSubtitles(ass);
      expect(items.length, 2);
      // Sorted chronologically
      expect(items[0].startTime, closeTo(1.0, 0.01));
      expect(items[0].text, 'Pertama, dengan koma');
      expect(items[1].startTime, closeTo(5.0, 0.01));
      expect(items[1].endTime, closeTo(8.5, 0.01));
      expect(items[1].text, 'Halo\nDunia');
    });
  });

  group('SubtitleSettings', () {
    test('clamps values to valid ranges and round-trips JSON', () {
      const base = SubtitleSettings();
      final modified = base.copyWith(
        fontSize: 99,
        textColorValue: 0xFFFFEB3B,
        backgroundOpacity: -0.5,
        bottomMargin: 300,
        isBold: false,
        hasShadowOutline: false,
        delaySeconds: 45,
      );

      expect(modified.fontSize, 40.0);
      expect(modified.backgroundOpacity, 0.0);
      expect(modified.bottomMargin, 160.0);
      expect(modified.delaySeconds, 30.0);

      final restored = SubtitleSettings.fromJson(modified.toJson());
      expect(restored.fontSize, 40.0);
      expect(restored.textColorValue, 0xFFFFEB3B);
      expect(restored.backgroundOpacity, 0.0);
      expect(restored.bottomMargin, 160.0);
      expect(restored.isBold, false);
      expect(restored.hasShadowOutline, false);
      // Delay is intentionally per-session and defaults to 0.0 on restore
      expect(restored.delaySeconds, 0.0);
    });
  });
}

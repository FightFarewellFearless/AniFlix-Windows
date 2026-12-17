import 'dart:convert';
import 'dart:typed_data';

class SubtitleItem {
  final double startTime;
  final double endTime;
  final String text;

  const SubtitleItem({
    required this.startTime,
    required this.endTime,
    required this.text,
  });
}

class SubtitleParser {
  static final RegExp _reBlock = RegExp(
    r'(?:\d+\s+)?((?:\d{1,2}:)?\d{2}:\d{2}[.,]\d{3})\s+(?:-->|--&gt;)\s+((?:\d{1,2}:)?\d{2}:\d{2}[.,]\d{3})[^\n\r]*\s+([\s\S]*?)(?=\s*(?:\d+\s+)?(?:\d{1,2}:)?\d{2}:\d{2}[.,]\d{3}|$)',
  );
  static final RegExp _reTags = RegExp(r'\{[^}]*\}|<\/?[^>]+>');
  static final RegExp _reAssNl = RegExp(r'\\N');

  static String decodeSubtitleBuffer(Uint8List bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return utf8.decode(bytes.sublist(3), allowMalformed: true);
    }
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      return _decodeUtf16Le(bytes.sublist(2));
    }

    int nullByteCount = 0;
    final sampleSize = bytes.length < 100 ? bytes.length : 100;
    for (int i = 0; i < sampleSize; i++) {
      if (bytes[i] == 0) nullByteCount++;
    }
    if (sampleSize > 0 && nullByteCount > sampleSize * 0.2) {
      return _decodeUtf16Le(bytes);
    }

    return utf8.decode(bytes, allowMalformed: true);
  }

  static String _decodeUtf16Le(Uint8List bytes) {
    final codeUnits = <int>[];
    for (int i = 0; i + 1 < bytes.length; i += 2) {
      codeUnits.add(bytes[i] | (bytes[i + 1] << 8));
    }
    return String.fromCharCodes(codeUnits);
  }

  static double _toSec(String t) {
    if (t.isEmpty) return 0;
    final parts = t.trim().replaceAll(',', '.').split('.');
    final timePart = parts[0];
    final msPart = parts.length > 1 ? parts[1] : '0';
    final timeUnits = timePart.split(':').map((e) => int.tryParse(e) ?? 0).toList();

    double seconds = 0;
    if (timeUnits.length == 3) {
      seconds = timeUnits[0] * 3600 + timeUnits[1] * 60 + timeUnits[2].toDouble();
    } else if (timeUnits.length == 2) {
      seconds = timeUnits[0] * 60 + timeUnits[1].toDouble();
    } else if (timeUnits.length == 1) {
      seconds = timeUnits[0].toDouble();
    }

    final msFormatted = msPart.padRight(3, '0').substring(0, 3);
    final ms = (int.tryParse(msFormatted) ?? 0) / 1000.0;
    return seconds + ms;
  }

  static List<SubtitleItem> parseSubtitles(String raw) {
    final List<SubtitleItem> res = [];
    for (final m in _reBlock.allMatches(raw)) {
      double start = _toSec(m.group(1) ?? '');
      double end = _toSec(m.group(2) ?? '');
      final rawText = m.group(3) ?? '';
      final lines = rawText.split(RegExp(r'\r?\n'));
      final cleanLines = <String>[];

      for (var line in lines) {
        line = line.trim();
        final upper = line.toUpperCase();
        if (upper.startsWith('WEBVTT') ||
            upper.startsWith('NOTE') ||
            upper.startsWith('X-TIMESTAMP')) {
          continue;
        }
        line = line
            .replaceAll(RegExp(r'WEBVTT', caseSensitive: false), '')
            .replaceAll(_reAssNl, ' ')
            .replaceAll(_reTags, '')
            .replaceAll('&nbsp;', ' ')
            .replaceAll('&amp;', '&')
            .replaceAll('&lt;', '<')
            .replaceAll('&gt;', '>')
            .replaceAll(r'\h', ' ')
            .trim();

        if (line.isNotEmpty) {
          cleanLines.add(line);
        }
      }

      final finalTxt = cleanLines.join('\n');
      if (finalTxt.isNotEmpty) {
        if (start > end) {
          if (start - end > 30000) {
            final diff = start - end;
            final hoursToSubtract = (diff / 3600).round();
            start = start - hoursToSubtract * 3600;
          } else {
            start = (end - 3).clamp(0.0, double.infinity);
          }
        }
        if (end - start > 10) {
          end = start + 4;
        }
        res.add(SubtitleItem(startTime: start, endTime: end, text: finalTxt));
      }
    }
    if (res.isEmpty && raw.contains('Dialogue:')) {
      res.addAll(_parseAssSubtitles(raw));
    }
    res.sort((a, b) => a.startTime.compareTo(b.startTime));
    return res;
  }

  static List<SubtitleItem> _parseAssSubtitles(String raw) {
    final res = <SubtitleItem>[];
    final lines = raw.split(RegExp(r'\r?\n'));
    int startIdx = 1;
    int endIdx = 2;
    int textIdx = 9;

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.startsWith('Format:')) {
        final cols = line
            .substring('Format:'.length)
            .split(',')
            .map((e) => e.trim().toLowerCase())
            .toList();
        final s = cols.indexOf('start');
        final e = cols.indexOf('end');
        final t = cols.indexOf('text');
        if (s >= 0 && e >= 0 && t >= 0) {
          startIdx = s;
          endIdx = e;
          textIdx = t;
        }
        continue;
      }
      if (!line.startsWith('Dialogue:')) continue;
      final body = line.substring('Dialogue:'.length).trimLeft();
      final parts = <String>[];
      int pos = 0;
      for (int i = 0; i < textIdx; i++) {
        final comma = body.indexOf(',', pos);
        if (comma == -1) break;
        parts.add(body.substring(pos, comma).trim());
        pos = comma + 1;
      }
      if (parts.length < textIdx) continue;
      parts.add(body.substring(pos));

      final start = _toSec(parts[startIdx]);
      final end = _toSec(parts[endIdx]);
      final cleanText = parts[textIdx]
          .replaceAll(RegExp(r'\\N|\\n'), '\n')
          .replaceAll(_reTags, '')
          .replaceAll(r'\h', ' ')
          .trim();
      if (cleanText.isNotEmpty && end > start) {
        res.add(SubtitleItem(startTime: start, endTime: end, text: cleanText));
      }
    }
    return res;
  }

  static String _formatTime(double seconds) {
    final h = (seconds ~/ 3600);
    final m = ((seconds % 3600) ~/ 60);
    final s = (seconds % 60).floor();
    final ms = ((seconds % 1) * 1000).floor();
    String pad(int num, [int size = 2]) => num.toString().padLeft(size, '0');
    return '${pad(h)}:${pad(m)}:${pad(s)}.${pad(ms, 3)}';
  }

  static String stringifySubtitles(List<SubtitleItem> items) {
    final blocks = <String>[];
    for (int i = 0; i < items.length; i++) {
      final item = items[i];
      final encodedText = item.text
          .replaceAll('&', '&amp;')
          .replaceAll('<', '&lt;')
          .replaceAll('>', '&gt;');
      blocks.add(
        '${i + 1}\n${_formatTime(item.startTime)} --> ${_formatTime(item.endTime)}\n$encodedText',
      );
    }
    return 'WEBVTT\n\n${blocks.join('\n\n')}';
  }
}

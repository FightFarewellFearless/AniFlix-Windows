import 'dart:convert';
import 'package:http/http.dart' as http;

class TranslateResult {
  final String text;
  final String src;

  const TranslateResult({required this.text, required this.src});
}

/// Lightweight Google Translate client equivalent to npm `googletrans`.
class TranslateService {
  static Future<TranslateResult> translate(
    String text, {
    String to = 'id',
    String from = 'auto',
  }) async {
    if (text.trim().isEmpty) {
      return TranslateResult(text: text, src: from);
    }

    final uri = Uri.https('translate.googleapis.com', '/translate_a/single', {
      'client': 'gtx',
      'sl': from,
      'tl': to,
      'dt': 't',
      'q': text,
    });

    final response = await http.get(
      uri,
      headers: {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
      },
    ).timeout(const Duration(seconds: 20));

    if (response.statusCode != 200) {
      throw Exception('Translation request failed (${response.statusCode})');
    }

    final List<dynamic> data = jsonDecode(response.body) as List<dynamic>;
    final sentences = data[0] as List<dynamic>? ?? const [];
    final buffer = StringBuffer();
    for (final s in sentences) {
      if (s is List && s.isNotEmpty && s[0] != null) {
        buffer.write(s[0].toString());
      }
    }
    final detectedSrc = (data.length > 2 && data[2] is String) ? data[2] as String : from;
    return TranslateResult(text: buffer.toString(), src: detectedSrc);
  }
}

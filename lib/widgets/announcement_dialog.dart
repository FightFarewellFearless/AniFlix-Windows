import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

class AnnouncementChecker {
  static bool _checked = false;

  static Future<void> checkAndShow(BuildContext context) async {
    if (_checked) return;
    _checked = true;
    try {
      final res = await http
          .get(
            Uri.parse(
              'https://raw.githubusercontent.com/FightFarewellFearless/AniFlix/refs/heads/master/Announcement.md',
            ),
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return;
      final text = res.body.trim();
      if (text.isEmpty || !context.mounted) return;

      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text(
            'Pemberitahuan',
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 22),
          ),
          content: SizedBox(
            width: 520,
            height: 380,
            child: Markdown(
              data: text,
              onTapLink: (_, href, _) {
                if (href != null) {
                  launchUrl(Uri.parse(href), mode: LaunchMode.externalApplication);
                }
              },
            ),
          ),
          actions: [
            FilledButton.icon(
              onPressed: () => Navigator.of(ctx).pop(),
              icon: const Icon(Icons.close),
              label: const Text('Tutup'),
            ),
          ],
        ),
      );
    } catch (_) {}
  }
}

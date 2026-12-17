import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../widgets/social_buttons.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static const List<(String, String)> _packages = [
    ('Flutter Desktop (Windows)', '3.x SDK'),
    ('media_kit & libmpv', 'Native Video Playback'),
    ('webview_windows', 'Edge WebView2 Integration'),
    ('sqflite_common_ffi', 'SQLite Desktop Storage'),
    ('provider', 'Reactive State Management'),
    ('http & html', 'Networking & DOM Scraping'),
    ('encrypt & crypto', 'OpenSSL/CryptoJS Decryption'),
    ('archive', 'CBZ Zip Archive Extraction'),
    ('window_manager', 'Desktop Fullscreen & Window API'),
    ('file_picker & path_provider', 'Windows File System Access'),
    ('flutter_markdown_plus', 'Changelog & Announcement Rendering'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tentang AniFlix'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Image.asset(
                      'assets/app_icon.png',
                      width: 112,
                      height: 112,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'AniFlix for Windows',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Versi v2.2.0 Beta (Flutter Desktop Build 15)',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Aplikasi streaming Anime Series, Anime Movie, Film/Series, pembaca Komik (CBZ/Online), serta pembaca Novel berbahasa Indonesia — dibangun ulang secara natif untuk Windows.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 18),
                  const Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      JoinDiscordButton(),
                      GithubButton(),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.code_rounded),
                      title: const Text('Repositori & Komunitas'),
                      subtitle: const Text('github.com/FightFarewellFearless/AniFlix'),
                      trailing: const Icon(Icons.open_in_new),
                      onTap: () => launchUrl(
                        Uri.parse('https://github.com/FightFarewellFearless/AniFlix'),
                        mode: LaunchMode.externalApplication,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Card(
                    child: ExpansionTile(
                      leading: const Icon(Icons.extension_outlined),
                      title: const Text('Teknologi & Pustaka yang Digunakan'),
                      children: _packages
                          .map(
                            (pkg) => ListTile(
                              dense: true,
                              title: Text(pkg.$1),
                              trailing: Text(
                                pkg.$2,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

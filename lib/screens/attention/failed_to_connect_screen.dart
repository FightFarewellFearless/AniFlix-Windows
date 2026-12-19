import 'package:aniflix/constants/app_info.dart';
import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../connect_screen.dart';

class FailedToConnectScreen extends StatelessWidget {
  const FailedToConnectScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.cloud_off_rounded,
                  size: 64,
                  color: Color(0xFFE57373),
                ),
                const SizedBox(height: 18),
                Text(
                  'Koneksi Gagal',
                  style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                Text(
                  'Tidak dapat terhubung ke server. Harap periksa koneksi internet Anda dan coba lagi.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 22),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF2979FF),
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                  ),
                  onPressed: () {
                    Navigator.of(context).pushReplacement(
                      MaterialPageRoute<void>(builder: (_) => const ConnectScreen()),
                    );
                  },
                  icon: const Icon(Icons.refresh, color: Colors.white),
                  label: const Text(
                    'Coba Lagi',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ),
                const SizedBox(height: 22),
                Text(
                  'Jika masalah berlanjut, laporkan di GitHub:',
                  style: theme.textTheme.bodySmall,
                ),
                TextButton(
                  onPressed: () => launchUrl(
                    Uri.parse('https://github.com/FightFarewellFearless/AniFlix/issues/new'),
                    mode: LaunchMode.externalApplication,
                  ),
                  child: const Text('Buat issue baru di GitHub'),
                ),
                const SizedBox(height: 6),
                Text(
                  'Atau bergabung dengan server Discord kami dengan mengklik tombol "Gabung Discord" di bawah.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                Text(
                  'Jika kamu menggunakan DNS, pastikan untuk tidak menggunakan DNS versi "keamanan" (jika ada).\nDNS yang disarankan: 1.1.1.1 atau 8.8.8.8',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _CreditButton(
                      color: isDark ? const Color(0xFF292929) : const Color(0xFFDBDBDB),
                      icon: FaIcon(FontAwesomeIcons.github, size: 24, color: theme.colorScheme.onSurface),
                      label: 'Open-Sourced on GitHub',
                      onTap: () => launchUrl(
                        Uri.parse('https://github.com/FightFarewellFearless/AniFlix'),
                        mode: LaunchMode.externalApplication,
                      ),
                    ),
                    const SizedBox(width: 16),
                    _CreditButton(
                      color: isDark ? const Color(0xFF292929) : const Color(0xFFDBDBDB),
                      icon: const FaIcon(FontAwesomeIcons.discord, size: 24, color: Color(0xFF7289D9)),
                      label: 'Gabung Discord',
                      onTap: () => launchUrl(
                        Uri.parse('https://discord.gg/sbTwxHb9NM'),
                        mode: LaunchMode.externalApplication,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Text(
                  AppInfo.displayVersion,
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CreditButton extends StatelessWidget {
  final Color color;
  final Widget icon;
  final String label;
  final VoidCallback onTap;

  const _CreditButton({
    required this.color,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Column(
            children: [
              icon,
              const SizedBox(height: 4),
              Text(label, style: Theme.of(context).textTheme.labelSmall),
            ],
          ),
        ),
      ),
    );
  }
}

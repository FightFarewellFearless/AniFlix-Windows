import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../state/app_overlays.dart';
import '../connect_screen.dart';

class ErrorScreen extends StatelessWidget {
  final Object error;
  final StackTrace? stackTrace;

  const ErrorScreen({
    super.key,
    required this.error,
    this.stackTrace,
  });

  Future<void> _reportToDev(BuildContext context) async {
    try {
      final configRaw = await rootBundle.loadString('assets/aniflixConfig.json');
      final config = jsonDecode(configRaw) as Map<String, dynamic>;
      final webhook = config['WEBHOOK_REPORT_ERROR'] as String?;
      if (webhook == null || webhook.isEmpty) {
        DialogManager.showToast('Webhook error tidak dikonfigurasi');
        return;
      }

      final stackStr = stackTrace?.toString() ?? 'No stack trace';
      final trimmedStack = stackStr.length > 1000 ? stackStr.substring(0, 1000) : stackStr;

      await http.post(
        Uri.parse(webhook),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'embeds': [
            {
              'color': 0x7289D9,
              'title': 'Error report (Windows)',
              'description': '**Short:** $error\n**Stack:** $trimmedStack',
              'fields': [
                {'name': 'Platform', 'value': 'Windows Desktop (Flutter)'},
              ],
            }
          ],
        }),
      );

      await DialogManager.alert('Sukses', 'Laporan berhasil dikirim!');
    } catch (_) {
      await DialogManager.alert('Gagal', 'Laporan gagal dikirim!');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Ups!',
                  style: theme.textTheme.displayMedium?.copyWith(fontWeight: FontWeight.w300),
                ),
                const SizedBox(height: 8),
                Text(
                  'Telah terjadi crash',
                  style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SelectableText(
                    error.toString(),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF2196F3),
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () {
                    Navigator.of(context).pushAndRemoveUntil(
                      MaterialPageRoute<void>(builder: (_) => const ConnectScreen()),
                      (_) => false,
                    );
                  },
                  child: const Text(
                    'Reload aplikasi',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(height: 10),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.red,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () => _reportToDev(context),
                  child: const Text(
                    'Laporkan error ke developer',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

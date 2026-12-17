import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../services/cbz_service.dart';
import '../services/database_manager.dart';
import '../services/device_user_agent.dart';
import '../services/video_upscale_service.dart';
import '../state/app_overlays.dart';
import '../state/theme_state.dart';
import '../widgets/social_buttons.dart';
import 'attention/failed_to_connect_screen.dart';
import 'attention/need_update_screen.dart';
import 'home_screen.dart';
import 'watch_read/cbz_reader_screen.dart';

class ConnectScreen extends StatefulWidget {
  final String? initialCbzPath;

  const ConnectScreen({super.key, this.initialCbzPath});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  static const String appVersion = 'v2.2.0 Desktop Beta';
  static const String otaJsVersion = '0';
  // Temporarily disable startup version check; flip to true to re-enable.
  static const bool _enableVersionCheck = false;

  bool _dbReady = false;
  bool _versionChecked = false;
  String _quote = '';
  String _quoteBy = '';
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    _loadRandomQuote();
    _boot();
  }

  @override
  void dispose() {
    _cancelled = true;
    super.dispose();
  }

  Future<void> _loadRandomQuote() async {
    try {
      final raw = await rootBundle.loadString('assets/runningText.json');
      final list = jsonDecode(raw) as List<dynamic>;
      if (list.isNotEmpty) {
        final item = list[Random().nextInt(list.length)] as Map<String, dynamic>;
        if (mounted) {
          setState(() {
            _quote = (item['quote'] as String?) ?? '';
            _quoteBy = (item['by'] as String?) ?? '';
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _boot() async {
    await CbzService.cleanCbzDir();
    await DatabaseManager.instance.init();
    final db = DatabaseManager.instance;
    unawaited(
      VideoUpscaleService.instance.syncWindowsGpuPreference(
        mode: db.getSync('videoUpscalerMode') ?? 'off',
        autoSwitchGpu: db.getSync('vsrAutoSwitchGpu') != 'false',
      ),
    );
    if (mounted) {
      context.read<ThemeState>().loadFromDatabase();
      setState(() => _dbReady = true);
    }
    if (_cancelled || !mounted) return;

    if (widget.initialCbzPath != null &&
        widget.initialCbzPath!.toLowerCase().endsWith('.cbz')) {
      setState(() => _versionChecked = true);
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => CbzReaderScreen(filePath: widget.initialCbzPath!),
        ),
      );
      return;
    }

    if (!_enableVersionCheck) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const HomeScreen()),
      );
      return;
    }

    Map<String, dynamic>? release;
    try {
      final res = await http
          .get(
            Uri.parse(
              'https://api.github.com/repos/FightFarewellFearless/AniFlix/releases?per_page=1',
            ),
            headers: {'User-Agent': deviceUserAgent},
          )
          .timeout(const Duration(seconds: 5));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is List && decoded.isNotEmpty) {
          release = Map<String, dynamic>.from(decoded[0] as Map);
        }
      }
    } catch (_) {
      if (mounted) {
        DialogManager.showToast('Error saat mengecek versi');
      }
    }

    if (_cancelled || !mounted) return;

    if (kDebugMode || release == null || release['tag_name'] == appVersion) {
      setState(() => _versionChecked = true);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const HomeScreen()),
      );
      return;
    }

    final assets = release['assets'] as List<dynamic>? ?? const [];
    final downloadUrl = assets.isNotEmpty
        ? ((assets[0] as Map<String, dynamic>)['browser_download_url'] as String? ?? '')
        : '';
    // On Windows desktop, only prompt NeedUpdateScreen when a Windows/non-APK asset exists or let user skip.
    if (downloadUrl.endsWith('.apk')) {
      setState(() => _versionChecked = true);
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const HomeScreen()),
      );
      return;
    }

    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => NeedUpdateScreen(
          latestVersion: (release!['tag_name'] as String?) ?? '',
          changelog: (release['body'] as String?) ?? '',
          downloadUrl: downloadUrl,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final totalSteps = _enableVersionCheck ? 2.0 : 1.0;
    final completed =
        (_dbReady ? 1 : 0) + (_enableVersionCheck && _versionChecked ? 1 : 0);
    final progress = completed / totalSteps;

    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'AniFlix',
                  style: TextStyle(
                    fontSize: 36,
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Loading your anime experience...',
                  style: TextStyle(
                    fontSize: 16,
                    color: isDark ? Colors.grey[400] : Colors.grey[700],
                  ),
                ),
                const SizedBox(height: 28),
                Card(
                  color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                  elevation: 2,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Icon(
                            Icons.format_quote,
                            color: theme.colorScheme.primary.withValues(alpha: 0.7),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            _quote.isEmpty ? '...' : '"$_quote"',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 16,
                              fontStyle: FontStyle.italic,
                              color: isDark ? const Color(0xFFE0E0E0) : const Color(0xFF333333),
                              height: 1.5,
                            ),
                          ),
                        ),
                        if (_quoteBy.isNotEmpty)
                          Text(
                            '— $_quoteBy',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 8,
                  ),
                ),
                const SizedBox(height: 8),
                Text('${(progress * 100).round()}%'),
                const SizedBox(height: 20),
                Card(
                  color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                  elevation: 2,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        _StatusRow(
                          label: 'Menyiapkan database',
                          done: _dbReady,
                        ),
                        if (_enableVersionCheck) ...[
                          const SizedBox(height: 10),
                          _StatusRow(
                            label: 'Mengecek versi aplikasi',
                            done: _versionChecked,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 28),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  alignment: WrapAlignment.center,
                  children: const [
                    GithubButton(),
                    JoinDiscordButton(),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  '$appVersion-Win_$otaJsVersion',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () {
                    Navigator.of(context).pushReplacement(
                      MaterialPageRoute<void>(builder: (_) => const FailedToConnectScreen()),
                    );
                  },
                  child: const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  final String label;
  final bool done;

  const _StatusRow({required this.label, required this.done});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        if (done)
          const Icon(Icons.check_circle, size: 20, color: Color(0xFF4CAF50))
        else
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        const SizedBox(width: 12),
        Text(label),
      ],
    );
  }
}

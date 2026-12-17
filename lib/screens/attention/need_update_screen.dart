import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../state/app_overlays.dart';
import '../home_screen.dart';

class NeedUpdateScreen extends StatefulWidget {
  final String latestVersion;
  final String changelog;
  final String downloadUrl;

  const NeedUpdateScreen({
    super.key,
    required this.latestVersion,
    required this.changelog,
    required this.downloadUrl,
  });

  @override
  State<NeedUpdateScreen> createState() => _NeedUpdateScreenState();
}

class _NeedUpdateScreenState extends State<NeedUpdateScreen> {
  bool _isDownloading = false;
  bool _downloaded = false;
  double _progress = 0;
  String _netSpeed = '0 MB/s';
  double _totalMb = 0;
  String? _downloadedPath;

  Future<void> _downloadUpdate() async {
    if (widget.downloadUrl.isEmpty || widget.downloadUrl.endsWith('.apk')) {
      await launchUrl(
        Uri.parse('https://github.com/FightFarewellFearless/AniFlix/releases/latest'),
        mode: LaunchMode.externalApplication,
      );
      return;
    }

    setState(() {
      _isDownloading = true;
      _downloaded = false;
      _progress = 0;
    });

    final client = http.Client();
    IOSink? sink;
    try {
      final downloadsDir =
          await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
      final fileName = Uri.parse(widget.downloadUrl).pathSegments.last;
      final outPath = p.join(downloadsDir.path, fileName);

      final req = http.Request('GET', Uri.parse(widget.downloadUrl));
      final streamed = await client.send(req);
      final total = streamed.contentLength ?? 0;
      int received = 0;
      int lastBytes = 0;
      DateTime lastTime = DateTime.now();

      sink = File(outPath).openWrite();
      await for (final chunk in streamed.stream) {
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now();
        final diffSec = now.difference(lastTime).inMilliseconds / 1000.0;
        if (diffSec >= 0.3) {
          final speedMb = ((received - lastBytes) / 1024 / 1024) / diffSec;
          lastBytes = received;
          lastTime = now;
          if (mounted) {
            setState(() {
              _netSpeed = '${speedMb.toStringAsFixed(2)} MB/s';
              _totalMb = total / 1024 / 1024;
              _progress = total > 0 ? (received / total).clamp(0.0, 1.0) : 0;
            });
          }
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (mounted) {
        setState(() {
          _isDownloading = false;
          _downloaded = true;
          _progress = 1.0;
          _downloadedPath = outPath;
        });
        DialogManager.showToast('Update tersimpan di $outPath');
      }
    } catch (e) {
      await sink?.close();
      if (mounted) {
        setState(() {
          _isDownloading = false;
          _downloaded = false;
        });
        DialogManager.showToast('Download gagal: $e');
      }
    } finally {
      client.close();
    }
  }

  Future<void> _openDownloadedFile() async {
    if (_downloadedPath == null) return;
    await launchUrl(Uri.file(_downloadedPath!));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 20),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1F1F1F) : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      const Text(
                        'Update baru tersedia!',
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF76C7C0),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Untuk melanjutkan penggunaan aplikasi harap lakukan update.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: isDark ? const Color(0xFFB0B0B0) : const Color(0xFF6E6E6E),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Expanded(
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF1C1C1C) : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          decoration: BoxDecoration(
                            color: isDark ? const Color(0xFF2A2A2A) : const Color(0xFFFAFAFA),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isDark ? const Color(0xFF3D3D3D) : const Color(0xFFE0E0E0),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                'v2.2.0 Desktop Beta',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFFD9534F),
                                ),
                              ),
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 12),
                                child: Text('->', style: TextStyle(fontSize: 20)),
                              ),
                              Text(
                                widget.latestVersion,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF5CB85C),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        Expanded(
                          child: Markdown(
                            data: widget.changelog,
                            onTapLink: (_, href, _) {
                              if (href != null) {
                                launchUrl(Uri.parse(href), mode: LaunchMode.externalApplication);
                              }
                            },
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (_isDownloading) ...[
                          LinearProgressIndicator(value: _progress),
                          const SizedBox(height: 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(_netSpeed),
                              Text('${(_progress * 100).floor()}% (${_totalMb.toStringAsFixed(2)} MB)'),
                            ],
                          ),
                        ] else if (_downloaded) ...[
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: _openDownloadedFile,
                                  icon: const Icon(Icons.install_desktop),
                                  label: const Text('Buka Update'),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: _downloadUpdate,
                                  icon: const Icon(Icons.download),
                                  label: const Text('Download Ulang'),
                                ),
                              ),
                            ],
                          ),
                        ] else ...[
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFF5CB85C),
                                    padding: const EdgeInsets.symmetric(vertical: 14),
                                  ),
                                  onPressed: _downloadUpdate,
                                  icon: const Icon(Icons.file_download, color: Colors.white),
                                  label: const Text(
                                    'Download update',
                                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              TextButton(
                                onPressed: () {
                                  Navigator.of(context).pushReplacement(
                                    MaterialPageRoute<void>(builder: (_) => const HomeScreen()),
                                  );
                                },
                                child: const Text('Lewati'),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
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

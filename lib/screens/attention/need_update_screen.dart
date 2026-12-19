import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../constants/app_info.dart';
import '../../services/update_service.dart';
import '../../state/app_overlays.dart';
import '../home_screen.dart';

class NeedUpdateScreen extends StatefulWidget {
  final UpdateInfo updateInfo;
  final bool fromStartup;

  const NeedUpdateScreen({
    super.key,
    required this.updateInfo,
    this.fromStartup = true,
  });

  @override
  State<NeedUpdateScreen> createState() => _NeedUpdateScreenState();
}

class _NeedUpdateScreenState extends State<NeedUpdateScreen> {
  bool _isDownloading = false;
  bool _downloaded = false;
  bool _isApplying = false;
  double _progress = 0;
  String _netSpeed = '0 MB/s';
  double _totalMb = 0;
  String? _downloadedPath;

  Future<void> _downloadUpdate() async {
    if (widget.updateInfo.downloadUrl.isEmpty) {
      await launchUrl(
        Uri.parse(widget.updateInfo.releasePageUrl),
        mode: LaunchMode.externalApplication,
      );
      return;
    }

    setState(() {
      _isDownloading = true;
      _downloaded = false;
      _progress = 0;
      _netSpeed = 'Menghubungkan...';
      _totalMb = widget.updateInfo.sizeMb;
    });

    try {
      final outPath = await UpdateService.instance.downloadUpdate(
        widget.updateInfo,
        onProgress: (progress, speedText, totalMb) {
          if (!mounted) return;
          setState(() {
            _progress = progress;
            _netSpeed = speedText;
            if (totalMb > 0) _totalMb = totalMb;
          });
        },
      );

      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _downloaded = true;
        _progress = 1.0;
        _downloadedPath = outPath;
      });
      DialogManager.showToast(
        widget.updateInfo.checksumUrl != null
            ? 'Update terunduh & lolos verifikasi SHA-256.'
            : 'Update berhasil diunduh.',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _downloaded = false;
      });
      DialogManager.showToast('Download gagal: $e');
    }
  }

  Future<void> _applyUpdate() async {
    final path = _downloadedPath;
    if (path == null || _isApplying) return;

    setState(() => _isApplying = true);
    try {
      await UpdateService.instance.applyUpdateAndRestart(
        widget.updateInfo,
        path,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isApplying = false);
      DialogManager.showToast('Gagal menerapkan update: $e');
    }
  }

  Future<void> _openDownloadedFile() async {
    if (_downloadedPath == null) return;
    await launchUrl(Uri.file(_downloadedPath!));
  }

  void _skipUpdate() {
    if (widget.fromStartup) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const HomeScreen()),
      );
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final info = widget.updateInfo;
    final hasChecksum = info.checksumUrl != null;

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
                        'Untuk mendapatkan fitur terbaru dan perbaikan bug, silakan update AniFlix.',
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
                                AppInfo.displayVersion,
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
                                info.latestVersion,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF5CB85C),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          alignment: WrapAlignment.center,
                          children: [
                            Chip(
                              avatar: Icon(
                                info.packageType == UpdatePackageType.installerExe
                                    ? Icons.install_desktop
                                    : Icons.folder_zip_outlined,
                                size: 16,
                              ),
                              label: Text(
                                info.assetSizeBytes > 0
                                    ? '${info.packageTypeLabel} • ${info.sizeMb.toStringAsFixed(1)} MB'
                                    : info.packageTypeLabel,
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                            Chip(
                              avatar: Icon(
                                hasChecksum
                                    ? Icons.verified_user_outlined
                                    : Icons.info_outline,
                                size: 16,
                                color: hasChecksum ? const Color(0xFF5CB85C) : null,
                              ),
                              label: Text(
                                _downloaded && hasChecksum
                                    ? 'SHA-256 Terverifikasi'
                                    : (hasChecksum
                                        ? 'Verifikasi SHA-256 Aktif'
                                        : 'Tanpa Checksum'),
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Expanded(
                          child: Markdown(
                            data: info.changelog.trim().isEmpty
                                ? '_Tidak ada catatan rilis._'
                                : info.changelog,
                            onTapLink: (_, href, _) {
                              if (href != null) {
                                launchUrl(Uri.parse(href), mode: LaunchMode.externalApplication);
                              }
                            },
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (_isApplying) ...[
                          const LinearProgressIndicator(),
                          const SizedBox(height: 10),
                          const Text('Menerapkan update & memulai ulang...'),
                        ] else if (_isDownloading) ...[
                          LinearProgressIndicator(value: _progress > 0 ? _progress : null),
                          const SizedBox(height: 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(_netSpeed),
                              Text(
                                _totalMb > 0
                                    ? '${(_progress * 100).floor()}% (${_totalMb.toStringAsFixed(2)} MB)'
                                    : '${(_progress * 100).floor()}%',
                              ),
                            ],
                          ),
                        ] else if (_downloaded) ...[
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFF5CB85C),
                                    padding: const EdgeInsets.symmetric(vertical: 14),
                                  ),
                                  onPressed: _applyUpdate,
                                  icon: const Icon(Icons.system_update_alt, color: Colors.white),
                                  label: const Text(
                                    'Install & Restart',
                                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              OutlinedButton.icon(
                                onPressed: _openDownloadedFile,
                                icon: const Icon(Icons.folder_open),
                                label: const Text('Buka File'),
                              ),
                              const SizedBox(width: 8),
                              TextButton(
                                onPressed: _skipUpdate,
                                child: Text(widget.fromStartup ? 'Lewati' : 'Nanti'),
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
                                onPressed: _skipUpdate,
                                child: Text(widget.fromStartup ? 'Lewati' : 'Nanti'),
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

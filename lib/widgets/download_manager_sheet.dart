import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/download_service.dart';
import '../state/app_overlays.dart';

class DownloadTaskCard extends StatelessWidget {
  final DownloadTask task;

  const DownloadTaskCard({super.key, required this.task});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ds = DownloadService.instance;

    final IconData statusIcon;
    final Color statusColor;
    final String statusLabel;

    switch (task.status) {
      case DownloadStatus.queued:
        statusIcon = Icons.schedule_rounded;
        statusColor = theme.colorScheme.secondary;
        statusLabel = 'Antrean';
      case DownloadStatus.downloading:
        statusIcon = Icons.downloading_rounded;
        statusColor = theme.colorScheme.primary;
        statusLabel = task.totalBytes > 0
            ? '${(task.progress * 100).toStringAsFixed(0)}%'
            : 'Mengunduh';
      case DownloadStatus.paused:
        statusIcon = Icons.pause_circle_outline_rounded;
        statusColor = Colors.orange;
        statusLabel = 'Dijeda';
      case DownloadStatus.completed:
        statusIcon = Icons.check_circle_outline_rounded;
        statusColor = Colors.green;
        statusLabel = 'Selesai';
      case DownloadStatus.failed:
        statusIcon = Icons.error_outline_rounded;
        statusColor = theme.colorScheme.error;
        statusLabel = 'Gagal';
      case DownloadStatus.cancelled:
        statusIcon = Icons.cancel_outlined;
        statusColor = theme.colorScheme.onSurfaceVariant;
        statusLabel = 'Dibatalkan';
    }

    final eta = DownloadService.formatEta(task.etaSeconds);
    final statsParts = <String>[
      if (task.isCbz && task.totalBytes > 0)
        '${task.receivedBytes} / ${task.totalBytes} hal'
      else if (task.totalBytes > 0)
        '${DownloadService.formatBytes(task.receivedBytes)} / ${DownloadService.formatBytes(task.totalBytes)}'
      else if (task.receivedBytes > 0)
        DownloadService.formatBytes(task.receivedBytes),
      if (task.isActive && !task.isCbz && task.bytesPerSecond > 0)
        DownloadService.formatSpeed(task.bytesPerSecond),
      if (task.isActive && !task.isCbz && eta.isNotEmpty) 'Sisa $eta',
    ];

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(statusIcon, color: statusColor, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    task.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                if (task.resolution.trim().isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      task.resolution,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSecondaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                Text(
                  statusLabel,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: statusColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            if (task.isActive || task.isPaused || task.isQueued) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: task.totalBytes > 0
                      ? task.progress
                      : ((task.isPaused || task.isQueued) ? 0.0 : null),
                  minHeight: 6,
                ),
              ),
            ],
            if (statsParts.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                statsParts.join(' • '),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (task.error != null) ...[
              const SizedBox(height: 4),
              Text(
                task.error!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: theme.colorScheme.error,
                  fontSize: 12,
                ),
              ),
            ] else ...[
              const SizedBox(height: 4),
              Text(
                task.savePath,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.78),
                  fontSize: 11,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (task.isQueued) ...[
                  TextButton.icon(
                    onPressed: () => ds.cancelDownload(task.id),
                    icon: Icon(Icons.close_rounded, size: 16, color: theme.colorScheme.error),
                    label: Text('Batal', style: TextStyle(color: theme.colorScheme.error)),
                  ),
                ] else if (task.isActive) ...[
                  OutlinedButton.icon(
                    onPressed: () => ds.pauseDownload(task.id),
                    icon: const Icon(Icons.pause_rounded, size: 16),
                    label: const Text('Jeda'),
                  ),
                  TextButton.icon(
                    onPressed: () => ds.cancelDownload(task.id),
                    icon: Icon(Icons.close_rounded, size: 16, color: theme.colorScheme.error),
                    label: Text('Batal', style: TextStyle(color: theme.colorScheme.error)),
                  ),
                ] else if (task.isPaused) ...[
                  FilledButton.tonalIcon(
                    onPressed: () => ds.resumeDownload(task.id),
                    icon: const Icon(Icons.play_arrow_rounded, size: 16),
                    label: const Text('Lanjutkan'),
                  ),
                  TextButton.icon(
                    onPressed: () => ds.cancelDownload(task.id),
                    icon: Icon(Icons.close_rounded, size: 16, color: theme.colorScheme.error),
                    label: Text('Batal', style: TextStyle(color: theme.colorScheme.error)),
                  ),
                ] else if (task.completed) ...[
                  FilledButton.tonalIcon(
                    onPressed: () => ds.openDownloadedFile(task.savePath),
                    icon: const Icon(Icons.play_arrow_rounded, size: 16),
                    label: const Text('Buka File'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => ds.revealInExplorer(task.savePath),
                    icon: const Icon(Icons.folder_open_rounded, size: 16),
                    label: const Text('Tampilkan di Explorer'),
                  ),
                  IconButton(
                    tooltip: 'Hapus unduhan & file',
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    onPressed: () => ds.removeTask(task.id),
                  ),
                ] else ...[
                  FilledButton.tonalIcon(
                    onPressed: () => ds.retryDownload(task.id),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Coba Lagi'),
                  ),
                  IconButton(
                    tooltip: 'Hapus unduhan & file',
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    onPressed: () => ds.removeTask(task.id),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showDownloadManagerDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const _DownloadManagerDialog(),
  );
}

class _DownloadManagerDialog extends StatefulWidget {
  const _DownloadManagerDialog();

  @override
  State<_DownloadManagerDialog> createState() => _DownloadManagerDialogState();
}

class _DownloadManagerDialogState extends State<_DownloadManagerDialog> {
  String _folderPath = '';

  @override
  void initState() {
    super.initState();
    _loadFolder();
  }

  Future<void> _loadFolder() async {
    final dir = await DownloadService.instance.getDownloadsFolder();
    if (mounted) {
      setState(() => _folderPath = dir.path);
    }
  }

  Future<void> _pickFolder() async {
    try {
      final pickedUri = await FilePicker.pickDirectory(
        dialogTitle: 'Pilih Folder Tujuan Unduhan Default',
        initialDirectory: _folderPath.isNotEmpty ? _folderPath : null,
      );
      final selected = pickedUri?.toFilePath(windows: Platform.isWindows);
      if (selected != null && selected.trim().isNotEmpty) {
        await DownloadService.instance.setCustomDownloadsFolder(selected);
        await _loadFolder();
        DialogManager.showToast('Folder unduhan default diperbarui');
      }
    } catch (e) {
      DialogManager.showToast('Gagal memilih folder: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ds = DownloadService.instance;

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 740, maxHeight: 600),
        child: AnimatedBuilder(
          animation: ds,
          builder: (context, _) {
            final tasks = ds.tasks;
            final activeCount = ds.activeCount;
            final queuedCount = ds.queuedCount;
            final hasFinished = tasks.any((t) => !t.isActive && !t.isPaused && !t.isQueued);

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
                  child: Row(
                    children: [
                      Icon(Icons.download_for_offline_rounded, color: theme.colorScheme.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Manajer Unduhan',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              tasks.isEmpty
                                  ? 'Belum ada tugas unduhan pada sesi ini'
                                  : '$activeCount aktif${queuedCount > 0 ? ' • $queuedCount antrean' : ''} • ${tasks.length} total',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (hasFinished)
                        TextButton.icon(
                          onPressed: ds.clearFinished,
                          icon: const Icon(Icons.cleaning_services_outlined, size: 17),
                          label: const Text('Bersihkan'),
                        ),
                      IconButton(
                        tooltip: 'Tutup',
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 16),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.folder_outlined,
                        size: 18,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _folderPath.isEmpty ? 'Memuat lokasi...' : _folderPath,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: _pickFolder,
                        child: const Text('Ubah Folder'),
                      ),
                      TextButton(
                        onPressed: ds.openDownloadsFolder,
                        child: const Text('Buka Folder'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                const Divider(height: 1),
                Expanded(
                  child: tasks.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.inbox_outlined,
                                  size: 48,
                                  color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
                                ),
                                const SizedBox(height: 12),
                                const Text(
                                  'Belum ada unduhan yang berjalan atau selesai.',
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 12),
                                OutlinedButton.icon(
                                  onPressed: ds.openDownloadsFolder,
                                  icon: const Icon(Icons.folder_open_rounded),
                                  label: const Text('Buka Folder Unduhan'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.all(16),
                          itemCount: tasks.length,
                          itemBuilder: (_, idx) => DownloadTaskCard(task: tasks[idx]),
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

Future<void> showStartDownloadDialog(
  BuildContext context, {
  required String url,
  required String title,
  required String resolution,
  String? fallbackDownloadPageUrl,
  Map<String, String>? headers,
}) async {
  final defaultDir = await DownloadService.instance.getDownloadsFolder();
  if (!context.mounted) return;

  final initialName = DownloadService.sanitizeFileName(
    resolution.trim().isEmpty ? title : '$title $resolution',
  );

  await showDialog<void>(
    context: context,
    builder: (_) => _StartDownloadDialog(
      url: url,
      title: title,
      resolution: resolution,
      initialFileName: initialName.isEmpty ? 'video' : initialName,
      initialDirectory: defaultDir.path,
      fallbackDownloadPageUrl: fallbackDownloadPageUrl,
      headers: headers,
    ),
  );
}

class _StartDownloadDialog extends StatefulWidget {
  final String url;
  final String title;
  final String resolution;
  final String initialFileName;
  final String initialDirectory;
  final String? fallbackDownloadPageUrl;
  final Map<String, String>? headers;

  const _StartDownloadDialog({
    required this.url,
    required this.title,
    required this.resolution,
    required this.initialFileName,
    required this.initialDirectory,
    this.fallbackDownloadPageUrl,
    this.headers,
  });

  @override
  State<_StartDownloadDialog> createState() => _StartDownloadDialogState();
}

class _StartDownloadDialogState extends State<_StartDownloadDialog> {
  late final TextEditingController _nameController;
  late String _directory;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialFileName);
    _directory = widget.initialDirectory;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _pickFolder() async {
    try {
      final pickedUri = await FilePicker.pickDirectory(
        dialogTitle: 'Pilih Folder Penyimpanan',
        initialDirectory: _directory,
      );
      final selected = pickedUri?.toFilePath(windows: Platform.isWindows);
      if (selected != null && selected.trim().isNotEmpty && mounted) {
        setState(() => _directory = selected.trim());
      }
    } catch (e) {
      DialogManager.showToast('Gagal memilih folder: $e');
    }
  }

  Future<void> _start() async {
    final fileName = _nameController.text.trim();
    Navigator.of(context).pop();
    final path = await DownloadService.instance.startDownload(
      url: widget.url,
      title: widget.title,
      resolution: widget.resolution,
      headers: widget.headers,
      customFileName: fileName.isEmpty ? widget.initialFileName : fileName,
      customDirectory: _directory,
    );
    DialogManager.showToast('Mengunduh ke: $path');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Unduh Video'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Nama File',
                suffixText: '.mp4',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Icon(Icons.folder_outlined, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Simpan di:',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          _directory,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: _pickFolder,
                    child: const Text('Ubah...'),
                  ),
                ],
              ),
            ),
            if (widget.resolution.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                'Kualitas terpilih: ${widget.resolution}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (widget.fallbackDownloadPageUrl != null &&
            widget.fallbackDownloadPageUrl!.trim().isNotEmpty)
          TextButton.icon(
            onPressed: () {
              Navigator.of(context).pop();
              launchUrl(
                Uri.parse(widget.fallbackDownloadPageUrl!),
                mode: LaunchMode.externalApplication,
              );
            },
            icon: const Icon(Icons.open_in_browser, size: 18),
            label: const Text('Buka Halaman Download'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton.icon(
          onPressed: _start,
          icon: const Icon(Icons.download_rounded, size: 18),
          label: const Text('Mulai Unduh'),
        ),
      ],
    );
  }
}

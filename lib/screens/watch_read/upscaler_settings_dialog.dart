import 'package:flutter/material.dart';

import '../../services/video_upscale_service.dart';

/// Shows a modal dialog for switching video upscaling mode and presets during playback.
Future<void> showUpscalerSettingsDialog(
  BuildContext context, {
  required String initialMode,
  required String initialVsrScaleFactor,
  required String initialAnime4kPreset,
  required GpuInfo gpuInfo,
  int? videoWidth,
  int? videoHeight,
  int? outputWidth,
  int? outputHeight,
  required Future<GpuInfo> Function(
    String mode,
    String vsrScaleFactor,
    String anime4kPreset,
  ) onApply,
}) {
  var currentMode = initialMode;
  var currentVsrScale = initialVsrScaleFactor;
  var currentPreset = initialAnime4kPreset;
  var currentGpuInfo = gpuInfo;
  var isApplying = false;

  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          final theme = Theme.of(context);
          final upscaler = VideoUpscaleService.instance;
          final statusLabel = upscaler.upscalerStatusLabel(
            mode: currentMode,
            vsrScaleFactor: currentVsrScale,
            anime4kPreset: currentPreset,
            gpuInfo: currentGpuInfo,
            videoHeight: videoHeight,
          );
          final gpuName = currentGpuInfo.primaryAdapterName.isEmpty
              ? 'Tidak diketahui'
              : currentGpuInfo.primaryAdapterName;
          final rtxInfo = currentGpuInfo.hasNvidiaRtx
              ? 'NVIDIA RTX Terdeteksi: ${currentGpuInfo.rtxAdapterName}'
              : 'GPU NVIDIA RTX tidak terdeteksi - VSR dinonaktifkan';
          final hasVideoDims =
              videoWidth != null && videoHeight != null && videoWidth > 0;
          final hasScaledDims =
              outputWidth != null &&
              outputHeight != null &&
              (outputWidth != videoWidth || outputHeight != videoHeight);

          Future<void> applySelection(
            String mode,
            String vsrScale,
            String preset,
          ) async {
            setDialogState(() {
              currentMode = mode;
              currentVsrScale = vsrScale;
              currentPreset = preset;
              isApplying = true;
            });
            try {
              final updatedGpuInfo = await onApply(mode, vsrScale, preset);
              if (context.mounted) {
                setDialogState(() {
                  currentGpuInfo = updatedGpuInfo;
                  isApplying = false;
                });
              }
            } catch (_) {
              if (context.mounted) {
                setDialogState(() => isApplying = false);
              }
            }
          }

          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.auto_awesome),
                SizedBox(width: 10),
                Text('Pengaturan Upscaling Video'),
              ],
            ),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: theme.colorScheme.outlineVariant
                              .withValues(alpha: 0.5),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Status: $statusLabel',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'GPU Aktif: $gpuName',
                            style: theme.textTheme.bodySmall,
                          ),
                          Text(
                            rtxInfo,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          if (hasVideoDims) ...[
                            const SizedBox(height: 2),
                            Text(
                              'Dimensi Video: ${videoWidth}x$videoHeight'
                              '${hasScaledDims ? ' → ${outputWidth}x$outputHeight' : ''}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                          if (isApplying) ...[
                            const SizedBox(height: 8),
                            const LinearProgressIndicator(minHeight: 2),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Mode Upscaling Video',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'NVIDIA RTX VSR hanya tersedia pada GPU RTX; Anime4K dapat digunakan di semua GPU.',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<String>(
                        segments: [
                          const ButtonSegment(
                            value: 'off',
                            label: Text('Nonaktif'),
                          ),
                          ButtonSegment(
                            value: 'nvidia_vsr',
                            label: const Text('RTX VSR'),
                            enabled: currentGpuInfo.hasNvidiaRtx,
                          ),
                          const ButtonSegment(
                            value: 'anime4k',
                            label: Text('Anime4K'),
                          ),
                        ],
                        selected: {currentMode},
                        onSelectionChanged: (sel) {
                          applySelection(
                            sel.first,
                            currentVsrScale,
                            currentPreset,
                          );
                        },
                      ),
                    ),
                    if (currentMode == 'nvidia_vsr') ...[
                      const SizedBox(height: 14),
                      const Divider(height: 1),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.aspect_ratio),
                        title: const Text('Faktor Skala VSR'),
                        subtitle: Text(upscaler.vsrScaleLabel(currentVsrScale)),
                        trailing: DropdownButton<String>(
                          value: currentVsrScale,
                          underline: const SizedBox.shrink(),
                          items: const [
                            DropdownMenuItem(
                              value: 'auto',
                              child: Text('Otomatis'),
                            ),
                            DropdownMenuItem(
                              value: '1.5',
                              child: Text('1.5x'),
                            ),
                            DropdownMenuItem(
                              value: '2.0',
                              child: Text('2.0x'),
                            ),
                          ],
                          onChanged: (val) {
                            if (val == null) return;
                            applySelection(currentMode, val, currentPreset);
                          },
                        ),
                      ),
                      if (currentGpuInfo.hasNvidiaRtx &&
                          !currentGpuInfo.isRunningOnRtx)
                        Padding(
                          padding: const EdgeInsets.only(top: 4, bottom: 10),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.amber.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: Colors.amber.withValues(alpha: 0.5),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'AniFlix saat ini berjalan di ${currentGpuInfo.primaryAdapterName}. '
                                  'Preferensi GPU Windows telah disetel ke High Performance (${currentGpuInfo.rtxAdapterName}). '
                                  'Restart aplikasi agar pemrosesan berpindah ke GPU RTX.',
                                  style: theme.textTheme.bodySmall,
                                ),
                                const SizedBox(height: 10),
                                FilledButton.tonalIcon(
                                  onPressed: () async {
                                    await upscaler.restartApp();
                                  },
                                  icon: const Icon(Icons.restart_alt),
                                  label: const Text('Restart Aplikasi'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      Text(
                        'Pastikan RTX Video Super Resolution sudah diaktifkan di NVIDIA Control Panel / NVIDIA App.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (currentMode == 'anime4k') ...[
                      const SizedBox(height: 14),
                      const Divider(height: 1),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.tune),
                        title: const Text('Preset Anime4K'),
                        subtitle: Text(
                          upscaler.anime4kPresetLabel(currentPreset),
                        ),
                        trailing: DropdownButton<String>(
                          value: currentPreset,
                          underline: const SizedBox.shrink(),
                          items: const [
                            DropdownMenuItem(
                              value: 'mode_a_fast',
                              child: Text('Mode A (Fast)'),
                            ),
                            DropdownMenuItem(
                              value: 'mode_b_fast',
                              child: Text('Mode B (Fast)'),
                            ),
                            DropdownMenuItem(
                              value: 'mode_c_fast',
                              child: Text('Mode C (Fast)'),
                            ),
                            DropdownMenuItem(
                              value: 'mode_a_hq',
                              child: Text('Mode A (HQ)'),
                            ),
                            DropdownMenuItem(
                              value: 'mode_b_hq',
                              child: Text('Mode B (HQ)'),
                            ),
                            DropdownMenuItem(
                              value: 'mode_c_hq',
                              child: Text('Mode C (HQ)'),
                            ),
                          ],
                          onChanged: (val) {
                            if (val == null) return;
                            applySelection(currentMode, currentVsrScale, val);
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Selesai'),
              ),
            ],
          );
        },
      );
    },
  );
}

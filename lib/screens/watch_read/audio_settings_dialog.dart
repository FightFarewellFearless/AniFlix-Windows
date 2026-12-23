import 'package:flutter/material.dart';

import '../../services/video_audio_service.dart';

Future<void> showAudioSettingsDialog(
  BuildContext context, {
  required AudioEnhancementMode initialMode,
  required AudioEnhancementMode defaultMode,
  required double initialVolume,
  required Future<void> Function(AudioEnhancementMode mode) onModeChanged,
  required Future<void> Function(double volume) onVolumeChanged,
}) {
  var currentMode = initialMode;
  var currentVolume = VideoAudioService.clampVolume(initialVolume);
  var isApplying = false;
  String? errorMessage;

  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          final theme = Theme.of(context);
          final isBoosted = currentVolume > VideoAudioService.defaultVolume;

          Future<void> applyMode(AudioEnhancementMode next) async {
            final previous = currentMode;
            setDialogState(() {
              currentMode = next;
              isApplying = true;
              errorMessage = null;
            });
            try {
              await onModeChanged(next);
              if (context.mounted) {
                setDialogState(() {
                  isApplying = false;
                });
              }
            } catch (e) {
              if (context.mounted) {
                setDialogState(() {
                  currentMode = previous;
                  isApplying = false;
                  errorMessage = 'Gagal menerapkan filter audio: $e';
                });
              }
            }
          }

          Future<void> applyVolume(double next) async {
            final clamped = VideoAudioService.clampVolume(next);
            final previous = currentVolume;
            setDialogState(() {
              currentVolume = clamped;
              errorMessage = null;
            });
            try {
              await onVolumeChanged(clamped);
            } catch (e) {
              if (context.mounted) {
                setDialogState(() {
                  currentVolume = previous;
                  errorMessage = 'Gagal mengubah volume: $e';
                });
              }
            }
          }

          Future<void> resetDefaults() async {
            setDialogState(() {
              isApplying = true;
              errorMessage = null;
            });
            final prevMode = currentMode;
            final prevVolume = currentVolume;
            setDialogState(() {
              currentMode = defaultMode;
              currentVolume = VideoAudioService.defaultVolume;
            });
            try {
              await onModeChanged(defaultMode);
              await onVolumeChanged(VideoAudioService.defaultVolume);
              if (context.mounted) {
                setDialogState(() {
                  isApplying = false;
                });
              }
            } catch (e) {
              if (context.mounted) {
                setDialogState(() {
                  currentMode = prevMode;
                  currentVolume = prevVolume;
                  isApplying = false;
                  errorMessage = 'Gagal mereset pengaturan audio: $e';
                });
              }
            }
          }

          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.graphic_eq),
                SizedBox(width: 10),
                Text('Pengaturan Audio'),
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
                            'Status: ${VideoAudioService.modeLabel(currentMode)}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Volume: ${currentVolume.round()}%${isBoosted ? ' (Boost)' : ''}',
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            VideoAudioService.modeDescription(currentMode),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          if (isApplying) ...[
                            const SizedBox(height: 8),
                            const LinearProgressIndicator(minHeight: 2),
                          ],
                          if (errorMessage != null) ...[
                            const SizedBox(height: 8),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.errorContainer,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    Icons.error_outline,
                                    size: 16,
                                    color: theme.colorScheme.onErrorContainer,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      errorMessage!,
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color:
                                            theme.colorScheme.onErrorContainer,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Mode Audio',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<AudioEnhancementMode>(
                        segments: const [
                          ButtonSegment(
                            value: AudioEnhancementMode.off,
                            label: Text('Normal'),
                          ),
                          ButtonSegment(
                            value: AudioEnhancementMode.filmDialogue,
                            label: Text('Film'),
                          ),
                          ButtonSegment(
                            value: AudioEnhancementMode.nightMode,
                            label: Text('Malam'),
                          ),
                        ],
                        selected: {currentMode},
                        onSelectionChanged: isApplying
                            ? null
                            : (sel) => applyMode(sel.first),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Divider(height: 1),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Text(
                          'Volume & Boost',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const Spacer(),
                        Text(
                          '${currentVolume.round()}%',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: isBoosted
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                    Slider(
                      value: currentVolume,
                      min: VideoAudioService.minVolume,
                      max: VideoAudioService.maxVolume,
                      divisions: 40,
                      label: '${currentVolume.round()}%',
                      onChanged: (v) => applyVolume(v),
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final preset in const [100.0, 150.0, 200.0])
                          ChoiceChip(
                            label: Text('${preset.round()}%'),
                            selected: (currentVolume - preset).abs() < 1.0,
                            onSelected: (_) => applyVolume(preset),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Volume di atas 100% memakai boost perangkat lunak. Gunakan Normalisasi Film agar suara keras tidak pecah.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isApplying ? null : resetDefaults,
                child: const Text('Reset Default'),
              ),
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

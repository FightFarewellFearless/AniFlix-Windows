import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/subtitle_settings.dart';

class SubtitleTrackOption {
  final String id;
  final String label;

  const SubtitleTrackOption({
    required this.id,
    required this.label,
  });
}

Future<void> showSubtitleSettingsDialog(
  BuildContext context, {
  required bool showSubtitles,
  required ValueChanged<bool> onShowSubtitlesChanged,
  required SubtitleSettings initialSettings,
  required ValueChanged<SubtitleSettings> onSettingsChanged,
  List<SubtitleTrackOption> tracks = const [],
  String? activeTrackId,
  ValueChanged<String>? onTrackChanged,
  VoidCallback? onPickLocalSubtitle,
}) {
  var currentShow = showSubtitles;
  var currentSettings = initialSettings;
  var currentTrackId = activeTrackId;
  Timer? saveDebounceTimer;
  SubtitleSettings? pendingSaveSettings;

  void schedulePersist(SubtitleSettings settings) {
    pendingSaveSettings = settings;
    saveDebounceTimer?.cancel();
    saveDebounceTimer = Timer(const Duration(milliseconds: 400), () {
      final toSave = pendingSaveSettings;
      pendingSaveSettings = null;
      toSave?.save();
    });
  }

  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          final theme = Theme.of(context);

          void updateSettings(SubtitleSettings next, {bool persist = true}) {
            setDialogState(() => currentSettings = next);
            onSettingsChanged(next);
            if (persist) {
              schedulePersist(next);
            }
          }

          final delayLabel = currentSettings.delaySeconds == 0
              ? '0.0 dtk'
              : '${currentSettings.delaySeconds > 0 ? '+' : ''}${currentSettings.delaySeconds.toStringAsFixed(1)} dtk';

          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.subtitles_outlined),
                SizedBox(width: 10),
                Text('Pengaturan Subtitle'),
              ],
            ),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Live preview
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Center(
                        child: currentShow
                            ? Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(
                                    alpha: currentSettings.backgroundOpacity,
                                  ),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  'Contoh tampilan subtitle film',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: currentSettings.textColor,
                                    fontSize: currentSettings.fontSize.clamp(12.0, 28.0),
                                    height: 1.3,
                                    fontWeight: currentSettings.isBold
                                        ? FontWeight.w600
                                        : FontWeight.normal,
                                    shadows: currentSettings.hasShadowOutline
                                        ? const [
                                            Shadow(color: Colors.black, blurRadius: 4),
                                            Shadow(
                                              color: Colors.black,
                                              offset: Offset(1, 1),
                                              blurRadius: 2,
                                            ),
                                          ]
                                        : null,
                                  ),
                                ),
                              )
                            : const Text(
                                'Subtitle dinonaktifkan',
                                style: TextStyle(color: Colors.white54, fontSize: 13),
                              ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Tampilkan Subtitle'),
                      subtitle: const Text('Pintasan keyboard: tombol C di pemutar'),
                      value: currentShow,
                      onChanged: (val) {
                        setDialogState(() => currentShow = val);
                        onShowSubtitlesChanged(val);
                      },
                    ),
                    if (tracks.isNotEmpty || onPickLocalSubtitle != null) ...[
                      const Divider(),
                      Text(
                        'Sumber / Track Subtitle',
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      if (tracks.isNotEmpty)
                        DropdownButtonFormField<String>(
                          initialValue: tracks.any((t) => t.id == currentTrackId)
                              ? currentTrackId
                              : tracks.first.id,
                          decoration: const InputDecoration(
                            border: OutlineInputBorder(),
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          ),
                          items: tracks
                              .map(
                                (t) => DropdownMenuItem<String>(
                                  value: t.id,
                                  child: Text(t.label, overflow: TextOverflow.ellipsis),
                                ),
                              )
                              .toList(),
                          onChanged: (val) {
                            if (val == null) return;
                            setDialogState(() => currentTrackId = val);
                            onTrackChanged?.call(val);
                          },
                        ),
                      if (onPickLocalSubtitle != null) ...[
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: () {
                            Navigator.of(dialogContext).pop();
                            onPickLocalSubtitle();
                          },
                          icon: const Icon(Icons.folder_open_outlined, size: 18),
                          label: const Text('Muat File Subtitle Lokal (.srt / .vtt / .ass)'),
                        ),
                      ],
                    ],
                    const Divider(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Sinkronisasi Waktu (Delay)',
                          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          delayLabel,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Positif (+) menunda subtitle, Negatif (-) mempercepat.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final delta in [-1.0, -0.5, -0.1])
                          ActionChip(
                            label: Text('${delta}d'),
                            onPressed: () => updateSettings(
                              currentSettings.copyWith(
                                delaySeconds: double.parse(
                                  (currentSettings.delaySeconds + delta).toStringAsFixed(1),
                                ),
                              ),
                              persist: false,
                            ),
                          ),
                        ActionChip(
                          label: const Text('Reset'),
                          onPressed: () => updateSettings(
                            currentSettings.copyWith(delaySeconds: 0.0),
                            persist: false,
                          ),
                        ),
                        for (final delta in [0.1, 0.5, 1.0])
                          ActionChip(
                            label: Text('+${delta}d'),
                            onPressed: () => updateSettings(
                              currentSettings.copyWith(
                                delaySeconds: double.parse(
                                  (currentSettings.delaySeconds + delta).toStringAsFixed(1),
                                ),
                              ),
                              persist: false,
                            ),
                          ),
                      ],
                    ),
                    const Divider(),
                    _SliderRow(
                      label: 'Ukuran Teks',
                      valueLabel: '${currentSettings.fontSize.round()} px',
                      value: currentSettings.fontSize,
                      min: 12,
                      max: 40,
                      divisions: 28,
                      onChanged: (v) => updateSettings(
                        currentSettings.copyWith(fontSize: v),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Warna Teks',
                      style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: SubtitleSettings.colorPresets.map((preset) {
                        final selected = currentSettings.textColorValue == preset.colorValue;
                        return ChoiceChip(
                          selected: selected,
                          avatar: Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                              color: Color(preset.colorValue),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.black38),
                            ),
                          ),
                          label: Text(preset.label),
                          onSelected: (_) => updateSettings(
                            currentSettings.copyWith(textColorValue: preset.colorValue),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 10),
                    _SliderRow(
                      label: 'Opasitas Latar',
                      valueLabel: '${(currentSettings.backgroundOpacity * 100).round()}%',
                      value: currentSettings.backgroundOpacity,
                      min: 0.0,
                      max: 1.0,
                      divisions: 20,
                      onChanged: (v) => updateSettings(
                        currentSettings.copyWith(backgroundOpacity: v),
                      ),
                    ),
                    _SliderRow(
                      label: 'Posisi Vertikal (Jarak Bawah)',
                      valueLabel: '${currentSettings.bottomMargin.round()} px',
                      value: currentSettings.bottomMargin,
                      min: 8,
                      max: 160,
                      divisions: 38,
                      onChanged: (v) => updateSettings(
                        currentSettings.copyWith(bottomMargin: v),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Teks Tebal (Bold)'),
                      value: currentSettings.isBold,
                      onChanged: (v) => updateSettings(
                        currentSettings.copyWith(isBold: v),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Bayangan / Outline Teks'),
                      value: currentSettings.hasShadowOutline,
                      onChanged: (v) => updateSettings(
                        currentSettings.copyWith(hasShadowOutline: v),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => updateSettings(
                  const SubtitleSettings(),
                ),
                child: const Text('Reset Gaya'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Tutup'),
              ),
            ],
          );
        },
      );
    },
  ).whenComplete(() {
    saveDebounceTimer?.cancel();
    final toSave = pendingSaveSettings;
    pendingSaveSettings = null;
    toSave?.save();
  });
}

class _SliderRow extends StatelessWidget {
  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  const _SliderRow({
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(valueLabel, style: const TextStyle(fontWeight: FontWeight.w500)),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

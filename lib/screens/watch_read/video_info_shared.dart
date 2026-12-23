import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../state/app_overlays.dart';

class VideoInfoBadge extends StatelessWidget {
  final IconData icon;
  final String text;

  const VideoInfoBadge({
    super.key,
    required this.icon,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    if (text.trim().isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 14,
            color: theme.colorScheme.onSecondaryContainer,
          ),
          const SizedBox(width: 6),
          Text(
            text,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSecondaryContainer,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class VideoStreamInfoCard extends StatelessWidget {
  final String title;
  final List<(String, String)> items;
  final String? sourceUrl;

  const VideoStreamInfoCard({
    super.key,
    this.title = 'Informasi Video & Stream',
    required this.items,
    this.sourceUrl,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final validItems = items
        .where((e) => e.$2.trim().isNotEmpty && e.$2.trim() != 'Data Tidak Tersedia')
        .toList();
    if (validItems.isEmpty && (sourceUrl == null || sourceUrl!.trim().isEmpty)) {
      return const SizedBox.shrink();
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.analytics_outlined,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (sourceUrl != null && sourceUrl!.trim().isNotEmpty) ...[
                  IconButton(
                    tooltip: 'Salin Tautan Halaman',
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: sourceUrl!));
                      DialogManager.showToast('Tautan disalin ke clipboard');
                    },
                  ),
                  if (sourceUrl!.startsWith('http'))
                    IconButton(
                      tooltip: 'Buka di Browser',
                      icon: const Icon(Icons.open_in_new, size: 18),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => launchUrl(
                        Uri.parse(sourceUrl!),
                        mode: LaunchMode.externalApplication,
                      ),
                    ),
                ],
              ],
            ),
            if (validItems.isNotEmpty) ...[
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final twoCols = constraints.maxWidth >= 560 && validItems.length > 1;
                  final itemWidth = twoCols
                      ? (constraints.maxWidth - 16) / 2
                      : constraints.maxWidth;
                  return Wrap(
                    spacing: 16,
                    runSpacing: 8,
                    children: validItems
                        .map(
                          (item) => SizedBox(
                            width: itemWidth,
                            child: RichText(
                              text: TextSpan(
                                style: theme.textTheme.bodyMedium,
                                children: [
                                  TextSpan(
                                    text: '${item.$1}: ',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                  TextSpan(text: item.$2),
                                ],
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class VideoShortcutsCard extends StatelessWidget {
  const VideoShortcutsCard({super.key});

  static const _shortcuts = <(String, String)>[
    ('Space / K', 'Putar atau jeda video'),
    ('← / →', 'Mundur / maju 5 detik'),
    ('J / L', 'Mundur / maju 10 detik'),
    ('S', 'Lewati intro (+85 detik)'),
    ('↑ / ↓', 'Naikkan / turunkan volume 10% (maks 200%)'),
    ('M', 'Bisukan / suarakan audio'),
    ('A', 'Buka pengaturan audio & boost dialog'),
    ('C', 'Tampilkan / sembunyikan subtitle'),
    ('U', 'Buka pengaturan upscaling video'),
    ('P', 'Masuk / keluar mini-player (Always on Top)'),
    ('F', 'Masuk / keluar layar penuh'),
    ('Esc', 'Keluar layar penuh'),
    ('I', 'Tampilkan / sembunyikan info video'),
    ('Klik', 'Putar atau jeda video'),
    ('Tahan Klik', 'Putar 2.0x sementara'),
    ('Klik Ganda', 'Masuk / keluar layar penuh'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        leading: Icon(Icons.keyboard_outlined, color: theme.colorScheme.primary),
        title: Text(
          'Pintasan Pemutar Video',
          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          'Keyboard & mouse shortcuts untuk kontrol cepat',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final twoCols = constraints.maxWidth >= 560;
              final itemWidth = twoCols
                  ? (constraints.maxWidth - 16) / 2
                  : constraints.maxWidth;
              return Wrap(
                spacing: 16,
                runSpacing: 8,
                children: _shortcuts
                    .map(
                      (s) => SizedBox(
                        width: itemWidth,
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                s.$1,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                s.$2,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                    .toList(),
              );
            },
          ),
        ],
      ),
    );
  }
}

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/history.dart';
import '../../models/watch_later.dart';
import '../../services/database_manager.dart';
import '../../services/watch_later_control.dart';
import '../../state/app_overlays.dart';
import '../../widgets/network_image_box.dart';

String formatTimestampMillis(int millis) {
  if (millis <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(millis);
  return DateFormat('dd MMM yyyy, HH:mm').format(dt);
}

String formatSecondsClock(double? seconds) {
  if (seconds == null || seconds <= 0) return '';
  final total = seconds.round();
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  if (h > 0) {
    return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

String extractHostLabel(String url) {
  final parsed = Uri.tryParse(url.trim());
  if (parsed == null) return '';
  return parsed.host;
}

String _normalizeUrlPath(String url) {
  final u = url.trim().toLowerCase();
  if (u.endsWith('/')) return u.substring(0, u.length - 1);
  return u;
}

bool isHistoryEntryMatch(
  HistoryItem? history, {
  required String itemUrl,
  required String itemLabel,
}) {
  if (history == null) return false;
  final normHistoryUrl = _normalizeUrlPath(history.link);
  final normItemUrl = _normalizeUrlPath(itemUrl);
  if (normHistoryUrl.isNotEmpty && normItemUrl.isNotEmpty && normHistoryUrl == normItemUrl) {
    return true;
  }
  final ep = history.episode?.trim().toLowerCase();
  final label = itemLabel.trim().toLowerCase();
  if (ep != null && ep.isNotEmpty && label.isNotEmpty && ep == label) {
    return true;
  }
  return false;
}

class DetailStatBadge {
  final IconData icon;
  final String label;
  final String value;

  const DetailStatBadge({
    required this.icon,
    required this.label,
    required this.value,
  });
}

class DetailBookmarkButton extends StatefulWidget {
  final String title;
  final String link;
  final String thumbnailUrl;
  final String rating;
  final String releaseYear;
  final List<String> genres;
  final bool? isMovie;
  final bool? isComics;
  final bool? isNovel;

  const DetailBookmarkButton({
    super.key,
    required this.title,
    required this.link,
    required this.thumbnailUrl,
    required this.rating,
    required this.releaseYear,
    required this.genres,
    this.isMovie,
    this.isComics,
    this.isNovel,
  });

  @override
  State<DetailBookmarkButton> createState() => _DetailBookmarkButtonState();
}

class _DetailBookmarkButtonState extends State<DetailBookmarkButton> {
  int _matchIndex(List<WatchLaterItem> list) {
    return list.indexWhere((w) {
      if (w.title.trim().toLowerCase() != widget.title.trim().toLowerCase()) {
        return false;
      }
      if (widget.isComics == true) return w.isComics == true;
      if (widget.isNovel == true) return w.isNovel == true;
      if (widget.isMovie == true) return w.isMovie == true;
      return w.isComics != true && w.isMovie != true && w.isNovel != true;
    });
  }

  List<WatchLaterItem> _readList() {
    final raw = DatabaseManager.instance.getSync('watchLater') ?? '[]';
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => WatchLaterItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _toggle() async {
    final list = _readList();
    final idx = _matchIndex(list);
    if (idx >= 0) {
      await WatchLaterControl.deleteAt(idx);
      DialogManager.showToast('Dihapus dari Tonton/Baca Nanti');
    } else {
      await WatchLaterControl.add(
        WatchLaterItem(
          link: widget.link,
          title: widget.title,
          rating: widget.rating,
          releaseYear: widget.releaseYear,
          thumbnailUrl: widget.thumbnailUrl,
          date: DateTime.now().millisecondsSinceEpoch,
          genre: widget.genres,
          isMovie: widget.isMovie,
          isComics: widget.isComics,
          isNovel: widget.isNovel,
        ),
      );
      DialogManager.showToast('Disimpan ke Tonton/Baca Nanti');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: DatabaseManager.instance,
      builder: (context, _) {
        final saved = _matchIndex(_readList()) >= 0;
        return IconButton(
          tooltip: saved ? 'Hapus dari Simpanan' : 'Tonton/Baca Nanti',
          icon: Icon(saved ? Icons.bookmark : Icons.bookmark_border),
          onPressed: _toggle,
        );
      },
    );
  }
}

class DetailOpenInBrowserButton extends StatelessWidget {
  final String url;

  const DetailOpenInBrowserButton({super.key, required this.url});

  @override
  Widget build(BuildContext context) {
    if (!url.startsWith('http')) return const SizedBox.shrink();
    return IconButton(
      tooltip: 'Buka di Browser',
      icon: const Icon(Icons.open_in_new),
      onPressed: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
    );
  }
}

class DetailCopyLinkButton extends StatelessWidget {
  final String url;

  const DetailCopyLinkButton({super.key, required this.url});

  @override
  Widget build(BuildContext context) {
    if (url.trim().isEmpty) return const SizedBox.shrink();
    return IconButton(
      tooltip: 'Salin Tautan',
      icon: const Icon(Icons.copy_rounded),
      onPressed: () async {
        await Clipboard.setData(ClipboardData(text: url));
        DialogManager.showToast('Tautan disalin ke clipboard');
      },
    );
  }
}

HistoryItem? findHistoryForTitle(
  String title, {
  bool isMovie = false,
  bool isComics = false,
  bool isNovel = false,
}) {
  final key = 'historyItem:${title.trim()}:$isComics:$isMovie:$isNovel';
  final raw = DatabaseManager.instance.getSync(key);
  if (raw == null || raw.isEmpty) return null;
  try {
    return HistoryItem.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  } catch (_) {
    return null;
  }
}

class DetailHeaderLayout extends StatelessWidget {
  final String thumbnailUrl;
  final String? backdropUrl;
  final Map<String, String>? imageHeaders;
  final String title;
  final String? subtitle;
  final List<String> genres;
  final List<DetailStatBadge> highlights;
  final List<(String, String)> metadata;
  final Widget? actionRow;

  const DetailHeaderLayout({
    super.key,
    required this.thumbnailUrl,
    this.backdropUrl,
    this.imageHeaders,
    required this.title,
    this.subtitle,
    required this.genres,
    this.highlights = const [],
    required this.metadata,
    this.actionRow,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 720;

    final validHighlights = highlights
        .where((h) => h.value.trim().isNotEmpty && h.value.trim() != 'Data Tidak Tersedia')
        .toList();
    final validMetadata = metadata
        .where((m) => m.$2.trim().isNotEmpty && m.$2.trim() != 'Data Tidak Tersedia')
        .toList();

    final poster = ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: wide ? 210 : 160,
        height: wide ? 300 : 230,
        child: NetworkImageBox(
          url: thumbnailUrl,
          fit: BoxFit.cover,
          headers: imageHeaders,
        ),
      ),
    );

    final infoColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
        ),
        if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            subtitle!,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        if (validHighlights.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: validHighlights
                .map(
                  (h) => Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          h.icon,
                          size: 15,
                          color: theme.colorScheme.onSecondaryContainer,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${h.label}: ${h.value}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.onSecondaryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
        ],
        if (genres.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: genres
                .where((g) => g.trim().isNotEmpty)
                .map(
                  (g) => Chip(
                    label: Text(g, style: const TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                )
                .toList(),
          ),
        ],
        if (validMetadata.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(10),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final twoCols = constraints.maxWidth >= 460 && validMetadata.length > 1;
                final itemWidth = twoCols
                    ? (constraints.maxWidth - 16) / 2
                    : constraints.maxWidth;
                return Wrap(
                  spacing: 16,
                  runSpacing: 8,
                  children: validMetadata
                      .map(
                        (m) => SizedBox(
                          width: itemWidth,
                          child: RichText(
                            text: TextSpan(
                              style: theme.textTheme.bodyMedium,
                              children: [
                                TextSpan(
                                  text: '${m.$1}: ',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                TextSpan(text: m.$2),
                              ],
                            ),
                          ),
                        ),
                      )
                      .toList(),
                );
              },
            ),
          ),
        ],
        if (actionRow != null) ...[
          const SizedBox(height: 14),
          actionRow!,
        ],
      ],
    );

    final mainContent = wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              poster,
              const SizedBox(width: 24),
              Expanded(child: infoColumn),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(child: poster),
              const SizedBox(height: 16),
              infoColumn,
            ],
          );

    if (backdropUrl == null || backdropUrl!.trim().isEmpty) {
      return mainContent;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            height: 190,
            child: Stack(
              fit: StackFit.expand,
              children: [
                NetworkImageBox(
                  url: backdropUrl!,
                  fit: BoxFit.cover,
                  headers: imageHeaders,
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        theme.colorScheme.surface.withValues(alpha: 0.85),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        mainContent,
      ],
    );
  }
}

class DetailHistoryBanner extends StatelessWidget {
  final HistoryItem history;
  final VoidCallback onResume;
  final bool isReading;

  const DetailHistoryBanner({
    super.key,
    required this.history,
    required this.onResume,
    this.isReading = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final durationText = isReading ? '' : formatSecondsClock(history.lastDuration);
    final dateText = formatTimestampMillis(history.date);
    final details = [
      if (history.episode != null && history.episode!.trim().isNotEmpty) history.episode!.trim(),
      if (durationText.isNotEmpty) 'Posisi $durationText',
      if (history.resolution != null && history.resolution!.trim().isNotEmpty)
        history.resolution!.trim(),
      if (dateText.isNotEmpty) dateText,
    ].join(' • ');

    return Card(
      color: theme.colorScheme.primaryContainer.withValues(alpha: 0.45),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(
              Icons.history_rounded,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isReading ? 'Terakhir Dibaca' : 'Terakhir Ditonton',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  if (details.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      details,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            FilledButton.tonalIcon(
              onPressed: onResume,
              icon: Icon(isReading ? Icons.menu_book : Icons.play_arrow),
              label: const Text('Lanjutkan'),
            ),
          ],
        ),
      ),
    );
  }
}

class DetailSynopsisCard extends StatelessWidget {
  final String synopsis;

  const DetailSynopsisCard({super.key, required this.synopsis});

  @override
  Widget build(BuildContext context) {
    final text = synopsis.trim().isEmpty ? 'Tidak ada sinopsis.' : synopsis.trim();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Sinopsis',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                ),
                if (synopsis.trim().isNotEmpty)
                  IconButton(
                    tooltip: 'Salin Sinopsis',
                    icon: const Icon(Icons.copy_all_outlined, size: 18),
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: text));
                      DialogManager.showToast('Sinopsis disalin ke clipboard');
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            SelectableText(text),
          ],
        ),
      ),
    );
  }
}

class EpisodeListHeader extends StatelessWidget {
  final String title;
  final int totalCount;
  final bool reversed;
  final VoidCallback onToggleOrder;
  final ValueChanged<String> onFilterChanged;

  const EpisodeListHeader({
    super.key,
    required this.title,
    required this.totalCount,
    required this.reversed,
    required this.onToggleOrder,
    required this.onFilterChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            '$title ($totalCount)',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
          ),
        ),
        SizedBox(
          width: 220,
          child: TextField(
            decoration: const InputDecoration(
              hintText: 'Filter...',
              prefixIcon: Icon(Icons.search, size: 18),
              isDense: true,
              border: OutlineInputBorder(),
            ),
            onChanged: onFilterChanged,
          ),
        ),
        const SizedBox(width: 8),
        IconButton.outlined(
          tooltip: reversed ? 'Urutan Awal -> Akhir' : 'Urutan Terbaru -> Lama',
          icon: Icon(reversed ? Icons.arrow_upward : Icons.arrow_downward),
          onPressed: onToggleOrder,
        ),
      ],
    );
  }
}

class DesktopItemGrid extends StatelessWidget {
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double mainAxisExtent;

  const DesktopItemGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.mainAxisExtent = 68,
  });

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 460,
        mainAxisExtent: mainAxisExtent,
        crossAxisSpacing: 10,
        mainAxisSpacing: 8,
      ),
      itemCount: itemCount,
      itemBuilder: itemBuilder,
    );
  }
}

import 'package:flutter/material.dart';

import '../../models/history.dart';
import '../../models/novel.dart';
import '../../services/database_manager.dart';
import '../loading/from_url_screen.dart';
import 'detail_shared.dart';

class NovelDetailScreen extends StatefulWidget {
  final NovelDetail data;
  final String link;

  const NovelDetailScreen({
    super.key,
    required this.data,
    required this.link,
  });

  @override
  State<NovelDetailScreen> createState() => _NovelDetailScreenState();
}

class _NovelDetailScreenState extends State<NovelDetailScreen> {
  String _filter = '';
  bool _reversed = false;

  void _openChapter(String url, String chapterName, {HistoryAdditionalData? historyData}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FromUrlScreen(
          link: url,
          title: '${widget.data.title} - $chapterName',
          type: 'novel',
          historyData: historyData,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final list = _reversed ? d.chapters.reversed.toList() : d.chapters;
    final filtered = _filter.trim().isEmpty
        ? list
        : list
            .where((c) => c.chapter.toLowerCase().contains(_filter.trim().toLowerCase()))
            .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(d.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          DetailBookmarkButton(
            title: d.title,
            link: widget.link,
            thumbnailUrl: d.thumbnailUrl,
            rating: d.type,
            releaseYear: '',
            genres: d.genres,
            isNovel: true,
          ),
          DetailCopyLinkButton(url: widget.link),
          DetailOpenInBrowserButton(url: widget.link),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 980),
              child: AnimatedBuilder(
                animation: DatabaseManager.instance,
                builder: (context, _) {
                  final history = findHistoryForTitle(d.title, isNovel: true);
                  final latestCh = d.chapters.isNotEmpty ? d.chapters.first : null;
                  final latestChStr = latestCh != null
                      ? [
                          latestCh.chapter,
                          if (latestCh.releaseDate.trim().isNotEmpty)
                            '(${latestCh.releaseDate.trim()})',
                        ].join(' ')
                      : '';
                  final host = extractHostLabel(widget.link);
                  final statusVal = d.additionalInfo['Status'] ?? '';
                  final ratingVal = d.additionalInfo['Rating'] ?? '';

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DetailHeaderLayout(
                        thumbnailUrl: d.thumbnailUrl,
                        title: d.title,
                        subtitle: d.author.isNotEmpty ? 'Oleh ${d.author}' : null,
                        genres: d.genres,
                        highlights: [
                          DetailStatBadge(icon: Icons.category_outlined, label: 'Tipe', value: d.type),
                          DetailStatBadge(icon: Icons.person_outline, label: 'Pengarang', value: d.author),
                          DetailStatBadge(
                            icon: Icons.menu_book_outlined,
                            label: 'Total',
                            value: '${d.chapters.length} Chapter',
                          ),
                          if (statusVal.isNotEmpty)
                            DetailStatBadge(icon: Icons.info_outline, label: 'Status', value: statusVal),
                          if (ratingVal.isNotEmpty)
                            DetailStatBadge(icon: Icons.star_rounded, label: 'Rating', value: ratingVal),
                        ],
                        metadata: [
                          ('Tipe', d.type),
                          ('Pengarang', d.author),
                          ...d.additionalInfo.entries.map((e) => (e.key, e.value)),
                          ('Chapter Terbaru', latestChStr),
                          ('Sumber', host),
                        ],
                        actionRow: Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            if (d.chapters.isNotEmpty)
                              FilledButton.icon(
                                onPressed: () => _openChapter(
                                  d.chapters.last.chapterUrl,
                                  d.chapters.last.chapter,
                                ),
                                icon: const Icon(Icons.menu_book),
                                label: Text('Baca ${d.chapters.last.chapter}'),
                              ),
                            if (history != null)
                              FilledButton.tonalIcon(
                                onPressed: () => _openChapter(
                                  history.link,
                                  history.episode ?? 'Terakhir',
                                  historyData: HistoryAdditionalData(
                                    lastDuration: history.lastDuration,
                                    resolution: history.resolution,
                                  ),
                                ),
                                icon: const Icon(Icons.history),
                                label: Text('Lanjutkan (${history.episode ?? 'Terakhir'})'),
                              ),
                          ],
                        ),
                      ),
                      if (history != null) ...[
                        const SizedBox(height: 16),
                        DetailHistoryBanner(
                          history: history,
                          isReading: true,
                          onResume: () => _openChapter(
                            history.link,
                            history.episode ?? 'Terakhir',
                            historyData: HistoryAdditionalData(
                              lastDuration: history.lastDuration,
                              resolution: history.resolution,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      DetailSynopsisCard(synopsis: d.synopsis),
                      if (d.tags.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Tag (${d.tags.length})',
                                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                        fontWeight: FontWeight.bold,
                                      ),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: d.tags
                                      .map(
                                        (t) => Chip(
                                          label: Text(t, style: const TextStyle(fontSize: 12)),
                                          visualDensity: VisualDensity.compact,
                                          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        ),
                                      )
                                      .toList(),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      EpisodeListHeader(
                        title: 'Daftar Chapter',
                        totalCount: d.chapters.length,
                        reversed: _reversed,
                        onToggleOrder: () => setState(() => _reversed = !_reversed),
                        onFilterChanged: (val) => setState(() => _filter = val),
                      ),
                      const SizedBox(height: 10),
                      DesktopItemGrid(
                        itemCount: filtered.length,
                        itemBuilder: (_, idx) {
                          final ch = filtered[idx];
                          final isLastRead = isHistoryEntryMatch(
                            history,
                            itemUrl: ch.chapterUrl,
                            itemLabel: ch.chapter,
                          );
                          final theme = Theme.of(context);
                          return Card(
                            color: isLastRead
                                ? theme.colorScheme.secondaryContainer.withValues(alpha: 0.6)
                                : null,
                            child: ListTile(
                              dense: true,
                              leading: Icon(
                                isLastRead ? Icons.menu_book : Icons.description_outlined,
                                color: isLastRead ? theme.colorScheme.primary : null,
                              ),
                              title: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      ch.chapter,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (isLastRead) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: theme.colorScheme.primary,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        'Terakhir',
                                        style: theme.textTheme.labelSmall?.copyWith(
                                          color: theme.colorScheme.onPrimary,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              subtitle: ch.releaseDate.isNotEmpty ? Text(ch.releaseDate) : null,
                              trailing: const Icon(Icons.chevron_right, size: 18),
                              onTap: () => _openChapter(ch.chapterUrl, ch.chapter),
                            ),
                          );
                        },
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

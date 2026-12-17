import 'package:flutter/material.dart';

import '../../models/comics.dart';
import '../../models/history.dart';
import '../../scrapers/comics1_scraper.dart';
import '../../scrapers/comics2_scraper.dart';
import '../../services/database_manager.dart';
import '../loading/from_url_screen.dart';
import 'detail_shared.dart';

class ComicsDetailScreen extends StatefulWidget {
  final ComicsDetail data;
  final String link;

  const ComicsDetailScreen({
    super.key,
    required this.data,
    required this.link,
  });

  @override
  State<ComicsDetailScreen> createState() => _ComicsDetailScreenState();
}

class _ComicsDetailScreenState extends State<ComicsDetailScreen> {
  String _filter = '';
  bool _reversed = false;

  Map<String, String>? _imageHeaders() {
    if (widget.link.contains(Comics1Scraper.alias)) {
      return {'Referer': '${Comics1Scraper.baseUrl}/'};
    }
    if (widget.link.contains(Comics2Scraper.alias)) {
      return {'Referer': '${Comics2Scraper.baseUrl}/'};
    }
    return null;
  }

  void _openChapter(String url, String chapterName, {HistoryAdditionalData? historyData}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FromUrlScreen(
          link: url,
          title: '${widget.data.title} - $chapterName',
          type: 'comics',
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
            releaseYear: d.releaseYear ?? '',
            genres: d.genres,
            isComics: true,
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
                  final history = findHistoryForTitle(d.title, isComics: true);
                  final latestCh = d.chapters.isNotEmpty ? d.chapters.first : null;
                  final latestChStr = latestCh != null
                      ? [
                          latestCh.chapter,
                          if (latestCh.releaseDate != null &&
                              latestCh.releaseDate!.trim().isNotEmpty)
                            '(${latestCh.releaseDate!.trim()})',
                        ].join(' ')
                      : '';
                  final host = extractHostLabel(widget.link);
                  final showAltTitle = d.indonesianTitle != null &&
                      d.altTitle.trim().isNotEmpty &&
                      d.altTitle.trim() != d.indonesianTitle!.trim();

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DetailHeaderLayout(
                        thumbnailUrl: d.thumbnailUrl,
                        imageHeaders: _imageHeaders(),
                        title: d.title,
                        subtitle: d.indonesianTitle ?? d.altTitle,
                        genres: d.genres,
                        highlights: [
                          DetailStatBadge(icon: Icons.category_outlined, label: 'Tipe', value: d.type),
                          DetailStatBadge(icon: Icons.info_outline, label: 'Status', value: d.status),
                          DetailStatBadge(
                            icon: Icons.auto_stories_outlined,
                            label: 'Total',
                            value: '${d.chapters.length} Chapter',
                          ),
                          DetailStatBadge(
                            icon: Icons.event,
                            label: 'Rilis',
                            value: d.releaseYear ?? '',
                          ),
                          DetailStatBadge(
                            icon: Icons.verified_user_outlined,
                            label: 'Usia',
                            value: d.minAge ?? '',
                          ),
                        ],
                        metadata: [
                          if (showAltTitle) ('Judul Alternatif', d.altTitle),
                          ('Pengarang', d.author ?? ''),
                          ('Tema/Konsep', d.concept ?? ''),
                          ('Cara Baca', d.readingDirection ?? ''),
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
                          final meta = [
                            if (ch.releaseDate != null && ch.releaseDate!.isNotEmpty)
                              ch.releaseDate!,
                            if (ch.views != null && ch.views!.isNotEmpty) '${ch.views} pembaca',
                          ].join(' • ');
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
                                isLastRead ? Icons.menu_book : Icons.auto_stories_outlined,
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
                              subtitle: meta.isNotEmpty
                                  ? Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis)
                                  : null,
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

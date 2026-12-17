import 'package:flutter/material.dart';

import '../../models/history.dart';
import '../../models/movie.dart';
import '../../services/database_manager.dart';
import '../loading/from_url_screen.dart';
import 'detail_shared.dart';

class MovieDetailScreen extends StatefulWidget {
  final MovieDetail data;
  final String link;

  const MovieDetailScreen({
    super.key,
    required this.data,
    required this.link,
  });

  @override
  State<MovieDetailScreen> createState() => _MovieDetailScreenState();
}

class _MovieDetailScreenState extends State<MovieDetailScreen> {
  String _filter = '';
  bool _reversed = false;

  void _openStream(String url, String title, {HistoryAdditionalData? historyData}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FromUrlScreen(
          link: url,
          title: title,
          type: 'movie',
          historyData: historyData,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final list = _reversed ? d.episodeList.reversed.toList() : d.episodeList;
    final filtered = _filter.trim().isEmpty
        ? list
        : list
            .where((e) => e.title.toLowerCase().contains(_filter.trim().toLowerCase()))
            .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(d.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          DetailBookmarkButton(
            title: d.title,
            link: widget.link,
            thumbnailUrl: d.thumbnailUrl,
            rating: d.rating,
            releaseYear: d.releaseDate,
            genres: d.genres,
            isMovie: true,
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
                  final history = findHistoryForTitle(d.title, isMovie: true);
                  final host = extractHostLabel(widget.link);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DetailHeaderLayout(
                        thumbnailUrl: d.thumbnailUrl,
                        title: d.title,
                        genres: d.genres,
                        highlights: [
                          DetailStatBadge(icon: Icons.star_rounded, label: 'Skor', value: d.rating),
                          DetailStatBadge(icon: Icons.event, label: 'Dirilis', value: d.releaseDate),
                          DetailStatBadge(
                            icon: Icons.video_library_outlined,
                            label: 'Daftar Putar',
                            value: '${d.episodeList.length} video',
                          ),
                        ],
                        metadata: [
                          ('Studio', d.studio),
                          ('Dirilis', d.releaseDate),
                          ('Pembaruan', d.updateDate),
                          ...d.additionalInfo.entries.map((e) => (e.key, e.value)),
                          ('Sumber', host),
                        ],
                        actionRow: Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            if (d.streamingUrl.isNotEmpty)
                              FilledButton.icon(
                                onPressed: () => _openStream(d.streamingUrl, d.title),
                                icon: const Icon(Icons.play_arrow),
                                label: const Text('Tonton Sekarang'),
                              ),
                            if (history != null)
                              FilledButton.tonalIcon(
                                onPressed: () => _openStream(
                                  history.link,
                                  d.title,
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
                          onResume: () => _openStream(
                            history.link,
                            d.title,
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
                        title: 'Daftar Putar',
                        totalCount: d.episodeList.length,
                        reversed: _reversed,
                        onToggleOrder: () => setState(() => _reversed = !_reversed),
                        onFilterChanged: (val) => setState(() => _filter = val),
                      ),
                      const SizedBox(height: 10),
                      DesktopItemGrid(
                        itemCount: filtered.length,
                        mainAxisExtent: 58,
                        itemBuilder: (_, idx) {
                          final ep = filtered[idx];
                          final isLastWatched = isHistoryEntryMatch(
                            history,
                            itemUrl: ep.url,
                            itemLabel: ep.title,
                          );
                          final theme = Theme.of(context);
                          return Card(
                            color: isLastWatched
                                ? theme.colorScheme.secondaryContainer.withValues(alpha: 0.6)
                                : null,
                            child: ListTile(
                              dense: true,
                              leading: Icon(
                                isLastWatched ? Icons.play_circle_filled : Icons.movie_outlined,
                                color: isLastWatched ? theme.colorScheme.primary : null,
                              ),
                              title: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      ep.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (isLastWatched) ...[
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
                              trailing: const Icon(Icons.chevron_right, size: 18),
                              onTap: () => _openStream(ep.url, ep.title),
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

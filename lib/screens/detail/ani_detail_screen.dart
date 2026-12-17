import 'package:flutter/material.dart';

import '../../models/anime.dart';
import '../../models/history.dart';
import '../../services/database_manager.dart';
import '../loading/from_url_screen.dart';
import 'detail_shared.dart';

class AniDetailScreen extends StatefulWidget {
  final AniDetail data;
  final String link;

  const AniDetailScreen({
    super.key,
    required this.data,
    required this.link,
  });

  @override
  State<AniDetailScreen> createState() => _AniDetailScreenState();
}

class _AniDetailScreenState extends State<AniDetailScreen> {
  String _filter = '';
  bool _reversed = false;

  String _estimateTotalDuration(AniDetail d) {
    final epsMatch = RegExp(r'\d+').firstMatch(d.epsTotal);
    final minMatch = RegExp(r'\d+').firstMatch(d.minutesPerEp);
    final epsCount = epsMatch != null ? int.tryParse(epsMatch.group(0)!) : null;
    final mins = minMatch != null ? int.tryParse(minMatch.group(0)!) : null;
    if (epsCount == null || mins == null || epsCount <= 0 || mins <= 0) return '';
    final totalMins = epsCount * mins;
    final hours = totalMins ~/ 60;
    final remMins = totalMins % 60;
    final durStr = hours > 0
        ? (remMins > 0 ? '$hours jam $remMins mnt' : '$hours jam')
        : '$remMins mnt';
    return '$epsCount eps × $mins mnt ≈ $durStr';
  }

  void _openEpisode(String url, String title, {HistoryAdditionalData? historyData}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FromUrlScreen(
          link: url,
          title: title,
          type: 'anime',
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
            releaseYear: d.releaseYear,
            genres: d.genres,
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
                  final history = findHistoryForTitle(d.title);
                  final estTotal = _estimateTotalDuration(d);
                  final host = extractHostLabel(widget.link);
                  final latestRelease =
                      d.episodeList.isNotEmpty ? d.episodeList.first.releaseDate : '';
                  final firstRelease =
                      d.episodeList.length > 1 ? d.episodeList.last.releaseDate : '';

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DetailHeaderLayout(
                        thumbnailUrl: d.thumbnailUrl,
                        title: d.title,
                        subtitle: d.alternativeTitle,
                        genres: d.genres,
                        highlights: [
                          DetailStatBadge(icon: Icons.star_rounded, label: 'Skor', value: d.rating),
                          DetailStatBadge(icon: Icons.info_outline, label: 'Status', value: d.status),
                          DetailStatBadge(icon: Icons.tv_rounded, label: 'Tipe', value: d.animeType),
                          DetailStatBadge(icon: Icons.format_list_numbered, label: 'Total', value: d.epsTotal),
                          DetailStatBadge(icon: Icons.schedule, label: 'Durasi', value: d.minutesPerEp),
                        ],
                        metadata: [
                          ('Produser', d.producer),
                          ('Studio', d.studio),
                          ('Tahun Rilis', d.releaseYear),
                          ('Estimasi Total Durasi', estTotal),
                          (
                            'Episode Tersedia',
                            d.episodeList.isNotEmpty ? '${d.episodeList.length} episode' : ''
                          ),
                          ('Rilis Terbaru', latestRelease),
                          ('Rilis Pertama', firstRelease),
                          ('Sumber', host),
                        ],
                        actionRow: Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            if (d.episodeList.isNotEmpty)
                              FilledButton.icon(
                                onPressed: () => _openEpisode(
                                  d.episodeList.last.link,
                                  d.episodeList.last.title,
                                ),
                                icon: const Icon(Icons.play_arrow),
                                label: const Text('Tonton Episode 1'),
                              ),
                            if (history != null)
                              FilledButton.tonalIcon(
                                onPressed: () => _openEpisode(
                                  history.link,
                                  '${d.title} ${history.episode ?? ''}'.trim(),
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
                          onResume: () => _openEpisode(
                            history.link,
                            '${d.title} ${history.episode ?? ''}'.trim(),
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
                        title: 'Daftar Episode',
                        totalCount: d.episodeList.length,
                        reversed: _reversed,
                        onToggleOrder: () => setState(() => _reversed = !_reversed),
                        onFilterChanged: (val) => setState(() => _filter = val),
                      ),
                      const SizedBox(height: 10),
                      if (d.episodeList.isEmpty)
                        const Card(
                          child: Padding(
                            padding: EdgeInsets.all(16),
                            child: Text('Belum ada episode tersedia.'),
                          ),
                        )
                      else
                        DesktopItemGrid(
                          itemCount: filtered.length,
                          itemBuilder: (_, idx) {
                            final ep = filtered[idx];
                            final isLastWatched = isHistoryEntryMatch(
                              history,
                              itemUrl: ep.link,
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
                                  isLastWatched
                                      ? Icons.play_circle_filled
                                      : Icons.play_circle_outline,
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
                                subtitle: ep.releaseDate.isNotEmpty ? Text(ep.releaseDate) : null,
                                trailing: const Icon(Icons.chevron_right, size: 18),
                                onTap: () => _openEpisode(ep.link, ep.title),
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

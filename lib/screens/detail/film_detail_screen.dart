import 'package:flutter/material.dart';

import '../../models/film.dart';
import '../../models/history.dart';
import '../../scrapers/film_scraper.dart';
import '../../services/database_manager.dart';
import '../../services/history_control.dart';
import '../../state/app_overlays.dart';
import '../../widgets/network_image_box.dart';
import '../loading/from_url_screen.dart';
import '../watch_read/video_film_screen.dart';
import 'detail_shared.dart';

class FilmDetailScreen extends StatefulWidget {
  final FilmDetails data;
  final String link;

  const FilmDetailScreen({
    super.key,
    required this.data,
    required this.link,
  });

  @override
  State<FilmDetailScreen> createState() => _FilmDetailScreenState();
}

class _FilmDetailScreenState extends State<FilmDetailScreen> {
  FilmSeason? _activeSeason;
  bool _loadingSeason = false;
  String _filter = '';
  bool _reversed = false;

  @override
  void initState() {
    super.initState();
    if (widget.data is FilmDetailsDetail) {
      _activeSeason = (widget.data as FilmDetailsDetail).defaultSeason;
    }
  }

  String _seasonUrl(int seasonNum) {
    final uri = Uri.parse(widget.link);
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final idx = segments.indexOf('series');
    if (idx >= 0 && idx + 1 < segments.length) {
      final slug = segments[idx + 1];
      return '${FilmScraper.filmBaseUrl}/api/series/$slug/season/$seasonNum';
    }
    final basePath = widget.link.endsWith('/')
        ? widget.link.substring(0, widget.link.length - 1)
        : widget.link;
    return '$basePath/season/$seasonNum';
  }

  Future<void> _selectSeason(int seasonNum) async {
    setState(() => _loadingSeason = true);
    try {
      final season = await FilmScraper.getFilmSeasonDetails(_seasonUrl(seasonNum));
      if (!mounted) return;
      setState(() {
        _activeSeason = season;
        _loadingSeason = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingSeason = false);
      DialogManager.showToast('Gagal memuat Season $seasonNum: $e');
    }
  }

  Future<void> _watchSingleFilm(
    FilmDetailStream stream, {
    HistoryAdditionalData? historyData,
  }) async {
    await HistoryControl.setFilmStreamHistory(
      widget.link,
      stream,
      historyData: historyData,
    );
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoFilmScreen(
          data: stream,
          link: widget.link,
          historyData: historyData,
        ),
      ),
    );
  }

  void _openEpisode(String epUrl, String epTitle, {HistoryAdditionalData? historyData}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FromUrlScreen(
          link: epUrl,
          title: epTitle,
          type: 'film',
          historyData: historyData,
          openedFromFilmDetail: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    if (d is FilmDetailStream) {
      return _buildSingleFilm(context, d);
    }
    return _buildSeriesDetail(context, d as FilmDetailsDetail);
  }

  Widget _buildSingleFilm(BuildContext context, FilmDetailStream s) {
    return Scaffold(
      appBar: AppBar(
        title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          DetailBookmarkButton(
            title: s.title,
            link: widget.link,
            thumbnailUrl: s.thumbnailUrl,
            rating: s.rating,
            releaseYear: s.releaseDate,
            genres: s.genres,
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
                  final history = findHistoryForTitle(s.title, isMovie: true);
                  final variantNames = s.variants
                      .map((v) => v.name.trim())
                      .where((n) => n.isNotEmpty)
                      .toSet()
                      .join(', ');
                  final hasSub = s.subtitleLink != null && s.subtitleLink!.isNotEmpty;
                  final host = extractHostLabel(widget.link);

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DetailHeaderLayout(
                        thumbnailUrl: s.thumbnailUrl,
                        backdropUrl: s.backgroundImage,
                        title: s.title,
                        subtitle: s.originalLanguage.isNotEmpty
                            ? 'Bahasa Asli: ${s.originalLanguage.toUpperCase()}'
                            : null,
                        genres: s.genres,
                        highlights: [
                          DetailStatBadge(icon: Icons.star_rounded, label: 'Rating', value: s.rating),
                          DetailStatBadge(icon: Icons.hd_outlined, label: 'Kualitas', value: s.quality ?? ''),
                          DetailStatBadge(icon: Icons.event, label: 'Rilis', value: s.releaseDate),
                          DetailStatBadge(icon: Icons.public, label: 'Negara', value: s.country),
                          DetailStatBadge(
                            icon: Icons.translate,
                            label: 'Bahasa',
                            value: s.originalLanguage.toUpperCase(),
                          ),
                        ],
                        metadata: [
                          ('Sutradara', s.director ?? ''),
                          ('Negara', s.country),
                          ('Bahasa Asli', s.originalLanguage),
                          ('Rilis', s.releaseDate),
                          ('Resolusi Tersedia', variantNames),
                          ('Subtitle', hasSub ? 'Tersedia' : 'Tidak tersedia'),
                          ('Sumber', host),
                        ],
                        actionRow: Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              onPressed: () => _watchSingleFilm(s),
                              icon: const Icon(Icons.play_arrow),
                              label: const Text('Tonton Film Sekarang'),
                            ),
                            if (history != null)
                              FilledButton.tonalIcon(
                                onPressed: () => _watchSingleFilm(
                                  s,
                                  historyData: HistoryAdditionalData(
                                    lastDuration: history.lastDuration,
                                    resolution: history.resolution,
                                  ),
                                ),
                                icon: const Icon(Icons.history),
                                label: Text(
                                  history.lastDuration != null && history.lastDuration! > 0
                                      ? 'Lanjutkan (${formatSecondsClock(history.lastDuration)})'
                                      : 'Lanjutkan',
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (history != null) ...[
                        const SizedBox(height: 16),
                        DetailHistoryBanner(
                          history: history,
                          onResume: () => _watchSingleFilm(
                            s,
                            historyData: HistoryAdditionalData(
                              lastDuration: history.lastDuration,
                              resolution: history.resolution,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      DetailSynopsisCard(synopsis: s.synopsis),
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

  Widget _buildSeriesDetail(BuildContext context, FilmDetailsDetail d) {
    final info = d.info;
    final season = _activeSeason ?? d.defaultSeason;
    final eps = _reversed ? season.episodes.reversed.toList() : season.episodes;
    final filtered = _filter.trim().isEmpty
        ? eps
        : eps
            .where((e) =>
                e.episodeTitle.toLowerCase().contains(_filter.trim().toLowerCase()) ||
                e.episodeNumber.toLowerCase().contains(_filter.trim().toLowerCase()))
            .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(info.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          DetailBookmarkButton(
            title: info.title,
            link: widget.link,
            thumbnailUrl: info.coverImage,
            rating: info.additionalInfo['Rating'] ?? '-',
            releaseYear: info.releaseDate,
            genres: info.genres,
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
                  final history = findHistoryForTitle(info.title, isMovie: true);
                  final host = extractHostLabel(widget.link);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DetailHeaderLayout(
                        thumbnailUrl: info.coverImage,
                        backdropUrl: info.backgroundImage,
                        title: info.title,
                        genres: info.genres,
                        highlights: [
                          DetailStatBadge(
                            icon: Icons.star_rounded,
                            label: 'Rating',
                            value: info.additionalInfo['Rating'] ?? '',
                          ),
                          DetailStatBadge(
                            icon: Icons.info_outline,
                            label: 'Status',
                            value: info.additionalInfo['Status'] ?? '',
                          ),
                          DetailStatBadge(
                            icon: Icons.layers_outlined,
                            label: 'Season',
                            value: '${d.seasons.length} Season',
                          ),
                          DetailStatBadge(
                            icon: Icons.video_library_outlined,
                            label: season.season,
                            value: '${season.episodes.length} Episode',
                          ),
                          DetailStatBadge(
                            icon: Icons.event,
                            label: 'Rilis',
                            value: info.releaseDate,
                          ),
                        ],
                        metadata: [
                          ('Tanggal Rilis', info.releaseDate),
                          ...info.additionalInfo.entries.map((e) => (e.key, e.value)),
                          ('Sumber', host),
                        ],
                        actionRow: Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            if (season.episodes.isNotEmpty)
                              FilledButton.icon(
                                onPressed: () => _openEpisode(
                                  season.episodes.first.episodeUrl,
                                  '${info.title} - ${season.episodes.first.episodeTitle}',
                                ),
                                icon: const Icon(Icons.play_arrow),
                                label: Text('Tonton ${season.episodes.first.episodeNumber}'),
                              ),
                            if (history != null)
                              FilledButton.tonalIcon(
                                onPressed: () => _openEpisode(
                                  history.link,
                                  '${info.title} ${history.episode ?? ''}'.trim(),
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
                            '${info.title} ${history.episode ?? ''}'.trim(),
                            historyData: HistoryAdditionalData(
                              lastDuration: history.lastDuration,
                              resolution: history.resolution,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      DetailSynopsisCard(synopsis: info.synopsis),
                      const SizedBox(height: 16),
                      if (d.seasons.isNotEmpty) ...[
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            const Text('Season:', style: TextStyle(fontWeight: FontWeight.bold)),
                            ...d.seasons.map(
                              (sNum) => ChoiceChip(
                                label: Text('Season $sNum'),
                                selected: season.seasonNumber == sNum,
                                onSelected: _loadingSeason
                                    ? null
                                    : (sel) {
                                        if (sel && season.seasonNumber != sNum) {
                                          _selectSeason(sNum);
                                        }
                                      },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                      ],
                      EpisodeListHeader(
                        title: season.season,
                        totalCount: season.episodes.length,
                        reversed: _reversed,
                        onToggleOrder: () => setState(() => _reversed = !_reversed),
                        onFilterChanged: (val) => setState(() => _filter = val),
                      ),
                      const SizedBox(height: 10),
                      if (_loadingSeason)
                        const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: CircularProgressIndicator(),
                          ),
                        )
                      else
                        DesktopItemGrid(
                          itemCount: filtered.length,
                          mainAxisExtent: 76,
                          itemBuilder: (_, idx) {
                            final ep = filtered[idx];
                            final isLastWatched = isHistoryEntryMatch(
                              history,
                              itemUrl: ep.episodeUrl,
                              itemLabel: 'Episode ${ep.episodeNumber}',
                            );
                            final theme = Theme.of(context);
                            return Card(
                              color: isLastWatched
                                  ? theme.colorScheme.secondaryContainer.withValues(alpha: 0.6)
                                  : null,
                              child: ListTile(
                                leading: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: SizedBox(
                                    width: 84,
                                    height: 48,
                                    child: NetworkImageBox(
                                      url: ep.episodeImage,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                ),
                                title: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        ep.episodeTitle.isNotEmpty
                                            ? '${ep.episodeNumber}: ${ep.episodeTitle}'
                                            : 'Episode ${ep.episodeNumber}',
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
                                trailing: Icon(
                                  isLastWatched
                                      ? Icons.play_circle_filled
                                      : Icons.play_circle_outline,
                                  color: isLastWatched ? theme.colorScheme.primary : null,
                                ),
                                onTap: () => _openEpisode(
                                  ep.episodeUrl,
                                  '${info.title} - Episode ${ep.episodeNumber}',
                                ),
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

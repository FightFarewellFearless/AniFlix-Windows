import 'package:flutter/material.dart';

import '../models/anime.dart';
import '../models/comics.dart';
import '../models/film.dart';
import '../models/movie.dart';
import '../models/novel.dart';
import '../screens/loading/from_url_screen.dart';
import 'network_image_box.dart';

enum MediaCardType { anime, movie, comics, film, novel }

class ListAnimeCard extends StatefulWidget {
  final MediaCardType type;
  final String title;
  final String thumbnailUrl;
  final String link;
  final String badgeText;
  final String? rating;
  final String footerText;
  final IconData footerIcon;
  final double width;
  final double height;

  const ListAnimeCard({
    super.key,
    required this.type,
    required this.title,
    required this.thumbnailUrl,
    required this.link,
    required this.badgeText,
    this.rating,
    required this.footerText,
    required this.footerIcon,
    this.width = 160,
    this.height = 224,
  });

  factory ListAnimeCard.fromAnime(NewAnimeList item, {Key? key}) {
    return ListAnimeCard(
      key: key,
      type: MediaCardType.anime,
      title: item.title,
      thumbnailUrl: item.thumbnailUrl,
      link: item.streamingLink,
      badgeText: item.episode,
      footerText: item.releaseDay,
      footerIcon: Icons.calendar_today,
    );
  }

  factory ListAnimeCard.fromMovie(MovieSummary item, {Key? key}) {
    return ListAnimeCard(
      key: key,
      type: MediaCardType.movie,
      title: item.title,
      thumbnailUrl: item.thumbnailUrl,
      link: item.url,
      badgeText: 'Movie',
      footerText: 'Sub Indo',
      footerIcon: Icons.subtitles_outlined,
    );
  }

  factory ListAnimeCard.fromFilm(FilmHomePageItem item, {Key? key}) {
    return ListAnimeCard(
      key: key,
      type: MediaCardType.film,
      title: item.title,
      thumbnailUrl: item.thumbnailUrl,
      link: item.url,
      badgeText: item.contentType == 'movie' ? 'Movie' : 'Series',
      rating: item.rating != 'Unknown' ? item.rating : null,
      footerText: item.year,
      footerIcon: Icons.calendar_today,
    );
  }

  factory ListAnimeCard.fromComics(LatestComicsRelease item, {Key? key}) {
    return ListAnimeCard(
      key: key,
      type: MediaCardType.comics,
      title: item.title,
      thumbnailUrl: item.thumbnailUrl,
      link: item.detailUrl,
      badgeText: 'Ch. ${item.latestChapter}',
      footerText: item.updatedAt.isNotEmpty
          ? '${item.type} • ${_formatRelative(item.updatedAt)}'
          : item.type,
      footerIcon: Icons.auto_stories_outlined,
    );
  }

  factory ListAnimeCard.fromNovel(NovelLatestRelease item, {Key? key}) {
    return ListAnimeCard(
      key: key,
      type: MediaCardType.novel,
      title: item.title,
      thumbnailUrl: item.thumbnailUrl,
      link: item.detailUrl,
      badgeText: item.latestChapter,
      footerText: item.type,
      footerIcon: Icons.menu_book,
    );
  }

  static String _formatRelative(String iso) {
    final dt = DateTime.tryParse(iso);
    if (dt == null) return iso;
    final diff = DateTime.now().difference(dt);
    if (diff.inDays > 0) return '${diff.inDays}h lalu';
    if (diff.inHours > 0) return '${diff.inHours}j lalu';
    if (diff.inMinutes > 0) return '${diff.inMinutes}m lalu';
    return 'Baru saja';
  }

  @override
  State<ListAnimeCard> createState() => _ListAnimeCardState();
}

class _ListAnimeCardState extends State<ListAnimeCard> {
  bool _hovered = false;

  String get _fromUrlType => switch (widget.type) {
        MediaCardType.anime => 'anime',
        MediaCardType.movie => 'movie',
        MediaCardType.comics => 'comics',
        MediaCardType.film => 'film',
        MediaCardType.novel => 'novel',
      };

  IconData get _hoverActionIcon => switch (widget.type) {
        MediaCardType.comics || MediaCardType.novel => Icons.menu_book_rounded,
        _ => Icons.play_arrow_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Tooltip(
      message: widget.title,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedScale(
          scale: _hovered ? 1.028 : 1.0,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            margin: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
            width: widget.width + 16,
            height: widget.height + 66,
            decoration: BoxDecoration(
              color: isDark
                  ? (_hovered ? const Color(0xFF282832) : const Color(0xFF202027))
                  : (_hovered ? Colors.white : const Color(0xFFFAFAFC)),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _hovered
                    ? theme.colorScheme.primary.withValues(alpha: 0.75)
                    : theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
                width: _hovered ? 1.4 : 0.8,
              ),
              boxShadow: _hovered
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.12),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ]
                  : const [],
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => FromUrlScreen(
                      link: widget.link,
                      title: widget.title,
                      type: _fromUrlType,
                    ),
                  ),
                );
              },
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: NetworkImageBox(
                        url: widget.thumbnailUrl,
                        width: widget.width,
                        height: widget.height,
                        fit: BoxFit.cover,
                        borderRadius: BorderRadius.circular(8),
                        overlay: Stack(
                          children: [
                            if (_hovered)
                              Positioned.fill(
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.28),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Center(
                                    child: Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: theme.colorScheme.primary,
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        _hoverActionIcon,
                                        color: theme.colorScheme.onPrimary,
                                        size: 24,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            Positioned(
                              top: 6,
                              left: 6,
                              right: 6,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Flexible(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(alpha: 0.76),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        widget.badgeText,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (widget.rating != null && widget.rating!.isNotEmpty)
                                    Container(
                                      margin: const EdgeInsets.only(left: 4),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(alpha: 0.76),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.star_rounded,
                                            size: 13,
                                            color: Color(0xFFFFD700),
                                          ),
                                          const SizedBox(width: 2),
                                          Text(
                                            widget.rating!,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: Colors.white,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: _hovered
                            ? theme.colorScheme.primary
                            : theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Icon(
                          widget.footerIcon,
                          size: 12,
                          color: theme.colorScheme.tertiary,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            widget.footerText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: theme.colorScheme.tertiary.withValues(alpha: 0.9),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../models/anime.dart';
import '../../models/comics.dart';
import '../../models/film.dart';
import '../../models/movie.dart';
import '../../models/novel.dart';
import '../../scrapers/anime_movie_scraper.dart';
import '../../scrapers/anime_series_scraper.dart';
import '../../scrapers/comics_v2_scraper.dart';
import '../../scrapers/film_scraper.dart';
import '../../scrapers/novel_scraper.dart';
import '../../services/cf_bypass_service.dart';
import '../../state/home_state.dart';
import '../../widgets/announcement_dialog.dart';
import '../../widgets/list_anime_card.dart';
import '../../widgets/skeleton_loader.dart';
import '../../widgets/social_buttons.dart';
import '../loading/from_url_screen.dart';
import 'see_more_screen.dart';

class AnimeListTab extends StatefulWidget {
  const AnimeListTab({super.key});

  @override
  State<AnimeListTab> createState() => _AnimeListTabState();
}

class _AnimeListTabState extends State<AnimeListTab> {
  final ScrollController _mainScrollController = ScrollController();

  bool _isRefreshing = false;
  bool _isHomeLoading = true;
  bool _isHomeError = false;

  FilmHomepageData _filmHomepage = const FilmHomepageData(featured: [], trending: []);
  bool _isFilmHomeLoading = true;
  bool _isFilmHomeError = false;
  bool _isFilmHomeCaptcha = false;

  bool _isLatestFilmLoading = true;
  bool _isLatestFilmError = false;
  bool _isLatestFilmCaptcha = false;

  bool _isLatestSeriesLoading = true;
  bool _isLatestSeriesError = false;
  bool _isLatestSeriesCaptcha = false;

  bool _isMovieLoading = true;
  bool _isMovieError = false;
  bool _isMovieCaptcha = false;

  bool _isComicsLoading = true;
  bool _isComicsError = false;

  bool _isNovelLoading = true;
  bool _isNovelError = false;
  bool _isNovelCaptcha = false;

  bool _jadwalHidden = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AnnouncementChecker.checkAndShow(context);
      _loadAll();
    });
  }

  @override
  void dispose() {
    _mainScrollController.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    await Future.wait([
      _loadAnimeHome(),
      _loadFilmHomepage(),
      _loadLatestMoviesFilm(),
      _loadLatestSeriesFilm(),
      _loadAnimeMovies(),
      _loadComics(),
      _loadNovels(),
    ]);
  }

  Future<void> _refreshAll() async {
    if (_isRefreshing) return;
    setState(() => _isRefreshing = true);
    if (_mainScrollController.hasClients) {
      _mainScrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
    await _loadAll();
    if (mounted) {
      setState(() => _isRefreshing = false);
    }
  }

  Future<void> _refreshFilmSections() async {
    await Future.wait([
      _loadFilmHomepage(),
      _loadLatestMoviesFilm(),
      _loadLatestSeriesFilm(),
    ]);
  }

  Future<void> _loadAnimeHome() async {
    if (mounted) {
      setState(() {
        _isHomeLoading = true;
        _isHomeError = false;
      });
    }
    try {
      await AnimeSeriesScraper.fetchLatestDomain().catchError((_) {});
      final home = await AnimeAPI.home();
      if (!mounted) return;
      context.read<HomeState>().setAnimeHome(home);
    } catch (_) {
      if (mounted) setState(() => _isHomeError = true);
    } finally {
      if (mounted) setState(() => _isHomeLoading = false);
    }
  }

  Future<void> _loadFilmHomepage() async {
    if (mounted) {
      setState(() {
        _isFilmHomeLoading = true;
        _isFilmHomeError = false;
        _isFilmHomeCaptcha = false;
      });
    }
    try {
      final data = await FilmScraper.getHomepage();
      if (!mounted) return;
      setState(() => _filmHomepage = data);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isFilmHomeError = true;
          _isFilmHomeCaptcha = e.toString().contains('Silahkan selesaikan captcha');
        });
      }
    } finally {
      if (mounted) setState(() => _isFilmHomeLoading = false);
    }
  }

  Future<void> _loadLatestMoviesFilm() async {
    if (mounted) {
      setState(() {
        _isLatestFilmLoading = true;
        _isLatestFilmError = false;
        _isLatestFilmCaptcha = false;
      });
    }
    try {
      final list = await FilmScraper.getLatestMovies();
      if (!mounted) return;
      context.read<HomeState>().setLatestFilms(list);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLatestFilmError = true;
          _isLatestFilmCaptcha = e.toString().contains('Silahkan selesaikan captcha');
        });
      }
    } finally {
      if (mounted) setState(() => _isLatestFilmLoading = false);
    }
  }

  Future<void> _loadLatestSeriesFilm() async {
    if (mounted) {
      setState(() {
        _isLatestSeriesLoading = true;
        _isLatestSeriesError = false;
        _isLatestSeriesCaptcha = false;
      });
    }
    try {
      final list = await FilmScraper.getLatestSeries();
      if (!mounted) return;
      context.read<HomeState>().setLatestSeries(list);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLatestSeriesError = true;
          _isLatestSeriesCaptcha = e.toString().contains('Silahkan selesaikan captcha');
        });
      }
    } finally {
      if (mounted) setState(() => _isLatestSeriesLoading = false);
    }
  }

  Future<void> _loadAnimeMovies() async {
    if (mounted) {
      setState(() {
        _isMovieLoading = true;
        _isMovieError = false;
        _isMovieCaptcha = false;
      });
    }
    try {
      final list = await AnimeMovieScraper.getLatestMovie();
      if (!mounted) return;
      context.read<HomeState>().setMovies(list);
    } catch (e) {
      final isCaptcha = e.toString().contains('Silahkan selesaikan captcha');
      if (isCaptcha) {
        final solved = await CfBypassService.instance.trySilentBypass(
          '${AnimeMovieScraper.baseUrl}genre/',
        );
        if (!mounted) return;
        if (solved) {
          try {
            final list = await AnimeMovieScraper.getLatestMovie();
            if (!mounted) return;
            context.read<HomeState>().setMovies(list);
            return;
          } catch (retryErr) {
            if (mounted) {
              setState(() {
                _isMovieError = true;
                _isMovieCaptcha = retryErr.toString().contains(
                  'Silahkan selesaikan captcha',
                );
              });
            }
            return;
          }
        }
      }
      if (mounted) {
        setState(() {
          _isMovieError = true;
          _isMovieCaptcha = isCaptcha;
        });
      }
    } finally {
      if (mounted) setState(() => _isMovieLoading = false);
    }
  }

  Future<void> _loadComics() async {
    if (mounted) {
      setState(() {
        _isComicsLoading = true;
        _isComicsError = false;
      });
    }
    try {
      final list = await ComicsV2Scraper.getLatestComicsReleases();
      if (!mounted) return;
      context.read<HomeState>().setComics(list);
    } catch (_) {
      if (mounted) setState(() => _isComicsError = true);
    } finally {
      if (mounted) setState(() => _isComicsLoading = false);
    }
  }

  Future<void> _loadNovels() async {
    if (mounted) {
      setState(() {
        _isNovelLoading = true;
        _isNovelError = false;
        _isNovelCaptcha = false;
      });
    }
    try {
      final list = await NovelScraper.getLatestRelease();
      if (!mounted) return;
      context.read<HomeState>().setNovels(list);
    } catch (e) {
      final isCaptcha = e.toString().contains('Silahkan selesaikan captcha');
      if (isCaptcha) {
        final solved = await CfBypassService.instance.trySilentBypass(
          NovelScraper.baseUrl,
        );
        if (!mounted) return;
        if (solved) {
          try {
            final list = await NovelScraper.getLatestRelease();
            if (!mounted) return;
            context.read<HomeState>().setNovels(list);
            return;
          } catch (retryErr) {
            if (mounted) {
              setState(() {
                _isNovelError = true;
                _isNovelCaptcha = retryErr.toString().contains(
                  'Silahkan selesaikan captcha',
                );
              });
            }
            return;
          }
        }
      }
      if (mounted) {
        setState(() {
          _isNovelError = true;
          _isNovelCaptcha = isCaptcha;
        });
      }
    } finally {
      if (mounted) setState(() => _isNovelLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final homeState = context.watch<HomeState>();
    final jadwalKeys =
        _jadwalHidden ? <String>[] : homeState.animeHome.jadwalAnime.keys.toList();

    return RefreshIndicator(
      onRefresh: _refreshAll,
      child: ListView(
        controller: _mainScrollController,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        children: [
          // Sleek Windows Desktop Top Command Bar
          Card(
            margin: const EdgeInsets.only(bottom: 16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              child: Column(
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'AniFlix',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(width: 10),
                          const _ClockBatteryBadge(),
                        ],
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          JoinDiscordButton(
                            backgroundColor: theme.colorScheme.surfaceContainerHighest,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          ),
                          GithubButton(
                            backgroundColor: theme.colorScheme.surfaceContainerHighest,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          ),
                          FilledButton.icon(
                            onPressed: _isRefreshing ? null : _refreshAll,
                            icon: _isRefreshing
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('Muat Ulang'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const _MarqueeQuoteBar(),
                ],
              ),
            ),
          ),

          // 1. Episode Anime Terbaru
          _HorizontalMediaSection<NewAnimeList>(
            title: 'Episode Anime Terbaru',
            isLoading: _isHomeLoading || _isRefreshing,
            isError: _isHomeError && homeState.animeHome.newAnime.isEmpty,
            onRetry: _loadAnimeHome,
            items: homeState.animeHome.newAnime.take(25).toList(),
            onSeeMore: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SeeMoreScreen(type: SeeMoreType.animeList),
                ),
              );
            },
            itemBuilder: (item) => ListAnimeCard.fromAnime(item),
          ),

          // 2. Film Unggulan
          _HorizontalMediaSection<FilmHomePageItem>(
            title: 'Film Unggulan',
            isLoading: _isFilmHomeLoading || _isRefreshing,
            isError: _isFilmHomeError,
            isCaptchaError: _isFilmHomeCaptcha,
            onSolveCaptcha: () => CfBypassService.instance.openWebViewCF(
              true,
              FilmScraper.filmBaseUrl,
              _refreshFilmSections,
            ),
            onRetry: _loadFilmHomepage,
            items: _filmHomepage.featured.take(25).toList(),
            itemBuilder: (item) => ListAnimeCard.fromFilm(item),
          ),

          // 3. Film Trending
          _HorizontalMediaSection<FilmHomePageItem>(
            title: 'Film Trending',
            isLoading: _isFilmHomeLoading || _isRefreshing,
            isError: _isFilmHomeError,
            isCaptchaError: _isFilmHomeCaptcha,
            onSolveCaptcha: () => CfBypassService.instance.openWebViewCF(
              true,
              FilmScraper.filmBaseUrl,
              _refreshFilmSections,
            ),
            onRetry: _loadFilmHomepage,
            items: _filmHomepage.trending.take(25).toList(),
            itemBuilder: (item) => ListAnimeCard.fromFilm(item),
          ),

          // 4. Film Terbaru
          _HorizontalMediaSection<FilmHomePageItem>(
            title: 'Film Terbaru',
            isLoading: _isLatestFilmLoading || _isRefreshing,
            isError: _isLatestFilmError,
            isCaptchaError: _isLatestFilmCaptcha,
            onSolveCaptcha: () => CfBypassService.instance.openWebViewCF(
              true,
              FilmScraper.filmBaseUrl,
              _refreshFilmSections,
            ),
            onRetry: _loadLatestMoviesFilm,
            items: homeState.latestFilms.take(36).toList(),
            onSeeMore: homeState.latestFilms.isEmpty
                ? null
                : () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const SeeMoreScreen(type: SeeMoreType.filmList),
                      ),
                    );
                  },
            itemBuilder: (item) => ListAnimeCard.fromFilm(item),
          ),

          // 5. Series Terbaru
          _HorizontalMediaSection<FilmHomePageItem>(
            title: 'Series Terbaru',
            isLoading: _isLatestSeriesLoading || _isRefreshing,
            isError: _isLatestSeriesError,
            isCaptchaError: _isLatestSeriesCaptcha,
            onSolveCaptcha: () => CfBypassService.instance.openWebViewCF(
              true,
              FilmScraper.filmBaseUrl,
              _refreshFilmSections,
            ),
            onRetry: _loadLatestSeriesFilm,
            items: homeState.latestSeries.take(36).toList(),
            onSeeMore: homeState.latestSeries.isEmpty
                ? null
                : () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const SeeMoreScreen(type: SeeMoreType.seriesList),
                      ),
                    );
                  },
            itemBuilder: (item) => ListAnimeCard.fromFilm(item),
          ),

          // 6. Movie Terbaru (AnimeSail)
          _HorizontalMediaSection<MovieSummary>(
            title: 'Movie Anime Terbaru',
            isLoading: _isMovieLoading || _isRefreshing,
            isError: _isMovieError,
            isCaptchaError: _isMovieCaptcha,
            onSolveCaptcha: () => CfBypassService.instance.openWebViewCF(
              true,
              '${AnimeMovieScraper.baseUrl}genre/',
              _loadAnimeMovies,
            ),
            onRetry: _loadAnimeMovies,
            items: homeState.movies.take(25).toList(),
            onSeeMore: homeState.movies.isEmpty
                ? null
                : () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const SeeMoreScreen(type: SeeMoreType.movieList),
                      ),
                    );
                  },
            itemBuilder: (item) => ListAnimeCard.fromMovie(item),
          ),

          // 7. Komik Terbaru
          _HorizontalMediaSection<LatestComicsRelease>(
            title: 'Komik Terbaru',
            isLoading: _isComicsLoading || _isRefreshing,
            isError: _isComicsError,
            onRetry: _loadComics,
            items: homeState.comics.take(24).toList(),
            onSeeMore: homeState.comics.isEmpty
                ? null
                : () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const SeeMoreScreen(type: SeeMoreType.comicsList),
                      ),
                    );
                  },
            itemBuilder: (item) => ListAnimeCard.fromComics(item),
          ),

          // 8. Novel Terbaru
          _HorizontalMediaSection<NovelLatestRelease>(
            title: 'Novel Terbaru',
            isLoading: _isNovelLoading || _isRefreshing,
            isError: _isNovelError,
            isCaptchaError: _isNovelCaptcha,
            onSolveCaptcha: () => CfBypassService.instance.openWebViewCF(
              true,
              NovelScraper.baseUrl,
              _loadNovels,
            ),
            onRetry: _loadNovels,
            items: homeState.novels.take(10).toList(),
            onSeeMore: homeState.novels.isEmpty
                ? null
                : () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const SeeMoreScreen(type: SeeMoreType.novelList),
                      ),
                    );
                  },
            itemBuilder: (item) => ListAnimeCard.fromNovel(item),
          ),

          // 9. Jadwal Anime toggle + multi-column desktop schedule grid
          Card(
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(() => _jadwalHidden = !_jadwalHidden),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                child: Row(
                  children: [
                    Icon(Icons.calendar_month_rounded, color: theme.colorScheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Jadwal Rilis Anime Mingguan',
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ),
                    Text(
                      _jadwalHidden ? 'Tampilkan' : 'Sembunyikan',
                      style: TextStyle(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      _jadwalHidden
                          ? Icons.keyboard_arrow_down_rounded
                          : Icons.keyboard_arrow_up_rounded,
                    ),
                  ],
                ),
              ),
            ),
          ),

          if (jadwalKeys.isNotEmpty) ...[
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final cols = constraints.maxWidth >= 1040
                    ? 3
                    : (constraints.maxWidth >= 680 ? 2 : 1);
                final spacing = 12.0;
                final cardWidth = (constraints.maxWidth - (cols - 1) * spacing) / cols;

                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: jadwalKeys.map((day) {
                    final dayItems = homeState.animeHome.jadwalAnime[day] ?? const [];
                    return SizedBox(
                      width: cardWidth,
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primaryContainer,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '$day (${dayItems.length})',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: theme.colorScheme.onPrimaryContainer,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              ...List.generate(dayItems.length, (i) {
                                final item = dayItems[i];
                                return Material(
                                  color: i.isEven
                                      ? (isDark
                                          ? const Color(0xFF23232B)
                                          : const Color(0xFFF6F6FA))
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(6),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(6),
                                    onTap: () {
                                      Navigator.of(context).push(
                                        MaterialPageRoute<void>(
                                          builder: (_) => FromUrlScreen(
                                            link: item.link,
                                            title: item.title,
                                          ),
                                        ),
                                      );
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 8,
                                        horizontal: 10,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              item.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: theme.textTheme.bodyMedium,
                                            ),
                                          ),
                                          Icon(
                                            Icons.chevron_right,
                                            size: 16,
                                            color: theme.colorScheme.onSurfaceVariant,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              }),
                            ],
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _HorizontalMediaSection<T> extends StatefulWidget {
  final String title;
  final bool isLoading;
  final bool isError;
  final bool isCaptchaError;
  final VoidCallback? onSolveCaptcha;
  final VoidCallback? onRetry;
  final VoidCallback? onSeeMore;
  final List<T> items;
  final Widget Function(T item) itemBuilder;

  const _HorizontalMediaSection({
    required this.title,
    required this.isLoading,
    required this.isError,
    this.isCaptchaError = false,
    this.onSolveCaptcha,
    this.onRetry,
    this.onSeeMore,
    required this.items,
    required this.itemBuilder,
  });

  @override
  State<_HorizontalMediaSection<T>> createState() => _HorizontalMediaSectionState<T>();
}

class _HorizontalMediaSectionState<T> extends State<_HorizontalMediaSection<T>> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollBy(double delta) {
    if (!_scrollController.hasClients) return;
    final target = (_scrollController.offset + delta).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    _scrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_scrollController.hasClients) return;
    final shiftHeld = HardwareKeyboard.instance.isShiftPressed;
    if (event.scrollDelta.dx != 0) {
      _scrollController.jumpTo(
        (_scrollController.offset + event.scrollDelta.dx)
            .clamp(0.0, _scrollController.position.maxScrollExtent),
      );
    } else if (shiftHeld && event.scrollDelta.dy != 0) {
      _scrollController.jumpTo(
        (_scrollController.offset + event.scrollDelta.dy)
            .clamp(0.0, _scrollController.position.maxScrollExtent),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Container(
                    width: 4,
                    height: 18,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                  if (widget.items.isNotEmpty) ...[
                    IconButton.outlined(
                      tooltip: 'Geser kiri (Shift + Scroll)',
                      iconSize: 18,
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _scrollBy(-520),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    const SizedBox(width: 4),
                    IconButton.outlined(
                      tooltip: 'Geser kanan (Shift + Scroll)',
                      iconSize: 18,
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _scrollBy(520),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                  if (widget.onSeeMore != null) ...[
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: widget.onSeeMore,
                      icon: const Text('Lihat Semua'),
                      label: const Icon(Icons.arrow_forward_rounded, size: 16),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            if (widget.isLoading)
              const _SkeletonCarousel()
            else if (widget.isError)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.errorContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            widget.isCaptchaError ? Icons.shield_outlined : Icons.error_outline,
                            color: theme.colorScheme.error,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            widget.isCaptchaError
                                ? 'Server meminta verifikasi browser untuk memuat bagian ini.'
                                : 'Gagal mengambil data bagian ini.',
                            style: TextStyle(
                              color: theme.colorScheme.onErrorContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          if (widget.isCaptchaError && widget.onSolveCaptcha != null)
                            FilledButton.icon(
                              onPressed: widget.onSolveCaptcha,
                              icon: const Icon(Icons.open_in_browser, size: 18),
                              label: const Text('Buka Verifikasi'),
                            ),
                          if (widget.onRetry != null)
                            OutlinedButton.icon(
                              onPressed: widget.onRetry,
                              icon: const Icon(Icons.refresh, size: 18),
                              label: const Text('Coba Lagi'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              )
            else if (widget.items.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Text('Data tidak tersedia'),
              )
            else
              SizedBox(
                height: 298,
                child: Listener(
                  onPointerSignal: _handlePointerSignal,
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context).copyWith(
                      dragDevices: {
                        PointerDeviceKind.touch,
                        PointerDeviceKind.mouse,
                        PointerDeviceKind.trackpad,
                      },
                    ),
                    child: Scrollbar(
                      controller: _scrollController,
                      child: ListView.builder(
                        controller: _scrollController,
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 11),
                        itemCount: widget.items.length,
                        itemBuilder: (_, idx) => widget.itemBuilder(widget.items[idx]),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SkeletonCarousel extends StatelessWidget {
  const _SkeletonCarousel();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 290,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        itemCount: 7,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SkeletonLoader(
              width: 160,
              height: 224,
              borderRadius: BorderRadius.circular(8),
            ),
            const SizedBox(height: 8),
            const SkeletonLoader(width: 160, height: 16),
            const SizedBox(height: 6),
            const Row(
              children: [
                SkeletonLoader(width: 75, height: 14),
                SizedBox(width: 6),
                SkeletonLoader(width: 75, height: 14),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MarqueeQuoteBar extends StatefulWidget {
  const _MarqueeQuoteBar();

  @override
  State<_MarqueeQuoteBar> createState() => _MarqueeQuoteBarState();
}

class _MarqueeQuoteBarState extends State<_MarqueeQuoteBar>
    with SingleTickerProviderStateMixin {
  List<String> _quotes = ['"AniFlix"'];
  String _current = '"AniFlix"';
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 14),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _pickNext();
        }
      });
    _loadQuotes();
  }

  Future<void> _loadQuotes() async {
    try {
      final raw = await rootBundle.loadString('assets/runningText.json');
      final list = jsonDecode(raw) as List<dynamic>;
      final parsed = list
          .map((e) => '"${e['quote']}" - ${e['by']}')
          .where((s) => s.isNotEmpty)
          .toList();
      if (parsed.isNotEmpty && mounted) {
        _quotes = parsed;
        _pickNext();
      }
    } catch (_) {}
  }

  void _pickNext() {
    if (!mounted) return;
    setState(() {
      _current = _quotes[Random().nextInt(_quotes.length)];
    });
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return SizedBox(
      height: 20,
      child: ClipRect(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, child) {
            final t = _controller.value;
            return FractionalTranslation(
              translation: Offset(1.0 - 2.0 * t, 0),
              child: child,
            );
          },
          child: Text(
            _current,
            maxLines: 1,
            overflow: TextOverflow.visible,
            softWrap: false,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w600,
              fontSize: 12.5,
            ),
          ),
        ),
      ),
    );
  }
}

class _ClockBatteryBadge extends StatefulWidget {
  const _ClockBatteryBadge();

  @override
  State<_ClockBatteryBadge> createState() => _ClockBatteryBadgeState();
}

class _ClockBatteryBadgeState extends State<_ClockBatteryBadge> {
  final Battery _battery = Battery();
  String _timeString = '';
  int? _batteryLevel;
  Timer? _clockTimer;
  Timer? _batteryTimer;

  @override
  void initState() {
    super.initState();
    _timeString = DateFormat('HH:mm:ss').format(DateTime.now());
    _updateBattery();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final nowStr = DateFormat('HH:mm:ss').format(DateTime.now());
      if (nowStr != _timeString && mounted) {
        setState(() => _timeString = nowStr);
      }
    });
    _batteryTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      _updateBattery();
    });
  }

  Future<void> _updateBattery() async {
    int? lvl;
    try {
      lvl = await _battery.batteryLevel;
    } catch (_) {
      lvl = null;
    }
    if (lvl != _batteryLevel && mounted) {
      setState(() => _batteryLevel = lvl);
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _batteryTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        '$_timeString${_batteryLevel != null ? ' • $_batteryLevel%' : ''}',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: theme.colorScheme.onPrimaryContainer,
        ),
      ),
    );
  }
}

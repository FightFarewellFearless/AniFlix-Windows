import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/anime.dart';

import '../../scrapers/anime_movie_scraper.dart';
import '../../scrapers/anime_series_scraper.dart';
import '../../scrapers/comics_v2_scraper.dart';
import '../../scrapers/film_scraper.dart';
import '../../scrapers/novel_scraper.dart';
import '../../state/app_overlays.dart';
import '../../state/home_state.dart';
import '../../widgets/list_anime_card.dart';

enum SeeMoreType {
  animeList,
  movieList,
  comicsList,
  filmList,
  seriesList,
  novelList,
}

class SeeMoreScreen extends StatefulWidget {
  final SeeMoreType type;

  const SeeMoreScreen({super.key, required this.type});

  @override
  State<SeeMoreScreen> createState() => _SeeMoreScreenState();
}

class _SeeMoreScreenState extends State<SeeMoreScreen> {
  bool _isLoadingMore = false;

  String get _title => switch (widget.type) {
        SeeMoreType.filmList => 'Film terbaru',
        SeeMoreType.seriesList => 'Series terbaru',
        SeeMoreType.movieList => 'Movie terbaru',
        SeeMoreType.comicsList => 'Komik terbaru',
        SeeMoreType.novelList => 'Novel terbaru',
        SeeMoreType.animeList => 'Anime terbaru',
      };

  Future<void> _loadMore() async {
    if (_isLoadingMore) return;
    setState(() => _isLoadingMore = true);
    final homeState = context.read<HomeState>();

    try {
      switch (widget.type) {
        case SeeMoreType.animeList:
          final current = homeState.animeHome.newAnime;
          final page = (current.length / 25).round();
          final next = await AnimeAPI.newAnime(page: page + 1);
          final combined = [...current, ...next];
          final seen = <String>{};
          final unique = combined.where((e) => seen.add(e.title)).toList();
          homeState.setAnimeHome(
            homeState.animeHome.jadwalAnime.isNotEmpty
                ? homeState.animeHome.copyWith(newAnime: unique)
                : homeState.animeHome.copyWith(newAnime: unique),
          );
          break;
        case SeeMoreType.movieList:
          final current = homeState.movies;
          final page = (current.length / 20).round();
          final next = await AnimeMovieScraper.getLatestMovie(page: page + 1);
          final combined = [...current, ...next];
          final seen = <String>{};
          homeState.setMovies(combined.where((e) => seen.add(e.title)).toList());
          break;
        case SeeMoreType.filmList:
          final current = homeState.latestFilms;
          final page = (current.length / 30).round();
          final next = await FilmScraper.getLatestMovies(page: page + 1);
          final combined = [...current, ...next];
          final seen = <String>{};
          homeState.setLatestFilms(combined.where((e) => seen.add(e.title)).toList());
          break;
        case SeeMoreType.seriesList:
          final current = homeState.latestSeries;
          final page = (current.length / 30).round();
          final next = await FilmScraper.getLatestSeries(page: page + 1);
          final combined = [...current, ...next];
          final seen = <String>{};
          homeState.setLatestSeries(combined.where((e) => seen.add(e.title)).toList());
          break;
        case SeeMoreType.comicsList:
          final current = homeState.comics;
          final page = (current.length / 24).round();
          final next = await ComicsV2Scraper.getLatestComicsReleases(page: page + 1);
          final combined = [...current, ...next];
          final seen = <String>{};
          homeState.setComics(combined.where((e) => seen.add(e.title)).toList());
          break;
        case SeeMoreType.novelList:
          final current = homeState.novels;
          final page = (current.length ~/ 10) + 1;
          final next = await NovelScraper.getLatestRelease(page: page + 1);
          final combined = [...current, ...next];
          final seen = <String>{};
          homeState.setNovels(combined.where((e) => seen.add(e.title)).toList());
          break;
      }
    } catch (_) {
      DialogManager.showToast('Error saat memuat item');
    } finally {
      if (mounted) setState(() => _isLoadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final homeState = context.watch<HomeState>();
    final cards = switch (widget.type) {
      SeeMoreType.animeList =>
        homeState.animeHome.newAnime.map((e) => ListAnimeCard.fromAnime(e)).toList(),
      SeeMoreType.movieList =>
        homeState.movies.map((e) => ListAnimeCard.fromMovie(e)).toList(),
      SeeMoreType.filmList =>
        homeState.latestFilms.map((e) => ListAnimeCard.fromFilm(e)).toList(),
      SeeMoreType.seriesList =>
        homeState.latestSeries.map((e) => ListAnimeCard.fromFilm(e)).toList(),
      SeeMoreType.comicsList =>
        homeState.comics.map((e) => ListAnimeCard.fromComics(e)).toList(),
      SeeMoreType.novelList =>
        homeState.novels.map((e) => ListAnimeCard.fromNovel(e)).toList(),
    };

    return Scaffold(
      appBar: AppBar(title: Text(_title, style: const TextStyle(fontWeight: FontWeight.bold))),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.all(12),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 195,
                mainAxisExtent: 296,
                crossAxisSpacing: 4,
                mainAxisSpacing: 4,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, index) => cards[index],
                childCount: cards.length,
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              child: Column(
                children: [
                  if (_isLoadingMore)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 12),
                      child: CircularProgressIndicator(),
                    ),
                  SizedBox(
                    width: 280,
                    child: FilledButton.tonal(
                      onPressed: _isLoadingMore ? null : _loadMore,
                      child: const Text('Lihat lebih banyak'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

extension on EpisodeBaruHome {
  EpisodeBaruHome copyWith({List<NewAnimeList>? newAnime}) {
    return EpisodeBaruHome(
      newAnime: newAnime ?? this.newAnime,
      jadwalAnime: jadwalAnime,
    );
  }
}

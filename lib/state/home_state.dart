import 'package:flutter/foundation.dart';

import '../models/anime.dart';
import '../models/comics.dart';
import '../models/film.dart';
import '../models/movie.dart';
import '../models/novel.dart';

class HomeState extends ChangeNotifier {
  EpisodeBaruHome animeHome = const EpisodeBaruHome(newAnime: [], jadwalAnime: {});
  List<MovieSummary> movies = [];
  List<FilmHomePageItem> latestFilms = [];
  List<FilmHomePageItem> latestSeries = [];
  List<LatestComicsRelease> comics = [];
  List<NovelLatestRelease> novels = [];

  void setAnimeHome(EpisodeBaruHome value) {
    animeHome = value;
    notifyListeners();
  }

  void setMovies(List<MovieSummary> value) {
    movies = value;
    notifyListeners();
  }

  void setLatestFilms(List<FilmHomePageItem> value) {
    latestFilms = value;
    notifyListeners();
  }

  void setLatestSeries(List<FilmHomePageItem> value) {
    latestSeries = value;
    notifyListeners();
  }

  void setComics(List<LatestComicsRelease> value) {
    comics = value;
    notifyListeners();
  }

  void setNovels(List<NovelLatestRelease> value) {
    novels = value;
    notifyListeners();
  }
}

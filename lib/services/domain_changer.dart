import '../scrapers/anime_movie_scraper.dart';
import '../scrapers/anime_series_scraper.dart';
import '../scrapers/comics1_scraper.dart';
import '../scrapers/comics2_scraper.dart';
import '../scrapers/film_scraper.dart';
import '../scrapers/komiku_scraper.dart';
import '../scrapers/novel_scraper.dart';

enum MediaSiteType { komiku, comics1, comics2, anime, movie, film, novel }

class DomainChanger {
  static MediaSiteType? determineType(String url) {
    final host = Uri.tryParse(url)?.host ?? '';
    if (host.contains(NovelScraper.alias)) return MediaSiteType.novel;
    if (host.contains(KomikuScraper.alias)) return MediaSiteType.komiku;
    if (host.contains(Comics1Scraper.alias)) return MediaSiteType.comics1;
    if (host.contains(Comics2Scraper.alias)) return MediaSiteType.comics2;
    if (host.contains(AnimeSeriesScraper.alias)) return MediaSiteType.anime;
    if (host.contains(FilmScraper.alias)) return MediaSiteType.film;
    if (host.contains(AnimeMovieScraper.alias)) return MediaSiteType.movie;
    return null;
  }

  static String generateUrlWithLatestDomain(String url) {
    final uri = Uri.parse(url);
    final type = determineType(url);
    if (type == null) return uri.toString();

    final (newDomain, matchedAlias) = switch (type) {
      MediaSiteType.novel => (NovelScraper.domain, NovelScraper.alias),
      MediaSiteType.komiku => (KomikuScraper.domain, KomikuScraper.alias),
      MediaSiteType.comics1 => (Comics1Scraper.domain, Comics1Scraper.alias),
      MediaSiteType.comics2 => (Comics2Scraper.domain, Comics2Scraper.alias),
      MediaSiteType.anime => (AnimeSeriesScraper.domain, AnimeSeriesScraper.alias),
      MediaSiteType.film => (FilmScraper.filmDomain, FilmScraper.alias),
      MediaSiteType.movie => (AnimeMovieScraper.domain, AnimeMovieScraper.alias),
    };

    final oldAliasIndex = uri.host.indexOf(matchedAlias);
    final newAliasIndex = newDomain.indexOf(matchedAlias);

    final oldSubdomain = oldAliasIndex > 0 ? uri.host.substring(0, oldAliasIndex) : '';
    final newSubdomain = newAliasIndex > 0 ? newDomain.substring(0, newAliasIndex) : '';

    final targetHost = newSubdomain.isNotEmpty ? newDomain : '$oldSubdomain$newDomain';
    return uri.replace(host: targetHost).toString();
  }
}

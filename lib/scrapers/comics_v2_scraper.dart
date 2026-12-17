import '../models/comics.dart';
import 'comics1_scraper.dart';
import 'comics2_scraper.dart';

class ComicsV2Scraper {
  static Future<List<LatestComicsRelease>> getLatestComicsReleases({int page = 1}) {
    return Comics1Scraper.getLatestReleases(page: page);
  }

  static Future<ComicsDetail> getComicsDetailFromUrl(String url) {
    if (url.contains(Comics1Scraper.alias)) {
      return Comics1Scraper.getDetailFromUrl(url);
    } else if (url.contains(Comics2Scraper.alias)) {
      return Comics2Scraper.getDetailFromUrl(url);
    }
    throw Exception('Unsupported URL');
  }

  static Future<ComicsReading> getComicsReading(String url) {
    if (url.contains(Comics1Scraper.alias)) {
      return Comics1Scraper.getReading(url);
    } else if (url.contains(Comics2Scraper.alias)) {
      return Comics2Scraper.getReading(url);
    }
    throw Exception('Unsupported URL');
  }

  static Future<List<ComicsSearchItem>> comicsSearch(String query) async {
    final results = await Future.wait([
      Comics1Scraper.search(query).catchError((_) => <ComicsSearchItem>[]),
      Comics2Scraper.search(query).catchError((_) => <ComicsSearchItem>[]),
    ]);
    return [...results[0], ...results[1]];
  }
}

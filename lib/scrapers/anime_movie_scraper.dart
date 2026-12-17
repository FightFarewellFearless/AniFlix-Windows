import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import '../models/anime.dart';
import '../models/movie.dart';
import '../services/cf_bypass_service.dart';
import '../services/device_user_agent.dart';
import '../services/unpacker.dart';

class AnimeMovieScraper {
  static const String alias = 'animesail';
  static String domain = 'v1.$alias.xyz';
  static String get baseUrl => 'https://$domain/';

  static String _cookie = '';

  static void setCookie(String cookie) {
    _cookie = cookie;
  }

  static Future<String> _fetchMoviePage(
    String url, {
    bool autoCaptcha = true,
  }) async {
    if (_cookie.isEmpty) {
      _cookie = CfBypassService.instance.cookieForUrl(baseUrl);
    }

    final res = await http
        .get(
          Uri.parse(url),
          headers: {
            'User-Agent': deviceUserAgent,
            if (_cookie.isNotEmpty) 'Cookie': _cookie,
          },
        )
        .timeout(const Duration(seconds: 40));

    final text = res.body;
    if (res.statusCode == 403 ||
        text.toLowerCase().contains('<title>loading') ||
        text.contains('Just a moment...') ||
        text.contains('Tunggu sebentar...')) {
      if (autoCaptcha) {
        CfBypassService.instance.openWebViewCF(true, url);
      }
      throw Exception('Silahkan selesaikan captcha');
    }
    return text;
  }

  static Future<List<MovieSummary>> getLatestMovie({
    int? page,
    bool autoCaptcha = false,
  }) async {
    final url = '${baseUrl}movie-terbaru/${page != null ? 'page/$page/' : ''}';
    final data = await _fetchMoviePage(url, autoCaptcha: autoCaptcha);
    final doc = html_parser.parse(data);

    final movies = <MovieSummary>[];
    for (final el in doc.querySelectorAll('div.listupd article')) {
      final title = el.querySelector('div > a > .tt > h2')?.text.trim() ?? '';
      final href = el.querySelector('div > a')?.attributes['href'] ?? '';
      final thumb = el.querySelector('div > a > .limit > img')?.attributes['src'] ?? '';
      movies.add(MovieSummary(title: title, url: href, thumbnailUrl: thumb));
    }
    return movies;
  }

  static Future<MovieDetail> getMovieDetail(String url) async {
    final data = await _fetchMoviePage(url);
    final doc = html_parser.parse(data);

    final title = doc.querySelector('header > h1.entry-title')?.text.trim() ?? '';
    final thumbnailUrl =
        doc.querySelector('div.entry-content.serial-info > img')?.attributes['src'] ?? '';
    final epLinks = doc.querySelectorAll('ul.daftar > li a');
    final streamingUrl = epLinks.isNotEmpty ? (epLinks.last.attributes['href'] ?? '') : '';

    final synopsisParts = <String>[];
    for (final p in doc.querySelectorAll('div.entry-content.serial-info p')) {
      final t = p.text.trim();
      if (t.isNotEmpty) {
        synopsisParts.add(t);
      } else {
        break;
      }
    }

    final tableMap = <String, String>{};
    for (final tr in doc.querySelectorAll('table > tbody > tr')) {
      final k = tr.querySelector('th')?.text.trim() ?? '';
      final v = tr.querySelector('td')?.text.trim() ?? '';
      if (k.isNotEmpty) tableMap[k] = v;
    }

    final rating = tableMap['Skor Anime:'] ?? 'Data Tidak Tersedia';
    final genresStr = tableMap['Genre:'];
    final genres = genresStr != null && genresStr.isNotEmpty
        ? genresStr.split(', ')
        : <String>['Data Tidak Tersedia'];
    final studio = tableMap['Studio:'] ?? 'Data Tidak Tersedia';
    final releaseDate = tableMap['Dirilis:'] ?? 'Data Tidak Tersedia';
    final updateDate = doc.querySelector('header > div > span.updated')?.text.trim() ?? '';

    const mappedKeys = {'Skor Anime:', 'Genre:', 'Studio:', 'Dirilis:'};
    final additionalInfo = <String, String>{};
    for (final entry in tableMap.entries) {
      if (mappedKeys.contains(entry.key)) continue;
      final cleanKey = entry.key.replaceAll(RegExp(r':+$'), '').trim();
      final val = entry.value.trim();
      if (cleanKey.isNotEmpty && val.isNotEmpty) {
        additionalInfo[cleanKey] = val;
      }
    }

    return MovieDetail(
      title: title,
      synopsis: synopsisParts.join('\n'),
      streamingUrl: streamingUrl,
      episodeList: epLinks
          .map((e) => MovieEpisode(
                title: e.text.trim(),
                url: e.attributes['href'] ?? '',
              ))
          .toList(),
      thumbnailUrl: thumbnailUrl,
      genres: genres,
      rating: rating,
      studio: studio,
      releaseDate: releaseDate,
      updateDate: updateDate,
      additionalInfo: additionalInfo,
    );
  }

  /// Extracts a resilient streaming title from an AnimeSail episode/movie page.
  static String extractStreamingTitle(
    dom.Document doc,
    EpisodeNavigationData episodeData, {
    String url = '',
  }) {
    const baseSelectors = [
      'div.entry-content > i:nth-child(5) > a',
      'div.entry-content i a',
      'div.entry-content a[href*="/anime/"]',
      'div.breadcrumb a[href*="/anime/"]',
    ];

    var baseTitle = '';
    for (final selector in baseSelectors) {
      final text = doc.querySelector(selector)?.text.trim() ?? '';
      if (text.isNotEmpty) {
        baseTitle = text;
        break;
      }
    }

    final siteSuffixPattern = RegExp(
      r'\s*[-|–—]\s*animesail.*$',
      caseSensitive: false,
    );
    String cleanCandidate(String raw) =>
        raw.replaceAll(siteSuffixPattern, '').trim();

    const headingSelectors = [
      'header > h1.entry-title',
      'h1.entry-title',
      'h1',
      'div.entry-content > h2',
      'div.entry-content h2',
    ];

    final headingCandidates = <String>[
      for (final selector in headingSelectors)
        cleanCandidate(doc.querySelector(selector)?.text ?? ''),
      cleanCandidate(
        doc.querySelector('meta[property="og:title"]')?.attributes['content'] ??
            '',
      ),
      cleanCandidate(doc.querySelector('title')?.text ?? ''),
    ];

    final primaryHeading = headingCandidates.firstWhere(
      (c) => c.isNotEmpty,
      orElse: () => '',
    );
    final animeTitleWithEp =
        doc.querySelector('div.entry-content > h2')?.text.trim() ?? '';
    final hasMultipleEpisodes =
        episodeData.next != null || episodeData.previous != null;

    String? extractEpSuffix() {
      final subIndoPattern = RegExp(
        r'(\d+(?:\.\d+)?)\s+Subtitle Indonesia',
        caseSensitive: false,
      );
      final episodeNumPattern = RegExp(
        r'Episode\s+(\d+(?:\.\d+)?)',
        caseSensitive: false,
      );
      for (final candidate in [animeTitleWithEp, primaryHeading]) {
        if (candidate.isEmpty) continue;
        final subMatch = subIndoPattern.firstMatch(candidate);
        if (subMatch != null) {
          return 'Episode ${subMatch.group(0)}';
        }
        final epMatch = episodeNumPattern.firstMatch(candidate);
        if (epMatch != null) {
          return 'Episode ${epMatch.group(1)}';
        }
      }
      return null;
    }

    if (baseTitle.isNotEmpty) {
      if (hasMultipleEpisodes) {
        final epSuffix = extractEpSuffix();
        return epSuffix != null ? '$baseTitle $epSuffix' : baseTitle;
      }
      return baseTitle;
    }

    if (primaryHeading.isNotEmpty) {
      if (hasMultipleEpisodes) {
        if (primaryHeading.toLowerCase().contains('episode')) {
          return primaryHeading;
        }
        final epSuffix = extractEpSuffix();
        return epSuffix != null ? '$primaryHeading $epSuffix' : primaryHeading;
      }
      final stripped = primaryHeading
          .replaceAll(
            RegExp(r'\s+Subtitle Indonesia$', caseSensitive: false),
            '',
          )
          .trim();
      return stripped.isNotEmpty ? stripped : primaryHeading;
    }

    if (url.isNotEmpty) {
      final segments =
          Uri.tryParse(url)?.pathSegments.where((s) => s.isNotEmpty).toList() ??
              const <String>[];
      if (segments.isNotEmpty) {
        return segments.last.replaceAll(RegExp(r'[-_]+'), ' ').trim();
      }
    }

    return '';
  }

  static Future<MovieStreamingDetail> getStreamingDetail(String url) async {
    final data = await _fetchMoviePage(url);
    final doc = html_parser.parse(data);

    final episodeData = EpisodeNavigationData(
      animeDetail: doc.querySelector('div.nvs.nvsc > a')?.attributes['href'] ?? '',
      next: doc.querySelector('a[rel="next"]')?.attributes['href'],
      previous: doc.querySelector('a[rel="prev"]')?.attributes['href'],
    );

    final title = extractStreamingTitle(doc, episodeData, url: url);

    final thumbnailUrl = doc.querySelector('div.entry-content > img')?.attributes['src'] ?? '';

    final mirrorOptions = doc
        .querySelectorAll('select.mirror option')
        .where((el) => (el.attributes['data-em'] ?? '').isNotEmpty)
        .toList();

    final pixelLinks = <({String title, String url})>[];
    final pompomLinks = <({String title, String url})>[];
    final mp4Links = <({String title, String url})>[];
    final acefileLinks = <({String title, String url})>[];
    final pogoLinks = <({String title, String url})>[];
    final lokalLinks = <({String title, String url})>[];

    for (final el in mirrorOptions) {
      final t = el.text.trim();
      final lower = t.toLowerCase();
      final em = el.attributes['data-em']!;
      if (lower.contains('pixel')) {
        pixelLinks.add((title: t, url: em));
      } else if (lower.contains('pompom')) {
        pompomLinks.add((title: t, url: em));
      } else if (lower.contains('mp4')) {
        mp4Links.add((title: t, url: em));
      } else if (lower.contains('acefile') || lower.contains('video')) {
        acefileLinks.add((title: t, url: em));
      } else if (lower.contains('pogo')) {
        pogoLinks.add((title: t, url: em));
      } else if (lower.contains('lokal')) {
        lokalLinks.add((title: t, url: em));
      }
    }

    bool isRawAvailable = true;
    var supportedRawLinks = <({String title, String url})>[
      ...pixelLinks,
      ...pompomLinks,
      ...mp4Links,
      ...acefileLinks,
      ...pogoLinks,
    ];

    if (supportedRawLinks.isEmpty) {
      isRawAvailable = false;
      for (final el in mirrorOptions) {
        supportedRawLinks.add((title: el.text.trim(), url: el.attributes['data-em']!));
      }
    } else {
      supportedRawLinks = [...supportedRawLinks, ...lokalLinks];
    }

    // Deduplicate by url
    final seenUrls = <String>{};
    supportedRawLinks = supportedRawLinks.where((e) => seenUrls.add(e.url)).toList();

    // Disambiguate identical titles
    final counts = <String, int>{};
    final totals = <String, int>{};
    for (final v in supportedRawLinks) {
      totals[v.title] = (totals[v.title] ?? 0) + 1;
    }
    supportedRawLinks = supportedRawLinks.map((v) {
      if ((totals[v.title] ?? 0) > 1) {
        final idx = (counts[v.title] ?? 0) + 1;
        counts[v.title] = idx;
        return (title: '${v.title} ($idx)', url: v.url);
      }
      return v;
    }).toList();

    final preferred = supportedRawLinks.firstWhere(
      (z) => z.title.contains('480p'),
      orElse: () => supportedRawLinks.first,
    );

    final rawUrlResult = await getRawDataIfAvailable(preferred.title, preferred.url);
    if (rawUrlResult == null) {
      isRawAvailable = false;
    }

    String embedLink = '';
    if (!isRawAvailable) {
      final decodedHtml = utf8.decode(base64.decode(preferred.url));
      embedLink = html_parser.parse(decodedHtml).querySelector('iframe')?.attributes['src'] ?? '';
    }

    return MovieStreamingDetail(
      title: title,
      thumbnailUrl: thumbnailUrl,
      episodeData: episodeData,
      streamingType: isRawAvailable ? 'raw' : 'embed',
      streamingLink: isRawAvailable ? rawUrlResult! : embedLink,
      resolution: preferred.title,
      resolutionRaw: supportedRawLinks
          .map((x) => ResolutionRaw(resolution: x.title, dataContent: x.url))
          .toList(),
    );
  }

  static Future<String?> getRawDataIfAvailable(String title, String base64Em) async {
    try {
      final lower = title.toLowerCase();
      if (lower.contains('mp4')) {
        return await _getMp4RawData(base64Em);
      } else if (lower.contains('pompom') || lower.contains('pixel')) {
        return await _getPixelOrPompomRawData(base64Em);
      } else if (lower.contains('acefile') || lower.contains('video')) {
        try {
          await _getAceRawData(base64Em);
          return await _getAceRawData(base64Em);
        } catch (_) {
          await Future<void>.delayed(const Duration(milliseconds: 2500));
          return await _getAceRawData(base64Em);
        }
      } else if (lower.contains('pogo')) {
        return await _getPogoRawData(base64Em);
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  static String _extractIframeSrc(String base64Html) {
    final decoded = utf8.decode(base64.decode(base64Html));
    return html_parser.parse(decoded).querySelector('iframe')?.attributes['src'] ?? '';
  }

  static Future<String?> _getPogoRawData(String base64Em) async {
    final url = _extractIframeSrc(base64Em);
    final res = await http
        .get(Uri.parse(url), headers: {'User-Agent': deviceUserAgent})
        .timeout(const Duration(seconds: 30));
    return res.body.split("src: '")[1].split("'")[0];
  }

  static Future<String?> _getMp4RawData(String base64Em) async {
    final url = _extractIframeSrc(base64Em);
    final res = await http
        .get(Uri.parse(url), headers: {'User-Agent': deviceUserAgent})
        .timeout(const Duration(seconds: 30));
    return res.body.split('src: "')[1].split('"')[0];
  }

  static Future<String?> _getPixelOrPompomRawData(String base64Em) async {
    final link = _extractIframeSrc(base64Em);
    final parsed = Uri.parse(link);
    final url = parsed.queryParameters.containsKey('url')
        ? Uri.decodeComponent(parsed.queryParameters['url']!)
        : link;

    final res = await http
        .get(Uri.parse(url), headers: {'User-Agent': deviceUserAgent})
        .timeout(const Duration(seconds: 30));
    final doc = html_parser.parse(res.body);
    if (url.contains('pixel')) {
      return doc.querySelector('meta[property="og:video:secure_url"]')?.attributes['content'];
    }
    return doc.querySelector('source')?.attributes['src'];
  }

  static Future<String?> _getAceRawData(String base64Em) async {
    final url = _extractIframeSrc(base64Em);
    final res = await http
        .get(Uri.parse(url), headers: {'User-Agent': deviceUserAgent})
        .timeout(const Duration(seconds: 30));
    final doc = html_parser.parse(res.body);
    final isAlreadyAce = doc.querySelector('title')?.text.trim() == 'AceFile';
    final iframeSrc = doc.querySelector('iframe')?.attributes['src'];

    String aceLink;
    String aceText;
    if (isAlreadyAce) {
      aceLink = url;
      aceText = res.body;
    } else {
      aceLink = iframeSrc!;
      final normalized = aceLink.startsWith('https') ? aceLink : 'https:$aceLink';
      final aceRes = await http
          .get(Uri.parse(normalized), headers: {'User-Agent': deviceUserAgent})
          .timeout(const Duration(seconds: 30));
      aceText = aceRes.body;
    }

    final videoId = aceLink.split('/').last;
    await http
        .get(
          Uri.parse('https://acefile.co/service/get_mirrors/$videoId'),
          headers: {'User-Agent': deviceUserAgent},
        )
        .catchError((_) => http.Response('', 500));

    final script = html_parser.parse(aceText).querySelectorAll('script').map((e) => e.text).join('\n').trim();
    final unpacked = PackerUnpacker.unpack(script);

    if (unpacked.contains('var DUAR=false')) {
      final service = unpacked
          .split('var service=')[1]
          .split(';')[0]
          .replaceAll(RegExp(r"""['" ]"""), '');
      final link = unpacked.split(r'$.getJSON("https://"+service+"')[1].split('"')[0];
      final serviceRes = await http
          .get(Uri.parse('https://$service$link'), headers: {'User-Agent': deviceUserAgent})
          .timeout(const Duration(seconds: 30));
      final d = jsonDecode(serviceRes.body) as Map<String, dynamic>;
      if (d['data'] != null && d.containsKey('embed')) {
        return d['data'] as String;
      }
      return null;
    }

    final nfck = unpacked.split('var nfck="')[1].split('"')[0];
    final id = unpacked.split('var DUAR=[{"id":"')[1].split('"')[0];
    final aceServer = 'https://acefile.co/local/$id?key=$nfck';
    final aceServerRes = await http
        .get(Uri.parse(aceServer), headers: {'User-Agent': deviceUserAgent})
        .timeout(const Duration(seconds: 30));

    final b64Sources = aceServerRes.body.split('sources: JSON.parse(atob("')[1].split('"')[0];
    final sourcesList = jsonDecode(utf8.decode(base64.decode(b64Sources))) as List<dynamic>;
    final streamLink = (sourcesList[0] as Map<String, dynamic>)['file'] as String;
    return 'https://acefile.co$streamLink';
  }

  static Future<List<MovieSummary>> searchMovie(String query) async {
    final url = '$baseUrl?s=${Uri.encodeComponent(query)}';
    final data = await _fetchMoviePage(url);
    final doc = html_parser.parse(data);

    final movies = <MovieSummary>[];
    for (final el in doc.querySelectorAll('div.listupd article')) {
      final typeTag = el.querySelector('div > a > .tt > span')?.text.trim().toLowerCase() ?? '';
      if (!typeTag.startsWith('movie')) continue;
      movies.add(MovieSummary(
        title: el.querySelector('div > a > .tt > h2')?.text.trim() ?? '',
        url: el.querySelector('div > a')?.attributes['href'] ?? '',
        thumbnailUrl: el.querySelector('div > a > .limit > img')?.attributes['src'] ?? '',
      ));
    }
    return movies;
  }
}

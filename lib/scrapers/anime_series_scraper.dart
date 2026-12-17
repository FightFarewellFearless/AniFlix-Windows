import 'dart:convert';
import 'dart:math';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import '../models/anime.dart';
import '../services/cf_bypass_service.dart';
import '../services/device_user_agent.dart';

class AnimeSeriesScraper {
  static const String alias = 'otakudesu';
  static String domain = '$alias.blog';
  static String get baseUrl => 'https://$domain';

  static int _requestCounter = 0;

  static String _decodeBody(http.Response res) =>
      utf8.decode(res.bodyBytes, allowMalformed: true);

  static Future<void> fetchLatestDomain() async {
    final res = await http
        .get(
          Uri.parse(
            'https://raw.githubusercontent.com/FightFarewellFearless/AniFlix/master/SCRAPE_DOMAIN.txt',
          ),
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode == 404 || res.body.trim() == '404: Not Found') {
      throw Exception('Domain not found');
    }
    final trimmed = res.body.trim();
    if (trimmed.isNotEmpty) {
      domain = trimmed;
    }
  }

  static Future<List<NewAnimeList>> newAnime({int page = 1}) async {
    final res = await http
        .get(
          Uri.parse('$baseUrl/ongoing-anime/page/$page'),
          headers: {
            'Accept-Encoding': '*',
            'User-Agent': deviceUserAgent,
          },
        )
        .timeout(const Duration(seconds: 40));

    final doc = html_parser.parse(res.body);
    final items = doc.querySelectorAll('div.venz > ul li');
    final List<NewAnimeList> data = [];

    for (final el in items) {
      final detpost = el.querySelector('div.detpost');
      if (detpost == null) continue;
      final link = detpost.querySelector('div.thumb > a')?.attributes['href'] ?? '';
      final title = detpost.querySelector('h2.jdlflm')?.text.trim() ?? '';
      final episode = detpost.querySelector('div.epz')?.text.trim() ?? '';
      final thumbnailUrl = detpost.querySelector('div.thumbz > img')?.attributes['src'] ?? '';
      final releaseDate = detpost.querySelector('div.newnime')?.text.trim() ?? '';
      final releaseDay = detpost.querySelector('div.epztipe')?.text.trim() ?? '';
      data.add(NewAnimeList(
        title: title,
        episode: episode,
        thumbnailUrl: thumbnailUrl,
        streamingLink: link,
        releaseDate: releaseDate,
        releaseDay: releaseDay,
      ));
    }
    return data;
  }

  static Future<Map<String, List<AnimeScheduleItem>>> jadwalAnime() async {
    final res = await http
        .get(
          Uri.parse('$baseUrl/jadwal-rilis/'),
          headers: {'User-Agent': deviceUserAgent},
        )
        .timeout(const Duration(seconds: 40));

    final doc = html_parser.parse(res.body);
    final list = doc.querySelectorAll('div.kglist321');
    final Map<String, List<AnimeScheduleItem>> jadwal = {};

    for (final el in list) {
      final day = el.querySelector('h2')?.text.trim() ?? '';
      if (day.isEmpty) continue;
      final arr = <AnimeScheduleItem>[];
      for (final a in el.querySelectorAll('ul li > a')) {
        arr.add(AnimeScheduleItem(
          title: a.text.trim(),
          link: a.attributes['href'] ?? '',
        ));
      }
      jadwal[day] = arr;
    }
    return jadwal;
  }

  static Future<List<SearchAnimeList>> searchAnime(String name) async {
    final res = await http
        .get(
          Uri.parse('$baseUrl/?s=${Uri.encodeQueryComponent(name)}&post_type=anime'),
          headers: {
            'Accept-Encoding': '*',
            'User-Agent': deviceUserAgent,
          },
        )
        .timeout(const Duration(seconds: 40));

    final doc = html_parser.parse(res.body);
    final result = <SearchAnimeList>[];
    final items = doc.querySelectorAll('div.vezone > div.venser > div.venutama > div.page > ul li');

    for (final el in items) {
      final animeUrl = el.querySelector('h2 > a')?.attributes['href'] ?? '';
      final title = el.querySelector('h2 > a')?.text.trim() ?? '';
      final sets = el.querySelectorAll('div.set');
      final genres = sets.isNotEmpty
          ? sets[0].querySelectorAll('a').map((a) => a.text.trim()).toList()
          : <String>[];
      final status = sets.length > 1
          ? sets[1].text.replaceFirst('Status : ', '').trim()
          : '';
      final rating = sets.length > 2
          ? sets[2].text.replaceFirst('Rating : ', '').trim()
          : '';
      final thumbnailUrl = el.querySelector('img')?.attributes['src'] ?? '';

      result.add(SearchAnimeList(
        title: title,
        genres: genres,
        status: status,
        animeUrl: animeUrl,
        thumbnailUrl: thumbnailUrl,
        rating: rating,
      ));
    }
    return result;
  }

  static Future<AnimeFromUrlResult?> fromUrl(
    String url, {
    bool detailOnly = false,
  }) async {
    final parsedUri = Uri.parse(url);
    final targetUrl = '${parsedUri.scheme}://$domain${parsedUri.path}';

    final res = await http
        .get(
          Uri.parse(targetUrl),
          headers: {
            'Accept-Encoding': '*',
            'User-Agent': deviceUserAgent,
            'Cache-Control': 'no-cache',
          },
        )
        .timeout(const Duration(seconds: 40));

    final doc = html_parser.parse(res.body);
    final isAnimeDetail = doc.querySelectorAll('div.episodelist').length == 3;
    final aniDetail = doc.querySelector('div.venser');

    if (aniDetail == null) return null;

    if (isAnimeDetail) {
      String getAfterColon(String text) {
        final idx = text.indexOf(':');
        return idx >= 0 ? text.substring(idx + 1).trim() : '';
      }

      final filmStats = aniDetail.querySelector('div.infozin > div.infozingle');
      final pList = filmStats?.querySelectorAll('p') ?? <Element>[];
      String pText(int idx) => idx < pList.length ? pList[idx].text : '';

      final title = aniDetail.querySelector('div.jdlrx')?.text.trim() ?? '';
      final synopsis = aniDetail
          .querySelectorAll('div.sinopc p')
          .map((e) => e.text.trim())
          .join('\n');

      final epsTotal = getAfterColon(pText(6));
      final minutesPerEp = getAfterColon(pText(7));
      final thumbnailUrl = doc.querySelector('div.fotoanime > img')?.attributes['src'] ?? '';
      final alternativeTitle = getAfterColon(pText(1));
      final rating = getAfterColon(pText(2));
      final aired = getAfterColon(pText(8));
      final status = getAfterColon(pText(5));
      final studio = getAfterColon(pText(9));
      final animeType = getAfterColon(pText(4));
      final producer = getAfterColon(pText(3));

      final genres = pList.length > 10
          ? pList[10].querySelectorAll('a').map((e) => e.text.trim()).toList()
          : <String>[];

      final episodeList = <AniDetailEpsItem>[];
      if (!detailOnly) {
        final epContainer = doc.querySelectorAll('div.episodelist')[1];
        for (final li in epContainer.querySelectorAll('ul li')) {
          final a = li.querySelector('a');
          final spans = li.querySelectorAll('span');
          episodeList.add(AniDetailEpsItem(
            title: a?.text.trim() ?? '',
            link: a?.attributes['href'] ?? '',
            releaseDate: spans.length > 1 ? spans[1].text.trim() : '',
          ));
        }
      }

      return AniDetail(
        title: title,
        genres: genres,
        synopsis: synopsis,
        detailOnly: detailOnly,
        episodeList: episodeList,
        epsTotal: epsTotal,
        minutesPerEp: minutesPerEp,
        thumbnailUrl: thumbnailUrl,
        alternativeTitle: alternativeTitle,
        rating: rating,
        releaseYear: aired,
        status: status,
        studio: studio,
        animeType: animeType,
        producer: producer,
      );
    }

    final title = aniDetail.querySelector('h1.posttl')?.text.trim() ?? '';
    final rawStreamSrc = aniDetail
        .querySelector('div.responsive-embed-stream > iframe')
        ?.attributes['src'];
    final downloadLink =
        aniDetail.querySelector('div.responsive-embed > iframe')?.attributes['src'] ?? '';
    final thumbnailUrl = doc.querySelector('div.cukder > img')?.attributes['src'] ?? '';

    final epLinks = aniDetail.querySelectorAll('div.flir a');
    String animeDetailLink = '';
    String? prevLink;
    String? nextLink;
    for (final a in epLinks) {
      final t = a.text.trim();
      if (t == 'See All Episodes') {
        animeDetailLink = a.attributes['href'] ?? '';
      } else if (t == 'Previous Eps.') {
        prevLink = a.attributes['href'];
      } else if (t == 'Next Eps.') {
        nextLink = a.attributes['href'];
      }
    }

    final scripts = doc.querySelectorAll('script');
    String changeResScript = scripts.length > 16 ? scripts[16].text : '';
    if (!changeResScript.contains('processData:!0,cache:!0,data:{action:"')) {
      for (final s in scripts) {
        if (s.text.contains('processData:!0,cache:!0,data:{action:"')) {
          changeResScript = s.text;
          break;
        }
      }
    }

    String reqNonceAction = '';
    String reqResolutionWithNonceAction = '';
    if (changeResScript.contains('processData:!0,cache:!0,data:{action:"')) {
      reqNonceAction = changeResScript
          .split('processData:!0,cache:!0,data:{action:"')[1]
          .split('"')[0];
    }
    if (changeResScript.contains('processData:!0,cache:!0,data:{...e,nonce:window.__x__nonce,action:"')) {
      reqResolutionWithNonceAction = changeResScript
          .split('processData:!0,cache:!0,data:{...e,nonce:window.__x__nonce,action:"')[1]
          .split('"')[0];
    }

    bool isValidMirror(Element el) {
      final txt = el.text.trim();
      return txt.startsWith('o') ||
          txt.contains('desu') ||
          txt.contains('moe') ||
          txt.contains('pdrain') ||
          txt.contains('filedon');
    }

    final mirrorUls = aniDetail.querySelectorAll('div.mirrorstream ul');
    final resolutionRaw = <ResolutionRaw>[];

    void addMirrors(String cls, String prefix) {
      for (final ul in mirrorUls) {
        if (ul.classes.contains(cls)) {
          for (final a in ul.querySelectorAll('a')) {
            if (isValidMirror(a)) {
              resolutionRaw.add(ResolutionRaw(
                resolution: '$prefix ${a.text}',
                dataContent: a.attributes['data-content'] ?? '',
              ));
            }
          }
        }
      }
    }

    addMirrors('m360p', '360p');
    addMirrors('m480p', '480p');
    addMirrors('m720p', '720p');

    String? streamingLink;
    String? resolution;
    try {
      streamingLink = await getStreamLink(rawStreamSrc);
    } catch (_) {
      streamingLink = null;
    }

    if (streamingLink == null && resolutionRaw.isNotEmpty) {
      try {
        streamingLink = await fetchStreamingResolution(
          resolutionRaw[0].dataContent,
          reqNonceAction,
          reqResolutionWithNonceAction,
        );
        resolution = resolutionRaw[0].resolution;
      } catch (_) {}
    }

    final isEmbed = streamingLink == null;
    return AniStreaming(
      title: title,
      streamingLink: streamingLink ?? (rawStreamSrc ?? ''),
      streamingType: isEmbed ? 'embed' : 'raw',
      downloadLink: downloadLink,
      resolution: resolution,
      resolutionRaw: resolutionRaw,
      thumbnailUrl: thumbnailUrl,
      episodeData: EpisodeNavigationData(
        previous: prevLink,
        animeDetail: animeDetailLink,
        next: nextLink,
      ),
      reqNonceAction: reqNonceAction,
      reqResolutionWithNonceAction: reqResolutionWithNonceAction,
    );
  }

  static Future<String?> getStreamLink(String? downLink) async {
    if (downLink == null) {
      throw Exception(
        'Gagal mendapatkan link streaming, kemungkinan ini adalah anime dari history lama, '
        'untuk menonton anime ini, silahkan cari melalui pencarian dan pilih episode yang sesuai',
      );
    }

    if (downLink.contains('blogger.com')) {
      return await _getBloggerVideo(downLink);
    } else if (downLink.contains('desustream') || downLink.contains('desudrive')) {
      final res = await http
          .get(Uri.parse(downLink), headers: {'User-Agent': deviceUserAgent})
          .timeout(const Duration(seconds: 40));
      final data = res.body;

      if (data.contains('otakudesu(\'{"file":"')) {
        return data.split('otakudesu(\'{"file":"')[1].split('"')[0];
      }
      if (data.contains("sources: [{'file':'")) {
        return data.split("sources: [{'file':'")[1].split("',")[0];
      }
      if (data.contains('{id:"playerjs", file:"')) {
        return data.split('{id:"playerjs", file:"')[1].split('"')[0];
      }
      if (data.contains('blogger.com/video.g') && data.contains('iframe')) {
        final iframeSrc =
            html_parser.parse(data).querySelector('iframe')?.attributes['src'] ?? '';
        return await _getBloggerVideo(iframeSrc);
      }
      if (data.contains('source src=')) {
        return html_parser.parse(data).querySelector('source')?.attributes['src'];
      }
      if (data.contains('const videoURL =')) {
        return data.split('const videoURL =')[1].split('"')[1].split('"')[0];
      }
      throw Exception(
        'Gagal mendapatkan link streaming, tidak ada data yang cocok, '
        'jika terus berlanjut segera lapor developer (lewat discord atau github) agar cepat di perbaiki',
      );
    } else if (downLink.contains('pixeldrain')) {
      final res = await http
          .get(Uri.parse(downLink), headers: {'User-Agent': deviceUserAgent})
          .timeout(const Duration(seconds: 40));
      final doc = html_parser.parse(res.body);
      return doc
          .querySelector('meta[property="og:video:secure_url"]')
          ?.attributes['content'];
    } else if (downLink.contains('filedon')) {
      return await _getFiledonVideo(downLink);
    }
    return null;
  }

  static Future<String?> _getFiledonVideo(String url) async {
    final res = await http
        .get(Uri.parse(url), headers: {'User-Agent': deviceUserAgent})
        .timeout(const Duration(seconds: 40));
    final doc = html_parser.parse(res.body);
    final dataPage = doc.querySelector('div#app')?.attributes['data-page'];
    if (dataPage == null) return null;

    var sanitized = dataPage.replaceAll('&quot;', '"').replaceAll('&#039;', "'");
    if (!sanitized.startsWith('{')) sanitized = '{$sanitized';
    if (!sanitized.endsWith('}')) sanitized = '$sanitized}';

    final parsed = jsonDecode(sanitized) as Map<String, dynamic>;
    final props = parsed['props'] as Map<String, dynamic>?;
    return props?['url'] as String?;
  }

  static int _getReqId() {
    final now = DateTime.now();
    final secondsSinceMidnight = now.hour * 3600 + now.minute * 60 + now.second;
    final reqid = 1 + secondsSinceMidnight + _requestCounter * 100000;
    _requestCounter++;
    return reqid;
  }

  static Future<String?> _getBloggerVideo(String url) async {
    final res = await http
        .get(Uri.parse(url), headers: {'User-Agent': deviceUserAgent})
        .timeout(const Duration(seconds: 40));
    final body = res.body;

    if (body.contains('"streams":[{"play_url":"')) {
      return body.split('"streams":[{"play_url":"')[1].split('"')[0];
    }

    final token = Uri.parse(url).queryParameters['token'] ?? '';
    final fSid = body.split('FdrFJe":"')[1].split('"')[0];
    final bl = body.split('cfb2h":"')[1].split('"')[0];

    final rpcUrl =
        'https://www.blogger.com/_/BloggerVideoPlayerUi/data/batchexecute'
        '?rpcids=WcwnYd&source-path=%2Fvideo.g&f.sid=$fSid&bl=$bl&hl=en-US&_reqid=${_getReqId()}&rt=c';

    final rpcRes = await http
        .post(
          Uri.parse(rpcUrl),
          headers: {
            'accept': '*/*',
            'accept-language': 'en-US,en;q=0.9',
            'content-type': 'application/x-www-form-urlencoded;charset=UTF-8',
            'priority': 'u=1, i',
            ...userAgentSecHeaders,
            'User-Agent': deviceUserAgent,
            'x-same-domain': '1',
            'Referer': 'https://www.blogger.com/',
          },
          body: 'f.req=${Uri.encodeComponent('[[["WcwnYd","[\\"$token\\",\\"\\",0]",null,"generic"]]]')}&',
        )
        .timeout(const Duration(seconds: 40));

    return _extractVideoUrl(rpcRes.body);
  }

  static String? _extractVideoUrl(String res) {
    final match = RegExp(
      r'\[\["wrb\.fr"[\s\S]*?\]\](?=\r?\n\d+|\s*$)',
    ).firstMatch(res);
    if (match == null) throw Exception('Video payload chunk not found');

    final outer = jsonDecode(match.group(0)!) as List<dynamic>;
    final inner = jsonDecode(outer[0][2] as String) as List<dynamic>;

    if (inner.length > 2 && inner[2] is List && (inner[2] as List).isNotEmpty) {
      final first = (inner[2] as List)[0];
      if (first is List && first.isNotEmpty && first[0] is String) {
        return first[0] as String;
      }
    }

    if (inner.length > 7 && inner[7] is String) {
      final streamingData =
          (jsonDecode(inner[7] as String) as Map<String, dynamic>)['streamingData']
              as Map<String, dynamic>?;
      final formats = streamingData?['formats'] as List<dynamic>?;
      if (formats != null && formats.isNotEmpty) {
        return (formats[0] as Map<String, dynamic>)['url'] as String?;
      }
    }
    return null;
  }

  static Future<List<ListAnimeTypeItem>> listAnime({
    void Function(List<ListAnimeTypeItem>)? streamingCallback,
  }) async {
    final res = await http
        .get(
          Uri.parse('$baseUrl/anime-list/'),
          headers: {'User-Agent': deviceUserAgent},
        )
        .timeout(const Duration(seconds: 40));

    if (res.statusCode >= 400) {
      throw Exception('HTTP ${res.statusCode}');
    }

    // Some titles on anime-list contain malformed UTF-8 bytes; decode leniently like browsers/axios.
    final data = _decodeBody(res);
    final listAnimeData = <ListAnimeTypeItem>[];
    final divRegex = RegExp(r'<div class="jdlbar">(.*?)<\/div>', dotAll: true);
    final anchorRegex = RegExp(r'<a[^>]*href="([^"]*)"[^>]*>(.*?)<\/a>', dotAll: true);
    final tagRegex = RegExp(r'<[^>]*>?');

    for (final divMatch in divRegex.allMatches(data)) {
      final divContent = divMatch.group(1) ?? '';
      final anchorMatch = anchorRegex.firstMatch(divContent);
      if (anchorMatch != null) {
        final href = anchorMatch.group(1) ?? '';
        final rawTitle = (anchorMatch.group(2) ?? '').trim();
        final cleanTitle =
            (html_parser.parseFragment(rawTitle.replaceAll(tagRegex, '')).text ?? '').trim();
        listAnimeData.add(ListAnimeTypeItem(
          title: cleanTitle,
          streamingLink: href,
        ));
        if (streamingCallback != null && listAnimeData.length % 150 == 0) {
          streamingCallback(List<ListAnimeTypeItem>.from(listAnimeData));
        }
      }
    }
    return listAnimeData;
  }

  static Future<String?> fetchStreamingResolution(
    String requestDataBase64,
    String reqNonceAction,
    String reqResolutionWithNonceAction, {
    String? nonce,
  }) async {
    final headers = {
      'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
      'Accept': '*/*',
      'X-Requested-With': 'XMLHttpRequest',
      'User-Agent': deviceUserAgent,
    };

    if (nonce == null) {
      final res = await http
          .post(
            Uri.parse('$baseUrl/wp-admin/admin-ajax.php'),
            headers: headers,
            body: {'action': reqNonceAction},
          )
          .timeout(const Duration(seconds: 40));
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final fetchedNonce = json['data'] as String?;
      if (fetchedNonce == null) return null;
      return fetchStreamingResolution(
        requestDataBase64,
        reqNonceAction,
        reqResolutionWithNonceAction,
        nonce: fetchedNonce,
      );
    }

    final requestDataJson = jsonDecode(
      utf8.decode(base64.decode(requestDataBase64)),
    ) as Map<String, dynamic>;

    final body = <String, String>{
      for (final entry in requestDataJson.entries)
        entry.key: entry.value.toString(),
      'action': reqResolutionWithNonceAction,
      'nonce': nonce,
    };

    final res = await http
        .post(
          Uri.parse('$baseUrl/wp-admin/admin-ajax.php'),
          headers: headers,
          body: body,
        )
        .timeout(const Duration(seconds: 40));

    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final encodedData = json['data'] as String?;
    if (encodedData == null) return null;

    final decodedHtml = utf8.decode(base64.decode(encodedData));
    final iframeSrc =
        html_parser.parse(decodedHtml).querySelector('div > iframe')?.attributes['src'];
    return await getStreamLink(iframeSrc);
  }
}

/// Port of `src/utils/AnimeAPI.ts`.
class AnimeAPI {
  static Future<EpisodeBaruHome> home() async {
    final results = await Future.wait([
      AnimeSeriesScraper.newAnime(),
      AnimeSeriesScraper.jadwalAnime(),
    ]);
    return EpisodeBaruHome(
      newAnime: results[0] as List<NewAnimeList>,
      jadwalAnime: results[1] as Map<String, List<AnimeScheduleItem>>,
    );
  }

  static Future<List<NewAnimeList>> newAnime({int page = 1}) {
    return AnimeSeriesScraper.newAnime(page: page);
  }

  static Future<List<SearchAnimeList>> search(String query) async {
    final target =
        '${AnimeSeriesScraper.baseUrl}/?s=${Uri.encodeQueryComponent(query)}&post_type=anime';
    final headRes = await http
        .head(
          Uri.parse(target),
          headers: {'User-Agent': deviceUserAgent},
        )
        .timeout(const Duration(seconds: 30));

    if (headRes.statusCode == 403) {
      CfBypassService.instance.openWebViewCF(true, target);
      throw Exception('Silahkan selesaikan captcha');
    }
    return AnimeSeriesScraper.searchAnime(query);
  }

  static Future<AnimeFromUrlResult?> fromUrl(
    String link, {
    bool detailOnly = false,
  }) async {
    final headRes = await http
        .head(
          Uri.parse(link),
          headers: {'User-Agent': deviceUserAgent},
        )
        .timeout(const Duration(seconds: 30));
    if (headRes.statusCode == 403) {
      CfBypassService.instance.openWebViewCF(true, link);
      throw Exception('Silahkan selesaikan captcha');
    }
    return AnimeSeriesScraper.fromUrl(link, detailOnly: detailOnly);
  }

  static Future<List<ListAnimeTypeItem>> listAnime({
    void Function(List<ListAnimeTypeItem>)? streamingCallback,
  }) {
    return AnimeSeriesScraper.listAnime(streamingCallback: streamingCallback);
  }

  static Future<String?> reqResolution(
    String requestData,
    String reqNonceAction,
    String reqResolutionWithNonceAction,
  ) {
    return AnimeSeriesScraper.fetchStreamingResolution(
      requestData,
      reqNonceAction,
      reqResolutionWithNonceAction,
    );
  }
}

int randomIndex(int length) => length <= 0 ? 0 : Random().nextInt(length);

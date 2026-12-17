import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import '../models/novel.dart';
import '../services/cf_bypass_service.dart';
import '../services/device_user_agent.dart';

class _PageResponse {
  final String body;
  final String cookie;
  final String csrfToken;

  const _PageResponse({
    required this.body,
    required this.cookie,
    required this.csrfToken,
  });
}

class _PostResponse {
  final int statusCode;
  final String body;
  final String cookie;

  const _PostResponse({
    required this.statusCode,
    required this.body,
    required this.cookie,
  });
}

class NovelScraper {
  static const String alias = 'meionovels';
  static const String domain = '$alias.com';
  static const String baseUrl = 'https://$domain';

  static String _cookie = '';

  static void setCookie(String cookie) {
    _cookie = cookie;
  }

  static String _normalizeUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    return trimmed.startsWith('/') ? '$baseUrl$trimmed' : '$baseUrl/$trimmed';
  }

  static Map<String, String> _parseCookieMap(String cookieHeader) {
    final map = <String, String>{};
    for (final part in cookieHeader.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      final name = part.substring(0, idx).trim();
      final value = part.substring(idx + 1).trim();
      if (name.isNotEmpty) {
        map[name] = value;
      }
    }
    return map;
  }

  static Map<String, String> _extractSetCookies(String? setCookieHeader) {
    final map = <String, String>{};
    if (setCookieHeader == null || setCookieHeader.trim().isEmpty) return map;

    // package:http joins multiple Set-Cookie headers with commas, while Expires
    // dates also contain commas (e.g. "Fri, 11 Dec 2026"). Split only before
    // a new "name=value" cookie pair.
    final entries = setCookieHeader.split(RegExp(r',(?=\s*[^;=,\s]+=)'));
    for (final entry in entries) {
      final firstPart = entry.split(';').first;
      final idx = firstPart.indexOf('=');
      if (idx <= 0) continue;
      final name = firstPart.substring(0, idx).trim();
      final value = firstPart.substring(idx + 1).trim();
      if (name.isNotEmpty) {
        map[name] = value;
      }
    }
    return map;
  }

  static String _mergeCookies(String baseCookie, String? setCookieHeader) {
    final merged = _parseCookieMap(baseCookie);
    merged.addAll(_extractSetCookies(setCookieHeader));
    return merged.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  static void _throwIfChallenge(
    int statusCode,
    String text,
    String url,
    bool autoCaptcha,
  ) {
    if (statusCode == 403 ||
        text.toLowerCase().contains('<title>loading') ||
        text.contains('Just a moment...') ||
        text.contains('Tunggu sebentar...')) {
      if (autoCaptcha) {
        CfBypassService.instance.openWebViewCF(true, url);
      }
      throw Exception('Silahkan selesaikan captcha');
    }
  }

  static Future<_PageResponse> _fetchPage(
    String url, {
    bool autoCaptcha = true,
  }) async {
    if (_cookie.isEmpty) {
      _cookie = CfBypassService.instance.cookieForUrl(baseUrl);
    }

    final headers = <String, String>{
      'User-Agent': deviceUserAgent,
      'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      if (_cookie.isNotEmpty) 'Cookie': _cookie,
    };

    final res = await http
        .get(Uri.parse(url), headers: headers)
        .timeout(const Duration(seconds: 40));

    final text = res.body;
    _throwIfChallenge(res.statusCode, text, url, autoCaptcha);

    final mergedCookie = _mergeCookies(_cookie, res.headers['set-cookie']);
    final csrfMatch = RegExp(
      r'<meta\s+name="csrf-token"\s+content="([^"]+)"',
    ).firstMatch(text);
    final csrfToken = csrfMatch?.group(1) ?? '';

    return _PageResponse(
      body: text,
      cookie: mergedCookie,
      csrfToken: csrfToken,
    );
  }

  static Future<_PostResponse> _postJson(
    String url, {
    required Map<String, dynamic> body,
    required String referer,
    required String cookie,
    required String csrfToken,
    bool autoCaptcha = true,
  }) async {
    final headers = <String, String>{
      'User-Agent': deviceUserAgent,
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'Origin': baseUrl,
      'Referer': referer,
      if (csrfToken.isNotEmpty) 'X-CSRF-TOKEN': csrfToken,
      'X-Requested-With': 'XMLHttpRequest',
      // MeioNovel rejects AJAX calls without standard browser Fetch metadata.
      'Sec-Fetch-Site': 'same-origin',
      'Sec-Fetch-Mode': 'cors',
      'Sec-Fetch-Dest': 'empty',
      if (cookie.isNotEmpty) 'Cookie': cookie,
    };

    final res = await http
        .post(Uri.parse(url), headers: headers, body: jsonEncode(body))
        .timeout(const Duration(seconds: 40));

    _throwIfChallenge(res.statusCode, res.body, referer, autoCaptcha);

    return _PostResponse(
      statusCode: res.statusCode,
      body: res.body,
      cookie: _mergeCookies(cookie, res.headers['set-cookie']),
    );
  }

  static List<
      ({
        String title,
        String thumbnailUrl,
        String detailUrl,
        String type,
        String authors,
        List<String> genres,
        String status,
      })> _parsePanelCards(dom.Document doc) {
    final results = <({
      String title,
      String thumbnailUrl,
      String detailUrl,
      String type,
      String authors,
      List<String> genres,
      String status,
    })>[];

    for (final item in doc.querySelectorAll('article.panel')) {
      final titleAnchor = item.querySelector('h3 a');
      final title = titleAnchor?.text.trim() ?? '';
      final detailUrl = _normalizeUrl(titleAnchor?.attributes['href'] ?? '');
      if (title.isEmpty || detailUrl.isEmpty) continue;

      final thumbnailUrl =
          _normalizeUrl(item.querySelector('img')?.attributes['src'] ?? '');
      final type = item
              .querySelector('div.relative > span')
              ?.text
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim() ??
          '';
      final authors = item.querySelector('p.truncate')?.text.trim() ?? '';
      final genres = item
          .querySelectorAll('a[href*="/novel-genre/"]')
          .map((e) => e.text.trim())
          .where((e) => e.isNotEmpty)
          .toList();

      final footerSpans = item.querySelectorAll('div.mt-auto > span');
      final status = footerSpans.isNotEmpty ? footerSpans.last.text.trim() : '';

      results.add((
        title: title,
        thumbnailUrl: thumbnailUrl,
        detailUrl: detailUrl,
        type: type,
        authors: authors,
        genres: genres,
        status: status,
      ));
    }

    return results;
  }

  static Future<List<NovelLatestRelease>> getLatestRelease({
    int page = 1,
    bool autoCaptcha = false,
  }) async {
    if (page <= 1) {
      final homeRes = await _fetchPage('$baseUrl/', autoCaptcha: autoCaptcha);
      final homeDoc = html_parser.parse(homeRes.body);
      final cards = homeDoc.querySelectorAll('article.upd-card');
      final releases = <NovelLatestRelease>[];

      for (final item in cards) {
        final titleAnchor = item.querySelector('h3.upd-title a');
        final title = titleAnchor?.text.trim() ?? '';
        final detailUrl = _normalizeUrl(
          titleAnchor?.attributes['href'] ??
              item.querySelector('.upd-cover a')?.attributes['href'] ??
              '',
        );
        if (title.isEmpty || detailUrl.isEmpty) continue;

        final thumbnailUrl = _normalizeUrl(
          item.querySelector('.upd-cover img')?.attributes['src'] ?? '',
        );

        final typeParts = item
            .querySelectorAll('.upd-cover > span span')
            .map((e) => e.text.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        final type = typeParts.isNotEmpty
            ? typeParts.join(' ')
            : (item
                    .querySelector('.upd-cover > span')
                    ?.text
                    .replaceAll(RegExp(r'\s+'), ' ')
                    .trim() ??
                '');

        final latestChapter =
            item.querySelector('a.upd-row .upd-label')?.text.trim() ?? '';

        releases.add(NovelLatestRelease(
          title: title,
          thumbnailUrl: thumbnailUrl,
          detailUrl: detailUrl,
          type: type,
          latestChapter: latestChapter,
        ));
      }

      if (releases.isNotEmpty) {
        return releases;
      }
    }

    final targetPage = page < 1 ? 1 : page;
    final listRes = await _fetchPage(
      '$baseUrl/jelajahi?sort=terbaru&page=$targetPage',
      autoCaptcha: autoCaptcha,
    );
    final listDoc = html_parser.parse(listRes.body);
    return _parsePanelCards(listDoc)
        .map(
          (c) => NovelLatestRelease(
            title: c.title,
            thumbnailUrl: c.thumbnailUrl,
            detailUrl: c.detailUrl,
            type: c.type,
            latestChapter: c.status,
          ),
        )
        .toList();
  }

  static List<NovelChapterItem> _parseChaptersFromHtml(String html) {
    final doc = html_parser.parse(html);
    final chapters = <NovelChapterItem>[];

    NovelChapterItem? parseAnchor(dom.Element a, {String volumePrefix = ''}) {
      final chapterUrl = _normalizeUrl(a.attributes['href'] ?? '');
      if (chapterUrl.isEmpty) return null;

      final labelParts = <String>[];
      for (final child in a.children) {
        if (child.localName != 'span') continue;
        if (child.querySelector('svg, .sr-only') != null) continue;
        final text = child.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (text.isNotEmpty) {
          labelParts.add(text);
        }
      }

      var label = labelParts.join(' - ');
      if (label.isEmpty) {
        label = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      }
      if (volumePrefix.isNotEmpty &&
          !label.toLowerCase().startsWith('vol')) {
        label = '$volumePrefix - $label';
      }

      final releaseDate = a.querySelector('time')?.text.trim() ?? '';
      return NovelChapterItem(
        chapter: label,
        chapterUrl: chapterUrl,
        releaseDate: releaseDate,
      );
    }

    final volContainers = doc.querySelectorAll('div[id^="vol-"]');
    if (volContainers.isNotEmpty) {
      for (final volDiv in volContainers) {
        final volName =
            volDiv.parent?.querySelector('h3 button span')?.text.trim() ?? '';
        for (final a in volDiv.querySelectorAll('a[id^="ch-"]')) {
          final item = parseAnchor(a, volumePrefix: volName);
          if (item != null) chapters.add(item);
        }
      }
      return chapters;
    }

    for (final a in doc.querySelectorAll('a[id^="ch-"]')) {
      final item = parseAnchor(a);
      if (item != null) chapters.add(item);
    }
    return chapters;
  }

  static Future<NovelDetail> getDetail(
    String url, {
    bool autoCaptcha = true,
  }) async {
    final pageRes = await _fetchPage(url, autoCaptcha: autoCaptcha);
    final doc = html_parser.parse(pageRes.body);

    final title = doc.querySelector('main h1')?.text.trim() ??
        doc.querySelector('h1')?.text.trim() ??
        '';

    final thumbnailUrl = _normalizeUrl(
      doc.querySelector('main img[alt^="Cover"]')?.attributes['src'] ??
          doc.querySelector('meta[property="og:image"]')?.attributes['content'] ??
          '',
    );

    String synopsis = '';
    final synopsisEl = doc.querySelector('#sinopsis');
    if (synopsisEl != null) {
      final paragraphs = synopsisEl
          .querySelectorAll('p')
          .map((p) => p.text.trim())
          .where((p) => p.isNotEmpty)
          .toList();
      synopsis = paragraphs.isNotEmpty
          ? paragraphs.join('\n\n')
          : synopsisEl.text.trim();
    }

    final author = doc
        .querySelectorAll('a[href*="/novel-author/"]')
        .map((e) => e.text.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .join(', ');

    final genres = doc
        .querySelectorAll('a[href*="/novel-genre/"]')
        .map((e) => e.text.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();

    final tags = doc
        .querySelectorAll('a[href*="/novel-tag/"]')
        .map((e) => e.text.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();

    var type = '';
    final additionalInfo = <String, String>{};

    for (final span in doc.querySelectorAll('main span.uppercase')) {
      final txt = span.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (txt.contains('·')) {
        final parts = txt
            .split('·')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        if (parts.isNotEmpty && type.isEmpty) {
          type = parts.first;
        }
        if (parts.length > 1) {
          additionalInfo['Status'] = parts[1];
        }
        break;
      }
    }

    final ratingText =
        doc.querySelector('[data-rating-average]')?.text.trim() ?? '';
    if (ratingText.isNotEmpty && ratingText != '–' && ratingText != '-') {
      additionalInfo['Rating'] = ratingText;
    }

    for (final dl in doc.querySelectorAll('main dl')) {
      for (final row in dl.querySelectorAll('div')) {
        final k = row.querySelector('dt')?.text.trim() ?? '';
        final v = row
                .querySelector('dd')
                ?.text
                .replaceAll(RegExp(r'\s+'), ' ')
                .trim() ??
            '';
        if (k.isEmpty || v.isEmpty) continue;
        if (k.toLowerCase() == 'tipe') {
          type = v;
        } else {
          additionalInfo[k] = v;
        }
      }
    }

    for (final div in doc.querySelectorAll('main div')) {
      final spans = div.children.where((c) => c.localName == 'span').toList();
      if (spans.length < 2) continue;
      if (spans.first.text.contains('Judul alternatif')) {
        final altTitles = spans
            .skip(1)
            .map((s) => s.text.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        if (altTitles.isNotEmpty) {
          additionalInfo['Judul Alternatif'] = altTitles.join(', ');
        }
        break;
      }
    }

    final chapters = <NovelChapterItem>[];
    final chapterListMatch = RegExp(
      r"chapterList\(JSON\.parse\('([^']+)'\)\)",
    ).firstMatch(pageRes.body);

    if (chapterListMatch != null) {
      try {
        final rawEscaped = chapterListMatch.group(1)!;
        final decodedJsonStr = jsonDecode('"$rawEscaped"') as String;
        final cfg = jsonDecode(decodedJsonStr) as Map<String, dynamic>;
        final listUrl = _normalizeUrl(cfg['url']?.toString() ?? '');
        final novelId = cfg['novel'];
        final token = cfg['token']?.toString() ?? '';

        if (listUrl.isNotEmpty && novelId != null && token.isNotEmpty) {
          var currentCookie = pageRes.cookie;
          final firstResp = await _postJson(
            listUrl,
            body: {
              'novel': novelId,
              'token': token,
              'params': {'urut': 'desc', 'page': '1'},
            },
            referer: url,
            cookie: currentCookie,
            csrfToken: pageRes.csrfToken,
            autoCaptcha: autoCaptcha,
          );
          currentCookie = firstResp.cookie;

          if (firstResp.statusCode == 200) {
            final firstJson =
                jsonDecode(firstResp.body) as Map<String, dynamic>;
            final firstHtml = firstJson['html']?.toString() ?? '';
            chapters.addAll(_parseChaptersFromHtml(firstHtml));

            final firstDoc = html_parser.parse(firstHtml);
            final totalPages = firstDoc
                .querySelectorAll(
                    'select[aria-label="Pilih grup chapter"] option')
                .length;

            if (totalPages > 1) {
              final maxFrontPages = totalPages < 10 ? totalPages : 10;
              var stopped = false;

              for (var start = 2; start <= maxFrontPages && !stopped; start += 3) {
                final end =
                    (start + 2) <= maxFrontPages ? (start + 2) : maxFrontPages;
                final pageNums = [for (var p = start; p <= end; p++) p];
                final batch = await Future.wait(
                  pageNums.map(
                    (p) => _postJson(
                      listUrl,
                      body: {
                        'novel': novelId,
                        'token': token,
                        'params': {'urut': 'desc', 'page': '$p'},
                      },
                      referer: url,
                      cookie: currentCookie,
                      csrfToken: pageRes.csrfToken,
                      autoCaptcha: autoCaptcha,
                    ),
                  ),
                );

                for (final resp in batch) {
                  currentCookie = resp.cookie;
                  if (resp.statusCode != 200) {
                    stopped = true;
                    break;
                  }
                  final pageJson = jsonDecode(resp.body) as Map<String, dynamic>;
                  final pageHtml = pageJson['html']?.toString() ?? '';
                  chapters.addAll(_parseChaptersFromHtml(pageHtml));
                }
              }

              // Also fetch the final group so chapters.last holds Chapter 1
              // for the "Mulai Baca" action in NovelDetailScreen.
              if (!stopped && totalPages > 10) {
                final lastResp = await _postJson(
                  listUrl,
                  body: {
                    'novel': novelId,
                    'token': token,
                    'params': {'urut': 'desc', 'page': '$totalPages'},
                  },
                  referer: url,
                  cookie: currentCookie,
                  csrfToken: pageRes.csrfToken,
                  autoCaptcha: autoCaptcha,
                );
                if (lastResp.statusCode == 200) {
                  final lastJson =
                      jsonDecode(lastResp.body) as Map<String, dynamic>;
                  final lastHtml = lastJson['html']?.toString() ?? '';
                  chapters.addAll(_parseChaptersFromHtml(lastHtml));
                }
              }
            }
          }
        }
      } catch (_) {
        // Keep metadata even if the AJAX chapter list fails to decode.
      }
    }

    final seenUrls = <String>{};
    final uniqueChapters = <NovelChapterItem>[];
    for (final ch in chapters) {
      if (seenUrls.add(ch.chapterUrl)) {
        uniqueChapters.add(ch);
      }
    }

    return NovelDetail(
      title: title,
      thumbnailUrl: thumbnailUrl,
      synopsis: synopsis,
      author: author,
      type: type,
      genres: genres,
      tags: tags,
      chapters: uniqueChapters,
      additionalInfo: additionalInfo,
    );
  }

  static String _decodeChapterPayload(Map<String, dynamic> data) {
    final keyB64 = data['k']?.toString() ?? '';
    final rawParts = data['p'];
    if (keyB64.isEmpty || rawParts is! List) return '';

    final key = base64Decode(keyB64);
    if (key.isEmpty) return '';

    final parts = rawParts
        .whereType<List<dynamic>>()
        .where((e) => e.length >= 2)
        .toList()
      ..sort((a, b) => (a[0] as num).compareTo(b[0] as num));

    final buffer = StringBuffer();
    for (final entry in parts) {
      final offset = (entry[0] as num).toInt();
      final bytes = base64Decode(entry[1].toString());
      for (var i = 0; i < bytes.length; i++) {
        bytes[i] ^= key[(i + offset) % key.length];
      }
      buffer.write(utf8.decode(bytes, allowMalformed: true));
    }

    return buffer
        .toString()
        .replaceAll(
          RegExp(r'<span\s+class="notranslate"[^>]*>.*?</span>', dotAll: true),
          '',
        )
        .replaceAll(RegExp(r'[\u200B-\u200F\u2060\uFEFF]'), '');
  }

  static Future<NovelReading> getReading(
    String url, {
    bool autoCaptcha = true,
  }) async {
    final pageRes = await _fetchPage(url, autoCaptcha: autoCaptcha);
    final doc = html_parser.parse(pageRes.body);

    final barTitleEl = doc.querySelector('main span > b.text-fg');
    var title = barTitleEl?.text.trim() ?? '';
    if (title.isEmpty) {
      title = doc
              .querySelector('article#halaman-baca .reader-inner > p')
              ?.text
              .split('·')
              .first
              .trim() ??
          '';
    }

    var barChapter = '';
    final barParentText =
        barTitleEl?.parent?.text.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
    if (barParentText.isNotEmpty) {
      if (title.isNotEmpty && barParentText.startsWith(title)) {
        barChapter = barParentText
            .substring(title.length)
            .replaceFirst(RegExp(r'^\s*·\s*'), '')
            .trim();
      } else {
        final idx = barParentText.indexOf('·');
        if (idx >= 0) {
          barChapter = barParentText.substring(idx + 1).trim();
        }
      }
    }

    final h1Title =
        doc.querySelector('article#halaman-baca h1')?.text.trim() ?? '';
    final String chapter;
    if (barChapter.isNotEmpty &&
        h1Title.isNotEmpty &&
        !barChapter.toLowerCase().contains(h1Title.toLowerCase())) {
      chapter = '$barChapter - $h1Title';
    } else {
      chapter = barChapter.isNotEmpty ? barChapter : h1Title;
    }

    final thumbnailUrl = _normalizeUrl(
      doc.querySelector('meta[property="og:image"]')?.attributes['content'] ??
          '',
    );

    final prevHref = doc
        .querySelector('nav[aria-label="Navigasi chapter"] a[rel="prev"]')
        ?.attributes['href'];
    final nextHref = doc
        .querySelector('nav[aria-label="Navigasi chapter"] a[rel="next"]')
        ?.attributes['href'];

    final prev = (prevHref != null && prevHref.trim().isNotEmpty)
        ? _normalizeUrl(prevHref)
        : null;
    final next = (nextHref != null && nextHref.trim().isNotEmpty)
        ? _normalizeUrl(nextHref)
        : null;

    String htmlReading;
    if (doc.querySelector('.paywall') != null) {
      htmlReading =
          '<p><strong>Chapter ini terkunci (Paywall).</strong></p>'
          '<p>Silakan buka di situs MeioNovel dan masuk dengan akun Anda untuk membuka chapter ini.</p>';
    } else {
      final chapterIdMatch =
          RegExp(r'chapterId:\s*(\d+)').firstMatch(pageRes.body);
      final contentUrlMatch =
          RegExp(r"contentUrl:\s*'([^']+)'").firstMatch(pageRes.body);
      final contentTokenMatch =
          RegExp(r"contentToken:\s*'([^']+)'").firstMatch(pageRes.body);

      final chapterId = int.tryParse(chapterIdMatch?.group(1) ?? '');
      final contentUrl = _normalizeUrl(
        (contentUrlMatch?.group(1) ?? '').replaceAll(r'\/', '/'),
      );
      final contentToken = contentTokenMatch?.group(1) ?? '';

      if (chapterId != null &&
          contentUrl.isNotEmpty &&
          contentToken.isNotEmpty) {
        final contentResp = await _postJson(
          contentUrl,
          body: {'chapter': chapterId, 'token': contentToken},
          referer: url,
          cookie: pageRes.cookie,
          csrfToken: pageRes.csrfToken,
          autoCaptcha: autoCaptcha,
        );
        if (contentResp.statusCode == 200) {
          final jsonMap =
              jsonDecode(contentResp.body) as Map<String, dynamic>;
          htmlReading = _decodeChapterPayload(jsonMap);
        } else {
          htmlReading = doc.querySelector('.reader-body')?.innerHtml ?? '';
        }
      } else {
        htmlReading = doc.querySelector('.reader-body')?.innerHtml ?? '';
      }
    }

    return NovelReading(
      title: title,
      chapter: chapter,
      htmlReading: htmlReading,
      thumbnailUrl: thumbnailUrl,
      prev: prev,
      next: next,
    );
  }

  static Future<List<NovelSearchItem>> search(
    String query, {
    bool autoCaptcha = true,
  }) async {
    final pageRes = await _fetchPage(
      '$baseUrl/jelajahi?q=${Uri.encodeComponent(query)}',
      autoCaptcha: autoCaptcha,
    );
    final doc = html_parser.parse(pageRes.body);

    return _parsePanelCards(doc)
        .map(
          (c) => NovelSearchItem(
            title: c.title,
            thumbnailUrl: c.thumbnailUrl,
            detailUrl: c.detailUrl,
            latestChapter: c.type,
            authors: c.authors,
            genres: c.genres,
            status: c.status,
            releaseYear: '',
          ),
        )
        .toList();
  }
}

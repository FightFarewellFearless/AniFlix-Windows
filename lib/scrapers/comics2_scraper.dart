import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import '../models/comics.dart';
import '../services/device_user_agent.dart';

class Comics2Scraper {
  static const String alias = 'komikindo';
  static const String domain = 's1.$alias.ceo';
  static const String baseUrl = 'https://$domain';

  static String _normalizeUrl(String? url) {
    if (url == null || url.isEmpty) return '';
    return url.startsWith('http') ? url : '$baseUrl$url';
  }

  static Future<List<LatestComicsRelease>> getLatestReleases({int page = 1}) async {
    final url = page == 1 ? '$baseUrl/komik-terbaru/' : '$baseUrl/komik-terbaru/page/$page/';
    final res = await http
        .get(Uri.parse(url), headers: {'User-Agent': deviceUserAgent})
        .timeout(const Duration(seconds: 40));

    final doc = html_parser.parse(res.body);
    return doc.querySelectorAll('article.k3-card').map((el) {
      final title = el.querySelector('.k3-copy h3 a')?.text.trim() ?? '';
      final detailUrl =
          el.querySelector('a.k3-picture')?.attributes['href'] ??
          el.querySelector('.k3-copy h3 a')?.attributes['href'] ??
          '';
      var thumbnailUrl = el.querySelector('.k3-pic img')?.attributes['src'] ?? '';
      if (thumbnailUrl.isEmpty || thumbnailUrl.contains('data:image')) {
        thumbnailUrl = el.querySelector('.k3-pic img')?.attributes['data-src'] ?? '';
      }

      final typeRaw = (el.attributes['data-kind'] ?? el.querySelector('.k3-pill')?.text ?? '')
          .toLowerCase();
      var type = 'Manga';
      if (typeRaw.contains('manhwa')) type = 'Manhwa';
      if (typeRaw.contains('manhua')) type = 'Manhua';

      final latestChapter = el.querySelector('.k3-by a.k3-ch')?.text.trim() ?? '';
      final updatedAt = el.querySelector('.k3-by .k3-time')?.text.trim() ?? '';

      return LatestComicsRelease(
        title: title,
        thumbnailUrl: _normalizeUrl(thumbnailUrl),
        detailUrl: _normalizeUrl(detailUrl),
        type: type,
        latestChapter: latestChapter,
        updatedAt: updatedAt,
      );
    }).toList();
  }

  static Future<ComicsDetail> getDetailFromUrl(String url) async {
    final res = await http
        .get(Uri.parse(url), headers: {'User-Agent': deviceUserAgent})
        .timeout(const Duration(seconds: 40));
    final doc = html_parser.parse(res.body);
    final infoRoot = doc.querySelector('.ks-profile') ?? doc.body!;

    final title = (infoRoot.querySelector('.entry-title')?.text ?? '')
        .replaceFirst(RegExp(r'^Komik\s+', caseSensitive: false), '')
        .trim();

    String findFact(String label) {
      for (final span in doc.querySelectorAll('.ks-facts span')) {
        if (span.text.contains(label)) {
          return span.text.replaceFirst(label, '').trim();
        }
      }
      return '';
    }

    final altTitle = findFact('Judul Alternatif:');
    final statusRaw = infoRoot.querySelector('.ks-status')?.text.trim().isNotEmpty == true
        ? infoRoot.querySelector('.ks-status')!.text.trim()
        : findFact('Status:');
    final statusLower = statusRaw.toLowerCase();
    final status = (statusLower == 'berjalan' || statusLower == 'ongoing') ? 'Ongoing' : 'Tamat';
    final authorRaw = infoRoot.querySelector('.ks-credits')?.text.trim().isNotEmpty == true
        ? infoRoot.querySelector('.ks-credits')!.text.trim()
        : findFact('Pengarang:');
    final author = authorRaw.isEmpty ? null : authorRaw;

    String typeRaw = infoRoot.querySelector('.ks-kicker a')?.text.trim() ?? '';
    if (typeRaw.isEmpty) {
      for (final span in doc.querySelectorAll('.ks-facts span')) {
        if (span.text.contains('Jenis Komik:')) {
          typeRaw = span.querySelector('a')?.text.trim() ?? '';
          break;
        }
      }
    }
    var type = 'Manga';
    if (typeRaw.toLowerCase() == 'manhwa') type = 'Manhwa';
    if (typeRaw.toLowerCase() == 'manhua') type = 'Manhua';

    var thumbnailUrl =
        infoRoot.querySelector('.ks-volume img')?.attributes['src'] ??
        infoRoot.querySelector('.ks-cover img')?.attributes['src'] ??
        '';
    if (thumbnailUrl.isEmpty || thumbnailUrl.contains('data:image')) {
      thumbnailUrl =
          infoRoot.querySelector('.ks-volume img')?.attributes['data-src'] ??
          infoRoot.querySelector('.ks-cover img')?.attributes['data-src'] ??
          '';
    }

    final genresSet = <String>{};
    for (final a in infoRoot.querySelectorAll('.ks-genres a')) {
      final t = a.text.trim();
      if (t.isNotEmpty) genresSet.add(t);
    }
    for (final span in doc.querySelectorAll('.ks-facts span')) {
      if (span.text.contains('Tema:') || span.text.contains('Konten:')) {
        for (final a in span.querySelectorAll('a')) {
          final t = a.text.trim();
          if (t.isNotEmpty) genresSet.add(t);
        }
      }
    }

    final synopsisText = doc.querySelector('#sinopsis p')?.text.trim() ?? '';
    final synopsis = (synopsisText.isNotEmpty
            ? synopsisText
            : (infoRoot.querySelector('.ks-intro p')?.text.trim() ?? ''))
        .replaceAll(RegExp(r'\s+'), ' ');

    final chapters = <ComicsChapterItem>[];
    for (final li in doc.querySelectorAll('#chapter_list ul li')) {
      final link = li.querySelector('.lchx a');
      final chapterTitle = (link?.text ?? '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .replaceFirst(RegExp(r'\s+UP$', caseSensitive: false), '')
          .trim();
      final chapterUrl = link?.attributes['href'] ?? '';
      if (chapterTitle.isNotEmpty && chapterUrl.isNotEmpty) {
        chapters.add(ComicsChapterItem(
          chapter: chapterTitle,
          chapterUrl: _normalizeUrl(chapterUrl),
        ));
      }
    }

    return ComicsDetail(
      title: title,
      altTitle: altTitle,
      type: type,
      author: author,
      status: status,
      thumbnailUrl: _normalizeUrl(thumbnailUrl),
      genres: genresSet.toList(),
      synopsis: synopsis,
      chapters: chapters,
    );
  }

  static Future<ComicsReading> getReading(String url) async {
    final res = await http
        .get(Uri.parse(url), headers: {'User-Agent': deviceUserAgent})
        .timeout(const Duration(seconds: 40));
    final doc = html_parser.parse(res.body);

    final rawTitle = (doc.querySelector('.entry-title')?.text ?? '')
        .replaceFirst(RegExp(r'^Komik\s+', caseSensitive: false), '')
        .trim();

    var title = rawTitle;
    var chapter = 'Unknown';
    final match = RegExp(r'(.*?)\s+(Chapter\s+[\d\.]+.*)$', caseSensitive: false)
        .firstMatch(rawTitle);
    if (match != null) {
      title = match.group(1)!.trim();
      chapter = match.group(2)!.trim();
    }

    final comicImages = <String>[];
    for (final img in doc.querySelectorAll('#chimg-auh img')) {
      var src = img.attributes['src'];
      if (src == null || src.contains('data:image')) {
        src = img.attributes['data-src'];
      }
      if (src != null && src.trim().isNotEmpty) {
        comicImages.add(src.trim());
      }
    }

    final navRoot = doc.querySelector('.navig .nextprev');
    final prevLink = navRoot?.querySelector('a[rel="prev"]')?.attributes['href'];
    final nextLink = navRoot?.querySelector('a[rel="next"]')?.attributes['href'];

    String? listLink;
    if (navRoot != null) {
      for (final a in navRoot.querySelectorAll('a')) {
        if (a.querySelector('.daftarch') != null) {
          listLink = a.attributes['href'];
          break;
        }
      }
    }

    var thumbnailUrl = doc.querySelector('.thumb img')?.attributes['src'] ?? '';
    if (thumbnailUrl.isEmpty && listLink != null && listLink.isNotEmpty) {
      try {
        final parentUrl = _normalizeUrl(listLink);
        final parentRes = await http
            .get(Uri.parse(parentUrl), headers: {'User-Agent': deviceUserAgent})
            .timeout(const Duration(seconds: 20));
        final parentDoc = html_parser.parse(parentRes.body);
        thumbnailUrl =
            parentDoc.querySelector('.ks-volume img')?.attributes['src'] ??
            parentDoc.querySelector('.thumb img')?.attributes['src'] ??
            '';
      } catch (_) {}
    }

    return ComicsReading(
      title: title,
      chapter: chapter,
      thumbnailUrl: _normalizeUrl(thumbnailUrl),
      comicImages: comicImages,
      nextChapter: nextLink != null ? _normalizeUrl(nextLink) : null,
      prevChapter: prevLink != null ? _normalizeUrl(prevLink) : null,
    );
  }

  static Future<List<ComicsSearchItem>> search(String query) async {
    final res = await http
        .get(
          Uri.parse('$baseUrl/?s=${Uri.encodeComponent(query)}'),
          headers: {'User-Agent': deviceUserAgent},
        )
        .timeout(const Duration(seconds: 40));

    final doc = html_parser.parse(res.body);
    return doc.querySelectorAll('article.k3-card').map((el) {
      final title = el.querySelector('.k3-copy h3 a')?.text.trim() ?? '';
      final detailUrl =
          el.querySelector('a.k3-picture')?.attributes['href'] ??
          el.querySelector('.k3-copy h3 a')?.attributes['href'] ??
          '';
      var thumb = el.querySelector('.k3-pic img')?.attributes['src'] ?? '';
      if (thumb.isEmpty || thumb.contains('data:image')) {
        thumb = el.querySelector('.k3-pic img')?.attributes['data-src'] ?? '';
      }

      final typeRaw = (el.attributes['data-kind'] ?? el.querySelector('.k3-pill')?.text ?? '')
          .toLowerCase();
      var type = 'Manga';
      if (typeRaw.contains('manhwa')) type = 'Manhwa';
      if (typeRaw.contains('manhua')) type = 'Manhua';

      final rating = el.querySelector('.k3-score')?.text.trim() ?? '';
      final statusRaw = (el.querySelector('.k3-kind')?.text ?? '').split('·').first.trim();
      final latestChapter = el.querySelector('.k3-by a.k3-ch')?.text.trim() ?? '';

      return ComicsSearchItem(
        title: title,
        thumbnailUrl: _normalizeUrl(thumb),
        detailUrl: _normalizeUrl(detailUrl),
        type: type,
        latestChapter: latestChapter,
        status: statusRaw.isNotEmpty ? statusRaw : 'Unknown',
        additionalInfo: rating.isNotEmpty ? 'Rating: $rating' : '',
        source: alias,
      );
    }).toList();
  }
}

import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import '../models/comics.dart';
import '../services/device_user_agent.dart';

class KomikuScraper {
  static const String alias = 'komiku';
  static const String domain = '$alias.org';
  static const String baseUrl = 'https://$domain';
  static const String apiUrl = 'https://api.$domain';

  static String _normalizeUrl(String url) {
    if (url.isEmpty) return url;
    return url.startsWith('http') ? url : '$baseUrl$url';
  }

  static Future<List<LatestComicsRelease>> getLatestReleases({int page = 1}) async {
    final res = await http
        .get(
          Uri.parse('$apiUrl/manga/page/$page/'),
          headers: {'User-Agent': deviceUserAgent},
        )
        .timeout(const Duration(seconds: 40));

    final doc = html_parser.parse(res.body);
    final list = doc.querySelectorAll('div.bge');
    return list.map((el) {
      final title = el.querySelector('div.kan h3')?.text.trim() ?? '';
      final thumbnailUrl = el.querySelector('img')?.attributes['src'] ?? '';
      final detailUrl = el.querySelector('a')?.attributes['href'] ?? '';
      final type = el.querySelector('div.tpe1_inf b')?.text.trim() ?? 'Manga';

      final new1List = el.querySelectorAll('div.new1');
      String latestChapter = '';
      if (new1List.length > 1) {
        final spans = new1List[1].querySelectorAll('span');
        if (spans.length > 1) {
          latestChapter = spans[1].text.trim();
        }
      }

      final tpeEl = el.querySelector('div.tpe1_inf');
      String concept = '';
      if (tpeEl != null) {
        final cloned = tpeEl.clone(true);
        cloned.querySelectorAll('b').forEach((b) => b.remove());
        concept = cloned.text.trim();
      }

      final shortDescription = el.querySelector('div.kan p')?.text.trim() ?? '';
      final additionalInfo = el.querySelector('span.judul2')?.text.trim() ?? '';

      return LatestComicsRelease(
        title: title,
        thumbnailUrl: _normalizeUrl(thumbnailUrl),
        detailUrl: _normalizeUrl(detailUrl),
        type: type,
        latestChapter: latestChapter,
        updatedAt: '',
        concept: concept,
        shortDescription: shortDescription,
        additionalInfo: additionalInfo,
      );
    }).toList();
  }

  static Future<ComicsDetail> getDetailFromUrl(String url) async {
    final res = await http
        .get(Uri.parse(url), headers: {'User-Agent': deviceUserAgent})
        .timeout(const Duration(seconds: 40));
    final doc = html_parser.parse(res.body);

    final tableInfo = <String, String>{};
    for (final tr in doc.querySelectorAll('table.inftable tr')) {
      final tds = tr.querySelectorAll('td');
      if (tds.length >= 2) {
        tableInfo[tds[0].text.trim()] = tds[1].text.trim();
      }
    }

    final chapters = <ComicsChapterItem>[];
    for (final tr in doc.querySelectorAll('table#Daftar_Chapter tr')) {
      if (tr.querySelector('td') == null) continue;
      final judulseries = tr.querySelector('.judulseries');
      final chapterUrl = judulseries?.querySelector('a')?.attributes['href'] ?? '';
      chapters.add(ComicsChapterItem(
        chapter: judulseries?.text.trim() ?? '',
        chapterUrl: _normalizeUrl(chapterUrl),
        releaseDate: tr.querySelector('.tanggalseries')?.text.trim(),
        views: tr.querySelector('.pembaca > i')?.text.trim(),
      ));
    }

    return ComicsDetail(
      title: tableInfo['Judul:'] ?? 'Data tidak tersedia',
      indonesianTitle: tableInfo['Judul Alternatif:'] ?? 'Data tidak tersedia',
      altTitle: tableInfo['Judul Alternatif:'] ?? 'Data tidak tersedia',
      type: tableInfo['Tipe:'] ?? 'Data tidak tersedia',
      author: tableInfo['Author:'] ?? 'Data tidak tersedia',
      status: tableInfo['Status:'] ?? 'Data tidak tersedia',
      minAge: tableInfo['Rating:'] ?? 'Data tidak tersedia',
      concept: tableInfo['Tema:'] ?? 'Data tidak tersedia',
      readingDirection: tableInfo['Cara Baca:'] ?? 'Data tidak tersedia',
      thumbnailUrl: doc.querySelector('.ims > img')?.attributes['src'] ?? '',
      genres: doc.querySelectorAll('ul.genre > li').map((e) => e.text.trim()).toList(),
      synopsis: doc.querySelector('section#Sinopsis > p')?.text.trim() ?? '',
      chapters: chapters,
    );
  }

  static Future<ComicsReading> getReading(String url) async {
    final res = await http
        .get(Uri.parse(url), headers: {'User-Agent': deviceUserAgent})
        .timeout(const Duration(seconds: 40));
    final data = res.body;
    final doc = html_parser.parse(data);

    final title = doc.querySelector('header > h1')?.text.trim() ?? 'Data tidak tersedia';
    final chapter = doc.querySelector('div[data-chapter-title]')?.attributes['data-chapter-title']?.trim() ??
        'Data tidak tersedia';

    String thumbnailUrl = '';
    if (data.contains("data[5] = '")) {
      thumbnailUrl = data.split("data[5] = '")[1].split("'")[0];
    } else if (data.contains('const data = [')) {
      final items = data
          .split('const data = [')[1]
          .split('];')[0]
          .split(',')
          .where((a) => a.trim().isNotEmpty)
          .toList();
      if (items.isNotEmpty) {
        thumbnailUrl = items.last.trim().replaceAll(RegExp('[\'"]'), '');
      }
    }
    if (thumbnailUrl.isEmpty) {
      final m = RegExp(r'thumbnail:\s*"([^"]*)"').firstMatch(data);
      if (m != null) {
        thumbnailUrl = m.group(1)!.replaceAll(r'\', '');
      }
    }

    final releaseDate =
        doc.querySelector('time[property="datePublished"]')?.text.trim() ?? 'Data tidak tersedia';
    final comicImages = doc
        .querySelectorAll('div#Baca_Komik img')
        .map((e) => e.attributes['data-src'] ?? '')
        .where((s) => s.isNotEmpty)
        .toList();

    final nextHref = doc
        .querySelector('svg[data-icon="caret-right"], svg.fa-caret-right')
        ?.parent
        ?.attributes['href'];
    final prevHref = doc
        .querySelector('svg[data-icon="caret-left"], svg.fa-caret-left')
        ?.parent
        ?.attributes['href'];

    final nextChapter = nextHref != null ? _normalizeUrl(nextHref) : '';
    final prevChapter = prevHref != null ? _normalizeUrl(prevHref) : '';

    return ComicsReading(
      title: title,
      chapter: chapter,
      thumbnailUrl: thumbnailUrl,
      releaseDate: releaseDate,
      comicImages: comicImages,
      nextChapter: nextChapter.isEmpty ? null : nextChapter,
      prevChapter: prevChapter.isEmpty ? null : prevChapter,
    );
  }

  static Future<List<ComicsSearchItem>> search(String query) async {
    final res = await http
        .get(
          Uri.parse('$apiUrl/?post_type=manga&s=${Uri.encodeQueryComponent(query)}'),
          headers: {'User-Agent': deviceUserAgent},
        )
        .timeout(const Duration(seconds: 40));

    final doc = html_parser.parse(res.body);
    return doc.querySelectorAll('div.bge').map((el) {
      final title = el.querySelector('div.kan h3')?.text.trim() ?? '';
      final thumb = el.querySelector('img')?.attributes['src'] ?? '';
      final detailUrl = el.querySelector('a')?.attributes['href'] ?? '';
      final type = el.querySelector('div.tpe1_inf b')?.text.trim() ?? 'Manga';

      final new1List = el.querySelectorAll('div.new1');
      String latestChapter = '';
      if (new1List.length > 1) {
        final spans = new1List[1].querySelectorAll('span');
        if (spans.length > 1) {
          latestChapter = spans[1].text.trim();
        }
      }

      final tpeEl = el.querySelector('div.tpe1_inf');
      String concept = '';
      if (tpeEl != null) {
        final cloned = tpeEl.clone(true);
        cloned.querySelectorAll('b').forEach((b) => b.remove());
        concept = cloned.text.trim();
      }

      final additionalInfo = el.querySelector('div.kan p')?.text.trim() ?? '';

      return ComicsSearchItem(
        title: title,
        thumbnailUrl: _normalizeUrl(thumb),
        detailUrl: _normalizeUrl(detailUrl),
        type: type,
        latestChapter: latestChapter,
        concept: concept,
        additionalInfo: additionalInfo,
        source: alias,
      );
    }).toList();
  }
}

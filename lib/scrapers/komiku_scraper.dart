import 'dart:convert';

import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import '../models/comics.dart';
import '../services/device_user_agent.dart';

class KomikuScraper {
  static const String alias = 'komiku';
  static const String domain = '$alias.to';
  static const String baseUrl = 'https://$domain';
  static const String apiUrl = '$baseUrl/api';

  static Map<String, String> get _headers => {'User-Agent': deviceUserAgent};

  static String _normalizeUrl(String url) {
    if (url.isEmpty) return url;
    return url.startsWith('http') ? url : '$baseUrl$url';
  }

  static String _extractThumbnailUrl(dynamic thumbnail) {
    if (thumbnail is! Map) return '';
    final variants = thumbnail['variants'];
    if (variants is! Map) return '';
    for (final value in variants.values) {
      if (value is String && value.trim().isNotEmpty) {
        return value.trim();
      }
    }
    return '';
  }

  static String _formatDate(String? isoDate) {
    if (isoDate == null || isoDate.isEmpty) return 'Data tidak tersedia';
    final parsed = DateTime.tryParse(isoDate);
    if (parsed == null) return 'Data tidak tersedia';
    final local = parsed.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    return '$day/$month/${local.year}';
  }

  static String _mapType(String? typeName) {
    switch (typeName?.trim().toLowerCase()) {
      case 'manga':
        return 'Manga';
      case 'manhwa':
        return 'Manhwa';
      case 'manhua':
        return 'Manhua';
      default:
        return 'Data tidak tersedia';
    }
  }

  static String _mapListType(String? typeName) {
    final mapped = _mapType(typeName);
    return mapped == 'Data tidak tersedia' ? 'Manga' : mapped;
  }

  static String _mapStatus(String? statusName) {
    switch (statusName?.trim().toLowerCase()) {
      case 'ongoing':
        return 'Ongoing';
      case 'completed':
      case 'end':
      case 'tamat':
        return 'End';
      default:
        return 'Data tidak tersedia';
    }
  }

  static String? _extractMangaSlug(String url) {
    final match = RegExp(r'/manga/([^/?#]+)', caseSensitive: false).firstMatch(url);
    final raw = match?.group(1);
    if (raw == null || raw.isEmpty) return null;
    String decoded;
    try {
      decoded = Uri.decodeComponent(raw);
    } catch (_) {
      decoded = raw;
    }
    final cleaned = decoded.replaceAll(RegExp(r'/+$'), '').trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  static String? _firstEntityName(dynamic list) {
    if (list is List && list.isNotEmpty && list.first is Map) {
      final name = list.first['name'];
      if (name is String && name.trim().isNotEmpty) return name.trim();
    }
    return null;
  }

  static List<String> _entityNames(dynamic list) {
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => (e['name'] is String ? (e['name'] as String).trim() : ''))
        .where((name) => name.isNotEmpty)
        .toList();
  }

  static Future<List<LatestComicsRelease>> getLatestReleases({int page = 1}) async {
    final res = await http
        .get(Uri.parse('$apiUrl/comics?page=$page'), headers: _headers)
        .timeout(const Duration(seconds: 40));

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Failed to fetch latest komiku releases: ${res.statusCode}');
    }

    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final items = json['items'] as List? ?? const [];

    return items.whereType<Map>().map((item) {
      final slug = (item['slug'] as String?) ?? '';
      final type = item['type'] is Map ? item['type']['name'] as String? : null;
      final statusName = item['status'] is Map ? item['status']['name'] as String? : null;
      final latestCh = item['latest_chapter'] is Map ? item['latest_chapter'] as Map : null;
      final latestChapter = latestCh != null ? 'Chapter ${latestCh['number']}' : '';
      final publishedAt = latestCh?['published_at'] as String?;
      final formattedDate = publishedAt != null ? _formatDate(publishedAt) : '';
      final genreNames = _entityNames(item['genres']);
      final additionalInfo = [
        if (statusName != null && statusName.isNotEmpty) statusName,
        if (formattedDate.isNotEmpty) formattedDate,
      ].join(' | ');

      return LatestComicsRelease(
        title: (item['title'] as String?) ?? '',
        thumbnailUrl: _extractThumbnailUrl(item['thumbnail']),
        detailUrl: '$baseUrl/manga/$slug',
        type: _mapListType(type),
        latestChapter: latestChapter,
        updatedAt: formattedDate,
        concept: genreNames.isNotEmpty ? genreNames.first : '',
        shortDescription: genreNames.join(', '),
        additionalInfo: additionalInfo,
      );
    }).toList();
  }

  static Future<String> _resolveRedirectUrl(String url) async {
    final client = http.Client();
    try {
      var current = Uri.parse(url);
      for (var i = 0; i < 10; i++) {
        final request = http.Request('GET', current)
          ..headers.addAll(_headers)
          ..followRedirects = false;
        final res = await client.send(request).timeout(const Duration(seconds: 40));
        await res.stream.drain<void>();
        final location = res.headers['location'];
        if (res.statusCode >= 300 && res.statusCode < 400 && location != null && location.isNotEmpty) {
          current = current.resolve(location);
          continue;
        }
        return current.toString();
      }
      return current.toString();
    } finally {
      client.close();
    }
  }

  static Future<ComicsDetail> getDetailFromUrl(String url) async {
    String? slug = _extractMangaSlug(url);
    http.Response? detailRes;

    if (slug != null) {
      detailRes = await http
          .get(
            Uri.parse('$apiUrl/comics/${Uri.encodeComponent(slug)}'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 40));
    }

    if (slug == null || detailRes == null || detailRes.statusCode == 404) {
      final resolvedUrl = await _resolveRedirectUrl(url);
      final resolvedSlug = _extractMangaSlug(resolvedUrl);
      if (resolvedSlug != null) {
        slug = resolvedSlug;
        detailRes = await http
            .get(
              Uri.parse('$apiUrl/comics/${Uri.encodeComponent(slug)}'),
              headers: _headers,
            )
            .timeout(const Duration(seconds: 40));
      }
    }

    if (slug == null || detailRes == null || detailRes.statusCode < 200 || detailRes.statusCode >= 300) {
      throw Exception('Failed to fetch komiku detail: ${detailRes?.statusCode ?? 'invalid url'}');
    }

    final chaptersRes = await http
        .get(
          Uri.parse('$apiUrl/comics/${Uri.encodeComponent(slug)}/chapters'),
          headers: _headers,
        )
        .timeout(const Duration(seconds: 40));

    if (chaptersRes.statusCode < 200 || chaptersRes.statusCode >= 300) {
      throw Exception('Failed to fetch komiku chapters: ${chaptersRes.statusCode}');
    }

    final detailJson = jsonDecode(detailRes.body) as Map<String, dynamic>;
    final chaptersJson = jsonDecode(chaptersRes.body) as Map<String, dynamic>;
    final comic = detailJson['comic'];
    if (comic is! Map) {
      throw Exception('Failed to fetch komiku detail: empty comic payload');
    }

    final terms = comic['terms'] is Map ? comic['terms'] as Map : null;
    final fields = comic['fields'] is Map ? comic['fields'] as Map : null;
    final creator = comic['creator'];
    String? rawAuthor;
    if (creator is String) {
      rawAuthor = creator;
    } else if (creator is Map && creator['name'] is String) {
      rawAuthor = creator['name'] as String;
    } else if (fields?['author'] is String) {
      rawAuthor = fields!['author'] as String;
    } else if (fields?['pengarang'] is String) {
      rawAuthor = fields!['pengarang'] as String;
    }
    final author = (rawAuthor != null && rawAuthor.trim().isNotEmpty)
        ? rawAuthor.trim()
        : 'Data tidak tersedia';

    final altTitles = comic['alt_titles'];
    final indonesianTitle = (altTitles is List &&
            altTitles.isNotEmpty &&
            altTitles.first is String &&
            (altTitles.first as String).trim().isNotEmpty)
        ? (altTitles.first as String).trim()
        : 'Data tidak tersedia';

    final typeName = (comic['type'] is Map ? comic['type']['name'] as String? : null) ??
        _firstEntityName(terms?['tipe']);
    final statusName = (comic['status'] is Map ? comic['status']['name'] as String? : null) ??
        _firstEntityName(terms?['status']);
    final ageRating = comic['age_rating'];
    final minAge = (ageRating is num && ageRating > 0)
        ? '${ageRating.toInt()}+'
        : 'Data tidak tersedia';
    final temaNames = _entityNames(terms?['tema']);
    final concept = temaNames.isNotEmpty ? temaNames.join(', ') : 'Data tidak tersedia';
    final genres = _entityNames(comic['genres'] ?? terms?['genre']);
    final comicSlug = (comic['slug'] as String?) ?? slug;
    final rawTitle = comic['title'] as String?;
    final title = (rawTitle != null && rawTitle.trim().isNotEmpty)
        ? rawTitle.trim()
        : 'Data tidak tersedia';
    final synopsis = ((comic['synopsis'] ?? comic['summary'] ?? '') as String).trim();

    final rawChapters = (chaptersJson['chapters'] as List? ?? const [])
        .whereType<Map>()
        .toList()
        .reversed;
    final chapters = rawChapters.map((ch) {
      return ComicsChapterItem(
        chapter: 'Chapter ${ch['number']}',
        chapterUrl: '$baseUrl/$comicSlug-${ch['slug']}',
        releaseDate: _formatDate(ch['published_at'] as String?),
        views: '',
      );
    }).toList();

    return ComicsDetail(
      title: title,
      indonesianTitle: indonesianTitle,
      altTitle: indonesianTitle,
      type: _mapType(typeName),
      author: author,
      status: _mapStatus(statusName),
      minAge: minAge,
      concept: concept,
      readingDirection: 'Data tidak tersedia',
      thumbnailUrl: _extractThumbnailUrl(comic['thumbnail']),
      genres: genres,
      synopsis: synopsis,
      chapters: chapters,
    );
  }

  static Future<ComicsReading> getReading(String url) async {
    final res = await http
        .get(Uri.parse(url), headers: _headers)
        .timeout(const Duration(seconds: 40));

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Failed to fetch komiku chapter: ${res.statusCode}');
    }

    final doc = html_parser.parse(res.body);

    Map<String, dynamic>? comicIssue;
    for (final script in doc.querySelectorAll('script[type="application/ld+json"]')) {
      final raw = script.text.trim();
      if (raw.isEmpty) continue;
      try {
        final parsed = jsonDecode(raw);
        if (parsed is Map<String, dynamic> && parsed['@type'] == 'ComicIssue') {
          comicIssue = parsed;
          break;
        }
      } catch (_) {
        // Ignore malformed JSON-LD blocks
      }
    }

    final h1Text = doc.querySelector('h1')?.text.trim() ?? '';
    final issueName = comicIssue?['name'] is String ? (comicIssue!['name'] as String).trim() : '';
    final title = h1Text.isNotEmpty
        ? h1Text
        : (issueName.isNotEmpty ? issueName : 'Data tidak tersedia');

    final issueNumber = comicIssue?['issueNumber'];
    final chapter = issueNumber != null
        ? 'Chapter $issueNumber'
        : (RegExp(r'Chapter\s+[\d.]+', caseSensitive: false).firstMatch(title)?.group(0) ??
            'Data tidak tersedia');

    final issueImage = comicIssue?['image'] is String ? (comicIssue!['image'] as String).trim() : '';
    final ogImage = doc.querySelector('meta[property="og:image"]')?.attributes['content']?.trim() ?? '';
    final coverImg = doc.querySelector('.chapter-cover img')?.attributes['src']?.trim() ?? '';
    final thumbnailUrl = issueImage.isNotEmpty
        ? issueImage
        : (ogImage.isNotEmpty ? ogImage : coverImg);

    final timeText = doc.querySelector('time')?.text.trim() ?? '';
    final releaseDate = timeText.isNotEmpty ? timeText : 'Data tidak tersedia';

    final comicImages = doc
        .querySelectorAll('div[data-reader] section[data-chapter] img')
        .map((e) => e.attributes['src'] ?? e.attributes['data-src'] ?? '')
        .where((s) => s.isNotEmpty)
        .toList();

    final nextChapter = _normalizeUrl(doc.querySelector('a[rel="next"]')?.attributes['href'] ?? '');
    final prevChapter = _normalizeUrl(doc.querySelector('a[rel="prev"]')?.attributes['href'] ?? '');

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
          Uri.parse('$apiUrl/search?q=${Uri.encodeQueryComponent(query)}'),
          headers: _headers,
        )
        .timeout(const Duration(seconds: 40));

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Failed to search komiku: ${res.statusCode}');
    }

    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final items = json['items'] as List? ?? const [];

    return items.whereType<Map>().map((item) {
      final slug = (item['slug'] as String?) ?? '';
      final type = item['type'] is Map ? item['type']['name'] as String? : null;
      final statusName = item['status'] is Map ? item['status']['name'] as String? : null;
      final latestCh = item['latest_chapter'] is Map ? item['latest_chapter'] as Map : null;
      final latestChapter = latestCh != null ? 'Chapter ${latestCh['number']}' : '';
      final publishedAt = latestCh?['published_at'] as String?;
      final formattedDate = publishedAt != null ? _formatDate(publishedAt) : '';
      final genreNames = _entityNames(item['genres']);
      final additionalInfo = [
        if (statusName != null && statusName.isNotEmpty) statusName,
        if (formattedDate.isNotEmpty) formattedDate,
      ].join(' | ');

      return ComicsSearchItem(
        title: (item['title'] as String?) ?? '',
        thumbnailUrl: _extractThumbnailUrl(item['thumbnail']),
        detailUrl: '$baseUrl/manga/$slug',
        type: _mapListType(type),
        latestChapter: latestChapter,
        status: statusName,
        concept: genreNames.isNotEmpty ? genreNames.first : '',
        additionalInfo: additionalInfo,
        source: alias,
      );
    }).toList();
  }
}

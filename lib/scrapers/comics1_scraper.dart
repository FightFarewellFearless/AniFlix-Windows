import 'dart:convert';

import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import '../models/comics.dart';
import '../services/comics1_session_service.dart';
import '../services/crypto_js_decrypt.dart';
import '../services/device_user_agent.dart';

class Comics1Session {
  final String token;
  final String sign;
  final int ex;

  const Comics1Session({
    required this.token,
    required this.sign,
    required this.ex,
  });
}

class Comics1Scraper {
  static const String alias = 'softkomik';
  static const String domain = '$alias.app';
  static const String apiDomain = 'v2.softkomik.org';
  static const String baseUrl = 'https://$domain';
  static const String apiUrl = 'https://$apiDomain';
  static const String imageCoverBaseUrl = 'https://cover.softdevices.my.id/softkomik-cover';
  static const String _defaultChapterEncryptionKey =
      'fc6574bd79486853ccd2ef42576fe4bdaab095a490a5675bf1efa902a18007ee';
  static String _chapterEncryptionKey = _defaultChapterEncryptionKey;

  static String _cookie = '';
  static Comics1Session? _currentSession;

  static String _normalizeUrl(String url) {
    if (url.isEmpty) return url;
    return url.startsWith('http') ? url : '$baseUrl$url';
  }

  static String _compressedImageUrl(String url, {int width = 256, int quality = 75}) {
    if (url.isEmpty) return url;
    return '$baseUrl/_next/image?url=${Uri.encodeComponent(url)}&w=$width&q=$quality';
  }

  static String _capitalize(String str) {
    if (str.isEmpty) return str;
    return str[0].toUpperCase() + str.substring(1);
  }

  static Future<void> _updateCookie() async {
    final res = await http
        .head(
          Uri.parse('$baseUrl/komik/update'),
          headers: {'User-Agent': deviceUserAgent},
        )
        .timeout(const Duration(seconds: 30));

    final setCookie = res.headers['set-cookie'];
    if (setCookie != null && setCookie.isNotEmpty) {
      final parts = setCookie
          .split(',')
          .map((c) => c.trim().split(';')[0])
          .where((c) => c.contains('='))
          .toList();
      if (parts.isNotEmpty) {
        _cookie = parts.join('; ');
      }
    }
  }

  static Future<Comics1Session> _requestSessionFromPath(String path) async {
    final res = await http
        .get(
          Uri.parse('$baseUrl$path'),
          headers: {
            'Accept': 'application/json, text/plain, */*',
            'User-Agent': deviceUserAgent,
            if (_cookie.isNotEmpty) 'Cookie': _cookie,
            'Referer': '$baseUrl/komik/update',
          },
        )
        .timeout(const Duration(seconds: 30));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Softkomik session HTTP ${res.statusCode}');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final token = data['token'];
    final sign = data['sign'];
    final ex = data['ex'];
    if (token is! String || sign is! String || ex is! num) {
      throw Exception('Softkomik session payload invalid');
    }
    return Comics1Session(
      token: token,
      sign: sign.split('|')[0],
      ex: ex.toInt(),
    );
  }

  static Future<Comics1Session> _fetchNewSession() async {
    try {
      return await _requestSessionFromPath('/api/session/aksjkas');
    } catch (_) {
      final path = await Comics1SessionService.instance.getSessionPath();
      return _requestSessionFromPath(path);
    }
  }

  static Future<Comics1Session> _getSession({bool forceRefresh = false}) async {
    final expired = _currentSession == null ||
        DateTime.now().millisecondsSinceEpoch >= _currentSession!.ex - 5000;
    if (forceRefresh || expired) {
      await _updateCookie();
      _currentSession = await _fetchNewSession();
    } else if (_cookie.isEmpty) {
      await _updateCookie();
    }
    return _currentSession!;
  }

  static Future<Map<String, dynamic>> _fetchApiJson(
    Uri uri, {
    required String referer,
  }) async {
    for (int attempt = 0; attempt < 2; attempt++) {
      final session = await _getSession(forceRefresh: attempt > 0);
      final res = await http
          .get(
            uri,
            headers: {
              'User-Agent': deviceUserAgent,
              'Referer': referer,
              'Origin': baseUrl,
              'X-Token': session.token,
              'X-Sign': session.sign,
              if (_cookie.isNotEmpty) 'Cookie': _cookie,
            },
          )
          .timeout(const Duration(seconds: 40));

      if ((res.statusCode == 401 || res.statusCode == 403) && attempt == 0) {
        _currentSession = null;
        continue;
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('Softkomik API HTTP ${res.statusCode}');
      }
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    throw Exception('Softkomik API gagal diakses');
  }

  static Future<List<LatestComicsRelease>> getLatestReleases({int page = 1}) async {
    final body = await _fetchApiJson(
      Uri.parse('$apiUrl/komik?page=$page&limit=24&sortBy=new'),
      referer: '$baseUrl/komik/update',
    );
    final List<dynamic> list = body['data'] as List<dynamic>? ?? const [];

    return list.map((raw) {
      final x = raw as Map<String, dynamic>;
      final title = (x['title'] as String?) ?? '';
      final gambar = (x['gambar'] as String?) ?? '';
      final slug = (x['title_slug'] as String?) ?? '';
      final type = _capitalize((x['type'] as String?) ?? 'manga');
      final latestChapter = (x['latest_chapter']?.toString()) ?? '';
      final updatedAt = (x['updated_at'] as String?) ?? '';

      return LatestComicsRelease(
        title: title,
        thumbnailUrl: _compressedImageUrl(_normalizeUrl('$imageCoverBaseUrl/$gambar')),
        detailUrl: _normalizeUrl('$baseUrl/$slug'),
        type: type,
        latestChapter: latestChapter,
        updatedAt: updatedAt,
      );
    }).toList();
  }

  static Map<String, dynamic>? _tryDecryptJsonPayload(String encryptedPayload, String key) {
    try {
      final decrypted = CryptoJsDecrypt.decryptAesGcm(encryptedPayload, key);
      if (decrypted.isNotEmpty) {
        final decoded = jsonDecode(decrypted);
        if (decoded is Map<String, dynamic>) return decoded;
      }
    } catch (_) {
      // Fall back to legacy CryptoJS AES-CBC format.
    }

    try {
      final decrypted = CryptoJsDecrypt.decrypt(encryptedPayload, key);
      if (decrypted.isEmpty) return null;
      final decoded = jsonDecode(decrypted);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  static List<String> _extractCandidateEncryptionKeys(String scriptText) {
    final candidates = <String>{};
    final literalRe = RegExp(r'''AES\.decrypt\(\s*[^,]+,\s*["']([^"']{16,128})["']\s*\)''');
    for (final match in literalRe.allMatches(scriptText)) {
      final key = match.group(1);
      if (key != null && key.isNotEmpty) {
        candidates.add(key);
      }
    }

    final varRefRe = RegExp(r'''AES\.decrypt\(\s*[^,]+,\s*([A-Za-z_$][\w$]*)\s*\)''');
    final varNames = <String>{};
    for (final match in varRefRe.allMatches(scriptText)) {
      final name = match.group(1);
      if (name != null && name.isNotEmpty) {
        varNames.add(name);
      }
    }

    for (final varName in varNames) {
      final assignRe = RegExp(
        '''(?:const|let|var|,)\\s*${RegExp.escape(varName)}\\s*=\\s*["']([^"']{16,128})["']''',
      );
      for (final match in assignRe.allMatches(scriptText)) {
        final key = match.group(1);
        if (key != null && key.isNotEmpty) {
          candidates.add(key);
        }
      }
    }

    if (scriptText.contains('AES-GCM') || scriptText.contains('crypto.subtle.decrypt')) {
      final helperFnRe = RegExp(
        r'function\s+([A-Za-z_$][\w$]*)\s*\([^)]*\)\s*\{[^}]{0,600}(?:AES-GCM|importKey)',
      );
      final helperNames = <String>{};
      for (final match in helperFnRe.allMatches(scriptText)) {
        final name = match.group(1);
        if (name != null && name.isNotEmpty) {
          helperNames.add(name);
        }
      }

      final helperVarNames = <String>{};
      for (final helperName in helperNames) {
        final callLiteralRe = RegExp(
          '''\\b${RegExp.escape(helperName)}\\(\\s*["']([^"']{16,128})["']\\s*\\)''',
        );
        for (final match in callLiteralRe.allMatches(scriptText)) {
          final key = match.group(1);
          if (key != null && key.isNotEmpty) {
            candidates.add(key);
          }
        }

        final callVarRe = RegExp(
          '''\\b${RegExp.escape(helperName)}\\(\\s*([A-Za-z_\$][\\w\$]*)\\s*\\)''',
        );
        for (final match in callVarRe.allMatches(scriptText)) {
          final name = match.group(1);
          if (name != null && name.isNotEmpty) {
            helperVarNames.add(name);
          }
        }
      }

      for (final varName in helperVarNames) {
        final assignRe = RegExp(
          '''(?:const|let|var|,)\\s*${RegExp.escape(varName)}\\s*=\\s*["']([^"']{16,128})["']''',
        );
        for (final match in assignRe.allMatches(scriptText)) {
          final key = match.group(1);
          if (key != null && key.isNotEmpty) {
            candidates.add(key);
          }
        }
      }

      final hex64Re = RegExp(r'''["']([0-9a-fA-F]{64})["']''');
      for (final match in hex64Re.allMatches(scriptText)) {
        final key = match.group(1);
        if (key != null && key.isNotEmpty) {
          candidates.add(key);
        }
      }
    }

    return candidates.toList();
  }

  static Future<Map<String, dynamic>> _decryptPayload(
    String encryptedPayload,
    String htmlText,
  ) async {
    final cached = _tryDecryptJsonPayload(encryptedPayload, _chapterEncryptionKey);
    if (cached != null) return cached;

    final doc = html_parser.parse(htmlText);
    final scriptSources = doc
        .querySelectorAll('script[src]')
        .map((e) => e.attributes['src'] ?? '')
        .where((src) => src.contains('/_next/static/chunks/'))
        .toList();

    final pageChunks = scriptSources
        .where((src) => src.contains('/_next/static/chunks/pages/') && !src.contains('/pages/_app-'))
        .toList()
        .reversed
        .toList();
    final boilerplateRe = RegExp(r'/_next/static/chunks/(?:polyfills|webpack|framework|main)-');
    final otherChunks = scriptSources
        .where((src) => !pageChunks.contains(src) && !boilerplateRe.hasMatch(src))
        .toList()
        .reversed
        .toList();
    final orderedChunks = [...pageChunks, ...otherChunks];

    final triedKeys = <String>{_chapterEncryptionKey};
    for (final src in orderedChunks) {
      final scriptUrl = Uri.parse(baseUrl).resolve(src);
      final scriptRes = await http
          .get(
            scriptUrl,
            headers: {
              'User-Agent': deviceUserAgent,
              if (_cookie.isNotEmpty) 'Cookie': _cookie,
            },
          )
          .timeout(const Duration(seconds: 30));
      if (scriptRes.statusCode < 200 || scriptRes.statusCode >= 300) continue;

      for (final candidateKey in _extractCandidateEncryptionKeys(scriptRes.body)) {
        if (!triedKeys.add(candidateKey)) continue;
        final decrypted = _tryDecryptJsonPayload(encryptedPayload, candidateKey);
        if (decrypted != null) {
          _chapterEncryptionKey = candidateKey;
          return decrypted;
        }
      }
    }

    throw Exception('Failed to decrypt payload');
  }

  static Future<Map<String, dynamic>> _getComicDetailPayload(String url) async {
    final res = await http
        .get(
          Uri.parse(url),
          headers: {
            'User-Agent': deviceUserAgent,
            if (_cookie.isNotEmpty) 'Cookie': _cookie,
          },
        )
        .timeout(const Duration(seconds: 40));

    final doc = html_parser.parse(res.body);
    final nextDataText = doc.querySelector('script#__NEXT_DATA__')?.text ?? '';
    final nextData = jsonDecode(nextDataText) as Map<String, dynamic>;
    final pageProps =
        (nextData['props'] as Map<String, dynamic>?)?['pageProps'] as Map<String, dynamic>?;
    final encryptedPayload = pageProps?['_stk'];
    if (encryptedPayload is! String) {
      throw Exception('Failed to extract encrypted detail payload');
    }
    return _decryptPayload(encryptedPayload, res.body);
  }

  static Future<ComicsDetail> getDetailFromUrl(String url) async {
    final payload = await _getComicDetailPayload(url);
    final json = payload['data'] as Map<String, dynamic>;
    final chaptersData = payload['chapterData'] as Map<String, dynamic>;
    final slug = json['title_slug'] as String? ?? '';

    final chapterList = (chaptersData['chapter'] as List<dynamic>? ?? const []).map((c) {
      final ch = (c as Map<String, dynamic>)['chapter']?.toString() ?? '';
      return ComicsChapterItem(
        chapter: ch,
        chapterUrl: '$baseUrl/$slug/chapter/$ch',
      );
    }).toList();

    final tahun = json['tahun'] as String?;
    final gambar = json['gambar'] as String? ?? '';
    final genres = (json['Genre'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList();

    return ComicsDetail(
      title: (json['title'] as String?) ?? '',
      altTitle: (json['title_alt'] as String?) ?? '',
      releaseYear: tahun ?? 'Tahun rilis tidak tersedia',
      type: _capitalize((json['type'] as String?) ?? 'manga'),
      author: json['author'] as String?,
      status: _capitalize((json['status'] as String?) ?? 'ongoing'),
      thumbnailUrl: _compressedImageUrl('$imageCoverBaseUrl/$gambar'),
      genres: genres,
      synopsis: (json['sinopsis'] as String?) ?? 'Sinopsis tidak tersedia',
      chapters: chapterList,
    );
  }

  static Future<String> _getChapterImageId(String htmlText) async {
    final doc = html_parser.parse(htmlText);
    final scriptSources = doc
        .querySelectorAll('script[src]')
        .map((e) => e.attributes['src'] ?? '')
        .where((src) => src.contains('/_next/static/chunks/'))
        .toList();

    String? fallbackImageId;
    final exactRe = RegExp(r'''(?:let\s+t\s*=\s*)String\(\s*["']([A-Za-z0-9_-]{6,64})["']\s*\)''');
    final fallbackRe = RegExp(r'''String\(\s*["']([A-Za-z0-9_-]{6,64})["']\s*\)''');

    for (final src in scriptSources) {
      final scriptUrl = Uri.parse(baseUrl).resolve(src);
      final scriptRes = await http
          .get(
            scriptUrl,
            headers: {
              'User-Agent': deviceUserAgent,
              if (_cookie.isNotEmpty) 'Cookie': _cookie,
            },
          )
          .timeout(const Duration(seconds: 30));
      if (scriptRes.statusCode < 200 || scriptRes.statusCode >= 300) continue;

      final match = exactRe.firstMatch(scriptRes.body);
      if (match != null && match.group(1) != null) {
        return match.group(1)!;
      }
      fallbackImageId ??= fallbackRe.firstMatch(scriptRes.body)?.group(1);
    }

    if (fallbackImageId != null) return fallbackImageId;
    throw Exception('Failed to extract chapter image id');
  }

  static Future<ComicsReading> getReading(String url) async {
    final res = await http
        .get(
          Uri.parse(url),
          headers: {
            'User-Agent': deviceUserAgent,
            if (_cookie.isNotEmpty) 'Cookie': _cookie,
          },
        )
        .timeout(const Duration(seconds: 40));

    final data = res.body;
    final buildId = RegExp(r'"buildId":"([^"]+)"').firstMatch(data)?.group(1);
    if (buildId == null) {
      throw Exception('Failed to extract chapter buildId');
    }

    final chapterPath = Uri.parse(url).path;
    final parts = chapterPath.split('/').where((s) => s.isNotEmpty).toList();
    if (parts.length < 2) {
      throw Exception('Failed to extract chapter route parameters');
    }
    final titleSlug = parts[parts.length - 2];
    final routeChapter = parts[parts.length - 1];

    final doc = html_parser.parse(data);
    final htmlNextDataText = doc.querySelector('script#__NEXT_DATA__')?.text ?? '';
    final htmlPageProps =
        (jsonDecode(htmlNextDataText) as Map<String, dynamic>)['props']?['pageProps']
            as Map<String, dynamic>?;
    final htmlEnc = htmlPageProps?['_stk'];
    if (htmlEnc is! String) {
      throw Exception('Failed to extract encrypted chapter HTML payload');
    }
    final htmlPayload = await _decryptPayload(htmlEnc, data);

    final htmlChapter = htmlPayload['data'] as Map<String, dynamic>;
    final htmlChapterData = htmlChapter['data'] as Map<String, dynamic>;
    final imageId = await _getChapterImageId(data);

    final nextDataUrl =
        '$baseUrl/_next/data/$buildId$chapterPath.json'
        '?title_slug=${Uri.encodeQueryComponent(titleSlug)}'
        '&chapter=${Uri.encodeQueryComponent(routeChapter)}';
    final nextDataRes = await http
        .get(
          Uri.parse(nextDataUrl),
          headers: {
            'User-Agent': deviceUserAgent,
            if (_cookie.isNotEmpty) 'Cookie': _cookie,
          },
        )
        .timeout(const Duration(seconds: 40));

    final pageProps =
        (jsonDecode(nextDataRes.body) as Map<String, dynamic>)['pageProps']
            as Map<String, dynamic>?;
    final encPayload = pageProps?['_stk'];
    if (encPayload is! String) {
      throw Exception('Failed to extract encrypted chapter payload');
    }
    final jsonPage = (await _decryptPayload(encPayload, data))['data'] as Map<String, dynamic>;

    final komik = jsonPage['komik'] as Map<String, dynamic>;
    final title = (komik['title'] as String?) ?? '';
    final chapter = (jsonPage['chapter']?.toString()) ?? '';
    final slug = (komik['title_slug'] as String?) ?? '';

    final detailPayload = await _getComicDetailPayload('$baseUrl/$slug');
    final detailGambar = (detailPayload['data'] as Map<String, dynamic>)['gambar'] as String? ?? '';
    final thumbnailUrl = _compressedImageUrl('$imageCoverBaseUrl/$detailGambar');

    final htmlImgList = (htmlPayload['imgList'] as List<dynamic>?)?.cast<String>();
    final rawSrcList = (htmlImgList != null && htmlImgList.isNotEmpty)
        ? htmlImgList
        : ((htmlChapterData['imageSrc'] ?? htmlChapterData['imgList'] ?? const [])
                as List<dynamic>)
            .map((e) => e.toString())
            .toList();

    final comicImages = rawSrcList.map((src) {
      if (RegExp(r'^https?:\/\/', caseSensitive: false).hasMatch(src)) {
        return src;
      }
      final backBS3 = htmlChapterData['backBS3'];
      final String configuredBase = backBS3 is String
          ? backBS3
          : (backBS3 == true
              ? 'https://psy1.komik.im'
              : 'https://image.komik.im/softkomik');
      final cleanBase = configuredBase.replaceAll(RegExp(r'/+$'), '');
      final cleanSrc = src.replaceAll(RegExp(r'^/+'), '');
      final imageUrl = '$cleanBase/$cleanSrc';
      final sep = imageUrl.contains('?') ? '&' : '?';
      return '$imageUrl${sep}id=${Uri.encodeQueryComponent(imageId)}';
    }).toList();

    final nextList = jsonPage['nextChapter'] as List<dynamic>?;
    final prevList = jsonPage['prevChapter'] as List<dynamic>?;
    final nextChap = (nextList != null && nextList.isNotEmpty)
        ? ((nextList[0] as Map<String, dynamic>)['chapter']?.toString() ?? '')
        : '';
    final prevChap = (prevList != null && prevList.isNotEmpty)
        ? ((prevList[0] as Map<String, dynamic>)['chapter']?.toString() ?? '')
        : '';

    return ComicsReading(
      title: title,
      chapter: chapter,
      thumbnailUrl: thumbnailUrl,
      comicImages: comicImages,
      nextChapter: nextChap.isEmpty ? null : '$baseUrl/$slug/chapter/$nextChap',
      prevChapter: prevChap.isEmpty ? null : '$baseUrl/$slug/chapter/$prevChap',
    );
  }

  static Future<List<ComicsSearchItem>> search(String query) async {
    final data = await _fetchApiJson(
      Uri.parse(
        '$apiUrl/komik?page=1&limit=24&sortBy=newKomik&name=${Uri.encodeQueryComponent(query)}',
      ),
      referer: '$baseUrl/komik/list?name=${Uri.encodeQueryComponent(query)}',
    );
    final list = data['data'] as List<dynamic>? ?? const [];

    return list.map((raw) {
      final x = raw as Map<String, dynamic>;
      final title = (x['title'] as String?) ?? '';
      final gambar = (x['gambar'] as String?) ?? '';
      final slug = (x['title_slug'] as String?) ?? '';
      final type = _capitalize((x['type'] as String?) ?? 'manga');
      final latestChapter = (x['latest_chapter']?.toString()) ?? '';
      final status = (x['status'] as String?) ?? '';
      final updatedAt = (x['updated_at'] as String?) ?? '';

      return ComicsSearchItem(
        title: title,
        thumbnailUrl: _compressedImageUrl(_normalizeUrl('$imageCoverBaseUrl/$gambar')),
        detailUrl: _normalizeUrl('$baseUrl/$slug'),
        type: type,
        latestChapter: latestChapter,
        status: status,
        additionalInfo: updatedAt.isNotEmpty ? 'Update $updatedAt' : '',
        source: alias,
      );
    }).toList();
  }
}

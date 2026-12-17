import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/film.dart';
import '../scrapers/film_scraper.dart';
import 'film_web_bridge_service.dart';

class HlsProxyServer {
  static const int port = 43621;
  static const int _maxRetries = 3;
  static const Duration _requestTimeout = Duration(seconds: 20);

  HttpServer? _server;
  http.Client? _client;
  String? activeToken;
  int _expiresTokenAt = 0;
  int _claimExpiresAt = 0;
  String? _claim;
  String? _redeemUrl;
  String _renewalToken = '';
  FilmDetailStream? _streamData;
  Future<void>? _rotationInFlight;

  bool get isRunning => _server != null;

  /// Resolves [targetUrlStr] against [parentUrlStr] and inherits parent query
  /// parameters that are not explicitly overridden in the target URL.
  static String resolveUrlWithQuery(String targetUrlStr, String parentUrlStr) {
    try {
      final parentUri = Uri.parse(parentUrlStr);
      final resolved = parentUri.resolve(targetUrlStr);

      if (!targetUrlStr.contains('?') && parentUri.hasQuery) {
        return resolved.replace(query: parentUri.query).toString();
      }
      if (parentUri.hasQuery) {
        final merged = Map<String, List<String>>.from(resolved.queryParametersAll);
        for (final entry in parentUri.queryParametersAll.entries) {
          merged.putIfAbsent(entry.key, () => entry.value);
        }
        return resolved.replace(queryParameters: merged).toString();
      }
      return resolved.toString();
    } catch (_) {
      return targetUrlStr;
    }
  }

  void updateStreamData(FilmDetailStream data) {
    _streamData = data;
    _expiresTokenAt = data.expiresTokenAt;
    _claimExpiresAt = data.claimExpiresAt;
    _claim = data.claim;
    _redeemUrl = data.redeemUrl;
    _renewalToken = data.renewalToken;
    try {
      final token = Uri.parse(data.streamingLink).queryParameters['t'];
      if (token != null && token.isNotEmpty) {
        activeToken = token;
      }
    } catch (_) {}
  }

  Future<void> checkAndRotateToken({bool force = false}) {
    if (force) {
      _expiresTokenAt = 0;
      activeToken = null;
    }
    final inFlight = _rotationInFlight;
    if (inFlight != null) return inFlight;

    final future = _performRotation().whenComplete(() {
      _rotationInFlight = null;
    });
    _rotationInFlight = future;
    return future;
  }

  Future<void> _performRotation() async {
    if (_streamData == null) return;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    var baseOrigin = FilmScraper.filmBaseUrl;
    if (_redeemUrl != null && _redeemUrl!.startsWith('http')) {
      baseOrigin = Uri.parse(_redeemUrl!).origin;
    }

    final needStage1 =
        _renewalToken.isNotEmpty && (_claimExpiresAt <= 0 || _claimExpiresAt < now + 60);
    final needStage2 = _claim != null &&
        _claim!.isNotEmpty &&
        (activeToken == null || activeToken!.isEmpty || _expiresTokenAt < now + 30);

    if (needStage1 || needStage2) {
      await FilmScraper.ensureFilmAuthSession().catchError((_) => false);
    }

    // Stage 1: Refresh claim via renewalToken if claim is missing/expired/expiring <= 60s.
    if (needStage1) {
      try {
        final res = await FilmWebBridgeService.instance.fetch(
          '$baseOrigin/api/watch/session/refresh-claim',
          method: 'POST',
          headers: {'content-type': 'application/json'},
          body: jsonEncode({'renewalToken': _renewalToken}),
          timeout: _requestTimeout,
        );
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final body = jsonDecode(res.body) as Map<String, dynamic>;
          final nextClaim = body['claim'] as String?;
          if (nextClaim != null && nextClaim.isNotEmpty) {
            _claim = nextClaim;
            _claimExpiresAt = (body['claimExpiresAt'] as num?)?.toInt() ?? _claimExpiresAt;
            _renewalToken = (body['renewalToken'] as String?) ?? _renewalToken;
            _redeemUrl = (body['redeemUrl'] as String?) ?? _redeemUrl;
          }
        }
      } catch (_) {}
    }

    // Stage 2: Redeem fresh stream token if missing or expiring <= 30s.
    if (_claim != null &&
        _claim!.isNotEmpty &&
        (activeToken == null || activeToken!.isEmpty || _expiresTokenAt < now + 30)) {
      try {
        var targetRedeem = _redeemUrl ?? '/api/watch/session/redeem';
        if (!targetRedeem.startsWith('http')) {
          if (!targetRedeem.startsWith('/api/') && targetRedeem.startsWith('/watch/')) {
            targetRedeem = '/api$targetRedeem';
          }
          targetRedeem =
              '$baseOrigin${targetRedeem.startsWith('/') ? '' : '/'}$targetRedeem';
        }

        final res = await FilmWebBridgeService.instance.fetch(
          targetRedeem,
          method: 'POST',
          headers: {'content-type': 'application/json'},
          body: jsonEncode({
            'claim': _claim,
            'mode': 'browser',
          }),
          timeout: _requestTimeout,
        );
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final result = jsonDecode(res.body) as Map<String, dynamic>;
          final url = result['url'] as String?;
          if (url != null) {
            final newToken = Uri.parse(url).queryParameters['t'];
            if (newToken != null && newToken.isNotEmpty) {
              _expiresTokenAt =
                  (result['expiresAt'] as num?)?.toInt() ??
                  (result['expiresTokenAt'] as num?)?.toInt() ??
                  _expiresTokenAt;
              activeToken = newToken;
            }
          }
        }
      } catch (_) {}
    }
  }

  Future<void> start() async {
    _client ??= http.Client();
    if (_server != null) return;
    _server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      port,
      shared: true,
    );
    _server!.listen(_handleRequest);
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
    _client?.close();
    _client = null;
  }

  Uri _syncToken(String rawUrl) {
    var uri = Uri.parse(rawUrl);
    if (activeToken != null && activeToken!.isNotEmpty) {
      final qp = Map<String, String>.from(uri.queryParameters);
      qp['t'] = activeToken!;
      uri = uri.replace(queryParameters: qp);
    }
    return uri;
  }

  Future<http.Response> _fetchWithRetry(
    String rawUrl, {
    required Map<String, String> headers,
  }) async {
    final client = _client ??= http.Client();
    Object? lastError;

    for (int attempt = 1; attempt <= _maxRetries; attempt++) {
      final targetUri = _syncToken(rawUrl);
      try {
        final res = await client.get(targetUri, headers: headers).timeout(_requestTimeout);
        if ((res.statusCode == 401 || res.statusCode == 403) && attempt < _maxRetries) {
          await checkAndRotateToken(force: true);
          continue;
        }
        return res;
      } catch (e) {
        lastError = e;
        if (attempt < _maxRetries) {
          await Future<void>.delayed(Duration(milliseconds: 400 * attempt));
        }
      }
    }

    throw lastError ?? HttpException('Upstream fetch failed');
  }

  String _rewritePlaylist(
    String data, {
    required String parentManifestUrl,
    required String masterResolution,
  }) {
    final lines = data.split('\n');
    final out = StringBuffer();
    final isMaster = data.contains('#EXT-X-STREAM-INF');

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        out.writeln();
        continue;
      }

      if (line.startsWith('#')) {
        if (line.contains('URI="')) {
          final isMediaTag = line.startsWith('#EXT-X-MEDIA');
          final route = (isMaster && isMediaTag)
              ? '/manifest?res=${Uri.encodeQueryComponent(masterResolution)}&'
              : '/segment?';
          final replaced = line.replaceAllMapped(RegExp(r'URI="([^"]+)"'), (m) {
            final fullUrl = resolveUrlWithQuery(m.group(1)!, parentManifestUrl);
            return 'URI="http://127.0.0.1:$port${route}url=${Uri.encodeQueryComponent(fullUrl)}"';
          });
          out.writeln(replaced);
        } else {
          out.writeln(line);
        }
      } else {
        final fullUrl = resolveUrlWithQuery(line, parentManifestUrl);
        final route = isMaster
            ? '/manifest?res=${Uri.encodeQueryComponent(masterResolution)}&'
            : '/segment?';
        out.writeln('http://127.0.0.1:$port${route}url=${Uri.encodeQueryComponent(fullUrl)}');
      }
    }
    return out.toString();
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      final path = req.uri.path;
      if (path == '/manifest') {
        await checkAndRotateToken();
        final originalManifestUrl =
            Uri.decodeComponent(req.uri.queryParameters['url'] ?? '');
        final targetRes = req.uri.queryParameters['res'] ?? 'Auto';

        final manifestResponse = await _fetchWithRetry(
          originalManifestUrl,
          headers: {
            'Cache-Control': 'no-store',
            'origin': FilmScraper.filmBaseUrl,
            'referer': '${FilmScraper.filmBaseUrl}/',
            'Accept': '*/*',
            'User-Agent': FilmWebBridgeService.instance.browserUserAgent,
          },
        );

        var manifestText = manifestResponse.body;
        if (targetRes != 'Auto' && manifestText.contains('#EXT-X-STREAM-INF')) {
          manifestText = FilmScraper.filterManifestByResolution(manifestText, targetRes);
        }

        final rebuildHls = _rewritePlaylist(
          manifestText,
          parentManifestUrl: _syncToken(originalManifestUrl).toString(),
          masterResolution: targetRes,
        );

        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set('Content-Type', 'application/vnd.apple.mpegurl');
        req.response.write(rebuildHls);
        await req.response.close();
      } else if (path == '/segment') {
        await checkAndRotateToken();
        final originalSegmentUrl =
            Uri.decodeComponent(req.uri.queryParameters['url'] ?? '');

        final fetchHeaders = <String, String>{
          'Cache-Control': 'no-store',
          'origin': FilmScraper.filmBaseUrl,
          'referer': '${FilmScraper.filmBaseUrl}/',
          'User-Agent': FilmWebBridgeService.instance.browserUserAgent,
        };
        final range = req.headers.value('range');
        if (range != null) {
          fetchHeaders['Range'] = range;
        }

        final segmentRes = await _fetchWithRetry(
          originalSegmentUrl,
          headers: fetchHeaders,
        );
        req.response.statusCode = segmentRes.statusCode;
        req.response.headers.set(
          'Content-Type',
          segmentRes.headers['content-type'] ?? 'application/octet-stream',
        );
        final contentRange = segmentRes.headers['content-range'];
        if (contentRange != null) {
          req.response.headers.set('Content-Range', contentRange);
        }
        final contentLength = segmentRes.headers['content-length'];
        if (contentLength != null) {
          req.response.headers.set('Content-Length', contentLength);
        }
        req.response.add(segmentRes.bodyBytes);
        await req.response.close();
      } else {
        req.response.statusCode = HttpStatus.notFound;
        req.response.write('Not Found');
        await req.response.close();
      }
    } catch (_) {
      try {
        req.response.statusCode = HttpStatus.internalServerError;
        req.response.write('Server Error');
        await req.response.close();
      } catch (_) {}
    }
  }
}

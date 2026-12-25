import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/film.dart';
import '../scrapers/film_scraper.dart';
import 'film_web_bridge_service.dart';

class HlsProxyServer {
  static const int port = 43621;
  static const int _maxRetries = 3;
  static const Duration _requestTimeout = Duration(seconds: 20);
  static const int _redeemCapMax = 6;
  static const int _redeemCapWindowMs = 60000;
  static const int _failureCooldownMs = 5000;

  HttpServer? _server;
  http.Client? _client;
  String? activeToken;
  int _expiresTokenAt = 0;
  int _claimExpiresAt = 0;
  String? _claim;
  String? _redeemUrl;
  String _renewalToken = '';
  String? _progressToken;
  bool _renewalRejected = false;
  int _lastFailureAtMs = 0;
  final List<int> _redeemTimestamps = [];
  FilmDetailStream? _streamData;
  Future<({bool rotated, bool attempted, bool failed})>? _rotationInFlight;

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
    _progressToken = data.progressToken;
    _renewalRejected = false;
    _lastFailureAtMs = 0;
    _redeemTimestamps.clear();
    try {
      final token = Uri.parse(data.streamingLink).queryParameters['t'];
      if (token != null && token.isNotEmpty) {
        activeToken = token;
      }
    } catch (_) {}
  }

  Future<({bool rotated, bool attempted, bool failed})> checkAndRotateToken({
    bool force = false,
  }) {
    final inFlight = _rotationInFlight;
    if (inFlight != null) return inFlight;

    final future = _performRotation(force: force).whenComplete(() {
      _rotationInFlight = null;
    });
    _rotationInFlight = future;
    return future;
  }

  bool _recordRedeemAttempt() {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _redeemTimestamps.removeWhere((ts) => nowMs - ts >= _redeemCapWindowMs);
    if (_redeemTimestamps.length >= _redeemCapMax) {
      return false;
    }
    _redeemTimestamps.add(nowMs);
    return true;
  }

  Future<({bool rotated, bool attempted, bool failed})> _performRotation({
    bool force = false,
  }) async {
    if (_streamData == null) {
      return (rotated: false, attempted: false, failed: false);
    }
    final now = FilmScraper.getServerNowSeconds();

    final baseOrigin = FilmScraper.resolveApiBaseOrigin(_redeemUrl);

    final needStage1 = _renewalToken.isNotEmpty &&
        !_renewalRejected &&
        (_claim == null ||
            _claim!.isEmpty ||
            _claimExpiresAt <= 0 ||
            _claimExpiresAt < now + FilmScraper.claimRenewThresholdSec);
    final needStage2 = _claim != null &&
        _claim!.isNotEmpty &&
        (force ||
            activeToken == null ||
            activeToken!.isEmpty ||
            _expiresTokenAt < now + FilmScraper.proactiveRenewThresholdSec);

    if (!needStage1 && !needStage2) {
      return (rotated: false, attempted: false, failed: false);
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (_lastFailureAtMs > 0 && nowMs - _lastFailureAtMs < _failureCooldownMs) {
      return (rotated: false, attempted: false, failed: true);
    }

    var attempted = false;
    var rotated = false;
    var failed = false;

    Future<bool> doRefreshClaim() async {
      if (_renewalToken.isEmpty || _renewalRejected) return false;
      attempted = true;
      try {
        final refreshed = await FilmScraper.refreshWatchClaim(
          renewalToken: _renewalToken,
          progressToken: _progressToken,
          baseOrigin: baseOrigin,
          timeout: _requestTimeout,
        );
        if (refreshed.statusCode == 400) {
          _renewalRejected = true;
          return false;
        }
        if (refreshed.statusCode >= 200 &&
            refreshed.statusCode < 300 &&
            refreshed.body != null) {
          final body = refreshed.body!;
          final nextClaim = body['claim'] as String?;
          if (nextClaim != null && nextClaim.isNotEmpty) {
            _claim = nextClaim;
            _claimExpiresAt =
                (body['claimExpiresAt'] as num?)?.toInt() ?? _claimExpiresAt;
            _renewalToken = (body['renewalToken'] as String?) ?? _renewalToken;
            _progressToken =
                (body['progressToken'] as String?) ?? _progressToken;
            _redeemUrl = (body['redeemUrl'] as String?) ?? _redeemUrl;
            return true;
          }
        }
      } catch (_) {}
      return false;
    }

    Future<({bool ok, bool isClaimExpired})> doRedeem() async {
      if (_claim == null || _claim!.isEmpty) {
        return (ok: false, isClaimExpired: false);
      }
      if (!_recordRedeemAttempt()) {
        return (ok: false, isClaimExpired: false);
      }
      attempted = true;
      try {
        final res = await FilmScraper.redeemWatchClaim(
          claim: _claim!,
          redeemUrl: _redeemUrl,
          baseOrigin: baseOrigin,
          timeout: _requestTimeout,
          externalClient: _client,
        );
        if (res.statusCode >= 200 && res.statusCode < 300 && res.body != null) {
          final result = res.body!;
          final url = result['url'] as String?;
          if (url != null) {
            final newToken = Uri.parse(url).queryParameters['t'];
            if (newToken != null && newToken.isNotEmpty) {
              _expiresTokenAt =
                  (result['expiresAt'] as num?)?.toInt() ??
                  (result['expiresTokenAt'] as num?)?.toInt() ??
                  _expiresTokenAt;
              activeToken = newToken;
              _lastFailureAtMs = 0;
              return (ok: true, isClaimExpired: false);
            }
          }
        }
        return (ok: false, isClaimExpired: res.isClaimExpired);
      } catch (_) {
        return (ok: false, isClaimExpired: false);
      }
    }

    if (needStage1) {
      await doRefreshClaim();
    }

    final shouldRedeemNow = _claim != null &&
        _claim!.isNotEmpty &&
        (force ||
            activeToken == null ||
            activeToken!.isEmpty ||
            _expiresTokenAt < now + FilmScraper.proactiveRenewThresholdSec);

    if (shouldRedeemNow) {
      var res = await doRedeem();
      if (!res.ok && res.isClaimExpired && !_renewalRejected) {
        final refreshed = await doRefreshClaim();
        if (refreshed) {
          res = await doRedeem();
        }
      }
      if (res.ok) {
        rotated = true;
      } else {
        failed = true;
        _lastFailureAtMs = DateTime.now().millisecondsSinceEpoch;
      }
    }

    return (rotated: rotated, attempted: attempted, failed: failed);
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
    return FilmScraper.syncPlaybackUrlToken(rawUrl, activeToken);
  }

  Future<http.Response> _fetchWithRetry(
    String rawUrl, {
    required Map<String, String> headers,
    bool initialRotationFailed = false,
  }) async {
    final client = _client ??= http.Client();
    Object? lastError;

    for (int attempt = 1; attempt <= _maxRetries; attempt++) {
      final targetUri = _syncToken(rawUrl);
      try {
        final res = await client.get(targetUri, headers: headers).timeout(_requestTimeout);
        if (FilmScraper.isRecoverablePlaybackStatus(res.statusCode, res.headers) &&
            attempt < _maxRetries &&
            !(attempt == 1 && initialRotationFailed)) {
          final forced = await checkAndRotateToken(force: true);
          if (forced.rotated) {
            continue;
          }
          return res;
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
        final initialRotation = await checkAndRotateToken();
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
          initialRotationFailed: initialRotation.attempted && initialRotation.failed,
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
        final initialRotation = await checkAndRotateToken();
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
          initialRotationFailed: initialRotation.attempted && initialRotation.failed,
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

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../models/film.dart';
import '../services/cf_bypass_service.dart';
import '../services/database_manager.dart';
import '../services/film_web_bridge_service.dart';
import '../services/turnstile_service.dart';

class FilmRefreshResult {
  final bool ok;
  final int? status;
  final bool transient;
  final bool terminal;
  final bool race;
  final dynamic user;
  final Map<String, dynamic>? body;

  const FilmRefreshResult({
    required this.ok,
    this.status,
    this.transient = false,
    this.terminal = false,
    this.race = false,
    this.user,
    this.body,
  });
}

class FilmScraper {
  static const String alias = 'idlix';
  static const String filmDomain = 'z4.idlixku.com';
  static const String filmBaseUrl = 'https://$filmDomain';
  static String? _didCookie;

  static const String _authClientVersion = '1.10.0';
  static const String authClientVersion = _authClientVersion;
  static const int proactiveRenewThresholdSec = 120;
  static const int claimRenewThresholdSec = 60;
  static const Set<String> _nonRecoverableAuthReasons = {
    'bad-signature',
    'wrong-prefix',
  };
  static const String _authIdentifier = 'notarealnamehuh1@proton.me';
  static const String _authPassword = 'fryraja321';

  static const Map<String, String> _initialAuthSeed = {
    'refresh_token': 'GsfeONS2a7b2EiYhmh_UPvUZ0yPrNQPrIFqNNrSdz6k',
    'refresh_recovery': '0Za_kwMYutWvWHTn4liLrxbMJKO5sPMwpNoI_DQPxm8',
    'access_token':
        'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIwZGZkMTdkOS0xMGNlLTQzNWQtODNmNC03YWRmYTk4ZDA0YmMiLCJlbWFpbCI6Im5vdGFyZWFsbmFtZWh1aDFAcHJvdG9uLm1lIiwidXNlcm5hbWUiOiJub3RhcmVhIiwicm9sZSI6InVzZXIiLCJ0diI6MCwiaXNzIjoibm9icmFuZC1hcGkiLCJhdWQiOiJub2JyYW5kLXdlYiIsImV4cCI6MTc5NzMxMzk4MSwiaWF0IjoxNzk3MzEzMDgxfQ.5komOlmzwwKz7bhh-ZDxpz4GoDeS7t6eryRlnrGg3P8',
    'has_access': '1',
    'has_session': '1',
    'sessionEpoch': 'v1:91cb7512d6cf4619b78d7b2a616d040e',
  };

  static const String _nbAuthSessionEpochKey = 'nb:auth:session-epoch:v1';
  static const String _nbAuthRefreshRecoveryKey = 'nb:auth:refresh-recovery:v1';
  static const String _nbAuthSeededKey = 'nb:auth:seeded:v1';
  static const String _nbAuthClientFpKey = 'nb:auth:client-fp:v1';
  static final RegExp _refreshRecoveryRe = RegExp(r'^[A-Za-z0-9_-]{32,128}$');
  static final RegExp _clientFpRe =
      RegExp(r'^[a-f0-9]{64}$', caseSensitive: false);

  static int _serverTimeOffsetMs = 0;
  static int _deviceBannedUntilMs = 0;
  static String? _cachedSessionEpoch;
  static String? _cachedRefreshRecovery;
  static String? _cachedClientFp;
  static Future<void>? _seedFuture;
  static Future<FilmRefreshResult>? _inFlightRefresh;
  static Future<bool>? _inFlightLogin;

  static void _syncServerTime(String? dateHeader) {
    if (dateHeader == null || dateHeader.trim().isEmpty) return;
    DateTime? parsed;
    try {
      parsed = HttpDate.parse(dateHeader.trim());
    } catch (_) {
      parsed = DateTime.tryParse(dateHeader.trim());
    }
    if (parsed != null && parsed.millisecondsSinceEpoch >= 0) {
      _serverTimeOffsetMs =
          parsed.millisecondsSinceEpoch - DateTime.now().millisecondsSinceEpoch;
    }
  }

  static int _getServerNowMs() =>
      DateTime.now().millisecondsSinceEpoch + _serverTimeOffsetMs;

  static int getServerNowSeconds() => _getServerNowMs() ~/ 1000;

  static bool isExternalPentosRedeemUrl(String? redeemUrl) {
    if (redeemUrl == null || !redeemUrl.startsWith('http')) return false;
    final uri = Uri.tryParse(redeemUrl);
    if (uri == null || uri.host.isEmpty) return false;
    final host = uri.host.toLowerCase();
    return host == 'em.kryptonitedot.com' ||
        host == 'majorplay.net' ||
        host.endsWith('.majorplay.net') ||
        RegExp(r'^/api/play/?$').hasMatch(uri.path);
  }

  static String resolveApiBaseOrigin(String? redeemUrl) {
    if (redeemUrl != null &&
        redeemUrl.startsWith('http') &&
        !isExternalPentosRedeemUrl(redeemUrl)) {
      final parsed = Uri.tryParse(redeemUrl);
      if (parsed != null && parsed.hasScheme && parsed.host.isNotEmpty) {
        return parsed.origin;
      }
    }
    return filmBaseUrl;
  }

  static String normalizeRedeemUrl(
    String? redeemUrl, {
    String baseOrigin = filmBaseUrl,
  }) {
    var target = (redeemUrl ?? '').trim();
    if (target.isEmpty) {
      target = '/api/watch/session/redeem';
    }
    if (!target.startsWith('http')) {
      if (!target.startsWith('/api/') && target.startsWith('/watch/')) {
        target = '/api$target';
      }
      target = '$baseOrigin${target.startsWith('/') ? '' : '/'}$target';
    }
    return target;
  }

  static bool isSameOriginRedeemUrl(
    String targetUrl, {
    String baseOrigin = filmBaseUrl,
  }) {
    try {
      return Uri.parse(targetUrl).origin == Uri.parse(baseOrigin).origin;
    } catch (_) {
      return true;
    }
  }

  static bool isRecoverablePlaybackStatus(
    int statusCode,
    Map<String, String> headers,
  ) {
    if (statusCode != 401 && statusCode != 403 && statusCode != 410) {
      return false;
    }
    String? reason;
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == 'x-auth-reason') {
        reason = entry.value.trim().toLowerCase();
        break;
      }
    }
    if (reason != null && _nonRecoverableAuthReasons.contains(reason)) {
      return false;
    }
    return true;
  }

  static Uri syncPlaybackUrlToken(String rawUrl, String? token) {
    var uri = Uri.parse(rawUrl);
    if (token == null || token.isEmpty) return uri;
    final qp = Map<String, String>.from(uri.queryParameters);
    qp['t'] = token;
    if (uri.path.startsWith('/v/')) {
      qp['pm'] = 'browser';
    }
    return uri.replace(queryParameters: qp);
  }

  static String _generateRandomHex([int bytes = 16]) {
    final rng = Random.secure();
    final buf = StringBuffer();
    for (int i = 0; i < bytes; i++) {
      buf.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  static Future<String> _getClientFingerprint() async {
    if (_cachedClientFp != null) return _cachedClientFp!;
    try {
      final stored = await DatabaseManager.instance.get(_nbAuthClientFpKey);
      if (stored != null && _clientFpRe.hasMatch(stored)) {
        _cachedClientFp = stored;
        return stored;
      }
    } catch (_) {}
    final ua = FilmWebBridgeService.instance.browserUserAgent;
    final fp = sha256.convert(utf8.encode('$ua|$filmDomain')).toString();
    _cachedClientFp = fp;
    try {
      await DatabaseManager.instance.set(_nbAuthClientFpKey, fp);
    } catch (_) {}
    return fp;
  }

  static Future<String> _getRefreshRecovery() async {
    if (_cachedRefreshRecovery != null &&
        _refreshRecoveryRe.hasMatch(_cachedRefreshRecovery!)) {
      return _cachedRefreshRecovery!;
    }
    try {
      final stored =
          await DatabaseManager.instance.get(_nbAuthRefreshRecoveryKey);
      if (stored != null && _refreshRecoveryRe.hasMatch(stored)) {
        _cachedRefreshRecovery = stored;
        return stored;
      }
    } catch (_) {}
    final seedRecovery = _initialAuthSeed['refresh_recovery']!;
    final recovery = _refreshRecoveryRe.hasMatch(seedRecovery)
        ? seedRecovery
        : _generateRandomHex(32);
    _cachedRefreshRecovery = recovery;
    try {
      await DatabaseManager.instance.set(_nbAuthRefreshRecoveryKey, recovery);
    } catch (_) {}
    return recovery;
  }

  static Future<String> _getSessionEpoch() async {
    if (_cachedSessionEpoch != null) return _cachedSessionEpoch!;
    try {
      final stored = await DatabaseManager.instance.get(_nbAuthSessionEpochKey);
      if (stored != null && stored.isNotEmpty) {
        _cachedSessionEpoch = stored;
        return stored;
      }
    } catch (_) {}
    final epoch = _initialAuthSeed['sessionEpoch']!;
    _cachedSessionEpoch = epoch;
    try {
      await DatabaseManager.instance.set(_nbAuthSessionEpochKey, epoch);
    } catch (_) {}
    return epoch;
  }

  static Future<String> _rotateSessionEpoch() async {
    final next = 'v1:${_generateRandomHex(16)}';
    _cachedSessionEpoch = next;
    try {
      await DatabaseManager.instance.set(_nbAuthSessionEpochKey, next);
    } catch (_) {}
    return next;
  }

  static int? _parseJwtExp(String token) {
    try {
      final parts = token.split('.');
      if (parts.length < 2) return null;
      final normalized = base64Url.normalize(parts[1]);
      final payloadJson = utf8.decode(base64Url.decode(normalized));
      final payload = jsonDecode(payloadJson);
      if (payload is Map) {
        final exp = payload['exp'];
        if (exp is num && exp.isFinite) {
          return exp.toInt();
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static bool _hasSessionCookie(Map<String, String> cookies) {
    return (cookies['has_session']?.isNotEmpty ?? false) ||
        (cookies['refresh_token']?.isNotEmpty ?? false);
  }

  static bool _isAccessTokenValid(
    Map<String, String> cookies, {
    int leewaySeconds = 60,
  }) {
    final hasAccess = cookies['has_access'];
    final token = cookies['access_token'];
    if ((hasAccess == null || hasAccess.isEmpty) &&
        (token == null || token.isEmpty)) {
      return false;
    }
    if (token != null && token.isNotEmpty) {
      final exp = _parseJwtExp(token);
      if (exp != null) {
        return exp > (_getServerNowMs() ~/ 1000) + leewaySeconds;
      }
    }
    return hasAccess != null && hasAccess.isNotEmpty;
  }

  static Future<void> _clearAuthSessionCookies() async {
    const names = [
      'has_session',
      'has_access',
      'access_token',
      'refresh_token',
      'refresh_recovery',
    ];
    for (final name in names) {
      try {
        await FilmWebBridgeService.instance.deleteCookie(
          name: name,
          url: filmBaseUrl,
        );
      } catch (_) {}
    }
  }

  static Future<void> _seedInitialAuthCookiesIfNeeded() {
    if (_seedFuture != null) return _seedFuture!;
    _seedFuture = () async {
      try {
        final alreadySeeded =
            await DatabaseManager.instance.get(_nbAuthSeededKey);
        if (alreadySeeded == '1') return;

        final cookies = await FilmWebBridgeService.instance
            .getCookies(url: filmBaseUrl)
            .catchError((_) => <String, String>{});

        if ((cookies['refresh_token']?.isEmpty ?? true) &&
            (cookies['has_session']?.isEmpty ?? true)) {
          final exp = _parseJwtExp(_initialAuthSeed['access_token']!);

          await FilmWebBridgeService.instance.setCookie({
            'name': 'refresh_token',
            'value': _initialAuthSeed['refresh_token']!,
            'url': filmBaseUrl,
            'path': '/',
            'secure': true,
            'httpOnly': true,
            'sameSite': 'Lax',
          });
          await FilmWebBridgeService.instance.setCookie({
            'name': 'refresh_recovery',
            'value': _initialAuthSeed['refresh_recovery']!,
            'url': filmBaseUrl,
            'path': '/',
            'secure': true,
            'httpOnly': true,
            'sameSite': 'Lax',
          });
          await FilmWebBridgeService.instance.setCookie({
            'name': 'access_token',
            'value': _initialAuthSeed['access_token']!,
            'url': filmBaseUrl,
            'path': '/',
            'secure': true,
            'httpOnly': true,
            'sameSite': 'Lax',
            'expires': ?exp,
          });
          await FilmWebBridgeService.instance.setCookie({
            'name': 'has_access',
            'value': _initialAuthSeed['has_access']!,
            'url': filmBaseUrl,
            'path': '/',
            'secure': true,
            'httpOnly': false,
            'sameSite': 'Lax',
            'expires': ?exp,
          });
          await FilmWebBridgeService.instance.setCookie({
            'name': 'has_session',
            'value': _initialAuthSeed['has_session']!,
            'url': filmBaseUrl,
            'path': '/',
            'secure': true,
            'httpOnly': false,
            'sameSite': 'Lax',
          });
        }

        final existingEpoch =
            await DatabaseManager.instance.get(_nbAuthSessionEpochKey);
        if (existingEpoch == null || existingEpoch.isEmpty) {
          _cachedSessionEpoch = _initialAuthSeed['sessionEpoch']!;
          await DatabaseManager.instance.set(
            _nbAuthSessionEpochKey,
            _initialAuthSeed['sessionEpoch']!,
          );
        }
        final existingRecovery =
            await DatabaseManager.instance.get(_nbAuthRefreshRecoveryKey);
        if (existingRecovery == null || existingRecovery.isEmpty) {
          _cachedRefreshRecovery = _initialAuthSeed['refresh_recovery']!;
          await DatabaseManager.instance.set(
            _nbAuthRefreshRecoveryKey,
            _initialAuthSeed['refresh_recovery']!,
          );
        }
        await DatabaseManager.instance.set(_nbAuthSeededKey, '1');
      } catch (_) {
        _seedFuture = null;
      }
    }();
    return _seedFuture!;
  }

  static Map<String, String> _buildAuthHeaders([Map<String, String>? extra]) {
    return {
      'accept': '*/*',
      'accept-language': 'en-US,en;q=0.9',
      'cache-control': 'no-store',
      'content-type': 'application/json',
      'X-Client-Version': _authClientVersion,
      ...?extra,
    };
  }

  static Future<FilmRefreshResult> refreshAuthSession() {
    if (_inFlightRefresh != null) return _inFlightRefresh!;

    final future = () async {
      const refreshUrl = '$filmBaseUrl/api/auth/refresh?bootstrap=0';
      final recovery = await _getRefreshRecovery();

      try {
        final res = await FilmWebBridgeService.instance.fetch(
          refreshUrl,
          method: 'POST',
          cache: 'no-store',
          timeout: const Duration(seconds: 15),
          headers: _buildAuthHeaders({'X-Refresh-Recovery': recovery}),
        );

        _syncServerTime(res.dateHeader);

        if (res.statusCode == 0) {
          return const FilmRefreshResult(
            ok: false,
            transient: true,
            terminal: false,
          );
        }

        Map<String, dynamic> body = const {};
        try {
          final decoded = jsonDecode(res.body);
          if (decoded is Map) {
            body = Map<String, dynamic>.from(decoded);
          }
        } catch (_) {}

        if (res.statusCode >= 200 && res.statusCode < 300) {
          return FilmRefreshResult(
            ok: true,
            status: res.statusCode,
            body: body,
            user: body['user'],
          );
        }

        if (res.statusCode == 409 && body['code'] == 'REFRESH_RACE') {
          final deadline =
              DateTime.now().millisecondsSinceEpoch + 2500;
          for (final delay in const [80, 160, 320, 640]) {
            await Future<void>.delayed(Duration(milliseconds: delay));
            if (DateTime.now().millisecondsSinceEpoch >= deadline) break;

            final meRes = await FilmWebBridgeService.instance.fetch(
              '$filmBaseUrl/api/auth/me',
              method: 'GET',
              cache: 'no-store',
              headers: _buildAuthHeaders(),
            );
            _syncServerTime(meRes.dateHeader);

            if (meRes.statusCode == 0) {
              return const FilmRefreshResult(
                ok: false,
                transient: true,
                terminal: false,
              );
            }

            if (meRes.statusCode >= 200 && meRes.statusCode < 300) {
              try {
                final meBody = jsonDecode(meRes.body);
                if (meBody is Map && meBody.containsKey('user')) {
                  return FilmRefreshResult(
                    ok: true,
                    status: 200,
                    race: true,
                    user: meBody['user'],
                  );
                }
              } catch (_) {}
            } else if (meRes.statusCode != 401) {
              return FilmRefreshResult(
                ok: false,
                status: meRes.statusCode,
                transient: true,
                race: true,
              );
            }
          }
          return const FilmRefreshResult(
            ok: false,
            status: 409,
            transient: true,
            race: true,
          );
        }

        if (res.statusCode == 401 && body['code'] == 'REFRESH_TERMINAL') {
          await _clearAuthSessionCookies();
          await _rotateSessionEpoch();
          return const FilmRefreshResult(
            ok: false,
            status: 401,
            transient: false,
            terminal: true,
          );
        }

        return FilmRefreshResult(
          ok: false,
          status: res.statusCode,
          transient: true,
          terminal: false,
        );
      } catch (_) {
        return const FilmRefreshResult(
          ok: false,
          transient: true,
          terminal: false,
        );
      }
    }();

    _inFlightRefresh = future.whenComplete(() {
      _inFlightRefresh = null;
    });
    return _inFlightRefresh!;
  }

  static Future<bool> loginFilmAccount({bool replaceExistingSessions = false}) {
    if (!replaceExistingSessions && _inFlightLogin != null) {
      return _inFlightLogin!;
    }

    Future<bool> runLogin(bool replaceSessions) async {
      if (DateTime.now().millisecondsSinceEpoch < _deviceBannedUntilMs) {
        return false;
      }
      const loginUrl = '$filmBaseUrl/api/auth/login';
      final fp = await _getClientFingerprint();
      final res = await FilmWebBridgeService.instance.fetch(
        loginUrl,
        method: 'POST',
        cache: 'no-store',
        headers: _buildAuthHeaders({'X-Client-Fp': fp}),
        body: jsonEncode({
          'identifier': _authIdentifier,
          'password': _authPassword,
          if (replaceSessions) 'replaceExistingSessions': true,
        }),
      );

      _syncServerTime(res.dateHeader);

      if (res.statusCode >= 200 && res.statusCode < 300) {
        _deviceBannedUntilMs = 0;
        await _rotateSessionEpoch();
        return true;
      }

      Map<String, dynamic>? body;
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map) {
          body = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}

      if (res.statusCode == 409 &&
          body?['code'] == 'AUTH_DEVICE_LIMIT_REACHED' &&
          !replaceSessions) {
        return runLogin(true);
      }

      if (res.statusCode == 403 && body?['code'] == 'DEVICE_BANNED') {
        _deviceBannedUntilMs =
            DateTime.now().millisecondsSinceEpoch + 5 * 60 * 1000;
      }

      return false;
    }

    if (replaceExistingSessions) {
      return runLogin(true);
    }

    _inFlightLogin = runLogin(false).whenComplete(() {
      _inFlightLogin = null;
    });
    return _inFlightLogin!;
  }

  static Future<bool> ensureFilmAuthSession({bool forceRefresh = false}) async {
    await _seedInitialAuthCookiesIfNeeded();
    await _getSessionEpoch();

    final cookies = await FilmWebBridgeService.instance
        .getCookies(url: filmBaseUrl)
        .catchError((_) => <String, String>{});

    if (!forceRefresh &&
        _hasSessionCookie(cookies) &&
        _isAccessTokenValid(cookies)) {
      return true;
    }

    if (_hasSessionCookie(cookies)) {
      final refreshed = await refreshAuthSession();
      if (refreshed.ok) return true;
      if (refreshed.terminal || refreshed.status == 401) {
        return loginFilmAccount();
      }
      return false;
    }

    return loginFilmAccount();
  }

  static Future<Map<String, dynamic>> getFilmMe() async {
    await ensureFilmAuthSession();
    const meUrl = '$filmBaseUrl/api/auth/me';
    var res = await FilmWebBridgeService.instance.fetch(
      meUrl,
      method: 'GET',
      cache: 'no-store',
      headers: _buildAuthHeaders(),
    );
    _syncServerTime(res.dateHeader);

    if (res.statusCode == 401) {
      final renewed = await ensureFilmAuthSession(forceRefresh: true);
      if (renewed) {
        res = await FilmWebBridgeService.instance.fetch(
          meUrl,
          method: 'GET',
          cache: 'no-store',
          headers: _buildAuthHeaders(),
        );
        _syncServerTime(res.dateHeader);
      }
    }

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Failed to fetch account info (${res.statusCode})');
    }
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  static List<FilmSubtitleTrack> _parseSubtitleTracks(List<Map<String, dynamic>> rawSubtitles) {
    final tracks = <FilmSubtitleTrack>[];
    for (final s in rawSubtitles) {
      final path = (s['path'] as String?)?.trim() ?? '';
      if (path.isEmpty) continue;
      final lang = ((s['lang'] as String?) ?? '').trim();
      final labelRaw = (s['label'] ?? s['name'] ?? s['language'] ?? '').toString().trim();
      final label = labelRaw.isNotEmpty
          ? labelRaw
          : (lang.isNotEmpty ? lang.toUpperCase() : 'Subtitle ${tracks.length + 1}');
      tracks.add(FilmSubtitleTrack(lang: lang, label: label, path: path));
    }
    return tracks;
  }

  static Future<String> _fetchPage(
    String url, {
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
    bool autoCaptcha = true,
    bool retried = false,
  }) async {
    final parsed = Uri.parse(url);
    final isFilmOrigin = parsed.host == filmDomain || parsed.host.endsWith('.$filmDomain');
    final isFilmApi = url.startsWith('$filmBaseUrl/api/') &&
        !url.startsWith('$filmBaseUrl/api/auth/');

    if (isFilmApi && !retried) {
      await ensureFilmAuthSession().catchError((_) => false);
    }

    if (isFilmOrigin) {
      final res = await FilmWebBridgeService.instance.fetch(
        url,
        method: method,
        headers: {
          'accept': 'application/json, text/plain, */*',
          if (body != null) 'content-type': 'application/json',
          ...?headers,
        },
        body: body,
      );

      _syncServerTime(res.dateHeader);

      if (isFilmApi && res.statusCode == 401 && !retried) {
        final renewed = await ensureFilmAuthSession(forceRefresh: true)
            .catchError((_) => false);
        if (renewed) {
          return _fetchPage(
            url,
            method: method,
            headers: headers,
            body: body,
            autoCaptcha: autoCaptcha,
            retried: true,
          );
        }
      }

      if (res.statusCode == 403 || res.isChallenge) {
        if (autoCaptcha) {
          CfBypassService.instance.openWebViewCF(true, filmBaseUrl);
        }
        throw Exception('Silahkan selesaikan captcha');
      }

      if (res.statusCode == 0) {
        throw Exception(res.error ?? 'Gagal terhubung ke server Film');
      }

      if (res.statusCode < 200 || res.statusCode >= 400) {
        throw Exception('HTTP ${res.statusCode}');
      }

      return res.body;
    }

    // External URLs (such as signed HLS master manifests on video CDNs)
    final extHeaders = <String, String>{
      'Accept': '*/*',
      'Origin': filmBaseUrl,
      'Referer': '$filmBaseUrl/',
      'User-Agent': FilmWebBridgeService.instance.browserUserAgent,
      ...?headers,
    };

    final res = method == 'POST'
        ? await http
            .post(parsed, headers: extHeaders, body: body)
            .timeout(const Duration(seconds: 40))
        : await http
            .get(parsed, headers: extHeaders)
            .timeout(const Duration(seconds: 40));

    _syncServerTime(res.headers['date']);

    if (res.statusCode == 403) {
      if (autoCaptcha) {
        CfBypassService.instance.openWebViewCF(true, url);
      }
      throw Exception('Silahkan selesaikan captcha');
    }

    return res.body;
  }

  static Future<Map<String, dynamic>> _fetchJson(
    String url, {
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
    bool autoCaptcha = true,
  }) async {
    final text = await _fetchPage(
      url,
      method: method,
      headers: headers,
      body: body,
      autoCaptcha: autoCaptcha,
    );
    return jsonDecode(text) as Map<String, dynamic>;
  }

  static Future<FilmHomepageData> getHomepage() async {
    final api = await _fetchJson('$filmBaseUrl/api/homepage', autoCaptcha: false);
    final above = api['above'] as List<dynamic>? ?? const [];
    final below = api['below'] as List<dynamic>? ?? const [];
    final allSections = [...above, ...below].cast<Map<String, dynamic>>();

    FilmHomePageItem mapContent(dynamic rawItem) {
      final item = rawItem as Map<String, dynamic>;
      final data = item.containsKey('content') && item['content'] is Map
          ? item['content'] as Map<String, dynamic>
          : item;
      final contentType =
          (item['contentType'] as String?) ?? (data['contentType'] as String?) ?? 'movie';
      final slug = (item['slug'] as String?) ?? (data['slug'] as String?) ?? '';
      final dateStr =
          (data['releaseDate'] as String?) ?? (data['firstAirDate'] as String?) ?? 'Unknown';
      final posterPath = (data['posterPath'] as String?) ?? '';

      return FilmHomePageItem(
        title: (data['title'] as String?) ?? 'Unknown',
        url: '$filmBaseUrl/api/${contentType == 'movie' ? 'movies' : 'series'}/$slug',
        contentType: contentType,
        thumbnailUrl: 'https://image.tmdb.org/t/p/w500$posterPath',
        year: dateStr.split('-')[0],
        rating: (data['voteAverage']?.toString()) ?? 'Unknown',
      );
    }

    final featuredSection = allSections.cast<Map<String, dynamic>?>().firstWhere(
          (s) => s?['type'] == 'featured',
          orElse: () => null,
        );
    final trendingSection = allSections.cast<Map<String, dynamic>?>().firstWhere(
          (s) => s?['type'] == 'trending',
          orElse: () => null,
        );

    final featured = (featuredSection?['data'] as List<dynamic>? ?? const [])
        .map(mapContent)
        .toList();
    final trending = (trendingSection?['data'] as List<dynamic>? ?? const [])
        .map(mapContent)
        .toList();

    return FilmHomepageData(featured: featured, trending: trending);
  }

  static Future<List<FilmHomePageItem>> getLatestMovies({int page = 1}) async {
    final api = await _fetchJson(
      '$filmBaseUrl/api/movies?page=$page&limit=36&sort=createdAt',
      autoCaptcha: false,
    );
    final list = api['data'] as List<dynamic>? ?? const [];
    return list.map((raw) {
      final item = raw as Map<String, dynamic>;
      return FilmHomePageItem(
        title: (item['title'] as String?) ?? '',
        url: '$filmBaseUrl/api/movies/${item['slug']}',
        thumbnailUrl: 'https://image.tmdb.org/t/p/w500${item['posterPath'] ?? ''}',
        year: ((item['releaseDate'] as String?) ?? 'Unknown').split('-')[0],
        contentType: 'movie',
        rating: (item['voteAverage']?.toString()) ?? 'Unknown',
      );
    }).toList();
  }

  static Future<List<FilmHomePageItem>> getLatestSeries({int page = 1}) async {
    final api = await _fetchJson(
      '$filmBaseUrl/api/series?page=$page&limit=36&sort=createdAt',
      autoCaptcha: false,
    );
    final list = api['data'] as List<dynamic>? ?? const [];
    return list.map((raw) {
      final item = raw as Map<String, dynamic>;
      return FilmHomePageItem(
        title: (item['title'] as String?) ?? '',
        url: '$filmBaseUrl/api/series/${item['slug']}',
        thumbnailUrl: 'https://image.tmdb.org/t/p/w500${item['posterPath'] ?? ''}',
        year: ((item['firstAirDate'] as String?) ?? 'Unknown').split('-')[0],
        contentType: 'tv_series',
        rating: (item['voteAverage']?.toString()) ?? 'Unknown',
      );
    }).toList();
  }

  static Future<List<FilmSearchItem>> searchFilm(String query) async {
    final api = await _fetchJson(
      '$filmBaseUrl/api/search?q=${Uri.encodeQueryComponent(query)}&page=1&limit=24',
    );
    final list = api['results'] as List<dynamic>? ?? const [];
    return list.map((raw) {
      final item = raw as Map<String, dynamic>;
      final contentType = (item['contentType'] as String?) ?? 'movie';
      final dateStr = (item['releaseDate'] as String?) ?? (item['firstAirDate'] as String?) ?? '';
      return FilmSearchItem(
        title: (item['title'] as String?) ?? '',
        url: '$filmBaseUrl/api/${contentType == 'movie' ? 'movies' : 'series'}/${item['slug']}',
        thumbnailUrl: 'https://image.tmdb.org/t/p/w500${item['posterPath'] ?? ''}',
        year: dateStr.isNotEmpty ? dateStr.split('-')[0] : 'Unknown',
        rating: (item['voteAverage']?.toString()) ?? 'Unknown',
        numberOfSeasons: (item['numberOfSeasons'] as num?)?.toInt(),
        quality: item['quality'] as String?,
        synopsis: (item['overview'] as String?) ?? '',
        type: contentType == 'movie' ? 'Movie' : 'Series',
      );
    }).toList();
  }

  static FilmInfo _getFilmInfo(Map<String, dynamic> api) {
    final releaseDate =
        (api['releaseDate'] as String?) ?? (api['firstAirDate'] as String?) ?? 'Unknown';
    final year = releaseDate.split('-')[0];
    final title = '${api['title']}${year.isNotEmpty ? ' ($year)' : ''}';
    final genres = (api['genres'] as List<dynamic>? ?? const [])
        .map((g) => (g as Map<String, dynamic>)['name'].toString())
        .toList();
    final coverImage = 'https://image.tmdb.org/t/p/w500${api['posterPath'] ?? ''}';
    final backgroundImage = 'https://image.tmdb.org/t/p/w780${api['backdropPath'] ?? ''}';
    final synopsis = (api['overview'] as String?) ?? 'No synopsis available.';

    final companies = (api['productionCompanies'] as List<dynamic>?)
        ?.map((p) => (p as Map<String, dynamic>)['name'].toString())
        .join(', ');

    final additionalInfo = <String, String>{
      'Rating': api['voteAverage'] != null ? api['voteAverage'].toString() : 'Unknown',
      if (api['runtime'] != null) 'Rata-rata waktu tonton': '${api['runtime']} menit',
      'Popularitas': api['popularity'] != null ? api['popularity'].toString() : 'Unknown',
      'Bahasa Asli': (api['originalLanguage'] as String?) ?? 'Unknown',
      'Negara': (api['country'] as String?) ?? 'Unknown',
      'Status': (api['status'] as String?) ?? 'Unknown',
      'Produksi': (companies != null && companies.isNotEmpty) ? companies : 'Unknown',
      if (api['numberOfSeasons'] != null)
        'Total season': api['numberOfSeasons'].toString(),
    };

    return FilmInfo(
      title: title,
      genres: genres,
      releaseDate: releaseDate,
      coverImage: coverImage,
      backgroundImage: backgroundImage,
      synopsis: synopsis,
      additionalInfo: additionalInfo,
    );
  }

  static Future<FilmDetails> getFilmDetails(
    String filmUrl, {
    void Function(int waitTime, int totalWaitTime)? onWaitTime,
    bool Function()? isCancelled,
  }) async {
    final api = await _fetchJson(filmUrl);

    if (api.containsKey('defaultSeason')) {
      final info = _getFilmInfo(api);
      final seasons = (api['seasons'] as List<dynamic>? ?? const [])
          .map((s) => ((s as Map<String, dynamic>)['seasonNumber'] as num).toInt())
          .toList();
      final ds = api['defaultSeason'] as Map<String, dynamic>;
      final seasonNum = (ds['seasonNumber'] as num).toInt();
      final episodes = (ds['episodes'] as List<dynamic>? ?? const []).map((e) {
        final ep = e as Map<String, dynamic>;
        return FilmEpisode(
          episodeImage: 'https://image.tmdb.org/t/p/w500${ep['stillPath'] ?? ''}',
          episodeNumber: '$seasonNum - ${ep['episodeNumber']}',
          episodeId: ep['id'].toString(),
          episodeTitle: (ep['name'] as String?) ?? '',
          episodeUrl:
              '$filmBaseUrl/api/series/${api['slug']}/season/$seasonNum/episode/${ep['episodeNumber']}',
          releaseDate: (ep['airDate'] as String?) ?? '',
        );
      }).toList();

      return FilmDetailsDetail(
        info: info,
        defaultSeason: FilmSeason(
          season: 'Season $seasonNum',
          seasonNumber: seasonNum,
          episodes: episodes,
        ),
        seasons: seasons,
      );
    }

    if (api.containsKey('episode')) {
      final ep = api['episode'] as Map<String, dynamic>;
      final series = api['series'] as Map<String, dynamic>;
      final season = api['season'] as Map<String, dynamic>;

      final playInfo = await _fetchJson('$filmBaseUrl/api/watch/play-info/episode/${ep['id']}');
      final redeemed = await _redeemVideo(
        playInfo,
        onWaitTime: onWaitTime,
        isCancelled: isCancelled,
      );
      final claimApi = redeemed.claimApi;
      final redeemApi = redeemed.redeemApi;
      final streamUrl = redeemApi['url'] as String;

      List<HlsVariant> variants = [];
      try {
        final manifestContent = await _fetchPage(
          streamUrl,
          headers: {
            'Origin': filmBaseUrl,
            'Referer': '$filmBaseUrl/',
          },
        );
        variants = resolveMasterPlaylist(manifestContent, streamUrl);
      } catch (_) {}

      final episodes = season['episodes'] as List<dynamic>? ?? const [];
      final currentIdx = episodes.indexWhere((e) => (e as Map)['id'] == ep['id']);
      final nextEp = (currentIdx >= 0 && currentIdx + 1 < episodes.length)
          ? episodes[currentIdx + 1] as Map<String, dynamic>
          : null;
      final prevEp = (currentIdx > 0)
          ? episodes[currentIdx - 1] as Map<String, dynamic>
          : null;

      final seriesJson = await _fetchJson('$filmBaseUrl/api/series/${series['slug']}');
      final genres = (seriesJson['genres'] as List<dynamic>? ?? const [])
          .map((g) => (g as Map<String, dynamic>)['name'].toString())
          .toList();

      final year = (series['firstAirDate'] as String?)?.split('-')[0] ?? '';
      final rawSubtitles = (redeemApi['subtitles'] as List<dynamic>? ?? const [])
          .cast<Map<String, dynamic>>();
      final subtitleTracks = _parseSubtitleTracks(rawSubtitles);
      final idSub = subtitleTracks.cast<FilmSubtitleTrack?>().firstWhere(
            (s) => s?.lang.toLowerCase() == 'id',
            orElse: () => subtitleTracks.isNotEmpty ? subtitleTracks.first : null,
          );

      final did = _didCookie ?? await FilmWebBridgeService.instance.refreshDidCookie();
      final authCookie = await _getAuthCookieHeader(did);

      return FilmDetailStream(
        title: '${series['title']}${year.isNotEmpty ? ' ($year)' : ''}',
        originalLanguage: (series['originalLanguage'] as String?) ?? '',
        country: (series['country'] as String?) ?? '',
        streamingLink: streamUrl,
        claim: claimApi['claim'] as String?,
        redeemUrl: claimApi['redeemUrl'] as String?,
        subtitleLink: idSub?.path,
        subtitleTracks: subtitleTracks,
        releaseDate: (ep['airDate'] as String?) ?? '',
        rating: (ep['voteAverage']?.toString()) ?? '0',
        genres: genres,
        synopsis: (ep['overview'] as String?) ?? 'Tidak ada deskripsi episode.',
        thumbnailUrl: 'https://image.tmdb.org/t/p/w500${series['posterPath'] ?? ''}',
        backgroundImage: 'https://image.tmdb.org/t/p/w780${series['backdropPath'] ?? ''}',
        season: season['seasonNumber'].toString(),
        episode: ep['episodeNumber'].toString(),
        next: nextEp != null
            ? '$filmBaseUrl/api/series/${series['slug']}/season/${season['seasonNumber']}/episode/${nextEp['episodeNumber']}'
            : null,
        prev: prevEp != null
            ? '$filmBaseUrl/api/series/${series['slug']}/season/${season['seasonNumber']}/episode/${prevEp['episodeNumber']}'
            : null,
        variants: variants,
        renewalToken: (claimApi['renewalToken'] as String?) ?? '',
        progressToken: claimApi['progressToken'] as String?,
        claimExpiresAt: (claimApi['claimExpiresAt'] as num?)?.toInt() ?? 0,
        expiresTokenAt: (redeemApi['expiresAt'] as num?)?.toInt() ?? 0,
        didCookie: did,
        authCookie: authCookie,
      );
    }

    // Movie branch
    final playInfo = await _fetchJson('$filmBaseUrl/api/watch/play-info/movie/${api['id']}');
    final redeemed = await _redeemVideo(
      playInfo,
      onWaitTime: onWaitTime,
      isCancelled: isCancelled,
    );
    final claimApi = redeemed.claimApi;
    final redeemApi = redeemed.redeemApi;
    final streamUrl = redeemApi['url'] as String;

    List<HlsVariant> variants = [];
    try {
      final manifestContent = await _fetchPage(
        streamUrl,
        headers: {
          'Origin': filmBaseUrl,
          'Referer': '$filmBaseUrl/',
        },
      );
      variants = resolveMasterPlaylist(manifestContent, streamUrl);
    } catch (_) {}

    final year = (api['releaseDate'] as String?)?.split('-')[0] ?? '';
    final rawSubtitles = (redeemApi['subtitles'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    final subtitleTracks = _parseSubtitleTracks(rawSubtitles);
    final idSub = subtitleTracks.cast<FilmSubtitleTrack?>().firstWhere(
          (s) => s?.lang.toLowerCase() == 'id',
          orElse: () => subtitleTracks.isNotEmpty ? subtitleTracks.first : null,
        );

    final did = _didCookie ?? await FilmWebBridgeService.instance.refreshDidCookie();
    final authCookie = await _getAuthCookieHeader(did);

    return FilmDetailStream(
      title: '${api['title']}${year.isNotEmpty ? ' ($year)' : ''}',
      originalLanguage: (api['originalLanguage'] as String?) ?? '',
      quality: api['quality'] as String?,
      country: (api['country'] as String?) ?? '',
      director: api['director'] as String?,
      streamingLink: streamUrl,
      claim: claimApi['claim'] as String?,
      redeemUrl: claimApi['redeemUrl'] as String?,
      subtitleLink: idSub?.path,
      subtitleTracks: subtitleTracks,
      releaseDate: (api['releaseDate'] as String?) ?? '',
      rating: (api['voteAverage']?.toString()) ?? '0',
      genres: (api['genres'] as List<dynamic>? ?? const [])
          .map((g) => (g as Map<String, dynamic>)['name'].toString())
          .toList(),
      synopsis: (api['overview'] as String?) ?? 'Tidak ada sinopsis.',
      thumbnailUrl: 'https://image.tmdb.org/t/p/w500${api['posterPath'] ?? ''}',
      backgroundImage: 'https://image.tmdb.org/t/p/w780${api['backdropPath'] ?? ''}',
      variants: variants,
      renewalToken: (claimApi['renewalToken'] as String?) ?? '',
      progressToken: claimApi['progressToken'] as String?,
      claimExpiresAt: (claimApi['claimExpiresAt'] as num?)?.toInt() ?? 0,
      expiresTokenAt: (redeemApi['expiresAt'] as num?)?.toInt() ?? 0,
      didCookie: did,
      authCookie: authCookie,
    );
  }

  static Future<String?> _getAuthCookieHeader(String? fallbackDid) async {
    final cookies = await FilmWebBridgeService.instance
        .getCookies(url: filmBaseUrl)
        .catchError((_) => <String, String>{});
    const order = [
      'did',
      'access_token',
      'refresh_token',
      'refresh_recovery',
      'has_access',
      'has_session',
    ];
    final parts = <String>[];
    var hasDid = false;
    for (final name in order) {
      final val = cookies[name];
      if (val != null && val.isNotEmpty) {
        if (name == 'did') hasDid = true;
        parts.add('$name=$val');
      }
    }
    if (!hasDid && fallbackDid != null && fallbackDid.isNotEmpty) {
      parts.insert(0, 'did=$fallbackDid');
    }
    return parts.isEmpty ? null : parts.join('; ');
  }

  static Future<Map<String, dynamic>> _claimSession(
    Map<String, dynamic> playInfo, {
    String? presetToken,
    bool Function()? isCancelled,
  }) async {
    await ensureFilmAuthSession().catchError((_) => false);
    final verification = playInfo['verification'] as Map<String, dynamic>?;
    String? nextPreset = presetToken;
    int verificationSolves = 0;
    bool retriedAuth = false;

    for (int attempt = 0; attempt < 12; attempt++) {
      if (isCancelled?.call() == true) {
        throw Exception('Aborted');
      }

      String? token = nextPreset;
      if (token == null && verification != null) {
        if (verificationSolves >= 2) {
          throw Exception('Verifikasi pemutaran gagal, silakan coba lagi');
        }
        verificationSolves++;
        token = await TurnstileService.instance.solve(
          siteKey: verification['siteKey'] as String,
          action: (verification['action'] as String?) ?? 'play',
          pageUrl: '$filmBaseUrl/',
        );
      }
      nextPreset = null;

      final res = await FilmWebBridgeService.instance.fetch(
        '$filmBaseUrl/api/watch/session/claim',
        method: 'POST',
        headers: {
          'accept': 'application/json, text/plain, */*',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'gateToken': playInfo['gateToken'],
          if (token != null && token.isNotEmpty) 'verificationToken': token,
        }),
        timeout: const Duration(seconds: 30),
      );

      _syncServerTime(res.dateHeader);

      if (res.statusCode == 401 && !retriedAuth) {
        retriedAuth = true;
        if (token != null && token.isNotEmpty) {
          nextPreset = token;
        }
        await ensureFilmAuthSession(forceRefresh: true)
            .catchError((_) => false);
        continue;
      }

      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final kind = decoded['kind']?.toString();
        if (kind == 'pentos' || decoded['claim'] != null) {
          return decoded;
        }
        if (token != null && token.isNotEmpty) {
          nextPreset = token;
        }
        final remainingMs = (decoded['remainingMs'] as num?)?.toInt() ?? 1000;
        final waitMs = min(5000, max(250, remainingMs + 125));
        await Future<void>.delayed(Duration(milliseconds: waitMs));
        continue;
      }

      Map<String, dynamic>? err;
      try {
        err = jsonDecode(res.body) as Map<String, dynamic>;
      } catch (_) {}

      final errCode = err?['code']?.toString();

      if (res.statusCode == 403 && errCode == 'VERIFICATION_REQUIRED') {
        if (verification != null && verificationSolves < 2) {
          continue;
        }
        throw Exception('Verifikasi pemutaran gagal, silakan coba lagi');
      }

      if (errCode == 'PLAYBACK_TITLE_LIMIT') {
        throw Exception(
          (err?['error'] as String?) ??
              'Batas pemutaran judul tercapai, silakan coba lagi nanti',
        );
      }

      if (errCode == 'VERIFICATION_UNAVAILABLE') {
        throw Exception(
          (err?['error'] as String?) ??
              'Layanan verifikasi sementara tidak tersedia',
        );
      }

      if (res.statusCode == 403 || res.isChallenge) {
        CfBypassService.instance.openWebViewCF(true, '$filmBaseUrl/');
        throw Exception('Silahkan selesaikan captcha');
      }

      throw Exception((err?['error'] as String?) ?? 'Gagal memulai sesi pemutaran');
    }

    throw Exception('Verifikasi pemutaran gagal');
  }

  static Future<({int statusCode, Map<String, dynamic>? body})> refreshWatchClaim({
    required String renewalToken,
    String? progressToken,
    String baseOrigin = filmBaseUrl,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    await ensureFilmAuthSession().catchError((_) => false);
    final endpoint = '$baseOrigin/api/watch/session/refresh-claim';
    final payload = jsonEncode({
      'renewalToken': renewalToken,
      if (progressToken != null && progressToken.isNotEmpty)
        'progressToken': progressToken,
    });

    var res = await FilmWebBridgeService.instance.fetch(
      endpoint,
      method: 'POST',
      headers: {
        'accept': 'application/json, text/plain, */*',
        'content-type': 'application/json',
      },
      body: payload,
      timeout: timeout,
    );
    _syncServerTime(res.dateHeader);

    if (res.statusCode == 401) {
      final renewed = await ensureFilmAuthSession(forceRefresh: true)
          .catchError((_) => false);
      if (renewed) {
        res = await FilmWebBridgeService.instance.fetch(
          endpoint,
          method: 'POST',
          headers: {
            'accept': 'application/json, text/plain, */*',
            'content-type': 'application/json',
          },
          body: payload,
          timeout: timeout,
        );
        _syncServerTime(res.dateHeader);
      }
    }

    Map<String, dynamic>? body;
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map) {
        body = Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}

    return (statusCode: res.statusCode, body: body);
  }

  static Future<({int statusCode, bool isClaimExpired, Map<String, dynamic>? body})>
      redeemWatchClaim({
    required String claim,
    required String? redeemUrl,
    String baseOrigin = filmBaseUrl,
    Duration timeout = const Duration(seconds: 20),
    http.Client? externalClient,
  }) async {
    final targetRedeem = normalizeRedeemUrl(redeemUrl, baseOrigin: baseOrigin);
    final sameOrigin = isSameOriginRedeemUrl(targetRedeem, baseOrigin: baseOrigin);
    final payload = jsonEncode({
      'claim': claim,
      'mode': 'browser',
    });

    int statusCode;
    String rawBody;

    if (sameOrigin) {
      await ensureFilmAuthSession().catchError((_) => false);
      var res = await FilmWebBridgeService.instance.fetch(
        targetRedeem,
        method: 'POST',
        headers: {
          'accept': 'application/json, text/plain, */*',
          'content-type': 'application/json',
        },
        body: payload,
        timeout: timeout,
      );
      _syncServerTime(res.dateHeader);

      if (res.statusCode == 401) {
        final renewed = await ensureFilmAuthSession(forceRefresh: true)
            .catchError((_) => false);
        if (renewed) {
          res = await FilmWebBridgeService.instance.fetch(
            targetRedeem,
            method: 'POST',
            headers: {
              'accept': 'application/json, text/plain, */*',
              'content-type': 'application/json',
            },
            body: payload,
            timeout: timeout,
          );
          _syncServerTime(res.dateHeader);
        }
      }
      statusCode = res.statusCode;
      rawBody = res.body;
    } else {
      final ownClient = externalClient == null;
      final client = externalClient ?? http.Client();
      try {
        final res = await client
            .post(
              Uri.parse(targetRedeem),
              headers: {
                'Content-Type': 'application/json',
                'Cache-Control': 'no-store',
                'Origin': baseOrigin,
                'Referer': '$baseOrigin/',
                'User-Agent': FilmWebBridgeService.instance.browserUserAgent,
              },
              body: payload,
            )
            .timeout(timeout);
        statusCode = res.statusCode;
        rawBody = res.body;
      } finally {
        if (ownClient) client.close();
      }
    }

    Map<String, dynamic>? body;
    try {
      final decoded = jsonDecode(rawBody);
      if (decoded is Map) {
        body = Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}

    final isClaimExpired = sameOrigin
        ? statusCode == 410
        : (statusCode == 401 || statusCode == 410 || statusCode == 422);

    return (
      statusCode: statusCode,
      isClaimExpired: isClaimExpired,
      body: body,
    );
  }

  static Future<({Map<String, dynamic> claimApi, Map<String, dynamic> redeemApi})> _redeemVideo(
    Map<String, dynamic> playInfo, {
    void Function(int waitTime, int totalWaitTime)? onWaitTime,
    bool Function()? isCancelled,
  }) async {
    final playInfoCode = playInfo['code']?.toString();
    if (playInfoCode == 'PLAYBACK_TITLE_LIMIT') {
      throw Exception(
        (playInfo['error'] as String?) ??
            'Batas pemutaran judul tercapai, silakan coba lagi nanti',
      );
    }

    Map<String, dynamic> claimApi;

    if (playInfo['kind'] == 'pentos' && playInfo['claim'] != null) {
      claimApi = Map<String, dynamic>.from(playInfo);
    } else {
      final unlockAt = (playInfo['unlockAt'] as num?)?.toInt() ?? 0;
      final serverNow = (playInfo['serverNow'] as num?)?.toInt() ?? 0;
      final unlockDelayMs = max(0, unlockAt - serverNow);
      final totalWaitTime = unlockDelayMs ~/ 1000;
      final startMs = DateTime.now().millisecondsSinceEpoch;

      final verification = playInfo['verification'] as Map<String, dynamic>?;
      Future<String>? prefetchedToken;
      if (verification != null && unlockDelayMs <= 240000) {
        prefetchedToken = TurnstileService.instance.solve(
          siteKey: verification['siteKey'] as String,
          action: (verification['action'] as String?) ?? 'play',
          pageUrl: '$filmBaseUrl/',
        );
        prefetchedToken.catchError((_) => '');
      }

      final targetWaitMs = unlockDelayMs > 0 ? unlockDelayMs + 125 : 0;
      final completer = Completer<void>();
      Timer? timer;
      void emitProgress() {
        final elapsed = (DateTime.now().millisecondsSinceEpoch - startMs) ~/ 1000;
        onWaitTime?.call(min(elapsed, totalWaitTime), totalWaitTime);
      }

      emitProgress();
      timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (isCancelled?.call() == true) {
          timer?.cancel();
          if (!completer.isCompleted) completer.completeError(Exception('Aborted'));
          return;
        }
        emitProgress();
        final elapsedMs = DateTime.now().millisecondsSinceEpoch - startMs;
        if (elapsedMs >= targetWaitMs) {
          timer?.cancel();
          if (!completer.isCompleted) completer.complete();
        }
      });

      if (targetWaitMs <= 0) {
        timer.cancel();
        completer.complete();
      } else {
        Future.delayed(Duration(milliseconds: targetWaitMs), () {
          timer?.cancel();
          if (!completer.isCompleted) completer.complete();
        });
      }

      await completer.future;

      String? verificationToken;
      if (prefetchedToken != null) {
        try {
          final t = await prefetchedToken;
          if (t.isNotEmpty) verificationToken = t;
        } catch (e) {
          final msg = e.toString();
          if (msg.contains('Aborted') ||
              msg.contains('Verifikasi dibatalkan') ||
              msg.contains('timeout')) {
            rethrow;
          }
          verificationToken = null;
        }
      }

      claimApi = await _claimSession(
        playInfo,
        presetToken: verificationToken,
        isCancelled: isCancelled,
      );
    }

    final normalizedRedeemUrl = normalizeRedeemUrl(
      claimApi['redeemUrl'] as String?,
      baseOrigin: filmBaseUrl,
    );
    claimApi['redeemUrl'] = normalizedRedeemUrl;

    var redeemResult = await redeemWatchClaim(
      claim: claimApi['claim'] as String,
      redeemUrl: normalizedRedeemUrl,
      baseOrigin: filmBaseUrl,
    );

    if (redeemResult.isClaimExpired &&
        (claimApi['renewalToken'] as String?)?.isNotEmpty == true) {
      final refreshed = await refreshWatchClaim(
        renewalToken: claimApi['renewalToken'] as String,
        progressToken: claimApi['progressToken'] as String?,
        baseOrigin: filmBaseUrl,
      );
      if (refreshed.statusCode >= 200 &&
          refreshed.statusCode < 300 &&
          refreshed.body?['claim'] != null) {
        final next = refreshed.body!;
        claimApi['claim'] = next['claim'];
        if (next['claimExpiresAt'] != null) {
          claimApi['claimExpiresAt'] = next['claimExpiresAt'];
        }
        if (next['renewalToken'] != null) {
          claimApi['renewalToken'] = next['renewalToken'];
        }
        if (next['progressToken'] != null) {
          claimApi['progressToken'] = next['progressToken'];
        }
        if (next['redeemUrl'] != null) {
          claimApi['redeemUrl'] = normalizeRedeemUrl(
            next['redeemUrl'] as String?,
            baseOrigin: filmBaseUrl,
          );
        }
        redeemResult = await redeemWatchClaim(
          claim: claimApi['claim'] as String,
          redeemUrl: claimApi['redeemUrl'] as String?,
          baseOrigin: filmBaseUrl,
        );
      }
    }

    if (redeemResult.statusCode < 200 ||
        redeemResult.statusCode >= 300 ||
        redeemResult.body?['url'] == null) {
      throw Exception(
        (redeemResult.body?['error'] as String?) ??
            'Gagal menukar sesi pemutaran (${redeemResult.statusCode})',
      );
    }

    return (claimApi: claimApi, redeemApi: redeemResult.body!);
  }

  static Future<FilmSeason> getFilmSeasonDetails(String seasonUrl) async {
    final api = await _fetchJson(seasonUrl);
    final season = api['season'] as Map<String, dynamic>;
    final series = api['series'] as Map<String, dynamic>;
    final seasonNum = (season['seasonNumber'] as num).toInt();

    final episodes = (season['episodes'] as List<dynamic>? ?? const []).map((e) {
      final ep = e as Map<String, dynamic>;
      return FilmEpisode(
        episodeImage: 'https://image.tmdb.org/t/p/w500${ep['stillPath'] ?? ''}',
        episodeNumber: '$seasonNum - ${ep['episodeNumber']}',
        episodeId: ep['id'].toString(),
        episodeTitle: (ep['name'] as String?) ?? '',
        episodeUrl:
            '$filmBaseUrl/api/series/${series['slug']}/season/$seasonNum/episode/${ep['episodeNumber']}',
        releaseDate: (ep['airDate'] as String?) ?? '',
      );
    }).toList();

    return FilmSeason(
      season: 'Season $seasonNum',
      seasonNumber: seasonNum,
      episodes: episodes,
    );
  }

  static String _formatBandwidthLabel(int bw) {
    if (bw <= 0) return 'Auto';
    if (bw >= 1000000) {
      final mbps = (bw / 1000000).toStringAsFixed(1);
      final cleaned = mbps.endsWith('.0') ? mbps.substring(0, mbps.length - 2) : mbps;
      return '$cleaned Mbps';
    }
    final kbps = (bw / 1000).round();
    if (kbps < 1) return '$bw bps';
    return '$kbps kbps';
  }

  static String _estimateResolutionFromBandwidth(int bw) {
    if (bw <= 0) return 'Auto';
    if (bw < 80000) return _formatBandwidthLabel(bw);
    if (bw <= 400000) return '360p';
    if (bw <= 1050000) return '720p';
    if (bw <= 6000000) return '1080p';
    return _formatBandwidthLabel(bw);
  }

  static Map<int, String> _computeStreamInfLabels(List<String> lines) {
    final entries = <({int index, int bw, String baseName})>[];
    final counts = <String, int>{};

    for (int i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (!line.contains('#EXT-X-STREAM-INF')) continue;
      final bwStr = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line)?.group(1) ?? '0';
      final bw = int.tryParse(bwStr) ?? 0;
      final resStr = RegExp(r'RESOLUTION=(\d+x\d+)').firstMatch(line)?.group(1) ?? 'Unknown';
      final explicitName = RegExp(r'NAME="([^"]+)"').firstMatch(line)?.group(1);
      final baseName = explicitName ??
          (resStr != 'Unknown' ? resStr : _estimateResolutionFromBandwidth(bw));
      entries.add((index: i, bw: bw, baseName: baseName));
      counts[baseName] = (counts[baseName] ?? 0) + 1;
    }

    final labels = <int, String>{};
    for (final entry in entries) {
      final isDuplicate = (counts[entry.baseName] ?? 0) > 1;
      if (isDuplicate && entry.bw > 0) {
        final bwLabel = _formatBandwidthLabel(entry.bw);
        labels[entry.index] =
            entry.baseName == bwLabel ? entry.baseName : '${entry.baseName} ($bwLabel)';
      } else {
        labels[entry.index] = entry.baseName;
      }
    }
    return labels;
  }

  static List<HlsVariant> resolveMasterPlaylist(String content, String masterUrl) {
    if (!content.contains('#EXT-X-STREAM-INF')) return [];
    final lines = content.split('\n');
    final labels = _computeStreamInfLabels(lines);
    final variants = <HlsVariant>[];
    final masterUri = Uri.parse(masterUrl);

    for (int i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.contains('#EXT-X-STREAM-INF')) {
        final bwStr = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line)?.group(1) ?? '0';
        final resStr = RegExp(r'RESOLUTION=(\d+x\d+)').firstMatch(line)?.group(1) ?? 'Unknown';
        final nameStr = labels[i] ?? 'Auto';
        int j = i + 1;
        while (j < lines.length &&
            (lines[j].trim().isEmpty || lines[j].trim().startsWith('#'))) {
          j++;
        }
        if (j < lines.length) {
          final u = lines[j].trim();
          final fullUrl = u.startsWith('http') ? u : masterUri.resolve(u).toString();
          variants.add(HlsVariant(
            bw: int.tryParse(bwStr) ?? 0,
            resolution: resStr,
            name: nameStr,
            url: fullUrl,
          ));
        }
      }
    }
    variants.sort((a, b) => b.bw.compareTo(a.bw));
    return variants;
  }

  static String filterManifestByResolution(String manifest, String targetRes) {
    if (targetRes.isEmpty || targetRes == 'Auto') return manifest;
    final lines = manifest.split('\n');
    final labels = _computeStreamInfLabels(lines);
    final result = <String>[];
    bool skipNextLine = false;
    int matchedCount = 0;

    for (int i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      if (skipNextLine) {
        if (!line.startsWith('#')) {
          skipNextLine = false;
          continue;
        }
        if (line.startsWith('#EXT-X-STREAM-INF')) {
          skipNextLine = false;
        } else {
          continue;
        }
      }
      if (line.startsWith('#EXT-X-STREAM-INF')) {
        if (line.contains('NAME="$targetRes"') ||
            line.contains('RESOLUTION=$targetRes') ||
            labels[i] == targetRes) {
          matchedCount++;
          result.add(line);
        } else {
          skipNextLine = true;
        }
      } else {
        result.add(line);
      }
    }
    if (matchedCount == 0) return manifest;
    return result.join('\n');
  }

  static String rewriteManifestToLocalProxy({
    required int port,
    required String data,
    required String baseUrl,
    required String masterResolution,
  }) {
    final lines = data.split('\n');
    final out = StringBuffer();
    final isMaster = data.contains('#EXT-X-STREAM-INF');

    String resolveLineUrl(String raw) {
      final split = raw.split('/');
      if (raw.startsWith('http')) return raw;
      if (split.length - 1 > 3) {
        return '$baseUrl/${split.sublist(split.length - 3).join('/')}';
      }
      return '$baseUrl/$raw';
    }

    final route = isMaster
        ? '/manifest?res=${Uri.encodeQueryComponent(masterResolution)}&'
        : '/segment?';

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        out.writeln();
        continue;
      }

      if (line.startsWith('#')) {
        if (line.contains('URI="')) {
          final replaced = line.replaceAllMapped(RegExp(r'URI="([^"]+)"'), (m) {
            final fullUrl = resolveLineUrl(m.group(1)!);
            return 'URI="http://localhost:$port${route}url=${Uri.encodeQueryComponent(fullUrl)}"';
          });
          out.writeln(replaced);
        } else {
          out.writeln(line);
        }
      } else {
        final fullUrl = resolveLineUrl(line);
        out.writeln('http://localhost:$port${route}url=${Uri.encodeQueryComponent(fullUrl)}');
      }
    }
    return out.toString();
  }
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

class FilmBridgeResponse {
  final int statusCode;
  final String body;
  final bool isChallenge;
  final String? error;
  final String? dateHeader;

  const FilmBridgeResponse({
    required this.statusCode,
    required this.body,
    this.isChallenge = false,
    this.error,
    this.dateHeader,
  });
}

/// Executes same-origin HTTP requests for IDLIX (`z4.idlixku.com`) through the
/// app's native Edge WebView2 instance so requests share the real browser
/// networking stack and cookie jar (just like React Native Android WebView/OkHttp).
///
/// Never auto-solves or bypasses challenges: if a challenge or HTTP 403 occurs,
/// callers surface the visible WebView modal so the user can interact directly.
class FilmWebBridgeService extends ChangeNotifier {
  static final FilmWebBridgeService instance = FilmWebBridgeService._();
  FilmWebBridgeService._();

  static const String originUrl = 'https://z4.idlixku.com/';
  static const Duration _idleShutdownDelay = Duration(minutes: 2);

  bool _shouldBoot = false;
  bool _isReady = false;
  bool _hasChallengeOnOrigin = false;
  int _nextReqId = 1;
  int _reloadVersion = 0;
  Timer? _idleTimer;

  String browserUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36 Edg/134.0.0.0';
  String? didCookie;

  Completer<void>? _readyCompleter;
  final Map<int, Completer<FilmBridgeResponse>> _pending = {};
  Future<void> Function(String script)? _scriptExecutor;
  Future<String?> Function(String url)? _cookieReader;
  Future<String?> Function(Map<String, dynamic> params)? _cookieSetter;
  Future<String?> Function(Map<String, dynamic> params)? _cookieDeleter;

  bool get shouldBoot => _shouldBoot;
  int get reloadVersion => _reloadVersion;

  void registerExecutor(Future<void> Function(String script)? executor) {
    _scriptExecutor = executor;
    if (executor == null) {
      _idleTimer?.cancel();
      _idleTimer = null;
    }
  }

  void _touchActivity() {
    _idleTimer?.cancel();
    _idleTimer = null;
  }

  void _scheduleIdleShutdown() {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (!_shouldBoot || _pending.isNotEmpty) return;
    _idleTimer = Timer(_idleShutdownDelay, () {
      if (_pending.isNotEmpty || !_shouldBoot) return;
      _shouldBoot = false;
      _isReady = false;
      _readyCompleter = null;
      notifyListeners();
    });
  }

  void registerCookieReader(Future<String?> Function(String url)? reader) {
    _cookieReader = reader;
  }

  void registerCookieSetter(
    Future<String?> Function(Map<String, dynamic> params)? setter,
  ) {
    _cookieSetter = setter;
  }

  void registerCookieDeleter(
    Future<String?> Function(Map<String, dynamic> params)? deleter,
  ) {
    _cookieDeleter = deleter;
  }

  Future<Map<String, String>> getCookies({String url = originUrl}) async {
    await ensureReady();
    final reader = _cookieReader;
    if (reader == null) return const {};
    try {
      final raw = await reader(url);
      if (raw == null || raw.isEmpty) return const {};
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['cookies'] is List) {
        final out = <String, String>{};
        for (final item in decoded['cookies'] as List<dynamic>) {
          if (item is Map) {
            final name = item['name']?.toString();
            final val = item['value']?.toString();
            if (name != null && name.isNotEmpty && val != null) {
              out[name] = val;
            }
          }
        }
        return out;
      }
    } catch (_) {}
    _scheduleIdleShutdown();
    return const {};
  }

  Future<void> setCookie(Map<String, dynamic> params) async {
    await ensureReady();
    try {
      await _cookieSetter?.call(params);
    } finally {
      _scheduleIdleShutdown();
    }
  }

  Future<void> deleteCookie({
    required String name,
    String url = originUrl,
  }) async {
    await ensureReady();
    try {
      await _cookieDeleter?.call({'name': name, 'url': url});
    } finally {
      _scheduleIdleShutdown();
    }
  }

  Future<String?> refreshDidCookie({String url = originUrl}) async {
    final reader = _cookieReader;
    if (reader == null) return didCookie;
    try {
      final raw = await reader(url);
      if (raw == null || raw.isEmpty) return didCookie;
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['cookies'] is List) {
        for (final item in decoded['cookies'] as List<dynamic>) {
          if (item is Map && item['name'] == 'did') {
            final val = item['value']?.toString();
            if (val != null && val.isNotEmpty) {
              didCookie = val;
              return val;
            }
          }
        }
      }
    } catch (_) {}
    return didCookie;
  }

  void markOriginReady({required bool hasChallenge, String? userAgent}) {
    if (userAgent != null && userAgent.trim().isNotEmpty) {
      browserUserAgent = userAgent.trim();
    }
    _hasChallengeOnOrigin = hasChallenge;
    _isReady = true;
    if (_readyCompleter != null && !_readyCompleter!.isCompleted) {
      _readyCompleter!.complete();
    }
  }

  void markOriginError(Object error) {
    _isReady = false;
    if (_readyCompleter != null && !_readyCompleter!.isCompleted) {
      _readyCompleter!.completeError(error);
    }
    for (final c in _pending.values) {
      if (!c.isCompleted) {
        c.completeError(error);
      }
    }
    _pending.clear();
  }

  void _captureCookie(dynamic rawCookie) {
    final cookie = rawCookie?.toString() ?? '';
    if (cookie.isEmpty) return;
    final m = RegExp(r'(?:^|;\s*)did=([^;]+)').firstMatch(cookie);
    if (m != null && (m.group(1)?.isNotEmpty ?? false)) {
      didCookie = m.group(1);
    }
  }

  void handleWebMessage(Map<dynamic, dynamic> msg) {
    if (msg['source'] != 'ani-film-fetch') return;
    _captureCookie(msg['cookie']);
    final type = msg['type']?.toString();
    if (type == 'boot') {
      final ua = msg['ua']?.toString();
      final challenge = msg['challenge'] == true;
      markOriginReady(hasChallenge: challenge, userAgent: ua);
      return;
    }

    final reqId = msg['reqId'];
    if (reqId is! int) return;
    final completer = _pending.remove(reqId);
    if (completer == null || completer.isCompleted) return;

    final ua = msg['ua']?.toString();
    if (ua != null && ua.isNotEmpty) {
      browserUserAgent = ua;
    }

    completer.complete(
      FilmBridgeResponse(
        statusCode: (msg['status'] as num?)?.toInt() ?? 0,
        body: msg['body']?.toString() ?? '',
        isChallenge: msg['challenge'] == true,
        error: msg['error']?.toString(),
        dateHeader: msg['date']?.toString(),
      ),
    );
  }

  Future<void> ensureReady() async {
    _touchActivity();
    if (_isReady && _scriptExecutor != null) return;
    _readyCompleter ??= Completer<void>();
    if (!_shouldBoot) {
      _shouldBoot = true;
      notifyListeners();
    }
    await _readyCompleter!.future.timeout(
      const Duration(seconds: 25),
      onTimeout: () => throw TimeoutException('Koneksi WebView Film timeout'),
    );
  }

  Future<void> reloadOrigin() async {
    _touchActivity();
    _isReady = false;
    _hasChallengeOnOrigin = false;
    _readyCompleter = Completer<void>();
    _shouldBoot = true;
    _reloadVersion++;
    notifyListeners();
    try {
      await _readyCompleter!.future.timeout(const Duration(seconds: 15));
    } catch (_) {}
    _scheduleIdleShutdown();
  }

  Future<FilmBridgeResponse> fetch(
    String url, {
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
    String? cache,
    Duration timeout = const Duration(seconds: 35),
  }) async {
    await ensureReady();

    if (_hasChallengeOnOrigin) {
      return const FilmBridgeResponse(
        statusCode: 403,
        body: '',
        isChallenge: true,
      );
    }

    final exec = _scriptExecutor;
    if (exec == null) {
      throw StateError('WebView executor belum siap');
    }

    final reqId = _nextReqId++;
    final completer = Completer<FilmBridgeResponse>();
    _pending[reqId] = completer;

    final cleanHeaders = <String, String>{};
    if (headers != null) {
      const forbidden = {
        'user-agent',
        'origin',
        'referer',
        'cookie',
        'upgrade-insecure-requests',
        'priority',
      };
      for (final e in headers.entries) {
        final lower = e.key.toLowerCase();
        if (forbidden.contains(lower) || lower.startsWith('sec-')) continue;
        cleanHeaders[e.key] = e.value;
      }
    }

    final jsCall =
        'window.__aniFilmFetch && window.__aniFilmFetch($reqId, ${jsonEncode(url)}, ${jsonEncode(method)}, ${jsonEncode(cleanHeaders)}, ${body != null ? jsonEncode(body) : 'null'}, ${cache != null ? jsonEncode(cache) : 'null'}); true;';

    try {
      await exec(jsCall);
      return await completer.future.timeout(timeout);
    } finally {
      _pending.remove(reqId);
      _scheduleIdleShutdown();
    }
  }
}

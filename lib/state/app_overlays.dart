import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_windows/webview_windows.dart';

import '../constants/app_config.dart';
import '../scrapers/anime_movie_scraper.dart';
import '../scrapers/comics1_scraper.dart';
import '../scrapers/film_scraper.dart';
import '../scrapers/novel_scraper.dart';
import '../services/cf_bypass_service.dart';
import '../services/comics1_session_service.dart';
import '../services/film_web_bridge_service.dart';
import '../services/turnstile_service.dart';

class AppDialogButton {
  final String text;
  final VoidCallback? onPress;

  const AppDialogButton({required this.text, this.onPress});
}

class DialogManager {
  static final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  static final GlobalKey<ScaffoldMessengerState> messengerKey =
      GlobalKey<ScaffoldMessengerState>();

  static void showToast(String message) {
    try {
      final messenger = messengerKey.currentState;
      if (messenger == null) return;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
          width: 440,
        ),
      );
    } catch (_) {}
  }

  static Future<void> alert(
    String title,
    String message, [
    List<AppDialogButton>? buttons,
  ]) async {
    final ctx = navigatorKey.currentContext;
    if (ctx == null) return;
    final btns = (buttons == null || buttons.isEmpty)
        ? [const AppDialogButton(text: 'OK')]
        : buttons;

    await showDialog<void>(
      context: ctx,
      barrierDismissible: false,
      builder: (dialogCtx) => AlertDialog(
        title: Text(title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SelectableText(message),
        ),
        actions: btns
            .map(
              (b) => TextButton(
                onPressed: () {
                  Navigator.of(dialogCtx).pop();
                  b.onPress?.call();
                },
                child: Text(b.text),
              ),
            )
            .toList(),
      ),
    );
  }
}

class AppOverlaysHost extends StatelessWidget {
  final Widget child;

  const AppOverlaysHost({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        const _FilmWebBridgeOverlay(),
        const _Comics1SessionFetcherOverlay(),
        const _CfBypassOverlay(),
        const _TurnstileOverlay(),
      ],
    );
  }
}

class _FilmWebBridgeOverlay extends StatefulWidget {
  const _FilmWebBridgeOverlay();

  @override
  State<_FilmWebBridgeOverlay> createState() => _FilmWebBridgeOverlayState();
}

class _FilmWebBridgeOverlayState extends State<_FilmWebBridgeOverlay> {
  final _service = FilmWebBridgeService.instance;
  WebviewController? _controller;
  StreamSubscription<dynamic>? _msgSub;
  StreamSubscription<LoadingState>? _loadSub;
  StreamSubscription<WebErrorStatus>? _errSub;
  bool _initializing = false;
  bool _initialized = false;
  int _lastReloadVersion = 0;

  static const String _bridgeScript = r'''
    (function() {
      if (window.__aniFilmBridgeInstalled) return;
      window.__aniFilmBridgeInstalled = true;

      function isChallengePage() {
        var title = (document.title || '').toLowerCase();
        if (title.indexOf('just a moment') !== -1 ||
            title.indexOf('tunggu sebentar') !== -1 ||
            title.indexOf('attention required') !== -1) {
          return true;
        }
        return Boolean(
          document.querySelector('#challenge-running, #cf-challenge-running, iframe[src*="challenges.cloudflare.com"]')
        );
      }

      function reportBoot() {
        try {
          window.chrome.webview.postMessage({
            source: 'ani-film-fetch',
            type: 'boot',
            challenge: isChallengePage(),
            ua: navigator.userAgent || '',
            cookie: document.cookie || ''
          });
        } catch (e) {}
      }

      window.__aniFilmReportBoot = reportBoot;

      window.__aniFilmFetch = function(reqId, url, method, headersObj, bodyStr, cacheMode) {
        if (isChallengePage()) {
          window.chrome.webview.postMessage({
            source: 'ani-film-fetch',
            reqId: reqId,
            status: 403,
            challenge: true,
            body: '',
            ua: navigator.userAgent || '',
            cookie: document.cookie || ''
          });
          return;
        }

        var opts = {
          method: method || 'GET',
          headers: headersObj || {},
          credentials: 'include'
        };
        if (cacheMode) {
          opts.cache = cacheMode;
        }
        if (bodyStr !== null && bodyStr !== undefined && opts.method !== 'GET' && opts.method !== 'HEAD') {
          opts.body = bodyStr;
        }

        window.fetch(url, opts)
          .then(function(res) {
            var dateHeader = null;
            try {
              dateHeader = res.headers.get('date');
            } catch (e) {}
            return res.text().then(function(txt) {
              var looksLikeCfHtml = res.status === 403 && (
                txt.indexOf('Just a moment...') !== -1 ||
                txt.indexOf('cf-browser-verification') !== -1 ||
                txt.indexOf('challenges.cloudflare.com') !== -1
              );
              window.chrome.webview.postMessage({
                source: 'ani-film-fetch',
                reqId: reqId,
                status: res.status,
                challenge: looksLikeCfHtml,
                body: txt,
                date: dateHeader,
                ua: navigator.userAgent || '',
                cookie: document.cookie || ''
              });
            });
          })
          .catch(function(err) {
            window.chrome.webview.postMessage({
              source: 'ani-film-fetch',
              reqId: reqId,
              status: 0,
              challenge: false,
              body: '',
              error: String(err),
              ua: navigator.userAgent || '',
              cookie: document.cookie || ''
            });
          });
      };

      if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', reportBoot);
      } else {
        reportBoot();
      }
    })();
  ''';

  @override
  void initState() {
    super.initState();
    _service.addListener(_onServiceChanged);
    if (_service.shouldBoot) {
      _bootWebView();
    }
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChanged);
    _service.registerExecutor(null);
    _service.registerCookieReader(null);
    _service.registerCookieSetter(null);
    _service.registerCookieDeleter(null);
    _disposeWebView();
    super.dispose();
  }

  void _onServiceChanged() {
    if (!_service.shouldBoot) {
      if (_controller != null && !_initializing) {
        _service.registerExecutor(null);
        _service.registerCookieReader(null);
        _service.registerCookieSetter(null);
        _service.registerCookieDeleter(null);
        _disposeWebView();
      }
      if (mounted) setState(() {});
      return;
    }
    if (_controller == null && !_initializing) {
      _bootWebView();
    } else if (_initialized && _lastReloadVersion != _service.reloadVersion) {
      _lastReloadVersion = _service.reloadVersion;
      _controller?.loadUrl(FilmWebBridgeService.originUrl);
    }
    if (mounted) setState(() {});
  }

  Future<void> _bootWebView() async {
    if (_initializing) return;
    _initializing = true;
    _lastReloadVersion = _service.reloadVersion;
    final ctrl = WebviewController();
    _controller = ctrl;

    try {
      await ctrl.initialize();
      if (mounted) {
        setState(() => _initialized = true);
      }
      await ctrl.setCacheDisabled(true);
      await ctrl.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
      await ctrl.addScriptToExecuteOnDocumentCreated(_bridgeScript);

      _service.registerExecutor((script) => ctrl.executeScript(script));
      _service.registerCookieReader((url) => ctrl.getCookies(url));
      _service.registerCookieSetter((params) => ctrl.setCookie(params));
      _service.registerCookieDeleter((params) => ctrl.deleteCookies(params));

      _msgSub = ctrl.webMessage.listen((raw) {
        try {
          final dynamic decoded = raw is String ? jsonDecode(raw) : raw;
          if (decoded is Map) {
            _service.handleWebMessage(decoded);
          }
        } catch (_) {}
      });

      _loadSub = ctrl.loadingState.listen((state) {
        if (state == LoadingState.navigationCompleted) {
          ctrl.executeScript(
            'window.__aniFilmReportBoot && window.__aniFilmReportBoot(); true;',
          );
        }
      });

      _errSub = ctrl.onLoadError.listen((status) {
        _service.markOriginError(
          Exception('Gagal menghubungkan ke server Film ($status)'),
        );
      });

      await ctrl.loadUrl(FilmWebBridgeService.originUrl);
      if (mounted) {
        setState(() => _initialized = true);
      }
    } catch (e) {
      _service.markOriginError(e);
    } finally {
      _initializing = false;
    }
  }

  Future<void> _disposeWebView() async {
    _initialized = false;
    await _msgSub?.cancel();
    await _loadSub?.cancel();
    await _errSub?.cancel();
    _msgSub = null;
    _loadSub = null;
    _errSub = null;
    final c = _controller;
    _controller = null;
    if (c != null) {
      await c.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_service.shouldBoot || !_initialized || _controller == null) {
      return const SizedBox.shrink();
    }
    // Keep a tiny 2x2 non-offscreen surface so Chromium does not throttle fetch promises.
    return Positioned(
      left: 0,
      top: 0,
      width: 2,
      height: 2,
      child: IgnorePointer(
        child: Opacity(
          opacity: 0.0,
          child: Webview(_controller!),
        ),
      ),
    );
  }
}

class _CfBypassOverlay extends StatefulWidget {
  const _CfBypassOverlay();

  @override
  State<_CfBypassOverlay> createState() => _CfBypassOverlayState();
}

class _CfBypassOverlayState extends State<_CfBypassOverlay> {
  final _service = CfBypassService.instance;
  WebviewController? _controller;
  StreamSubscription<String>? _titleSub;
  StreamSubscription<LoadingState>? _loadingSub;
  StreamSubscription<WebErrorStatus>? _errSub;
  Timer? _autoCheckTimer;
  Timer? _silentTimeoutTimer;
  String _webTitle = 'Verifikasi Keamanan';
  String _lastChallengeTitle = '';
  bool _isLoading = true;
  bool _initialized = false;
  bool _pageLoadedWithoutChallenge = false;
  bool _finishing = false;
  bool _wasSilent = false;
  String? _initError;
  String _loadedUrl = '';

  static const _challengeTitles = [
    'Just a moment...',
    'Tunggu sebentar...',
    'Attention Required',
    'Loading..',
    'Loading...',
    'Loading',
  ];

  @override
  void initState() {
    super.initState();
    _service.addListener(_onServiceChange);
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChange);
    _disposeWebView();
    super.dispose();
  }

  void _onServiceChange() {
    if (_service.isOpen) {
      if (_controller == null) {
        _initWebView(_service.url);
      } else if (_loadedUrl != _service.url) {
        _autoCheckTimer?.cancel();
        _silentTimeoutTimer?.cancel();
        _finishing = false;
        _lastChallengeTitle = '';
        _pageLoadedWithoutChallenge = false;
        _loadedUrl = _service.url;
        _wasSilent = _service.isSilent;
        _isLoading = true;
        if (_service.isSilent) {
          _startSilentTimeout();
        }
        _controller!.loadUrl(_service.url);
      } else if (_wasSilent != _service.isSilent) {
        _wasSilent = _service.isSilent;
        _silentTimeoutTimer?.cancel();
        if (_service.isSilent) {
          _startSilentTimeout();
        } else if (!_isLoading) {
          _scheduleAutoCheck();
        }
      }
    } else {
      _disposeWebView();
    }
    if (mounted) setState(() {});
  }

  Future<void> _initWebView(String url) async {
    _autoCheckTimer?.cancel();
    _silentTimeoutTimer?.cancel();
    _lastChallengeTitle = '';
    _loadedUrl = url;
    _isLoading = true;
    _pageLoadedWithoutChallenge = false;
    _finishing = false;
    _wasSilent = _service.isSilent;
    _initError = null;
    if (_service.isSilent) {
      _startSilentTimeout();
    }
    final ctrl = WebviewController();
    _controller = ctrl;

    try {
      await ctrl.initialize();
      if (mounted) setState(() => _initialized = true);
      await ctrl.setCacheDisabled(true);
      await ctrl.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);

      _errSub = ctrl.onLoadError.listen((_) {
        if (!mounted) return;
        if (_service.isSilent) {
          _service.failSilent();
        }
      });

      _loadingSub = ctrl.loadingState.listen((state) {
        if (!mounted) return;
        final loading = state == LoadingState.loading;
        if (loading) {
          _autoCheckTimer?.cancel();
        }
        setState(() {
          _isLoading = loading;
        });
        if (!loading) {
          _scheduleAutoCheck();
        }
      });

      _titleSub = ctrl.title.listen((title) {
        if (!mounted) return;
        setState(() => _webTitle = title.isEmpty ? 'Verifikasi Keamanan' : title);
        if (_isChallengeTitle(title)) {
          _lastChallengeTitle = title;
          _pageLoadedWithoutChallenge = false;
        } else if (!_isLoading || _isChallengeTitle(_lastChallengeTitle)) {
          _scheduleAutoCheck();
        }
      });

      await ctrl.loadUrl(url);
      if (mounted) setState(() => _initialized = true);
    } catch (e) {
      if (_service.isSilent) {
        _service.failSilent();
        return;
      }
      if (mounted) {
        setState(() {
          _initError = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  void _startSilentTimeout() {
    _silentTimeoutTimer?.cancel();
    _silentTimeoutTimer = Timer(_service.silentTimeout, () {
      if (mounted && _service.isOpen && _service.isSilent && !_finishing) {
        _service.failSilent();
      }
    });
  }

  void _scheduleAutoCheck({
    Duration delay = const Duration(milliseconds: 500),
  }) {
    _autoCheckTimer?.cancel();
    _autoCheckTimer = Timer(delay, _evaluatePageForAutoFinish);
  }

  Future<void> _evaluatePageForAutoFinish() async {
    if (!mounted ||
        !_service.isOpen ||
        _finishing ||
        _controller == null ||
        _isLoading) {
      return;
    }

    try {
      final raw = await _controller!.executeScript(r'''
        (function() {
          try {
            var href = String(window.location.href || '');
            var title = String(document.title || '');
            var lowerTitle = title.toLowerCase();
            var isError = !href || href === 'about:blank' || href.indexOf('chrome-error://') === 0;
            var isChallengeTitle =
              lowerTitle.indexOf('just a moment') !== -1 ||
              lowerTitle.indexOf('tunggu sebentar') !== -1 ||
              lowerTitle.indexOf('attention required') !== -1 ||
              lowerTitle.indexOf('checking your browser') !== -1 ||
              lowerTitle.indexOf('loading..') !== -1 ||
              lowerTitle.trim() === 'loading';
            var hasChallengeDom = Boolean(
              document.querySelector(
                '#challenge-running, #cf-challenge-running, #challenge-form, #cf-please-wait, ' +
                'iframe[src*="challenges.cloudflare.com"], input[name="cf-turnstile-response"], ' +
                '.cf-turnstile, .g-recaptcha, .h-captcha'
              )
            );
            var textLen = (document.body && document.body.innerText)
              ? document.body.innerText.trim().length
              : 0;
            return JSON.stringify({
              href: href,
              title: title,
              readyState: String(document.readyState || ''),
              isError: isError,
              isChallenge: isChallengeTitle || hasChallengeDom,
              hasContent: textLen > 20
            });
          } catch (e) {
            return JSON.stringify({ isError: true });
          }
        })();
      ''');

      Map<String, dynamic>? info;
      if (raw is Map) {
        info = Map<String, dynamic>.from(raw);
      } else if (raw is String && raw.isNotEmpty) {
        dynamic decoded = jsonDecode(raw);
        if (decoded is String) {
          decoded = jsonDecode(decoded);
        }
        if (decoded is Map) {
          info = Map<String, dynamic>.from(decoded);
        }
      }
      if (info == null || !mounted || !_service.isOpen || _finishing) return;

      if (info['isError'] == true) {
        if (_service.isSilent) {
          _service.failSilent();
        }
        return;
      }

      final title = info['title']?.toString() ?? '';
      if (info['isChallenge'] == true) {
        _lastChallengeTitle = title.isNotEmpty ? title : 'Just a moment...';
        if (mounted) {
          setState(() => _pageLoadedWithoutChallenge = false);
        }
        return;
      }

      final readyState = info['readyState']?.toString() ?? '';
      final hasContent = info['hasContent'] == true;
      if (hasContent && readyState != 'loading') {
        if (mounted) {
          setState(() => _pageLoadedWithoutChallenge = true);
        }
        await _finishSuccess(
          autoTriggered: true,
          currentHref: info['href']?.toString(),
        );
      }
    } catch (_) {}
  }

  bool _isChallengeTitle(String t) {
    if (t.isEmpty) return false;
    final lower = t.toLowerCase();
    return _challengeTitles.any((ct) => lower.contains(ct.toLowerCase()));
  }

  Future<String> _readCookiesForUrl(String targetUrl) async {
    try {
      final cdpRaw = await _controller?.getCookies(targetUrl);
      if (cdpRaw != null && cdpRaw.isNotEmpty) {
        final decoded = jsonDecode(cdpRaw);
        if (decoded is Map && decoded['cookies'] is List) {
          return (decoded['cookies'] as List<dynamic>)
              .whereType<Map<dynamic, dynamic>>()
              .map((c) => '${c['name']}=${c['value']}')
              .join('; ');
        }
      }
    } catch (_) {}
    return '';
  }

  Future<void> _finishSuccess({
    bool autoTriggered = false,
    String? currentHref,
  }) async {
    if (_finishing || !_service.isOpen) return;
    _finishing = true;
    _autoCheckTimer?.cancel();
    _silentTimeoutTimer?.cancel();

    final url = _service.url;
    var cookie = await _readCookiesForUrl(url);
    if (cookie.isEmpty &&
        currentHref != null &&
        currentHref.isNotEmpty &&
        currentHref != url) {
      cookie = await _readCookiesForUrl(currentHref);
    }

    if (cookie.isEmpty) {
      try {
        final res = await _controller?.executeScript('document.cookie');
        if (res is String) {
          cookie = res.startsWith('"') && res.endsWith('"')
              ? (jsonDecode(res) as String)
              : res;
        }
      } catch (_) {}
    }

    final isFilm =
        url.contains(FilmScraper.alias) || url.contains(FilmScraper.filmDomain);
    if (autoTriggered && cookie.isEmpty && !isFilm) {
      _finishing = false;
      if (_service.isSilent) {
        _service.failSilent();
      }
      return;
    }

    final host = Uri.tryParse(url)?.host ?? '';
    if (url.contains(AnimeMovieScraper.domain)) {
      AnimeMovieScraper.setCookie(cookie);
    }
    if (url.contains(NovelScraper.domain)) {
      NovelScraper.setCookie(cookie);
    }
    if (isFilm) {
      await FilmWebBridgeService.instance.reloadOrigin();
    }
    final wasSilent = _service.isSilent;
    _service.completeSuccess(host, cookie);
    if (!wasSilent) {
      DialogManager.showToast('Sesi diperbarui, memuat ulang data...');
    }
  }

  Future<void> _disposeWebView() async {
    _autoCheckTimer?.cancel();
    _silentTimeoutTimer?.cancel();
    _autoCheckTimer = null;
    _silentTimeoutTimer = null;
    _initialized = false;
    _loadedUrl = '';
    _initError = null;
    _pageLoadedWithoutChallenge = false;
    _finishing = false;
    _wasSilent = false;
    await _titleSub?.cancel();
    await _loadingSub?.cancel();
    await _errSub?.cancel();
    _titleSub = null;
    _loadingSub = null;
    _errSub = null;
    final c = _controller;
    _controller = null;
    if (c != null) {
      await c.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_service.isOpen) return const SizedBox.shrink();
    if (_service.isSilent) {
      if (!_initialized || _controller == null) {
        return const SizedBox.shrink();
      }
      return Positioned(
        left: 0,
        top: 0,
        width: 2,
        height: 2,
        child: IgnorePointer(
          child: Opacity(
            opacity: 0.0,
            child: Webview(_controller!),
          ),
        ),
      );
    }
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);

    return Material(
      color: Colors.black.withValues(alpha: 0.72),
      child: Center(
        child: Container(
          width: (size.width * 0.85).clamp(520.0, 980.0),
          height: (size.height * 0.82).clamp(420.0, 780.0),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(
                  children: [
                    Icon(Icons.shield_outlined, color: theme.colorScheme.primary, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _webTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            _service.url,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Muat ulang halaman',
                      icon: const Icon(Icons.refresh, size: 20),
                      onPressed: () => _controller?.reload(),
                    ),
                    IconButton(
                      tooltip: 'Tutup',
                      icon: Icon(Icons.close, color: theme.colorScheme.error),
                      onPressed: _service.close,
                    ),
                  ],
                ),
              ),
              if (_isLoading)
                const LinearProgressIndicator(minHeight: 2)
              else
                const Divider(height: 1),
              if (_pageLoadedWithoutChallenge && _initError == null)
                Container(
                  width: double.infinity,
                  color: theme.colorScheme.primaryContainer.withValues(alpha: 0.55),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.check_circle_outline,
                        size: 18,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Halaman berhasil terhubung tanpa captcha tambahan. Menyimpan sesi & menutup otomatis...',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: _initError != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            'Gagal menginisialisasi WebView2 Runtime:\n$_initError\n\nPastikan Microsoft Edge WebView2 Runtime terpasang di Windows.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: theme.colorScheme.error),
                          ),
                        ),
                      )
                    : _initialized && _controller != null
                        ? Webview(_controller!)
                        : const Center(child: CircularProgressIndicator()),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Jika muncul kotak verifikasi di atas, selesaikan terlebih dahulu lalu tekan "Selesai & Muat Ulang".',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    const SizedBox(width: 12),
                    OutlinedButton(
                      onPressed: _service.close,
                      child: const Text('Batal'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: () => _finishSuccess(),
                      icon: const Icon(Icons.check, size: 18),
                      label: const Text('Selesai & Muat Ulang'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TurnstileOverlay extends StatefulWidget {
  const _TurnstileOverlay();

  @override
  State<_TurnstileOverlay> createState() => _TurnstileOverlayState();
}

class _TurnstileOverlayState extends State<_TurnstileOverlay> {
  final _service = TurnstileService.instance;
  WebviewController? _controller;
  StreamSubscription<dynamic>? _msgSub;
  StreamSubscription<WebErrorStatus>? _errSub;
  bool _initialized = false;
  bool _ready = false;
  int? _pendingReqId;
  String? _activeSessionKey;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onServiceChange);
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChange);
    _disposeWebView();
    super.dispose();
  }

  void _onServiceChange() {
    final session = _service.session;
    if (session == null) {
      _disposeWebView();
      if (mounted) setState(() {});
      return;
    }

    final key = '${session.siteKey}|${session.action}|${session.pageUrl}';
    if (_activeSessionKey != key || _controller == null) {
      _activeSessionKey = key;
      _initWebView(session);
    } else if (_service.requestId != 0) {
      if (_ready) {
        _sendRequest(_service.requestId);
      } else {
        _pendingReqId = _service.requestId;
      }
    }
    if (mounted) setState(() {});
  }

  void _sendRequest(int id) {
    _controller?.executeScript(
      'window.__aniTurnstileRequest && window.__aniTurnstileRequest($id); true;',
    );
  }

  Future<void> _initWebView(TurnstileSession session) async {
    await _disposeWebView();
    final ctrl = WebviewController();
    _controller = ctrl;
    _ready = false;
    _pendingReqId = _service.requestId;

    try {
      await ctrl.initialize();
      if (mounted) setState(() => _initialized = true);
      await ctrl.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);

      await ctrl.addScriptToExecuteOnDocumentCreated(_buildScript(session));

      _msgSub = ctrl.webMessage.listen((raw) {
        final dynamic msg = raw is String ? jsonDecode(raw) : raw;
        if (msg is! Map) return;
        if (msg['source'] != 'ani-turnstile') return;
        final type = msg['type'];
        if (type == 'ready') {
          _ready = true;
          final pending = _pendingReqId;
          _pendingReqId = null;
          if (pending != null && pending != msg['initialRequestId']) {
            _sendRequest(pending);
          }
          return;
        }
        final reqId = msg['requestId'];
        if (reqId is! int) return;
        if (type == 'token' && msg['token'] is String) {
          _service.onToken(reqId, msg['token'] as String);
        } else if (type == 'interactive') {
          _service.onInteractive(reqId);
        } else if (type == 'error') {
          _service.onError(
            reqId,
            Exception(msg['message']?.toString() ?? 'Verifikasi Turnstile gagal'),
          );
        }
      });

      _errSub = ctrl.onLoadError.listen((status) {
        final active = _service.requestId;
        if (active != 0) {
          _service.onError(active, Exception('Gagal memuat halaman verifikasi ($status)'));
        }
      });

      await ctrl.loadUrl(session.pageUrl);
      if (mounted) setState(() => _initialized = true);
    } catch (e) {
      if (_service.requestId != 0) {
        _service.onError(_service.requestId, Exception('WebView2 error: $e'));
      }
    }
  }

  String _buildScript(TurnstileSession session) {
    final initialReq = _service.requestId;
    return '''
      (function () {
        if (window.__aniTurnstileBooted) return;
        window.__aniTurnstileBooted = true;
        var siteKey = ${jsonEncode(session.siteKey)};
        var action = ${jsonEncode(session.action)};
        var currentRequest = $initialReq;
        var widgetId = null;

        function postFor(requestId, type, data) {
          try {
            window.chrome.webview.postMessage(
              Object.assign({ source: 'ani-turnstile', type: type, requestId: requestId }, data || {})
            );
          } catch (e) {}
        }

        function post(type, data) { postFor(currentRequest, type, data); }

        function setHint(text) {
          var hint = document.getElementById('ani-turnstile-hint');
          if (hint) hint.textContent = text;
        }

        function ensureHost() {
          var host = document.getElementById('ani-turnstile-host');
          if (host) return host;
          host = document.createElement('div');
          host.id = 'ani-turnstile-host';
          host.style.cssText =
            'position:fixed;inset:0;z-index:2147483647;display:flex;flex-direction:column;' +
            'align-items:center;justify-content:center;gap:16px;background:#0b0b0b;padding:24px;';
          var box = document.createElement('div');
          box.id = 'ani-turnstile-box';
          box.style.cssText = 'min-height:70px;';
          host.appendChild(box);
          var hint = document.createElement('div');
          hint.id = 'ani-turnstile-hint';
          hint.textContent = 'Memuat verifikasi...';
          hint.style.cssText = 'color:#aaa;font:13px system-ui;text-align:center;max-width:320px;';
          host.appendChild(hint);
          (document.body || document.documentElement).appendChild(host);
          return host;
        }

        function mount() {
          if (widgetId !== null) return true;
          if (!window.turnstile) return false;
          var box = document.getElementById('ani-turnstile-box');
          if (!box) return false;
          var widgetRequest = currentRequest;
          try {
            widgetId = window.turnstile.render(box, {
              sitekey: siteKey,
              action: action,
              theme: 'dark',
              language: 'id',
              appearance: 'interaction-only',
              'response-field': false,
              'refresh-expired': 'auto',
              callback: function (token) {
                if (token) postFor(widgetRequest, 'token', { token: token });
              },
              'before-interactive-callback': function () {
                postFor(widgetRequest, 'interactive');
                setHint('Selesaikan verifikasi untuk melanjutkan');
              },
              'expired-callback': function () {
                setHint('Verifikasi kedaluwarsa, silakan coba lagi');
              },
              'timeout-callback': function () {
                postFor(widgetRequest, 'error', { message: 'Verifikasi timeout, silakan coba lagi' });
              },
              'error-callback': function (code) {
                postFor(widgetRequest, 'error', { message: 'Widget Turnstile gagal dimuat' + (code ? ' (' + code + ')' : '') });
                return true;
              }
            });
            setHint('Memverifikasi...');
            post('ready', { initialRequestId: currentRequest });
            return true;
          } catch (error) {
            post('error', { message: String(error) });
            return true;
          }
        }

        window.__aniTurnstileRequest = function(id) {
          currentRequest = id;
          if (!window.turnstile) return;
          if (widgetId !== null) {
            try { window.turnstile.remove(widgetId); } catch (e) {}
            widgetId = null;
          }
          ensureHost();
          mount();
        };

        function boot() {
          ensureHost();
          if (mount()) return;
          var script = document.createElement('script');
          script.src = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';
          script.async = true;
          script.onload = function() { mount(); };
          script.onerror = function() { post('error', { message: 'Gagal memuat Turnstile' }); };
          (document.head || document.documentElement).appendChild(script);
          var tries = 0;
          var timer = setInterval(function () {
            if (mount()) clearInterval(timer);
            else if (++tries > 200) {
              clearInterval(timer);
              post('error', { message: 'Turnstile tidak merespons' });
            }
          }, 100);
        }

        if (document.readyState === 'loading') {
          document.addEventListener('DOMContentLoaded', boot);
        } else {
          boot();
        }
      })();
    ''';
  }

  Future<void> _disposeWebView() async {
    _initialized = false;
    _ready = false;
    await _msgSub?.cancel();
    await _errSub?.cancel();
    _msgSub = null;
    _errSub = null;
    final c = _controller;
    _controller = null;
    if (c != null) {
      await c.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_service.session == null) return const SizedBox.shrink();
    final visible = _service.visible;
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);

    return IgnorePointer(
      ignoring: !visible,
      child: Opacity(
        opacity: visible ? 1.0 : 0.0,
        child: Material(
          color: Colors.black.withValues(alpha: 0.72),
          child: Center(
            child: Container(
              width: (size.width * 0.8).clamp(420.0, 680.0),
              height: (size.height * 0.7).clamp(380.0, 620.0),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(14),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Verifikasi keamanan',
                            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.close, color: theme.colorScheme.error),
                          onPressed: _service.cancel,
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: _initialized && _controller != null
                        ? Webview(_controller!)
                        : const Center(child: CircularProgressIndicator()),
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      children: [
                        Text(
                          'Selesaikan verifikasi di atas untuk melanjutkan. Jika widget tidak muncul, tutup lalu coba lagi.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 10),
                        FilledButton.tonal(
                          onPressed: _service.cancel,
                          child: const Text('Batalkan & Tutup'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Comics1SessionFetcherOverlay extends StatefulWidget {
  const _Comics1SessionFetcherOverlay();

  @override
  State<_Comics1SessionFetcherOverlay> createState() =>
      _Comics1SessionFetcherOverlayState();
}

class _Comics1SessionFetcherOverlayState extends State<_Comics1SessionFetcherOverlay> {
  final _service = Comics1SessionService.instance;
  WebviewController? _controller;
  StreamSubscription<dynamic>? _msgSub;
  StreamSubscription<WebErrorStatus>? _errSub;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onServiceChange);
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChange);
    _disposeWebView();
    super.dispose();
  }

  void _onServiceChange() {
    if (_service.isOpen && _controller == null) {
      _initWebView();
    } else if (!_service.isOpen && _controller != null) {
      _disposeWebView();
    }
    if (mounted) setState(() {});
  }

  Future<void> _initWebView() async {
    final ctrl = WebviewController();
    _controller = ctrl;
    try {
      await ctrl.initialize();
      if (mounted) setState(() => _initialized = true);
      await ctrl.setCacheDisabled(true);
      await ctrl.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);

      await ctrl.addScriptToExecuteOnDocumentCreated('''
        (function() {
          const originalOpen = XMLHttpRequest.prototype.open;
          const originalSend = XMLHttpRequest.prototype.send;
          XMLHttpRequest.prototype.open = function(method, url) {
            this._interceptedMethod = method;
            this._interceptedUrl = url;
            return originalOpen.apply(this, arguments);
          };
          XMLHttpRequest.prototype.send = function() {
            this.addEventListener('load', function() {
              window.chrome.webview.postMessage({
                type: 'XHR',
                method: this._interceptedMethod,
                url: this._interceptedUrl,
                status: this.status
              });
            }, { once: true });
            return originalSend.apply(this, arguments);
          };
          const originalFetch = window.fetch;
          window.fetch = function() {
            const arg = arguments;
            let url = typeof arg[0] === 'string' ? arg[0] : arg[0].url;
            let method = arg[1] && arg[1].method ? arg[1].method : 'GET';
            return originalFetch.apply(this, arguments).then(function(response) {
              window.chrome.webview.postMessage({
                type: 'FETCH',
                method: method,
                url: url,
                status: response.status
              });
              return response;
            });
          };
        })();
      ''');

      _msgSub = ctrl.webMessage.listen((raw) {
        final dynamic msg = raw is String ? jsonDecode(raw) : raw;
        if (msg is Map && msg['url'] is String) {
          final url = msg['url'] as String;
          if (url.startsWith('/api/session')) {
            _service.resolveAll(url);
          }
        }
      });

      _errSub = ctrl.onLoadError.listen((_) {
        _service.rejectAll(Exception('Gagal mempersiapkan data untuk komik'));
      });

      final authCookie =
          AppConfig.buildComics1AuthCookieParams(Comics1Scraper.baseUrl);
      if (authCookie != null) {
        try {
          await ctrl.setCookie(authCookie);
        } catch (_) {}
      }

      await ctrl.loadUrl('${Comics1Scraper.baseUrl}/komik/update');
      if (mounted) setState(() => _initialized = true);
    } catch (e) {
      _service.rejectAll(e);
    }
  }

  Future<void> _disposeWebView() async {
    _initialized = false;
    await _msgSub?.cancel();
    await _errSub?.cancel();
    _msgSub = null;
    _errSub = null;
    final c = _controller;
    _controller = null;
    if (c != null) {
      await c.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_service.isOpen || !_initialized || _controller == null) {
      return const SizedBox.shrink();
    }
    return Positioned(
      left: 0,
      top: 0,
      width: 2,
      height: 2,
      child: IgnorePointer(
        child: Opacity(
          opacity: 0.0,
          child: Webview(_controller!),
        ),
      ),
    );
  }
}

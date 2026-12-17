import 'dart:async';
import 'package:flutter/foundation.dart';

class TurnstileSession {
  final String siteKey;
  final String action;
  final String pageUrl;

  const TurnstileSession({
    required this.siteKey,
    required this.action,
    required this.pageUrl,
  });
}

class _PendingTurnstile {
  final int requestId;
  final Completer<String> completer;
  final Timer timeoutTimer;

  _PendingTurnstile({
    required this.requestId,
    required this.completer,
    required this.timeoutTimer,
  });
}

/// Manages the on-demand Turnstile WebView2 solver, matching `App.tsx` + `turnstile.ts`.
class TurnstileService extends ChangeNotifier {
  static final TurnstileService instance = TurnstileService._();
  TurnstileService._();

  TurnstileSession? _session;
  int _requestId = 0;
  bool _visible = false;
  Timer? _idleTimer;
  Duration _keepAlive = const Duration(seconds: 60);
  bool _interactionSeen = false;
  _PendingTurnstile? _pending;

  TurnstileSession? get session => _session;
  int get requestId => _requestId;
  bool get visible => _visible;

  Future<String> solve({
    required String siteKey,
    required String action,
    required String pageUrl,
  }) {
    final prev = _pending;
    if (prev != null) {
      _pending = null;
      prev.timeoutTimer.cancel();
      if (!prev.completer.isCompleted) {
        prev.completer.completeError(Exception('Aborted'));
      }
    }

    _idleTimer?.cancel();
    _idleTimer = null;
    _visible = false;

    final reqId = ++_requestId;
    final completer = Completer<String>();
    final timer = Timer(const Duration(seconds: 120), () {
      _settle(reqId, error: Exception('Verifikasi timeout, silakan coba lagi'));
    });

    _pending = _PendingTurnstile(
      requestId: reqId,
      completer: completer,
      timeoutTimer: timer,
    );

    if (_session == null ||
        _session!.siteKey != siteKey ||
        _session!.action != action ||
        _session!.pageUrl != pageUrl) {
      _session = TurnstileSession(
        siteKey: siteKey,
        action: action,
        pageUrl: pageUrl,
      );
    }

    notifyListeners();
    return completer.future;
  }

  void onToken(int requestId, String token) {
    _settle(requestId, token: token);
  }

  void onError(int requestId, Exception error) {
    _settle(requestId, error: error);
  }

  void onInteractive(int requestId) {
    final p = _pending;
    if (p == null || p.requestId != requestId) return;
    if (!_interactionSeen) {
      _interactionSeen = true;
      _keepAlive = const Duration(minutes: 10);
    }
    _visible = true;
    notifyListeners();
  }

  void cancel() {
    final p = _pending;
    if (p == null) return;
    _settle(p.requestId, error: Exception('Verifikasi dibatalkan'));
  }

  void _settle(int requestId, {String? token, Exception? error}) {
    final p = _pending;
    if (p == null || p.requestId != requestId) return;
    _pending = null;
    p.timeoutTimer.cancel();
    _visible = false;

    if (!p.completer.isCompleted) {
      if (token != null) {
        p.completer.complete(token);
      } else {
        p.completer.completeError(error ?? Exception('Verifikasi dibatalkan'));
      }
    }

    _idleTimer?.cancel();
    _idleTimer = Timer(_keepAlive, () {
      if (_pending != null) return;
      _session = null;
      notifyListeners();
    });
    notifyListeners();
  }
}

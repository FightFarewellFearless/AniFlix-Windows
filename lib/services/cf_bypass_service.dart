import 'dart:async';

import 'package:flutter/foundation.dart';

class _SilentBypassRequest {
  final String url;
  final Completer<bool> completer;
  final Duration timeout;

  _SilentBypassRequest(this.url, this.completer, this.timeout);
}

/// Controls the Cloudflare / bot-challenge WebView2 modal.
/// Also stores per-origin cookies captured after a challenge is solved.
class CfBypassService extends ChangeNotifier {
  static final CfBypassService instance = CfBypassService._();
  CfBypassService._();

  bool _isOpen = false;
  bool _isSilent = false;
  String _url = '';
  Duration _silentTimeout = const Duration(seconds: 10);
  VoidCallback? _onSuccess;
  _SilentBypassRequest? _activeSilent;
  final List<_SilentBypassRequest> _silentQueue = [];
  final Set<String> _silentAttemptedHosts = {};
  final Map<String, String> _cookiesByHost = {};

  bool get isOpen => _isOpen;
  bool get isSilent => _isSilent;
  String get url => _url;
  Duration get silentTimeout => _silentTimeout;

  String cookieForUrl(String targetUrl) {
    final host = Uri.tryParse(targetUrl)?.host ?? '';
    if (host.isEmpty) return '';
    return _cookiesByHost[host] ?? '';
  }

  void setCookieForHost(String host, String cookie) {
    if (host.isEmpty || cookie.isEmpty) return;
    _cookiesByHost[host] = cookie;
  }

  Future<bool> trySilentBypass(
    String targetUrl, {
    Duration timeout = const Duration(seconds: 10),
    bool force = false,
  }) {
    final host = Uri.tryParse(targetUrl)?.host ?? '';
    if (host.isEmpty) return Future.value(false);
    if (!force && _silentAttemptedHosts.contains(host)) {
      return Future.value(false);
    }
    _silentAttemptedHosts.add(host);
    final completer = Completer<bool>();
    _silentQueue.add(_SilentBypassRequest(targetUrl, completer, timeout));
    if (!_isOpen) {
      _startNextSilent();
    }
    return completer.future;
  }

  void _startNextSilent() {
    if (_isOpen || _silentQueue.isEmpty) return;
    final req = _silentQueue.removeAt(0);
    _activeSilent = req;
    _isSilent = true;
    _isOpen = true;
    _url = req.url;
    _silentTimeout = req.timeout;
    _onSuccess = null;
    notifyListeners();
  }

  void openWebViewCF(
    bool open,
    String targetUrl, [
    VoidCallback? successCallback,
  ]) {
    if (!open) {
      close();
      return;
    }
    if (_activeSilent != null) {
      if (!_activeSilent!.completer.isCompleted) {
        _activeSilent!.completer.complete(false);
      }
      _activeSilent = null;
    }
    _isSilent = false;
    _isOpen = true;
    _url = targetUrl;
    _onSuccess = successCallback;
    notifyListeners();
  }

  void completeSuccess(String host, String cookie) {
    if (cookie.isNotEmpty) {
      _cookiesByHost[host] = cookie;
    }
    final wasSilent = _isSilent;
    final activeSilent = _activeSilent;
    final cb = _onSuccess;
    if (!wasSilent) {
      _silentAttemptedHosts.remove(host);
    }
    _activeSilent = null;
    _onSuccess = null;
    _isOpen = false;
    _isSilent = false;
    if (activeSilent != null && !activeSilent.completer.isCompleted) {
      activeSilent.completer.complete(true);
    }
    if (_silentQueue.isNotEmpty) {
      _startNextSilent();
    } else {
      notifyListeners();
    }
    cb?.call();
  }

  void failSilent() {
    if (!_isSilent) return;
    final activeSilent = _activeSilent;
    _activeSilent = null;
    _isOpen = false;
    _isSilent = false;
    if (activeSilent != null && !activeSilent.completer.isCompleted) {
      activeSilent.completer.complete(false);
    }
    if (_silentQueue.isNotEmpty) {
      _startNextSilent();
    } else {
      notifyListeners();
    }
  }

  void close() {
    if (_activeSilent != null) {
      if (!_activeSilent!.completer.isCompleted) {
        _activeSilent!.completer.complete(false);
      }
      _activeSilent = null;
    }
    _isOpen = false;
    _isSilent = false;
    _onSuccess = null;
    if (_silentQueue.isNotEmpty) {
      _startNextSilent();
    } else {
      notifyListeners();
    }
  }
}

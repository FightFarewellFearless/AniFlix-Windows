import 'dart:async';
import 'package:flutter/foundation.dart';

/// Coordinates the hidden WebView2 session fetcher used by `comics1` (softkomik)
/// to capture `/api/session...` paths.
class Comics1SessionService extends ChangeNotifier {
  static final Comics1SessionService instance = Comics1SessionService._();
  Comics1SessionService._();

  bool _isOpen = false;
  final List<Completer<String>> _waiters = [];

  bool get isOpen => _isOpen;

  Future<String> getSessionPath() {
    final completer = Completer<String>();
    _waiters.add(completer);
    if (!_isOpen) {
      _isOpen = true;
      notifyListeners();
    }
    return completer.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        _waiters.remove(completer);
        if (_waiters.isEmpty && _isOpen) {
          _isOpen = false;
          notifyListeners();
        }
        throw TimeoutException('Comics1 session timeout');
      },
    );
  }

  void resolveAll(String sessionUrl) {
    final decoded = Uri.decodeComponent(sessionUrl);
    while (_waiters.isNotEmpty) {
      final c = _waiters.removeAt(0);
      if (!c.isCompleted) {
        c.complete(decoded);
      }
    }
    _isOpen = false;
    notifyListeners();
  }

  void rejectAll([Object? error]) {
    while (_waiters.isNotEmpty) {
      final c = _waiters.removeAt(0);
      if (!c.isCompleted) {
        c.completeError(error ?? Exception('Gagal mempersiapkan data untuk komik'));
      }
    }
    _isOpen = false;
    notifyListeners();
  }
}

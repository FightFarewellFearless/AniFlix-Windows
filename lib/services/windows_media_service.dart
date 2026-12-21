import 'dart:io';

import 'package:flutter/services.dart';

import 'database_manager.dart';

class WindowsMediaService {
  WindowsMediaService._() {
    if (Platform.isWindows) {
      _channel.setMethodCallHandler(_handleMethodCall);
    }
  }

  static final WindowsMediaService instance = WindowsMediaService._();
  static const MethodChannel _channel = MethodChannel('aniflix/smtc');

  VoidCallback? _onPlay;
  VoidCallback? _onPause;
  VoidCallback? _onStop;
  VoidCallback? _onNext;
  VoidCallback? _onPrevious;

  Future<void> _handleMethodCall(MethodCall call) async {
    if (call.method != 'onButtonPressed') return;
    final btn = call.arguments?.toString();
    switch (btn) {
      case 'play':
        _onPlay?.call();
      case 'pause':
        _onPause?.call();
      case 'stop':
        _onStop?.call();
      case 'next':
        _onNext?.call();
      case 'previous':
        _onPrevious?.call();
    }
  }

  void setHandlers({
    VoidCallback? onPlay,
    VoidCallback? onPause,
    VoidCallback? onStop,
    VoidCallback? onNext,
    VoidCallback? onPrevious,
  }) {
    _onPlay = onPlay;
    _onPause = onPause;
    _onStop = onStop;
    _onNext = onNext;
    _onPrevious = onPrevious;
  }

  void clearHandlers() {
    _onPlay = null;
    _onPause = null;
    _onStop = null;
    _onNext = null;
    _onPrevious = null;
  }

  Future<void> updateNowPlaying({
    required String title,
    String subtitle = '',
    required bool playing,
    bool canNext = false,
    bool canPrev = false,
  }) async {
    if (!Platform.isWindows) return;
    final enabled =
        DatabaseManager.instance.getSync('enableNowPlayingNotification') == 'true';
    if (!enabled) {
      await clear();
      return;
    }
    try {
      await _channel.invokeMethod<bool>('updateMetadata', {
        'enabled': true,
        'title': title,
        'subtitle': subtitle,
        'playing': playing,
        'canNext': canNext,
        'canPrev': canPrev,
      });
    } catch (_) {}
  }

  Future<void> clear() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<bool>('clear');
    } catch (_) {}
  }
}

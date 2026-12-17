import 'package:window_manager/window_manager.dart';

/// Ensures `window_manager` enters true frameless fullscreen on Windows even
/// when the window was maximized beforehand (working around
/// `window_manager` skipping `SetAsFrameless()` when `IsZoomed()` is true),
/// and restores the maximized state upon exiting fullscreen.
class WindowFullscreenHelper {
  static bool _wasMaximizedBeforeFullscreen = false;
  static bool _isFullscreen = false;

  static Future<void> setFullScreen(bool enable) async {
    try {
      if (enable) {
        if (_isFullscreen) return;
        _wasMaximizedBeforeFullscreen = await windowManager.isMaximized();
        if (_wasMaximizedBeforeFullscreen) {
          await windowManager.unmaximize();
          for (int i = 0; i < 15; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 15));
            if (!(await windowManager.isMaximized())) {
              break;
            }
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        await windowManager.setFullScreen(true);
        _isFullscreen = true;
      } else {
        if (!_isFullscreen && !(await windowManager.isFullScreen())) return;
        _isFullscreen = false;
        await windowManager.setFullScreen(false);
        if (_wasMaximizedBeforeFullscreen) {
          _wasMaximizedBeforeFullscreen = false;
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await windowManager.maximize();
        }
      }
    } catch (_) {}
  }
}

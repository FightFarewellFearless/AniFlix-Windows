import 'dart:async';
import 'dart:io';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

import '../../models/subtitle_settings.dart';
import '../../services/database_manager.dart';
import '../../services/device_user_agent.dart';
import '../../services/subtitle_parser.dart';
import '../../services/video_audio_service.dart';
import '../../services/video_upscale_service.dart';
import '../../services/window_fullscreen_helper.dart';
import '../../services/windows_media_service.dart';
import 'audio_settings_dialog.dart';
import 'subtitle_settings_dialog.dart';
import 'upscaler_settings_dialog.dart';

class VideoPlaybackInfo {
  final int? width;
  final int? height;
  final Duration position;
  final Duration duration;
  final Duration buffer;
  final double rate;
  final double volume;
  final bool buffering;
  final bool playing;
  final BoxFit boxFit;
  final String upscalerLabel;
  final String audioLabel;

  const VideoPlaybackInfo({
    this.width,
    this.height,
    required this.position,
    required this.duration,
    required this.buffer,
    required this.rate,
    required this.volume,
    required this.buffering,
    required this.playing,
    required this.boxFit,
    this.upscalerLabel = 'Nonaktif',
    this.audioLabel = 'Normal',
  });

  String get resolutionLabel =>
      (width != null && height != null && width! > 0 && height! > 0)
          ? '${width}x$height'
          : '';
}

class VideoPlayerWidget extends StatefulWidget {
  final String url;
  final Map<String, String>? headers;
  final String? title;
  final String? qualityLabel;
  final String? streamModeLabel;
  final double? initialPositionSeconds;
  final List<SubtitleItem> subtitles;
  final bool showSubtitles;
  final ValueChanged<bool>? onShowSubtitlesChanged;
  final SubtitleSettings? subtitleSettings;
  final ValueChanged<SubtitleSettings>? onSubtitleSettingsChanged;
  final List<SubtitleTrackOption> subtitleTracks;
  final String? activeSubtitleTrackId;
  final ValueChanged<String>? onSubtitleTrackChanged;
  final VoidCallback? onPickLocalSubtitle;
  final ValueChanged<double>? onProgressSeconds;
  final ValueChanged<VideoPlaybackInfo>? onPlaybackInfoChanged;
  final VoidCallback? onEnded;
  final ValueChanged<bool>? onFullscreenChanged;
  final VoidCallback? onNextEpisode;
  final VoidCallback? onPreviousEpisode;
  final ValueChanged<bool>? onMiniPlayerChanged;
  final String audioProfilePrefKey;
  final AudioEnhancementMode defaultAudioMode;

  const VideoPlayerWidget({
    super.key,
    required this.url,
    this.headers,
    this.title,
    this.qualityLabel,
    this.streamModeLabel,
    this.initialPositionSeconds,
    this.subtitles = const [],
    this.showSubtitles = true,
    this.onShowSubtitlesChanged,
    this.subtitleSettings,
    this.onSubtitleSettingsChanged,
    this.subtitleTracks = const [],
    this.activeSubtitleTrackId,
    this.onSubtitleTrackChanged,
    this.onPickLocalSubtitle,
    this.onProgressSeconds,
    this.onPlaybackInfoChanged,
    this.onEnded,
    this.onFullscreenChanged,
    this.onNextEpisode,
    this.onPreviousEpisode,
    this.onMiniPlayerChanged,
    this.audioProfilePrefKey = 'videoAudioPreset',
    this.defaultAudioMode = AudioEnhancementMode.off,
  });

  @override
  State<VideoPlayerWidget> createState() => _VideoPlayerWidgetState();
}

class _VideoPlayerWidgetState extends State<VideoPlayerWidget> {
  late final Player _player;
  late final VideoController _controller;
  final FocusNode _focusNode = FocusNode();

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _buffer = Duration.zero;
  int? _videoWidth;
  int? _videoHeight;
  int? _displayWidth;
  int? _displayHeight;
  int? _outputWidth;
  int? _outputHeight;
  int? _appliedAnime4kWidth;
  int? _appliedAnime4kHeight;
  double _viewportLogicalWidth = 0;
  double _viewportLogicalHeight = 0;
  double _devicePixelRatio = 1.0;
  bool _playing = false;
  bool _buffering = true;
  double _volume = 100.0;
  double _lastNonZeroVolume = 100.0;
  late AudioEnhancementMode _audioMode;
  double _rate = 1.0;
  double _preHoldRate = 1.0;
  bool _isHold2x = false;
  BoxFit _boxFit = BoxFit.contain;
  bool _isFullscreen = false;
  bool _isMiniPlayer = false;
  Rect? _preMiniBounds;
  bool _preMiniMaximized = false;
  String? _skipHudText;
  bool _showControls = true;
  bool _showInfoOverlay = false;
  bool _restoredPosition = false;
  double? _pendingSeekSeconds;
  double? _scrubSeconds;
  int _lastEmittedBufferSec = -1;
  Offset? _lastHoverPosition;

  bool _showBatteryTime = false;
  int? _batteryLevel;
  String _timeNow = '';
  bool _configured = false;
  late bool _showSubtitles;
  late SubtitleSettings _subtitleSettings;
  String _activeUpscalerMode = 'off';
  String _vsrScaleFactor = 'auto';
  String _anime4kPreset = 'mode_a_fast';
  GpuInfo _gpuInfo = GpuInfo.unsupported;
  String _appliedVsrFilter = '';
  String _upscalerStatusLabel = 'Nonaktif';
  int _upscalerApplySeq = 0;

  Timer? _hideTimer;
  Timer? _clockTimer;
  Timer? _seekDebounceTimer;
  Timer? _anime4kResizeTimer;
  Timer? _skipHudTimer;
  int? _queuedSeekSeconds;
  int _lastSavedProgressSec = -1;
  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    // Bound libmpv demuxer readahead to avoid multi-megabyte HLS burst fetches on open/seek.
    _player = Player(
      configuration: const PlayerConfiguration(
        bufferSize: 4 * 1024 * 1024,
      ),
    );
    _controller = VideoController(_player);
    _controller.rect.addListener(_onControllerRectChanged);
    _pendingSeekSeconds = widget.initialPositionSeconds;
    _lastSavedProgressSec = widget.initialPositionSeconds?.round() ?? -1;
    _showSubtitles = widget.showSubtitles;
    _subtitleSettings = widget.subtitleSettings ?? SubtitleSettings.loadSync();
    _audioMode = VideoAudioService.parseMode(
      DatabaseManager.instance.getSync(widget.audioProfilePrefKey),
      fallback: widget.defaultAudioMode,
    );
    _showBatteryTime = DatabaseManager.instance.getSync('enableBatteryTimeInfo') == 'true';

    _subs.add(
      _player.stream.position.listen((pos) {
        if (!mounted) return;
        setState(() => _position = pos);
        if (_playing) {
          _maybeEmitProgress();
        }
      }),
    );
    _subs.add(
      _player.stream.duration.listen((dur) {
        if (!mounted) return;
        setState(() => _duration = dur);
        final resumeSec = _pendingSeekSeconds;
        if (!_restoredPosition && dur > Duration.zero && (resumeSec ?? 0) > 2) {
          _restoredPosition = true;
          final targetSec = resumeSec!.round();
          if (targetSec < dur.inSeconds - 2 &&
              (_position.inSeconds - targetSec).abs() > 5) {
            _player.seek(Duration(seconds: targetSec));
          }
        }
        _emitPlaybackInfo();
      }),
    );
    _subs.add(
      _player.stream.buffer.listen((buf) {
        if (!mounted) return;
        final sec = buf.inSeconds;
        final shouldEmit = (sec - _lastEmittedBufferSec).abs() >= 2;
        setState(() => _buffer = buf);
        if (shouldEmit) {
          _lastEmittedBufferSec = sec;
          _emitPlaybackInfo();
        }
      }),
    );
    _subs.add(
      _player.stream.width.listen((w) {
        if (!mounted || w == _videoWidth) return;
        setState(() => _videoWidth = w);
        _scheduleAnime4kOutputSizeUpdate(immediate: true);
        _emitPlaybackInfo();
      }),
    );
    _subs.add(
      _player.stream.height.listen((h) {
        if (!mounted || h == _videoHeight) return;
        setState(() => _videoHeight = h);
        if (_activeUpscalerMode == 'nvidia_vsr' &&
            _gpuInfo.isRunningOnRtx &&
            _vsrScaleFactor == 'auto' &&
            h != null &&
            h > 0) {
          final nextFilter = VideoUpscaleService.instance.buildVsrFilter(
            scaleFactor: 'auto',
            videoHeight: h,
          );
          final nextLabel = VideoUpscaleService.instance.upscalerStatusLabel(
            mode: 'nvidia_vsr',
            vsrScaleFactor: 'auto',
            anime4kPreset: _anime4kPreset,
            gpuInfo: _gpuInfo,
            videoHeight: h,
          );
          if (nextFilter != _appliedVsrFilter &&
              _player.platform is NativePlayer) {
            _appliedVsrFilter = nextFilter;
            (_player.platform as NativePlayer).setProperty('vf', nextFilter);
          }
          if (nextLabel != _upscalerStatusLabel) {
            setState(() => _upscalerStatusLabel = nextLabel);
          }
        } else if (_activeUpscalerMode == 'anime4k') {
          _scheduleAnime4kOutputSizeUpdate(immediate: true);
        }
        _emitPlaybackInfo();
      }),
    );
    _subs.add(
      _player.stream.videoParams.listen((params) {
        if (!mounted) return;
        final rawDw = params.dw ?? 0;
        final rawDh = params.dh ?? 0;
        if (rawDw <= 0 || rawDh <= 0) return;
        final rotated = params.rotate == 90 || params.rotate == 270;
        final dw = rotated ? rawDh : rawDw;
        final dh = rotated ? rawDw : rawDh;
        if (dw == _displayWidth && dh == _displayHeight) return;
        _displayWidth = dw;
        _displayHeight = dh;
        if (_activeUpscalerMode == 'anime4k') {
          _scheduleAnime4kOutputSizeUpdate(immediate: true);
        }
      }),
    );
    _subs.add(
      _player.stream.playing.listen((playing) {
        if (!mounted) return;
        final wasPlaying = _playing;
        setState(() => _playing = playing);
        if (wasPlaying && !playing) {
          _maybeEmitProgress(force: true);
        }
        _updateSmtc();
        _scheduleHideControls();
        _emitPlaybackInfo();
      }),
    );
    _subs.add(
      _player.stream.buffering.listen((buf) {
        if (!mounted) return;
        setState(() => _buffering = buf);
        _emitPlaybackInfo();
      }),
    );
    _subs.add(
      _player.stream.completed.listen((done) {
        if (done) {
          _maybeEmitProgress(force: true);
          widget.onEnded?.call();
        }
      }),
    );

    _openMedia();

    WindowsMediaService.instance.setHandlers(
      onPlay: () => _player.play(),
      onPause: () => _player.pause(),
      onStop: () => _player.pause(),
      onNext: widget.onNextEpisode,
      onPrevious: widget.onPreviousEpisode,
    );
    _updateSmtc();

    if (_showBatteryTime) {
      _updateClockAndBattery();
      _clockTimer = Timer.periodic(const Duration(seconds: 20), (_) {
        _updateClockAndBattery();
      });
    }
    _scheduleHideControls();
  }

  @override
  void didUpdateWidget(covariant VideoPlayerWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.showSubtitles != widget.showSubtitles) {
      _showSubtitles = widget.showSubtitles;
    }
    if (widget.subtitleSettings != null &&
        oldWidget.subtitleSettings != widget.subtitleSettings) {
      _subtitleSettings = widget.subtitleSettings!;
    }
    if (oldWidget.title != widget.title ||
        oldWidget.onNextEpisode != widget.onNextEpisode ||
        oldWidget.onPreviousEpisode != widget.onPreviousEpisode) {
      WindowsMediaService.instance.setHandlers(
        onPlay: () => _player.play(),
        onPause: () => _player.pause(),
        onStop: () => _player.pause(),
        onNext: widget.onNextEpisode,
        onPrevious: widget.onPreviousEpisode,
      );
      _updateSmtc();
    }
    if (oldWidget.url != widget.url) {
      final currentSec = _queuedSeekSeconds ?? _position.inSeconds;
      if (currentSec > 2) {
        _pendingSeekSeconds = currentSec.toDouble();
        _maybeEmitProgress(force: true, overrideSec: currentSec);
      }
      _restoredPosition = false;
      _buffer = Duration.zero;
      _videoWidth = null;
      _videoHeight = null;
      _displayWidth = null;
      _displayHeight = null;
      _outputWidth = null;
      _outputHeight = null;
      _appliedAnime4kWidth = null;
      _appliedAnime4kHeight = null;
      _lastEmittedBufferSec = -1;
      _openMedia();
    }
  }

  void _maybeEmitProgress({bool force = false, int? overrideSec}) {
    final sec = overrideSec ?? _position.inSeconds;
    if (sec <= 2 || sec == _lastSavedProgressSec) return;
    if (!force && (sec - _lastSavedProgressSec).abs() < 30) return;
    _lastSavedProgressSec = sec;
    widget.onProgressSeconds?.call(sec.toDouble());
  }

  void _emitPlaybackInfo() {
    widget.onPlaybackInfoChanged?.call(
      VideoPlaybackInfo(
        width: _videoWidth,
        height: _videoHeight,
        position: _position,
        duration: _duration,
        buffer: _buffer,
        rate: _rate,
        volume: _volume,
        buffering: _buffering,
        playing: _playing,
        boxFit: _boxFit,
        upscalerLabel: _upscalerStatusLabel,
        audioLabel: VideoAudioService.modeLabel(_audioMode),
      ),
    );
  }

  Future<void> _updateClockAndBattery() async {
    final nowStr = DateFormat('HH:mm').format(DateTime.now());
    int? level;
    try {
      level = await Battery().batteryLevel;
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _timeNow = nowStr;
      _batteryLevel = level;
    });
  }

  void _onControllerRectChanged() {
    if (!mounted) return;
    final rect = _controller.rect.value;
    if (rect == null || rect.width <= 1 || rect.height <= 1) return;
    final outW = rect.width.round();
    final outH = rect.height.round();
    if (outW == _outputWidth && outH == _outputHeight) return;
    setState(() {
      _outputWidth = outW;
      _outputHeight = outH;
    });
  }

  void _scheduleAnime4kOutputSizeUpdate({bool immediate = false}) {
    if (_activeUpscalerMode != 'anime4k') {
      _anime4kResizeTimer?.cancel();
      if (_appliedAnime4kWidth != null || _appliedAnime4kHeight != null) {
        _appliedAnime4kWidth = null;
        _appliedAnime4kHeight = null;
        unawaited(_controller.setSize(width: null, height: null));
      }
      return;
    }

    final target = VideoUpscaleService.instance.computeAnime4kTargetSize(
      videoWidth: _displayWidth ?? _videoWidth,
      videoHeight: _displayHeight ?? _videoHeight,
      viewportLogicalWidth: _viewportLogicalWidth,
      viewportLogicalHeight: _viewportLogicalHeight,
      devicePixelRatio: _devicePixelRatio,
      preset: _anime4kPreset,
      coverOrFill: _boxFit != BoxFit.contain,
    );
    if (target == null) return;
    if (target.width == _appliedAnime4kWidth &&
        target.height == _appliedAnime4kHeight) {
      return;
    }

    void applyNow() {
      if (!mounted || _activeUpscalerMode != 'anime4k') return;
      _appliedAnime4kWidth = target.width;
      _appliedAnime4kHeight = target.height;
      unawaited(
        _controller.setSize(
          width: target.width,
          height: target.height,
        ),
      );
    }

    if (immediate || _appliedAnime4kWidth == null) {
      _anime4kResizeTimer?.cancel();
      applyNow();
    } else {
      _anime4kResizeTimer?.cancel();
      _anime4kResizeTimer = Timer(const Duration(milliseconds: 120), applyNow);
    }
  }

  Future<void> _configurePlayer() async {
    if (_configured) return;
    _configured = true;
    // Wait for NativeVideoController initialization so its default `vo`/`hwdec`
    // setup does not race with or overwrite our upscaler properties.
    try {
      await _controller.platform.future;
    } catch (_) {}
    if (!mounted) return;
    final platform = _player.platform;
    if (platform is NativePlayer) {
      // media_kit defaults to 32 MB forward/back cache, cache-on-disk=yes,
      // hr-seek-framedrop=no, and network-timeout=5 which causes aggressive
      // HLS segment storms and premature retries on slower proxies.
      const props = <String, String>{
        'cache-on-disk': 'no',
        'cache-secs': '12',
        'demuxer-max-bytes': '4194304',
        'demuxer-max-back-bytes': '2097152',
        'demuxer-readahead-secs': '12',
        'hr-seek-framedrop': 'yes',
        'network-timeout': '20',
        'volume-max': '200',
      };
      for (final entry in props.entries) {
        await platform.setProperty(entry.key, entry.value);
      }

      final db = DatabaseManager.instance;
      final audioMode =
          DatabaseManager.normalizeAudioMixingMode(db.getSync('audioMixingMode'));
      try {
        await platform.setProperty(
          'audio-exclusive',
          audioMode == 'doNotMix' ? 'yes' : 'no',
        );
      } catch (_) {
        try {
          await platform.setProperty('audio-exclusive', 'no');
        } catch (_) {}
      }

      await _applyAudioConfig(_audioMode, persist: false);

      final mode = db.getSync('videoUpscalerMode') ?? 'off';
      final vsrScale = db.getSync('vsrScaleFactor') ?? 'auto';
      final anime4kPreset = db.getSync('anime4kPreset') ?? 'mode_a_fast';
      await _applyUpscalerConfig(
        mode: mode,
        vsrScaleFactor: vsrScale,
        anime4kPreset: anime4kPreset,
        persist: false,
      );
    }
  }

  Future<GpuInfo> _applyUpscalerConfig({
    required String mode,
    required String vsrScaleFactor,
    required String anime4kPreset,
    bool persist = false,
    bool refreshGpuInfo = false,
  }) async {
    final seq = ++_upscalerApplySeq;
    if (persist) {
      final db = DatabaseManager.instance;
      await db.set('videoUpscalerMode', mode);
      await db.set('vsrScaleFactor', vsrScaleFactor);
      await db.set('anime4kPreset', anime4kPreset);
      await VideoUpscaleService.instance.syncWindowsGpuPreference(
        mode: mode,
        autoSwitchGpu: db.getSync('vsrAutoSwitchGpu') != 'false',
      );
    }

    final gpuInfo = await VideoUpscaleService.instance.getGpuInfo(
      forceRefresh: refreshGpuInfo || persist,
    );
    if (!mounted || seq != _upscalerApplySeq) {
      return gpuInfo;
    }

    _gpuInfo = gpuInfo;
    _vsrScaleFactor = vsrScaleFactor;
    _anime4kPreset = anime4kPreset;

    final platform = _player.platform;
    if (platform is NativePlayer) {
      if (mode == 'nvidia_vsr' && gpuInfo.hasNvidiaRtx) {
        _anime4kResizeTimer?.cancel();
        _appliedAnime4kWidth = null;
        _appliedAnime4kHeight = null;
        await platform.setProperty('glsl-shaders', '');
        _activeUpscalerMode = 'nvidia_vsr';
        if (gpuInfo.isRunningOnRtx) {
          await platform.setProperty('hwdec', 'd3d11va');
          final vf = VideoUpscaleService.instance.buildVsrFilter(
            scaleFactor: vsrScaleFactor,
            videoHeight: _videoHeight,
          );
          await platform.setProperty('vf', vf);
          _appliedVsrFilter = vf;
        } else {
          await platform.setProperty('hwdec', 'auto');
          await platform.setProperty('vf', '');
          _appliedVsrFilter = '';
        }
        await _controller.setSize(width: null, height: null);
      } else if (mode == 'anime4k') {
        await platform.setProperty('hwdec', 'auto');
        await platform.setProperty('vf', '');
        final shaderList = await VideoUpscaleService.instance
            .buildAnime4kShaderList(anime4kPreset);
        if (!mounted || seq != _upscalerApplySeq) {
          return gpuInfo;
        }
        await platform.setProperty('glsl-shaders', shaderList);
        _activeUpscalerMode = 'anime4k';
        _appliedVsrFilter = '';
        _scheduleAnime4kOutputSizeUpdate(immediate: true);
      } else {
        _anime4kResizeTimer?.cancel();
        _appliedAnime4kWidth = null;
        _appliedAnime4kHeight = null;
        await platform.setProperty('hwdec', 'auto');
        await platform.setProperty('vf', '');
        await platform.setProperty('glsl-shaders', '');
        _activeUpscalerMode = 'off';
        _appliedVsrFilter = '';
        await _controller.setSize(width: null, height: null);
      }
    }

    _upscalerStatusLabel = VideoUpscaleService.instance.upscalerStatusLabel(
      mode: _activeUpscalerMode,
      vsrScaleFactor: _vsrScaleFactor,
      anime4kPreset: _anime4kPreset,
      gpuInfo: gpuInfo,
      videoHeight: _videoHeight,
    );

    if (mounted) {
      setState(() {});
      _emitPlaybackInfo();
    }
    return gpuInfo;
  }

  Future<void> _openMedia() async {
    if (widget.url.isEmpty) return;
    _seekDebounceTimer?.cancel();
    _queuedSeekSeconds = null;
    setState(() {
      _buffering = true;
      _scrubSeconds = null;
    });
    await _configurePlayer();
    final resumeSec = _pendingSeekSeconds;
    final startOffset = (resumeSec != null && resumeSec > 2)
        ? Duration(seconds: resumeSec.round())
        : null;
    if (startOffset == null && _player.platform is NativePlayer) {
      await (_player.platform as NativePlayer).setProperty('start', 'none');
    }
    await _player.open(
      Media(
        widget.url,
        start: startOffset,
        httpHeaders: {
          'User-Agent': deviceUserAgent,
          ...?widget.headers,
        },
      ),
      play: true,
    );
  }

  void _updateSmtc() {
    if (!Platform.isWindows) return;
    unawaited(
      WindowsMediaService.instance.updateNowPlaying(
        title: (widget.title != null && widget.title!.trim().isNotEmpty)
            ? widget.title!.trim()
            : 'AniFlix',
        subtitle: widget.qualityLabel ?? widget.streamModeLabel ?? 'AniFlix',
        playing: _playing,
        canNext: widget.onNextEpisode != null,
        canPrev: widget.onPreviousEpisode != null,
      ),
    );
  }

  void _showSkipHud(String text) {
    _skipHudTimer?.cancel();
    if (mounted) {
      setState(() => _skipHudText = text);
    }
    _skipHudTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) {
        setState(() => _skipHudText = null);
      }
    });
  }

  Future<void> _setMiniPlayer(bool enable) async {
    if (!Platform.isWindows) return;
    if (enable == _isMiniPlayer) return;
    try {
      if (enable) {
        if (_isFullscreen) {
          await _setFullscreen(false);
        }
        _preMiniMaximized = await windowManager.isMaximized();
        if (_preMiniMaximized) {
          await windowManager.unmaximize();
        } else {
          _preMiniBounds = await windowManager.getBounds();
        }
        await windowManager.setMinimumSize(const Size(360, 204));
        await windowManager.setSize(const Size(480, 270));
        await windowManager.setAlwaysOnTop(true);
        if (!mounted) return;
        setState(() => _isMiniPlayer = true);
        widget.onMiniPlayerChanged?.call(true);
      } else {
        await windowManager.setAlwaysOnTop(false);
        await windowManager.setMinimumSize(const Size(800, 580));
        if (_preMiniMaximized) {
          await windowManager.maximize();
        } else if (_preMiniBounds != null) {
          await windowManager.setBounds(_preMiniBounds!);
        }
        _preMiniBounds = null;
        _preMiniMaximized = false;
        if (!mounted) return;
        setState(() => _isMiniPlayer = false);
        widget.onMiniPlayerChanged?.call(false);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _clockTimer?.cancel();
    _seekDebounceTimer?.cancel();
    _anime4kResizeTimer?.cancel();
    _skipHudTimer?.cancel();
    WindowsMediaService.instance.clearHandlers();
    unawaited(WindowsMediaService.instance.clear());
    _controller.rect.removeListener(_onControllerRectChanged);
    _maybeEmitProgress(force: true, overrideSec: _queuedSeekSeconds);
    for (final s in _subs) {
      s.cancel();
    }
    if (_isMiniPlayer) {
      unawaited(windowManager.setAlwaysOnTop(false));
      unawaited(windowManager.setMinimumSize(const Size(800, 580)));
      if (_preMiniMaximized) {
        unawaited(windowManager.maximize());
      } else if (_preMiniBounds != null) {
        unawaited(windowManager.setBounds(_preMiniBounds!));
      }
    }
    if (_isFullscreen) {
      WindowFullscreenHelper.setFullScreen(false);
    }
    _player.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _scheduleHideControls() {
    _hideTimer?.cancel();
    if (!_playing) {
      if (!_showControls && mounted) {
        setState(() => _showControls = true);
      }
      return;
    }
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _playing && _scrubSeconds == null) {
        setState(() => _showControls = false);
      }
    });
  }

  void _revealControls() {
    if (!_showControls) {
      setState(() => _showControls = true);
    }
    _scheduleHideControls();
  }

  Future<void> _togglePlayPause() async {
    await _player.playOrPause();
    _revealControls();
  }

  Future<void> _seekBy(int deltaSeconds) async {
    final baseSec = _queuedSeekSeconds ?? _scrubSeconds?.round() ?? _position.inSeconds;
    final maxSec = _duration.inSeconds > 0 ? _duration.inSeconds : 1 << 30;
    final target = (baseSec + deltaSeconds).clamp(0, maxSec);
    _queuedSeekSeconds = target;
    setState(() => _scrubSeconds = target.toDouble());
    _revealControls();

    // Coalesce rapid keyboard/button seeks so mpv only discards and re-fetches HLS segments once.
    _seekDebounceTimer?.cancel();
    _seekDebounceTimer = Timer(const Duration(milliseconds: 180), () async {
      final queued = _queuedSeekSeconds;
      _queuedSeekSeconds = null;
      if (!mounted || queued == null) return;
      setState(() => _scrubSeconds = null);
      await _player.seek(Duration(seconds: queued));
      _maybeEmitProgress(force: true, overrideSec: queued);
    });
  }

  Future<void> _setFullscreen(bool value) async {
    if (_isFullscreen == value) return;
    setState(() => _isFullscreen = value);
    await WindowFullscreenHelper.setFullScreen(value);
    widget.onFullscreenChanged?.call(value);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _focusNode.requestFocus();
        _scheduleAnime4kOutputSizeUpdate(immediate: true);
      }
    });
    _revealControls();
  }

  void _cycleBoxFit() {
    setState(() {
      _boxFit = switch (_boxFit) {
        BoxFit.contain => BoxFit.cover,
        BoxFit.cover => BoxFit.fill,
        _ => BoxFit.contain,
      };
    });
    _scheduleAnime4kOutputSizeUpdate(immediate: true);
    _emitPlaybackInfo();
    _revealControls();
  }

  bool get _hasSubtitleFeature =>
      widget.subtitles.isNotEmpty ||
      widget.subtitleTracks.isNotEmpty ||
      widget.onPickLocalSubtitle != null;

  void _toggleSubtitles() {
    final next = !_showSubtitles;
    setState(() => _showSubtitles = next);
    widget.onShowSubtitlesChanged?.call(next);
    _revealControls();
  }

  void _openSubtitleSettings() {
    _hideTimer?.cancel();
    showSubtitleSettingsDialog(
      context,
      showSubtitles: _showSubtitles,
      onShowSubtitlesChanged: (v) {
        setState(() => _showSubtitles = v);
        widget.onShowSubtitlesChanged?.call(v);
      },
      initialSettings: _subtitleSettings,
      onSettingsChanged: (next) {
        setState(() => _subtitleSettings = next);
        widget.onSubtitleSettingsChanged?.call(next);
      },
      tracks: widget.subtitleTracks,
      activeTrackId: widget.activeSubtitleTrackId,
      onTrackChanged: widget.onSubtitleTrackChanged,
      onPickLocalSubtitle: widget.onPickLocalSubtitle,
    ).then((_) {
      if (mounted) _scheduleHideControls();
    });
  }

  Future<void> _applyAudioConfig(
    AudioEnhancementMode mode, {
    bool persist = false,
  }) async {
    final platform = _player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('af', VideoAudioService.mpvAudioFilter(mode));
      if (VideoAudioService.shouldNormalizeDownmix(mode)) {
        try {
          await platform.setProperty('audio-channels', 'stereo');
        } catch (_) {}
        try {
          await platform.setProperty('audio-normalize-downmix', 'yes');
        } catch (_) {}
      } else {
        try {
          await platform.setProperty('audio-channels', 'auto-safe');
        } catch (_) {}
        try {
          await platform.setProperty('audio-normalize-downmix', 'no');
        } catch (_) {}
      }
    }
    if (persist) {
      await DatabaseManager.instance.set(
        widget.audioProfilePrefKey,
        VideoAudioService.serializeMode(mode),
      );
    }
    _audioMode = mode;
    if (mounted) {
      setState(() {});
      _emitPlaybackInfo();
    }
  }

  Future<void> _setVolume(double value, {bool showHud = false}) async {
    final clamped = VideoAudioService.clampVolume(value);
    if (clamped > 0) {
      _lastNonZeroVolume = clamped;
    }
    await _player.setVolume(clamped);
    if (!mounted) return;
    setState(() => _volume = clamped);
    _emitPlaybackInfo();
    if (showHud) {
      _showSkipHud('Volume: ${clamped.round()}%');
    }
  }

  void _openAudioSettings() {
    _hideTimer?.cancel();
    showAudioSettingsDialog(
      context,
      initialMode: _audioMode,
      defaultMode: widget.defaultAudioMode,
      initialVolume: _volume,
      onModeChanged: (mode) => _applyAudioConfig(mode, persist: true),
      onVolumeChanged: (volume) => _setVolume(volume),
    ).then((_) {
      if (mounted) {
        _focusNode.requestFocus();
        _scheduleHideControls();
      }
    });
  }

  void _openSpeedDialog() {
    _hideTimer?.cancel();
    const speeds = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        return AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.speed),
              SizedBox(width: 10),
              Text('Kecepatan Putar'),
            ],
          ),
          content: SizedBox(
            width: 300,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final speed in speeds)
                  ListTile(
                    dense: true,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    selected: (_rate - speed).abs() < 0.001,
                    leading: Icon(
                      (_rate - speed).abs() < 0.001
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                      size: 18,
                      color: (_rate - speed).abs() < 0.001
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                    title: Text(speed == 1.0 ? '1.0x (Normal)' : '${speed}x'),
                    onTap: () {
                      _player.setRate(speed);
                      setState(() => _rate = speed);
                      _emitPlaybackInfo();
                      Navigator.of(dialogContext).pop();
                    },
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Tutup'),
            ),
          ],
        );
      },
    ).then((_) {
      if (mounted) {
        _focusNode.requestFocus();
        _scheduleHideControls();
      }
    });
  }

  void _openUpscalerSettings() {
    _hideTimer?.cancel();
    showUpscalerSettingsDialog(
      context,
      initialMode: _activeUpscalerMode,
      initialVsrScaleFactor: _vsrScaleFactor,
      initialAnime4kPreset: _anime4kPreset,
      gpuInfo: _gpuInfo,
      videoWidth: _videoWidth,
      videoHeight: _videoHeight,
      outputWidth: _outputWidth,
      outputHeight: _outputHeight,
      onApply: (mode, vsrScaleFactor, anime4kPreset) {
        return _applyUpscalerConfig(
          mode: mode,
          vsrScaleFactor: vsrScaleFactor,
          anime4kPreset: anime4kPreset,
          persist: true,
          refreshGpuInfo: true,
        );
      },
    ).then((_) {
      if (mounted) {
        _focusNode.requestFocus();
        _scheduleHideControls();
      }
    });
  }

  String _findActiveSubtitle(double sec) {
    if (!_showSubtitles || widget.subtitles.isEmpty) return '';
    final adjustedSec = sec - _subtitleSettings.delaySeconds;
    // Collect any overlapping subtitles cleanly (handles overlapping cues).
    final active = <String>[];
    for (final item in widget.subtitles) {
      if (adjustedSec >= item.startTime && adjustedSec <= item.endTime) {
        active.add(item.text);
      } else if (item.startTime > adjustedSec + 10) {
        // Items are mostly chronological; keep scanning only if close.
        break;
      }
    }
    return active.join('\n');
  }

  String _formatDuration(Duration d) {
    final total = d.inSeconds < 0 ? 0 : d.inSeconds;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.keyK) {
      _togglePlayPause();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _seekBy(-5);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _seekBy(5);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyJ) {
      _seekBy(-10);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyL) {
      _seekBy(10);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyS) {
      _seekBy(85);
      _showSkipHud('+85 detik');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyP) {
      _setMiniPlayer(!_isMiniPlayer);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF) {
      _setFullscreen(!_isFullscreen);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && _isFullscreen) {
      _setFullscreen(false);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _setVolume(_volume + 10, showHud: true);
      _revealControls();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _setVolume(_volume - 10, showHud: true);
      _revealControls();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM) {
      final next = _volume > 0
          ? 0.0
          : (_lastNonZeroVolume > 0 ? _lastNonZeroVolume : 100.0);
      _setVolume(next, showHud: true);
      _revealControls();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyA) {
      _openAudioSettings();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyI) {
      setState(() => _showInfoOverlay = !_showInfoOverlay);
      _revealControls();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyC && _hasSubtitleFeature) {
      _toggleSubtitles();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyU) {
      _openUpscalerSettings();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final currentSec = _position.inMilliseconds / 1000.0;
    final maxSec = _duration.inSeconds > 0 ? _duration.inSeconds.toDouble() : 1.0;
    final sliderSec = (_scrubSeconds ?? _position.inSeconds.toDouble()).clamp(0.0, maxSec);
    final activeSub = _findActiveSubtitle(currentSec);

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: MouseRegion(
        cursor: _showControls ? SystemMouseCursors.basic : SystemMouseCursors.none,
        onHover: (event) {
          if (_lastHoverPosition == null ||
              (event.position - _lastHoverPosition!).distance > 1.0) {
            _lastHoverPosition = event.position;
            _revealControls();
          }
        },
        onEnter: (event) {
          _lastHoverPosition = event.position;
          _revealControls();
        },
        onExit: (_) {
          _lastHoverPosition = null;
        },
        child: Container(
          color: Colors.black,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final dpr = MediaQuery.devicePixelRatioOf(context);
                    final w = constraints.maxWidth;
                    final h = constraints.maxHeight;
                    if (w != _viewportLogicalWidth ||
                        h != _viewportLogicalHeight ||
                        dpr != _devicePixelRatio) {
                      _viewportLogicalWidth = w;
                      _viewportLogicalHeight = h;
                      _devicePixelRatio = dpr;
                      if (_activeUpscalerMode == 'anime4k') {
                        _scheduleAnime4kOutputSizeUpdate();
                      }
                    }
                    return Video(
                      controller: _controller,
                      fit: _boxFit,
                      filterQuality: FilterQuality.medium,
                      controls: NoVideoControls,
                    );
                  },
                ),
              ),
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () {
                    _focusNode.requestFocus();
                    _togglePlayPause();
                  },
                  onDoubleTap: () => _setFullscreen(!_isFullscreen),
                  onLongPressStart: (_) {
                    _preHoldRate = _rate;
                    _player.setRate(2.0);
                    setState(() => _isHold2x = true);
                  },
                  onLongPressEnd: (_) {
                    _player.setRate(_preHoldRate);
                    setState(() => _isHold2x = false);
                  },
                ),
              ),
              if (_buffering)
                const Center(
                  child: CircularProgressIndicator(color: Colors.white),
                ),
              if (_isHold2x || _skipHudText != null)
                Positioned(
                  top: 20,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      _isHold2x ? '2.0x Speed' : _skipHudText!,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              if (_isFullscreen && _showBatteryTime)
                Positioned(
                  top: 14,
                  right: 18,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _batteryLevel != null ? '$_timeNow • $_batteryLevel%' : _timeNow,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              if (_showInfoOverlay)
                Positioned(
                  top: 56,
                  left: 16,
                  child: IgnorePointer(
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 340),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: DefaultTextStyle(
                        style: const TextStyle(color: Colors.white, fontSize: 12, height: 1.4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              'Info Pemutaran',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Dimensi Video: ${(_videoWidth != null && _videoHeight != null && _videoWidth! > 0) ? '${_videoWidth}x$_videoHeight${(_outputWidth != null && _outputHeight != null && (_outputWidth != _videoWidth || _outputHeight != _videoHeight)) ? ' → ${_outputWidth}x$_outputHeight' : ''}' : 'Memuat...'}',
                            ),
                            if (widget.qualityLabel != null && widget.qualityLabel!.isNotEmpty)
                              Text('Kualitas / Server: ${widget.qualityLabel}'),
                            if (widget.streamModeLabel != null &&
                                widget.streamModeLabel!.isNotEmpty)
                              Text('Mode Stream: ${widget.streamModeLabel}'),
                            Text(
                              'Posisi / Durasi: ${_formatDuration(_position)} / ${_formatDuration(_duration)}',
                            ),
                            if (_duration > _position)
                              Text('Sisa Waktu: -${_formatDuration(_duration - _position)}'),
                            Text('Buffer: ${_formatDuration(_buffer)}'),
                            Text('Kecepatan: ${_rate}x • Volume: ${_volume.round()}%'),
                            Text('Mode Skala: ${_boxFit.name}'),
                            Text('Upscaler: $_upscalerStatusLabel'),
                            Text('Audio: ${VideoAudioService.modeLabel(_audioMode)}'),
                            if (widget.subtitles.isNotEmpty)
                              Text(
                                'Subtitle: ${widget.subtitles.length} baris (${_showSubtitles ? 'ON' : 'OFF'}${_subtitleSettings.delaySeconds != 0 ? ', delay ${_subtitleSettings.delaySeconds > 0 ? '+' : ''}${_subtitleSettings.delaySeconds.toStringAsFixed(1)}d' : ''})',
                              ),
                            if ((Uri.tryParse(widget.url)?.host ?? '').isNotEmpty)
                              Text(
                                'Host: ${Uri.tryParse(widget.url)!.host}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              if (activeSub.isNotEmpty)
                Positioned(
                  left: 24,
                  right: 24,
                  bottom: _showControls
                      ? (_subtitleSettings.bottomMargin + 72)
                      : _subtitleSettings.bottomMargin,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(
                          alpha: _subtitleSettings.backgroundOpacity,
                        ),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        activeSub,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: _subtitleSettings.textColor,
                          fontSize: _subtitleSettings.fontSize,
                          height: 1.3,
                          fontWeight: _subtitleSettings.isBold
                              ? FontWeight.w600
                              : FontWeight.normal,
                          shadows: _subtitleSettings.hasShadowOutline
                              ? const [
                                  Shadow(color: Colors.black, blurRadius: 4),
                                  Shadow(
                                    color: Colors.black,
                                    offset: Offset(1, 1),
                                    blurRadius: 2,
                                  ),
                                ]
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
              if (_showControls)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.black87, Colors.transparent],
                      ),
                    ),
                    child: Row(
                      children: [
                        if (_isFullscreen)
                          IconButton(
                            icon: const Icon(Icons.fullscreen_exit, color: Colors.white),
                            onPressed: () => _setFullscreen(false),
                          ),
                        if (widget.title != null)
                          Expanded(
                            child: Text(
                              widget.title!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 15,
                              ),
                            ),
                          )
                        else
                          const Spacer(),
                        if (widget.qualityLabel != null && widget.qualityLabel!.isNotEmpty)
                          Container(
                            margin: const EdgeInsets.only(left: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              widget.qualityLabel!,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        if (widget.streamModeLabel != null && widget.streamModeLabel!.isNotEmpty)
                          Container(
                            margin: const EdgeInsets.only(left: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              widget.streamModeLabel!,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        IconButton(
                          tooltip: _showInfoOverlay ? 'Sembunyikan Info (I)' : 'Info Video (I)',
                          icon: Icon(
                            _showInfoOverlay ? Icons.info : Icons.info_outline,
                            color: Colors.white,
                            size: 20,
                          ),
                          onPressed: () {
                            setState(() => _showInfoOverlay = !_showInfoOverlay);
                            _revealControls();
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              if (_showControls)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Colors.black87, Colors.transparent],
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                          ),
                          child: Slider(
                            value: sliderSec,
                            secondaryTrackValue:
                                _buffer.inSeconds.toDouble().clamp(0.0, maxSec),
                            min: 0,
                            max: maxSec,
                            activeColor: Theme.of(context).colorScheme.primary,
                            secondaryActiveColor: Colors.white54,
                            inactiveColor: Colors.white30,
                            onChanged: (v) {
                              _seekDebounceTimer?.cancel();
                              _queuedSeekSeconds = null;
                              setState(() => _scrubSeconds = v);
                            },
                            onChangeEnd: (v) async {
                              _seekDebounceTimer?.cancel();
                              _queuedSeekSeconds = null;
                              setState(() => _scrubSeconds = null);
                              final targetSec = v.round();
                              await _player.seek(Duration(seconds: targetSec));
                              _maybeEmitProgress(force: true, overrideSec: targetSec);
                              _scheduleHideControls();
                            },
                          ),
                        ),
                        Row(
                          children: [
                            IconButton(
                              tooltip: _playing ? 'Jeda (Space)' : 'Putar (Space)',
                              icon: Icon(
                                _playing ? Icons.pause : Icons.play_arrow,
                                color: Colors.white,
                              ),
                              onPressed: _togglePlayPause,
                            ),
                            IconButton(
                              tooltip: 'Mundur 10d (J)',
                              icon: const Icon(Icons.replay_10, color: Colors.white),
                              onPressed: () => _seekBy(-10),
                            ),
                            IconButton(
                              tooltip: 'Maju 10d (L)',
                              icon: const Icon(Icons.forward_10, color: Colors.white),
                              onPressed: () => _seekBy(10),
                            ),
                            Tooltip(
                              message: 'Lewati Intro +85d (S)',
                              child: InkWell(
                                borderRadius: BorderRadius.circular(6),
                                onTap: () {
                                  _seekBy(85);
                                  _showSkipHud('+85 detik');
                                },
                                child: Container(
                                  margin: const EdgeInsets.symmetric(horizontal: 4),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.fast_forward_rounded,
                                        color: Colors.white,
                                        size: 16,
                                      ),
                                      SizedBox(width: 2),
                                      Text(
                                        '+85d',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: _volume > 0 ? 'Bisukan (M)' : 'Suarakan (M)',
                              icon: Icon(
                                _volume == 0
                                    ? Icons.volume_off
                                    : (_volume < 50
                                        ? Icons.volume_down
                                        : Icons.volume_up),
                                color: Colors.white,
                                size: 20,
                              ),
                              onPressed: () {
                                final next = _volume > 0
                                    ? 0.0
                                    : (_lastNonZeroVolume > 0
                                        ? _lastNonZeroVolume
                                        : 100.0);
                                _setVolume(next);
                              },
                            ),
                            SizedBox(
                              width: 96,
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 3,
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 5.5,
                                  ),
                                  overlayShape: const RoundSliderOverlayShape(
                                    overlayRadius: 10,
                                  ),
                                ),
                                child: Slider(
                                  padding: EdgeInsets.zero,
                                  value: _volume,
                                  min: VideoAudioService.minVolume,
                                  max: VideoAudioService.maxVolume,
                                  activeColor: _volume > 100
                                      ? Colors.amberAccent
                                      : Colors.white,
                                  inactiveColor: Colors.white30,
                                  onChanged: (v) => _setVolume(v),
                                ),
                              ),
                            ),
                            if (_volume > 100) ...[
                              const SizedBox(width: 6),
                              Text(
                                '${_volume.round()}%',
                                style: const TextStyle(
                                  color: Colors.amberAccent,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                            const SizedBox(width: 10),
                            Text(
                              _duration > Duration.zero
                                  ? '${_formatDuration(_position)} / ${_formatDuration(_duration)} (-${_formatDuration(_duration - _position)})'
                                  : '${_formatDuration(_position)} / ${_formatDuration(_duration)}',
                              style: const TextStyle(color: Colors.white, fontSize: 12),
                            ),
                            const Spacer(),
                            if (_hasSubtitleFeature)
                              IconButton(
                                tooltip: 'Pengaturan Subtitle (C untuk ON/OFF)',
                                icon: Icon(
                                  _showSubtitles
                                      ? Icons.subtitles_outlined
                                      : Icons.subtitles_off_outlined,
                                  color: _showSubtitles ? Colors.white : Colors.white54,
                                ),
                                onPressed: _openSubtitleSettings,
                              ),
                            PopupMenuButton<String>(
                              tooltip: 'Pengaturan Pemutar',
                              onOpened: () => _hideTimer?.cancel(),
                              onCanceled: _scheduleHideControls,
                              onSelected: (choice) {
                                switch (choice) {
                                  case 'audio':
                                    _openAudioSettings();
                                    break;
                                  case 'speed':
                                    _openSpeedDialog();
                                    break;
                                  case 'upscaler':
                                    _openUpscalerSettings();
                                    break;
                                  case 'scale':
                                    _cycleBoxFit();
                                    break;
                                }
                              },
                              itemBuilder: (menuContext) {
                                final menuTheme = Theme.of(menuContext);
                                PopupMenuItem<String> buildItem({
                                  required String value,
                                  required IconData icon,
                                  required String title,
                                  required String subtitle,
                                  bool active = false,
                                }) {
                                  return PopupMenuItem<String>(
                                    value: value,
                                    child: Row(
                                      children: [
                                        Icon(
                                          icon,
                                          size: 20,
                                          color: active
                                              ? menuTheme.colorScheme.primary
                                              : menuTheme.colorScheme.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Text(
                                            title,
                                            style: menuTheme.textTheme.bodyMedium,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Text(
                                          subtitle,
                                          style: menuTheme.textTheme.bodySmall?.copyWith(
                                            color: active
                                                ? menuTheme.colorScheme.primary
                                                : menuTheme.colorScheme.onSurfaceVariant,
                                            fontWeight: active
                                                ? FontWeight.w600
                                                : FontWeight.normal,
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }

                                return [
                                  buildItem(
                                    value: 'audio',
                                    icon: Icons.graphic_eq,
                                    title: 'Audio & Boost',
                                    subtitle: VideoAudioService.modeLabel(_audioMode),
                                    active: _audioMode != AudioEnhancementMode.off ||
                                        _volume > 100,
                                  ),
                                  buildItem(
                                    value: 'speed',
                                    icon: Icons.speed,
                                    title: 'Kecepatan Putar',
                                    subtitle: '${_rate}x',
                                    active: (_rate - 1.0).abs() > 0.001,
                                  ),
                                  buildItem(
                                    value: 'upscaler',
                                    icon: Icons.auto_awesome_outlined,
                                    title: 'Upscaling Video',
                                    subtitle: _upscalerStatusLabel,
                                    active: _activeUpscalerMode != 'off',
                                  ),
                                  buildItem(
                                    value: 'scale',
                                    icon: Icons.aspect_ratio,
                                    title: 'Mode Skala',
                                    subtitle: _boxFit.name,
                                    active: _boxFit != BoxFit.contain,
                                  ),
                                ];
                              },
                              icon: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  const Icon(
                                    Icons.settings_outlined,
                                    color: Colors.white,
                                  ),
                                  if (_audioMode != AudioEnhancementMode.off ||
                                      _activeUpscalerMode != 'off' ||
                                      (_rate - 1.0).abs() > 0.001)
                                    Positioned(
                                      top: -1,
                                      right: -1,
                                      child: Container(
                                        width: 6,
                                        height: 6,
                                        decoration: const BoxDecoration(
                                          color: Colors.amberAccent,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (Platform.isWindows)
                              IconButton(
                                tooltip: _isMiniPlayer
                                    ? 'Keluar Mini-Player (P)'
                                    : 'Mini-Player / Always on Top (P)',
                                icon: Icon(
                                  Icons.picture_in_picture_alt_rounded,
                                  color: _isMiniPlayer ? Colors.amberAccent : Colors.white,
                                ),
                                onPressed: () => _setMiniPlayer(!_isMiniPlayer),
                              ),
                            IconButton(
                              tooltip: _isFullscreen ? 'Keluar Fullscreen (F)' : 'Fullscreen (F)',
                              icon: Icon(
                                _isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                                color: Colors.white,
                              ),
                              onPressed: () => _setFullscreen(!_isFullscreen),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

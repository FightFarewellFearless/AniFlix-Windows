import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Metadata for a single Windows DXGI graphics adapter.
class GpuAdapterInfo {
  final String name;
  final int vendorId;
  final int dedicatedMemoryMb;
  final bool isSoftware;
  final bool isNvidia;
  final bool isRtx;
  final bool isPrimary;

  const GpuAdapterInfo({
    required this.name,
    required this.vendorId,
    required this.dedicatedMemoryMb,
    required this.isSoftware,
    required this.isNvidia,
    required this.isRtx,
    required this.isPrimary,
  });

  factory GpuAdapterInfo.fromMap(Map<Object?, Object?> map) {
    return GpuAdapterInfo(
      name: (map['name'] as String?) ?? '',
      vendorId: (map['vendorId'] as num?)?.toInt() ?? 0,
      dedicatedMemoryMb: (map['dedicatedMemoryMb'] as num?)?.toInt() ?? 0,
      isSoftware: (map['isSoftware'] as bool?) ?? false,
      isNvidia: (map['isNvidia'] as bool?) ?? false,
      isRtx: (map['isRtx'] as bool?) ?? false,
      isPrimary: (map['isPrimary'] as bool?) ?? false,
    );
  }
}

/// Summary of detected GPUs and Windows graphics preference for AniFlix.
class GpuInfo {
  final List<GpuAdapterInfo> adapters;
  final bool hasNvidiaRtx;
  final String rtxAdapterName;
  final String primaryAdapterName;
  final bool isRunningOnRtx;
  final bool isHybridGpu;
  final String gpuPreference;
  final String exePath;

  const GpuInfo({
    required this.adapters,
    required this.hasNvidiaRtx,
    required this.rtxAdapterName,
    required this.primaryAdapterName,
    required this.isRunningOnRtx,
    required this.isHybridGpu,
    required this.gpuPreference,
    required this.exePath,
  });

  static const GpuInfo unsupported = GpuInfo(
    adapters: [],
    hasNvidiaRtx: false,
    rtxAdapterName: '',
    primaryAdapterName: '',
    isRunningOnRtx: false,
    isHybridGpu: false,
    gpuPreference: 'default',
    exePath: '',
  );

  factory GpuInfo.fromMap(Map<Object?, Object?> map) {
    final rawAdapters = map['adapters'] as List<Object?>? ?? const [];
    final adapters = rawAdapters
        .whereType<Map<Object?, Object?>>()
        .map(GpuAdapterInfo.fromMap)
        .toList();
    return GpuInfo(
      adapters: adapters,
      hasNvidiaRtx: (map['hasNvidiaRtx'] as bool?) ?? false,
      rtxAdapterName: (map['rtxAdapterName'] as String?) ?? '',
      primaryAdapterName: (map['primaryAdapterName'] as String?) ?? '',
      isRunningOnRtx: (map['isRunningOnRtx'] as bool?) ?? false,
      isHybridGpu: (map['isHybridGpu'] as bool?) ?? false,
      gpuPreference: (map['gpuPreference'] as String?) ?? 'default',
      exePath: (map['exePath'] as String?) ?? '',
    );
  }
}

/// Manages Windows GPU detection/switching for NVIDIA RTX VSR and Anime4K shader presets.
class VideoUpscaleService {
  VideoUpscaleService._();
  static final VideoUpscaleService instance = VideoUpscaleService._();

  static const MethodChannel _channel = MethodChannel('aniflix/gpu');

  static const List<String> allShaderFiles = [
    'Anime4K_Clamp_Highlights.glsl',
    'Anime4K_Restore_CNN_M.glsl',
    'Anime4K_Restore_CNN_VL.glsl',
    'Anime4K_Restore_CNN_Soft_M.glsl',
    'Anime4K_Restore_CNN_Soft_VL.glsl',
    'Anime4K_Upscale_CNN_x2_S.glsl',
    'Anime4K_Upscale_CNN_x2_M.glsl',
    'Anime4K_Upscale_CNN_x2_VL.glsl',
    'Anime4K_Upscale_Denoise_CNN_x2_M.glsl',
    'Anime4K_Upscale_Denoise_CNN_x2_VL.glsl',
    'Anime4K_AutoDownscalePre_x2.glsl',
    'Anime4K_AutoDownscalePre_x4.glsl',
  ];

  static const Map<String, List<String>> _anime4kPresets = {
    'mode_a_fast': [
      'Anime4K_Clamp_Highlights.glsl',
      'Anime4K_Restore_CNN_M.glsl',
      'Anime4K_Upscale_CNN_x2_M.glsl',
      'Anime4K_AutoDownscalePre_x2.glsl',
      'Anime4K_AutoDownscalePre_x4.glsl',
      'Anime4K_Upscale_CNN_x2_S.glsl',
    ],
    'mode_b_fast': [
      'Anime4K_Clamp_Highlights.glsl',
      'Anime4K_Restore_CNN_Soft_M.glsl',
      'Anime4K_Upscale_CNN_x2_M.glsl',
      'Anime4K_AutoDownscalePre_x2.glsl',
      'Anime4K_AutoDownscalePre_x4.glsl',
      'Anime4K_Upscale_CNN_x2_S.glsl',
    ],
    'mode_c_fast': [
      'Anime4K_Clamp_Highlights.glsl',
      'Anime4K_Upscale_Denoise_CNN_x2_M.glsl',
      'Anime4K_AutoDownscalePre_x2.glsl',
      'Anime4K_AutoDownscalePre_x4.glsl',
      'Anime4K_Upscale_CNN_x2_S.glsl',
    ],
    'mode_a_hq': [
      'Anime4K_Clamp_Highlights.glsl',
      'Anime4K_Restore_CNN_VL.glsl',
      'Anime4K_Upscale_CNN_x2_VL.glsl',
      'Anime4K_AutoDownscalePre_x2.glsl',
      'Anime4K_AutoDownscalePre_x4.glsl',
      'Anime4K_Upscale_CNN_x2_M.glsl',
    ],
    'mode_b_hq': [
      'Anime4K_Clamp_Highlights.glsl',
      'Anime4K_Restore_CNN_Soft_VL.glsl',
      'Anime4K_Upscale_CNN_x2_VL.glsl',
      'Anime4K_AutoDownscalePre_x2.glsl',
      'Anime4K_AutoDownscalePre_x4.glsl',
      'Anime4K_Upscale_CNN_x2_M.glsl',
    ],
    'mode_c_hq': [
      'Anime4K_Clamp_Highlights.glsl',
      'Anime4K_Upscale_Denoise_CNN_x2_VL.glsl',
      'Anime4K_AutoDownscalePre_x2.glsl',
      'Anime4K_AutoDownscalePre_x4.glsl',
      'Anime4K_Upscale_CNN_x2_M.glsl',
    ],
  };

  GpuInfo? _cachedGpuInfo;
  String? _cachedShaderDir;

  /// Queries Windows DXGI adapters and the current High-Performance GPU registry setting.
  Future<GpuInfo> getGpuInfo({bool forceRefresh = false}) async {
    if (!Platform.isWindows) {
      return GpuInfo.unsupported;
    }
    if (!forceRefresh && _cachedGpuInfo != null) {
      return _cachedGpuInfo!;
    }
    try {
      final result =
          await _channel.invokeMethod<Map<Object?, Object?>>('getGpuInfo');
      if (result == null) {
        return GpuInfo.unsupported;
      }
      _cachedGpuInfo = GpuInfo.fromMap(result);
      return _cachedGpuInfo!;
    } catch (_) {
      return GpuInfo.unsupported;
    }
  }

  /// Sets or clears Windows High-Performance GPU preference for this executable.
  Future<bool> setHighPerformanceGpu(bool enable) async {
    if (!Platform.isWindows) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'setHighPerformanceGpu',
        {'enable': enable},
      );
      await getGpuInfo(forceRefresh: true);
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Relaunches AniFlix so a newly written Windows GPU preference takes effect.
  Future<bool> restartApp() async {
    if (!Platform.isWindows) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('restartApp');
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Keeps Windows GPU preference aligned with the active upscaling mode when auto-switch is enabled.
  Future<void> syncWindowsGpuPreference({
    required String mode,
    required bool autoSwitchGpu,
  }) async {
    if (!Platform.isWindows) return;
    final info = await getGpuInfo(forceRefresh: true);
    if (!autoSwitchGpu || !info.hasNvidiaRtx) {
      return;
    }
    if (mode == 'nvidia_vsr') {
      if (info.gpuPreference != 'high_performance') {
        await setHighPerformanceGpu(true);
      }
    } else if (info.gpuPreference == 'high_performance') {
      await setHighPerformanceGpu(false);
    }
    await getGpuInfo(forceRefresh: true);
  }

  /// Extracts bundled Anime4K GLSL shaders to application support storage and returns their folder path.
  Future<String> ensureAnime4kShaders() async {
    if (_cachedShaderDir != null && await Directory(_cachedShaderDir!).exists()) {
      return _cachedShaderDir!;
    }
    final supportDir = await getApplicationSupportDirectory();
    final targetDir = Directory(p.join(supportDir.path, 'shaders', 'anime4k'));
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    for (final fileName in allShaderFiles) {
      final outFile = File(p.join(targetDir.path, fileName));
      final exists = await outFile.exists();
      final size = exists ? await outFile.length() : 0;
      if (!exists || size == 0) {
        final content =
            await rootBundle.loadString('assets/shaders/anime4k/$fileName');
        await outFile.writeAsString(content, flush: true);
      }
    }

    _cachedShaderDir = targetDir.path;
    return targetDir.path;
  }

  /// Builds the semicolon-separated libmpv `glsl-shaders` file list for [preset].
  Future<String> buildAnime4kShaderList(String preset) async {
    final shaderDir = await ensureAnime4kShaders();
    final files =
        _anime4kPresets[preset] ?? _anime4kPresets['mode_a_fast']!;
    return files
        .map((name) => p.join(shaderDir, name).replaceAll('\\', '/'))
        .join(';');
  }

  /// Builds the libmpv `vf` filter string for NVIDIA RTX Video Super Resolution.
  String buildVsrFilter({required String scaleFactor, int? videoHeight}) {
    switch (scaleFactor) {
      case '1.5':
        return 'd3d11vpp=scale=1.5:scaling-mode=nvidia';
      case '2.0':
        return 'd3d11vpp=scale=2:scaling-mode=nvidia';
      case 'auto':
      default:
        if (videoHeight == null || videoHeight <= 720) {
          return 'd3d11vpp=scale=2:scaling-mode=nvidia';
        }
        if (videoHeight <= 1080) {
          return 'd3d11vpp=scale=1.5:scaling-mode=nvidia';
        }
        return '';
    }
  }

  /// Computes the target OpenGL FBO / D3D11 texture dimensions for Anime4K.
  ///
  /// Preserves the video's display aspect ratio while sizing `OUTPUT` to the
  /// physical display viewport (and guaranteeing `OUTPUT / MAIN > 1.200` for
  /// sub-HD streams and Mode C presets so libmpv executes Anime4K upscale hooks).
  ({int width, int height})? computeAnime4kTargetSize({
    required int? videoWidth,
    required int? videoHeight,
    required double viewportLogicalWidth,
    required double viewportLogicalHeight,
    required double devicePixelRatio,
    required String preset,
    bool coverOrFill = false,
  }) {
    if (videoWidth == null ||
        videoHeight == null ||
        videoWidth <= 0 ||
        videoHeight <= 0) {
      return null;
    }

    final dpr = (devicePixelRatio.isFinite && devicePixelRatio > 0)
        ? devicePixelRatio
        : 1.0;
    final vpW = (viewportLogicalWidth.isFinite && viewportLogicalWidth > 0)
        ? viewportLogicalWidth * dpr
        : 0.0;
    final vpH = (viewportLogicalHeight.isFinite && viewportLogicalHeight > 0)
        ? viewportLogicalHeight * dpr
        : 0.0;

    double vpScale = 1.0;
    if (vpW > 0 && vpH > 0) {
      final sx = vpW / videoWidth;
      final sy = vpH / videoHeight;
      vpScale = coverOrFill ? math.max(sx, sy) : math.min(sx, sy);
    }

    final bool isModeC = preset.startsWith('mode_c');
    final double minScale;
    if (videoHeight <= 720) {
      minScale = 1.5;
    } else if (isModeC) {
      minScale = 1.25;
    } else {
      minScale = 1.0;
    }

    double scale = math.max(vpScale, minScale);

    // Cap target FBO within 4K UHD (3840x2160) while keeping exact aspect ratio.
    const double maxOutW = 3840.0;
    const double maxOutH = 2160.0;
    final double maxCapScale =
        math.min(maxOutW / videoWidth, maxOutH / videoHeight);
    if (maxCapScale >= 1.0) {
      scale = math.min(scale, maxCapScale);
    } else {
      scale = 1.0;
    }

    int roundEven(double v) {
      final r = (v / 2.0).round() * 2;
      return r < 2 ? 2 : r;
    }

    int outW = roundEven(videoWidth * scale);
    int outH = roundEven(videoHeight * scale);

    if (scale > 1.205) {
      final minStrictW = roundEven(videoWidth * 1.22 + 1.0);
      final minStrictH = roundEven(videoHeight * 1.22 + 1.0);
      if (outW < minStrictW) outW = minStrictW;
      if (outH < minStrictH) outH = minStrictH;
    }

    return (width: outW, height: outH);
  }

  /// Human-readable label for an Anime4K preset key.
  String anime4kPresetLabel(String preset) {
    switch (preset) {
      case 'mode_a_fast':
        return 'Mode A (Fast) - Tajam (1080p/720p bersih)';
      case 'mode_b_fast':
        return 'Mode B (Fast) - Halus (720p downscaled)';
      case 'mode_c_fast':
        return 'Mode C (Fast) - Denoise (480p / bitrate rendah)';
      case 'mode_a_hq':
        return 'Mode A (HQ) - Tajam Maksimal (GPU kuat)';
      case 'mode_b_hq':
        return 'Mode B (HQ) - Halus Maksimal (GPU kuat)';
      case 'mode_c_hq':
        return 'Mode C (HQ) - Denoise Maksimal (GPU kuat)';
      default:
        return 'Mode A (Fast)';
    }
  }

  /// Short Anime4K preset name for compact overlays.
  String anime4kShortLabel(String preset) {
    switch (preset) {
      case 'mode_a_fast':
        return 'Mode A Fast';
      case 'mode_b_fast':
        return 'Mode B Fast';
      case 'mode_c_fast':
        return 'Mode C Fast';
      case 'mode_a_hq':
        return 'Mode A HQ';
      case 'mode_b_hq':
        return 'Mode B HQ';
      case 'mode_c_hq':
        return 'Mode C HQ';
      default:
        return 'Mode A Fast';
    }
  }

  /// Human-readable label for a VSR scale factor key.
  String vsrScaleLabel(String scaleFactor) {
    switch (scaleFactor) {
      case '1.5':
        return '1.5x';
      case '2.0':
        return '2.0x';
      case 'auto':
      default:
        return 'Otomatis (≤720p: 2x, 1080p: 1.5x)';
    }
  }

  /// Builds a concise status label for the player info overlay.
  String upscalerStatusLabel({
    required String mode,
    required String vsrScaleFactor,
    required String anime4kPreset,
    required GpuInfo gpuInfo,
    int? videoHeight,
  }) {
    if (mode == 'nvidia_vsr' && gpuInfo.hasNvidiaRtx) {
      if (!gpuInfo.isRunningOnRtx) {
        return 'NVIDIA RTX VSR (Perlu Restart ke RTX)';
      }
      final String scaleText;
      if (vsrScaleFactor == 'auto') {
        if (videoHeight == null || videoHeight <= 720) {
          scaleText = 'Auto 2x';
        } else if (videoHeight <= 1080) {
          scaleText = 'Auto 1.5x';
        } else {
          scaleText = 'Auto Skip (>1080p)';
        }
      } else {
        scaleText = '${vsrScaleFactor}x';
      }
      return 'NVIDIA RTX VSR ($scaleText)';
    }
    if (mode == 'anime4k') {
      return 'Anime4K (${anime4kShortLabel(anime4kPreset)})';
    }
    return 'Nonaktif';
  }
}

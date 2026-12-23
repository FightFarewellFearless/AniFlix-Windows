enum AudioEnhancementMode { off, filmDialogue, nightMode }

class VideoAudioService {
  static const double minVolume = 0.0;
  static const double defaultVolume = 100.0;
  static const double maxVolume = 200.0;

  static double clampVolume(double v) =>
      v.clamp(minVolume, maxVolume).toDouble();

  static AudioEnhancementMode parseMode(
    String? raw, {
    AudioEnhancementMode fallback = AudioEnhancementMode.off,
  }) {
    switch (raw?.trim()) {
      case 'off':
        return AudioEnhancementMode.off;
      case 'film_dialogue':
        return AudioEnhancementMode.filmDialogue;
      case 'night_mode':
        return AudioEnhancementMode.nightMode;
      default:
        return fallback;
    }
  }

  static String serializeMode(AudioEnhancementMode mode) {
    switch (mode) {
      case AudioEnhancementMode.off:
        return 'off';
      case AudioEnhancementMode.filmDialogue:
        return 'film_dialogue';
      case AudioEnhancementMode.nightMode:
        return 'night_mode';
    }
  }

  static String mpvAudioFilter(AudioEnhancementMode mode) {
    switch (mode) {
      case AudioEnhancementMode.off:
        return '';
      case AudioEnhancementMode.filmDialogue:
        return 'lavfi=[dynaudnorm=f=150:g=15:p=0.9:m=10]';
      case AudioEnhancementMode.nightMode:
        return 'lavfi=[dynaudnorm=f=100:g=11:p=0.85:m=15,alimiter=limit=0.92]';
    }
  }

  static bool shouldNormalizeDownmix(AudioEnhancementMode mode) =>
      mode != AudioEnhancementMode.off;

  static String modeLabel(AudioEnhancementMode mode) {
    switch (mode) {
      case AudioEnhancementMode.off:
        return 'Normal';
      case AudioEnhancementMode.filmDialogue:
        return 'Normalisasi Film';
      case AudioEnhancementMode.nightMode:
        return 'Mode Malam';
    }
  }

  static String modeDescription(AudioEnhancementMode mode) {
    switch (mode) {
      case AudioEnhancementMode.off:
        return 'Audio asli tanpa filter tambahan.';
      case AudioEnhancementMode.filmDialogue:
        return 'Menaikkan dialog pelan dan meratakan downmix 5.1 ke stereo tanpa membuat efek keras pecah.';
      case AudioEnhancementMode.nightMode:
        return 'Kompresi lebih kuat dengan limiter agar dialog tetap jelas di volume rendah.';
    }
  }
}

import 'dart:convert';

import 'package:flutter/material.dart';

import '../services/database_manager.dart';

/// Persistent appearance and timing settings for video player subtitles.
class SubtitleSettings {
  static const String storageKey = 'subtitleSettingsV1';

  final double fontSize;
  final int textColorValue;
  final double backgroundOpacity;
  final double bottomMargin;
  final bool isBold;
  final bool hasShadowOutline;
  final double delaySeconds;

  const SubtitleSettings({
    this.fontSize = 18.0,
    this.textColorValue = 0xFFFFFFFF,
    this.backgroundOpacity = 0.68,
    this.bottomMargin = 24.0,
    this.isBold = true,
    this.hasShadowOutline = true,
    this.delaySeconds = 0.0,
  });

  Color get textColor => Color(textColorValue);

  SubtitleSettings copyWith({
    double? fontSize,
    int? textColorValue,
    double? backgroundOpacity,
    double? bottomMargin,
    bool? isBold,
    bool? hasShadowOutline,
    double? delaySeconds,
  }) {
    return SubtitleSettings(
      fontSize: (fontSize ?? this.fontSize).clamp(12.0, 40.0),
      textColorValue: textColorValue ?? this.textColorValue,
      backgroundOpacity: (backgroundOpacity ?? this.backgroundOpacity).clamp(0.0, 1.0),
      bottomMargin: (bottomMargin ?? this.bottomMargin).clamp(8.0, 160.0),
      isBold: isBold ?? this.isBold,
      hasShadowOutline: hasShadowOutline ?? this.hasShadowOutline,
      delaySeconds: (delaySeconds ?? this.delaySeconds).clamp(-30.0, 30.0),
    );
  }

  Map<String, dynamic> toJson() => {
        'fontSize': fontSize,
        'textColorValue': textColorValue,
        'backgroundOpacity': backgroundOpacity,
        'bottomMargin': bottomMargin,
        'isBold': isBold,
        'hasShadowOutline': hasShadowOutline,
      };

  factory SubtitleSettings.fromJson(Map<String, dynamic> json) {
    return const SubtitleSettings().copyWith(
      fontSize: (json['fontSize'] as num?)?.toDouble(),
      textColorValue: (json['textColorValue'] as num?)?.toInt(),
      backgroundOpacity: (json['backgroundOpacity'] as num?)?.toDouble(),
      bottomMargin: (json['bottomMargin'] as num?)?.toDouble(),
      isBold: json['isBold'] as bool?,
      hasShadowOutline: json['hasShadowOutline'] as bool?,
    );
  }

  static SubtitleSettings loadSync() {
    try {
      final raw = DatabaseManager.instance.getSync(storageKey);
      if (raw == null || raw.isEmpty) return const SubtitleSettings();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return SubtitleSettings.fromJson(decoded);
      }
    } catch (_) {}
    return const SubtitleSettings();
  }

  Future<void> save() async {
    try {
      await DatabaseManager.instance.set(storageKey, jsonEncode(toJson()));
    } catch (_) {}
  }

  static const List<({String label, int colorValue})> colorPresets = [
    (label: 'Putih', colorValue: 0xFFFFFFFF),
    (label: 'Kuning', colorValue: 0xFFFFEB3B),
    (label: 'Cyan', colorValue: 0xFF4DD0E1),
    (label: 'Hijau', colorValue: 0xFF81C784),
  ];
}

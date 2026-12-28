import 'dart:convert';

class WatermarkConfig {
  const WatermarkConfig({
    this.enabled = false,
    this.text = 'CONFIDENTIAL',
    this.fontSize = 36,
    this.colorValue = 0xFF00897B,
    this.opacity = 0.25,
    this.rotationDeg = -30,
    this.tiled = true,
  });

  final bool enabled;
  final String text;
  final double fontSize;
  final int colorValue;
  final double opacity;
  final double rotationDeg;
  final bool tiled;

  WatermarkConfig copyWith({
    bool? enabled,
    String? text,
    double? fontSize,
    int? colorValue,
    double? opacity,
    double? rotationDeg,
    bool? tiled,
  }) {
    return WatermarkConfig(
      enabled: enabled ?? this.enabled,
      text: text ?? this.text,
      fontSize: fontSize ?? this.fontSize,
      colorValue: colorValue ?? this.colorValue,
      opacity: opacity ?? this.opacity,
      rotationDeg: rotationDeg ?? this.rotationDeg,
      tiled: tiled ?? this.tiled,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'text': text,
        'fontSize': fontSize,
        'colorValue': colorValue,
        'opacity': opacity,
        'rotationDeg': rotationDeg,
        'tiled': tiled,
      };

  factory WatermarkConfig.fromJson(Map<String, dynamic> json) {
    return WatermarkConfig(
      enabled: json['enabled'] as bool? ?? false,
      text: json['text'] as String? ?? 'CONFIDENTIAL',
      fontSize: (json['fontSize'] as num?)?.toDouble() ?? 36,
      colorValue: json['colorValue'] as int? ?? 0xFF00897B,
      opacity: (json['opacity'] as num?)?.toDouble() ?? 0.25,
      rotationDeg: (json['rotationDeg'] as num?)?.toDouble() ?? -30,
      tiled: json['tiled'] as bool? ?? true,
    );
  }

  String encode() => jsonEncode(toJson());

  factory WatermarkConfig.decode(String? raw) {
    if (raw == null || raw.isEmpty) return const WatermarkConfig();
    try {
      return WatermarkConfig.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const WatermarkConfig();
    }
  }
}

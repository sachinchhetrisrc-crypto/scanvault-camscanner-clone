import 'dart:convert';
import 'dart:ui';

enum AnnotationType {
  pen,
  highlighter,
  mosaic,
  solidRedact,
  text,
  stamp,
  signature,
}

/// Normalized coordinates (0.0..1.0 relative to page width/height) so
/// annotations scale identically across preview and high-res baked output.
class AnnotationItem {
  const AnnotationItem({
    required this.id,
    required this.type,
    this.points = const [],
    this.colorValue = 0xFF1E1E1E,
    this.strokeWidth = 0.006,
    this.opacity = 1.0,
    this.text,
    this.fontSize = 0.032,
    this.position = Offset.zero,
    this.scale = 0.3,
    this.rotation = 0.0,
    this.signaturePath,
  });

  final String id;
  final AnnotationType type;
  final List<Offset> points;
  final int colorValue;
  final double strokeWidth;
  final double opacity;
  final String? text;
  final double fontSize;
  final Offset position;
  final double scale;
  final double rotation;
  final String? signaturePath;

  AnnotationItem copyWith({
    String? id,
    AnnotationType? type,
    List<Offset>? points,
    int? colorValue,
    double? strokeWidth,
    double? opacity,
    String? text,
    double? fontSize,
    Offset? position,
    double? scale,
    double? rotation,
    String? signaturePath,
  }) {
    return AnnotationItem(
      id: id ?? this.id,
      type: type ?? this.type,
      points: points ?? this.points,
      colorValue: colorValue ?? this.colorValue,
      strokeWidth: strokeWidth ?? this.strokeWidth,
      opacity: opacity ?? this.opacity,
      text: text ?? this.text,
      fontSize: fontSize ?? this.fontSize,
      position: position ?? this.position,
      scale: scale ?? this.scale,
      rotation: rotation ?? this.rotation,
      signaturePath: signaturePath ?? this.signaturePath,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'points': points.map((p) => [p.dx, p.dy]).toList(),
        'colorValue': colorValue,
        'strokeWidth': strokeWidth,
        'opacity': opacity,
        'text': text,
        'fontSize': fontSize,
        'position': [position.dx, position.dy],
        'scale': scale,
        'rotation': rotation,
        'signaturePath': signaturePath,
      };

  factory AnnotationItem.fromJson(Map<String, dynamic> json) {
    final pts = (json['points'] as List<dynamic>? ?? const [])
        .map((e) {
          final pair = e as List<dynamic>;
          return Offset(
            (pair[0] as num).toDouble(),
            (pair[1] as num).toDouble(),
          );
        })
        .toList();
    final posList = json['position'] as List<dynamic>?;
    return AnnotationItem(
      id: json['id'] as String,
      type: AnnotationType.values.firstWhere(
        (t) => t.name == json['type'],
        orElse: () => AnnotationType.pen,
      ),
      points: pts,
      colorValue: json['colorValue'] as int? ?? 0xFF1E1E1E,
      strokeWidth: (json['strokeWidth'] as num?)?.toDouble() ?? 0.006,
      opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
      text: json['text'] as String?,
      fontSize: (json['fontSize'] as num?)?.toDouble() ?? 0.032,
      position: posList == null
          ? Offset.zero
          : Offset(
              (posList[0] as num).toDouble(),
              (posList[1] as num).toDouble(),
            ),
      scale: (json['scale'] as num?)?.toDouble() ?? 0.3,
      rotation: (json['rotation'] as num?)?.toDouble() ?? 0.0,
      signaturePath: json['signaturePath'] as String?,
    );
  }

  static String encodeList(List<AnnotationItem> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<AnnotationItem> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => AnnotationItem.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}

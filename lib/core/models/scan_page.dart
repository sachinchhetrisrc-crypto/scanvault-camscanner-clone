import 'dart:convert';
import 'dart:ui';

import 'annotation_item.dart';
import 'watermark_config.dart';

enum DocumentFilter {
  original('Original'),
  lighten('Lighten'),
  magicColor('Magic Color'),
  cleanBook('Clean Book'),
  shadowRemoval('No Shadow'),
  grayscale('Grayscale'),
  blackAndWhite('B&W'),
  ecoHighContrast('Eco');

  const DocumentFilter(this.label);
  final String label;
}

class ScanPage {
  const ScanPage({
    required this.id,
    required this.documentId,
    required this.orderIndex,
    required this.originalPath,
    required this.processedPath,
    this.filter = DocumentFilter.magicColor,
    this.brightness = 0.0,
    this.contrast = 0.0,
    this.sharpness = 0.0,
    this.rotationQuarter = 0,
    this.deskewDegrees = 0.0,
    this.cropCorners = const [
      Offset(0, 0),
      Offset(1, 0),
      Offset(1, 1),
      Offset(0, 1),
    ],
    this.annotations = const [],
    this.watermark = const WatermarkConfig(),
    this.width = 0,
    this.height = 0,
    required this.createdAt,
  });

  final String id;
  final String documentId;
  final int orderIndex;
  final String originalPath;
  final String processedPath;
  final DocumentFilter filter;

  /// -1.0 .. 1.0
  final double brightness;

  /// -1.0 .. 1.0
  final double contrast;

  /// 0.0 .. 1.0
  final double sharpness;

  /// 0, 1, 2, 3 (x 90 degrees clockwise)
  final int rotationQuarter;

  /// -15.0 .. 15.0 degrees
  final double deskewDegrees;

  /// Ordered clockwise: Top-Left, Top-Right, Bottom-Right, Bottom-Left (0..1)
  final List<Offset> cropCorners;

  final List<AnnotationItem> annotations;
  final WatermarkConfig watermark;
  final int width;
  final int height;
  final DateTime createdAt;

  ScanPage copyWith({
    String? id,
    String? documentId,
    int? orderIndex,
    String? originalPath,
    String? processedPath,
    DocumentFilter? filter,
    double? brightness,
    double? contrast,
    double? sharpness,
    int? rotationQuarter,
    double? deskewDegrees,
    List<Offset>? cropCorners,
    List<AnnotationItem>? annotations,
    WatermarkConfig? watermark,
    int? width,
    int? height,
    DateTime? createdAt,
  }) {
    return ScanPage(
      id: id ?? this.id,
      documentId: documentId ?? this.documentId,
      orderIndex: orderIndex ?? this.orderIndex,
      originalPath: originalPath ?? this.originalPath,
      processedPath: processedPath ?? this.processedPath,
      filter: filter ?? this.filter,
      brightness: brightness ?? this.brightness,
      contrast: contrast ?? this.contrast,
      sharpness: sharpness ?? this.sharpness,
      rotationQuarter: rotationQuarter ?? this.rotationQuarter,
      deskewDegrees: deskewDegrees ?? this.deskewDegrees,
      cropCorners: cropCorners ?? this.cropCorners,
      annotations: annotations ?? this.annotations,
      watermark: watermark ?? this.watermark,
      width: width ?? this.width,
      height: height ?? this.height,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  static String encodeCorners(List<Offset> corners) =>
      jsonEncode(corners.map((c) => [c.dx, c.dy]).toList());

  static List<Offset> decodeCorners(String? raw) {
    if (raw == null || raw.isEmpty) {
      return const [Offset(0, 0), Offset(1, 0), Offset(1, 1), Offset(0, 1)];
    }
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      if (list.length != 4) {
        return const [Offset(0, 0), Offset(1, 0), Offset(1, 1), Offset(0, 1)];
      }
      return list.map((e) {
        final pair = e as List<dynamic>;
        return Offset((pair[0] as num).toDouble(), (pair[1] as num).toDouble());
      }).toList();
    } catch (_) {
      return const [Offset(0, 0), Offset(1, 0), Offset(1, 1), Offset(0, 1)];
    }
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'document_id': documentId,
        'order_index': orderIndex,
        'original_path': originalPath,
        'processed_path': processedPath,
        'filter': filter.name,
        'brightness': brightness,
        'contrast': contrast,
        'sharpness': sharpness,
        'rotation_quarter': rotationQuarter,
        'deskew_degrees': deskewDegrees,
        'crop_corners': encodeCorners(cropCorners),
        'annotations': AnnotationItem.encodeList(annotations),
        'watermark': watermark.encode(),
        'width': width,
        'height': height,
        'created_at': createdAt.toIso8601String(),
      };

  factory ScanPage.fromMap(Map<String, Object?> map) => ScanPage(
        id: map['id']! as String,
        documentId: map['document_id']! as String,
        orderIndex: map['order_index'] as int? ?? 0,
        originalPath: map['original_path']! as String,
        processedPath: map['processed_path']! as String,
        filter: DocumentFilter.values.firstWhere(
          (f) => f.name == map['filter'],
          orElse: () => DocumentFilter.magicColor,
        ),
        brightness: (map['brightness'] as num?)?.toDouble() ?? 0.0,
        contrast: (map['contrast'] as num?)?.toDouble() ?? 0.0,
        sharpness: (map['sharpness'] as num?)?.toDouble() ?? 0.0,
        rotationQuarter: map['rotation_quarter'] as int? ?? 0,
        deskewDegrees: (map['deskew_degrees'] as num?)?.toDouble() ?? 0.0,
        cropCorners: decodeCorners(map['crop_corners'] as String?),
        annotations: AnnotationItem.decodeList(map['annotations'] as String?),
        watermark: WatermarkConfig.decode(map['watermark'] as String?),
        width: map['width'] as int? ?? 0,
        height: map['height'] as int? ?? 0,
        createdAt: DateTime.parse(map['created_at']! as String),
      );
}

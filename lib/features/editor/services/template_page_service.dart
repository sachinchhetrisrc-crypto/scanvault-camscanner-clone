import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

enum NoteTemplate {
  blank('Blank', 'Pure crisp white A4 page'),
  ruled('Ruled', 'Horizontal lined notebook sheet'),
  grid('Grid', '5 mm square graph paper'),
  dotted('Dotted', 'Subtle bullet-journal dot grid');

  const NoteTemplate(this.label, this.description);
  final String label;
  final String description;
}

class TemplatePageService {
  TemplatePageService._();

  /// Generates a crisp 150-DPI A4 (1240 x 1754) JPEG page for the requested
  /// [NoteTemplate] off the UI thread.
  static Future<Uint8List> generatePageBytes(NoteTemplate template) {
    return Isolate.run(() {
      const w = 1240;
      const h = 1754;
      final canvas = img.Image(width: w, height: h);
      img.fill(canvas, color: img.ColorRgb8(255, 255, 255));

      final lineColor = img.ColorRgb8(205, 215, 224);
      final marginColor = img.ColorRgb8(232, 165, 165);

      switch (template) {
        case NoteTemplate.blank:
          break;
        case NoteTemplate.ruled:
          // Left margin line
          img.drawLine(
            canvas,
            x1: 120,
            y1: 0,
            x2: 120,
            y2: h - 1,
            color: marginColor,
            thickness: 2,
          );
          for (var y = 160; y < h - 80; y += 54) {
            img.drawLine(
              canvas,
              x1: 60,
              y1: y,
              x2: w - 60,
              y2: y,
              color: lineColor,
              thickness: 1,
            );
          }
        case NoteTemplate.grid:
          const step = 48;
          for (var x = step; x < w; x += step) {
            img.drawLine(
              canvas,
              x1: x,
              y1: 0,
              x2: x,
              y2: h - 1,
              color: lineColor,
              thickness: 1,
            );
          }
          for (var y = step; y < h; y += step) {
            img.drawLine(
              canvas,
              x1: 0,
              y1: y,
              x2: w - 1,
              y2: y,
              color: lineColor,
              thickness: 1,
            );
          }
        case NoteTemplate.dotted:
          const step = 48;
          final dotColor = img.ColorRgb8(180, 192, 204);
          for (var y = step; y < h; y += step) {
            for (var x = step; x < w; x += step) {
              img.fillCircle(canvas, x: x, y: y, radius: 3, color: dotColor);
            }
          }
      }

      return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
    });
  }
}

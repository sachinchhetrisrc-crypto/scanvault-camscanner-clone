import 'dart:convert';

enum PageSizePreset {
  a4('A4', 210, 297),
  letter('Letter', 215.9, 279.4),
  legal('Legal', 215.9, 355.6),
  businessCard('Business Card', 85.6, 54.0),
  autoFit('Auto-Fit', 0, 0);

  const PageSizePreset(this.label, this.widthMm, this.heightMm);
  final String label;
  final double widthMm;
  final double heightMm;
}

enum PageOrientation {
  portrait('Portrait'),
  landscape('Landscape');

  const PageOrientation(this.label);
  final String label;
}

/// Supported N-Up PDF sheet layouts (pages packed per exported sheet).
enum PagesPerSheet {
  one(1, '1-up', 1, 1),
  two(2, '2-up', 1, 2),
  four(4, '4-up', 2, 2),
  six(6, '6-up', 2, 3);

  const PagesPerSheet(this.count, this.label, this.cols, this.rows);
  final int count;
  final String label;
  final int cols;
  final int rows;
}

class PageSetup {
  const PageSetup({
    this.sizePreset = PageSizePreset.a4,
    this.orientation = PageOrientation.portrait,
    this.marginMm = 6.0,
    this.showPageNumbers = false,
    this.pagesPerSheet = PagesPerSheet.one,
    this.showCutGuides = false,
  });

  final PageSizePreset sizePreset;
  final PageOrientation orientation;
  final double marginMm;
  final bool showPageNumbers;
  final PagesPerSheet pagesPerSheet;
  final bool showCutGuides;

  PageSetup copyWith({
    PageSizePreset? sizePreset,
    PageOrientation? orientation,
    double? marginMm,
    bool? showPageNumbers,
    PagesPerSheet? pagesPerSheet,
    bool? showCutGuides,
  }) {
    return PageSetup(
      sizePreset: sizePreset ?? this.sizePreset,
      orientation: orientation ?? this.orientation,
      marginMm: marginMm ?? this.marginMm,
      showPageNumbers: showPageNumbers ?? this.showPageNumbers,
      pagesPerSheet: pagesPerSheet ?? this.pagesPerSheet,
      showCutGuides: showCutGuides ?? this.showCutGuides,
    );
  }

  Map<String, dynamic> toJson() => {
        'sizePreset': sizePreset.name,
        'orientation': orientation.name,
        'marginMm': marginMm,
        'showPageNumbers': showPageNumbers,
        'pagesPerSheet': pagesPerSheet.name,
        'showCutGuides': showCutGuides,
      };

  factory PageSetup.fromJson(Map<String, dynamic> json) {
    return PageSetup(
      sizePreset: PageSizePreset.values.firstWhere(
        (e) => e.name == json['sizePreset'],
        orElse: () => PageSizePreset.a4,
      ),
      orientation: PageOrientation.values.firstWhere(
        (e) => e.name == json['orientation'],
        orElse: () => PageOrientation.portrait,
      ),
      marginMm: (json['marginMm'] as num?)?.toDouble() ?? 6.0,
      showPageNumbers: json['showPageNumbers'] as bool? ?? false,
      pagesPerSheet: PagesPerSheet.values.firstWhere(
        (e) => e.name == json['pagesPerSheet'],
        orElse: () => PagesPerSheet.one,
      ),
      showCutGuides: json['showCutGuides'] as bool? ?? false,
    );
  }

  String encode() => jsonEncode(toJson());

  factory PageSetup.decode(String? raw) {
    if (raw == null || raw.isEmpty) return const PageSetup();
    try {
      return PageSetup.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const PageSetup();
    }
  }
}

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

class PageSetup {
  const PageSetup({
    this.sizePreset = PageSizePreset.a4,
    this.orientation = PageOrientation.portrait,
    this.marginMm = 6.0,
    this.showPageNumbers = false,
  });

  final PageSizePreset sizePreset;
  final PageOrientation orientation;
  final double marginMm;
  final bool showPageNumbers;

  PageSetup copyWith({
    PageSizePreset? sizePreset,
    PageOrientation? orientation,
    double? marginMm,
    bool? showPageNumbers,
  }) {
    return PageSetup(
      sizePreset: sizePreset ?? this.sizePreset,
      orientation: orientation ?? this.orientation,
      marginMm: marginMm ?? this.marginMm,
      showPageNumbers: showPageNumbers ?? this.showPageNumbers,
    );
  }

  Map<String, dynamic> toJson() => {
        'sizePreset': sizePreset.name,
        'orientation': orientation.name,
        'marginMm': marginMm,
        'showPageNumbers': showPageNumbers,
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

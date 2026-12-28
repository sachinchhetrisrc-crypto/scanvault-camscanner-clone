class QrHistoryItem {
  const QrHistoryItem({
    required this.id,
    required this.rawValue,
    required this.format,
    required this.type,
    required this.scannedAt,
  });

  final String id;
  final String rawValue;
  final String format;
  final String type; // url, wifi, contact, text
  final DateTime scannedAt;

  Map<String, Object?> toMap() => {
        'id': id,
        'raw_value': rawValue,
        'format': format,
        'type': type,
        'scanned_at': scannedAt.toIso8601String(),
      };

  factory QrHistoryItem.fromMap(Map<String, Object?> map) => QrHistoryItem(
        id: map['id']! as String,
        rawValue: map['raw_value']! as String,
        format: map['format'] as String? ?? 'QR',
        type: map['type'] as String? ?? 'text',
        scannedAt: DateTime.parse(map['scanned_at']! as String),
      );
}

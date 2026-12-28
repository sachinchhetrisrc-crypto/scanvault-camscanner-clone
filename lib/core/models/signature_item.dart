class SignatureItem {
  const SignatureItem({
    required this.id,
    required this.name,
    required this.pngPath,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String pngPath;
  final DateTime createdAt;

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'png_path': pngPath,
        'created_at': createdAt.toIso8601String(),
      };

  factory SignatureItem.fromMap(Map<String, Object?> map) => SignatureItem(
        id: map['id']! as String,
        name: map['name']! as String,
        pngPath: map['png_path']! as String,
        createdAt: DateTime.parse(map['created_at']! as String),
      );
}

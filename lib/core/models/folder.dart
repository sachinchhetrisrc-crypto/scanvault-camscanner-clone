class Folder {
  const Folder({
    required this.id,
    required this.name,
    this.parentId,
    this.isLocked = false,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String? parentId;
  final bool isLocked;
  final DateTime createdAt;

  Folder copyWith({
    String? id,
    String? name,
    String? parentId,
    bool clearParent = false,
    bool? isLocked,
    DateTime? createdAt,
  }) {
    return Folder(
      id: id ?? this.id,
      name: name ?? this.name,
      parentId: clearParent ? null : (parentId ?? this.parentId),
      isLocked: isLocked ?? this.isLocked,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'parent_id': parentId,
        'is_locked': isLocked ? 1 : 0,
        'created_at': createdAt.toIso8601String(),
      };

  factory Folder.fromMap(Map<String, Object?> map) => Folder(
        id: map['id']! as String,
        name: map['name']! as String,
        parentId: map['parent_id'] as String?,
        isLocked: (map['is_locked'] as int? ?? 0) == 1,
        createdAt: DateTime.parse(map['created_at']! as String),
      );
}

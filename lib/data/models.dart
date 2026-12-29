enum MediaKind { video, image, gif, audio }

MediaKind mediaKindFromDb(String? value) => switch (value) {
  'image' => MediaKind.image,
  'gif' => MediaKind.gif,
  'audio' => MediaKind.audio,
  _ => MediaKind.video,
};

String mediaKindToDb(MediaKind kind) => kind.name;

extension MediaKindX on MediaKind {
  bool get isVideoLike => this == MediaKind.video || this == MediaKind.gif;
  String get label => switch (this) {
    MediaKind.video => 'Video',
    MediaKind.image => 'Image',
    MediaKind.gif => 'GIF',
    MediaKind.audio => 'Audio',
  };
}

class MediaItem {
  const MediaItem({
    this.id,
    required this.path,
    this.thumbPath,
    required this.title,
    this.subreddit,
    this.author,
    this.sourceUrl,
    this.mediaUrl,
    required this.kind,
    this.sizeBytes = 0,
    this.durationMs = 0,
    this.width = 0,
    this.height = 0,
    required this.createdAt,
    this.collectionId,
    this.tags = '',
    this.vaulted = false,
    this.deletedAt,
  });

  final int? id;
  final String path;
  final String? thumbPath;
  final String title;
  final String? subreddit;
  final String? author;
  final String? sourceUrl;

  /// Canonical direct media URL (photo/MP4) this item was saved from.
  ///
  /// Kept separate from [sourceUrl], which is the post or page that linked to
  /// the media. It lets repeated imports skip files that already exist even
  /// when they were posted under a different post or tweet.
  final String? mediaUrl;

  final MediaKind kind;
  final int sizeBytes;
  final int durationMs;
  final int width;
  final int height;
  final int createdAt;
  final int? collectionId;
  final String tags;
  final bool vaulted;
  final int? deletedAt;

  List<String> get tagList => tags
      .split(',')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList(growable: false);

  bool get isTrashed => deletedAt != null;

  MediaItem copyWith({
    int? id,
    String? path,
    String? thumbPath,
    String? title,
    String? subreddit,
    String? author,
    String? sourceUrl,
    String? mediaUrl,
    MediaKind? kind,
    int? sizeBytes,
    int? durationMs,
    int? width,
    int? height,
    int? createdAt,
    int? collectionId,
    bool clearCollection = false,
    String? tags,
    bool? vaulted,
    int? deletedAt,
    bool clearDeletedAt = false,
  }) {
    return MediaItem(
      id: id ?? this.id,
      path: path ?? this.path,
      thumbPath: thumbPath ?? this.thumbPath,
      title: title ?? this.title,
      subreddit: subreddit ?? this.subreddit,
      author: author ?? this.author,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      mediaUrl: mediaUrl ?? this.mediaUrl,
      kind: kind ?? this.kind,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      durationMs: durationMs ?? this.durationMs,
      width: width ?? this.width,
      height: height ?? this.height,
      createdAt: createdAt ?? this.createdAt,
      collectionId: clearCollection
          ? null
          : (collectionId ?? this.collectionId),
      tags: tags ?? this.tags,
      vaulted: vaulted ?? this.vaulted,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    );
  }

  Map<String, Object?> toMap() => {
    'id': id,
    'path': path,
    'thumb': thumbPath,
    'title': title,
    'subreddit': subreddit,
    'author': author,
    'source': sourceUrl,
    'mediaUrl': mediaUrl,
    'kind': mediaKindToDb(kind),
    'size': sizeBytes,
    'duration': durationMs,
    'width': width,
    'height': height,
    'created': createdAt,
    'collectionId': collectionId,
    'tags': tags,
    'vaulted': vaulted ? 1 : 0,
    'deletedAt': deletedAt,
  };

  static MediaItem fromMap(Map<String, Object?> map) => MediaItem(
    id: map['id'] as int?,
    path: map['path'] as String,
    thumbPath: map['thumb'] as String?,
    title: (map['title'] as String?) ?? 'Untitled',
    subreddit: map['subreddit'] as String?,
    author: map['author'] as String?,
    sourceUrl: map['source'] as String?,
    mediaUrl: map['mediaUrl'] as String?,
    kind: mediaKindFromDb(map['kind'] as String?),
    sizeBytes: (map['size'] as int?) ?? 0,
    durationMs: (map['duration'] as int?) ?? 0,
    width: (map['width'] as int?) ?? 0,
    height: (map['height'] as int?) ?? 0,
    createdAt: (map['created'] as int?) ?? 0,
    collectionId: map['collectionId'] as int?,
    tags: (map['tags'] as String?) ?? '',
    vaulted: (map['vaulted'] as int?) == 1,
    deletedAt: map['deletedAt'] as int?,
  );
}

class Collection {
  const Collection({
    this.id,
    required this.name,
    this.color = 0xFFD62828,
    required this.createdAt,
  });

  final int? id;
  final String name;
  final int color;
  final int createdAt;

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'color': color,
    'created': createdAt,
  };

  static Collection fromMap(Map<String, Object?> map) => Collection(
    id: map['id'] as int?,
    name: (map['name'] as String?) ?? '',
    color: (map['color'] as int?) ?? 0xFFD62828,
    createdAt: (map['created'] as int?) ?? 0,
  );
}

enum QueueStatus {
  queued,
  resolving,
  downloading,
  processing,
  done,
  failed,
  canceled,
  unavailable,
}

QueueStatus queueStatusFromDb(String? value) => QueueStatus.values.firstWhere(
  (e) => e.name == value,
  orElse: () => QueueStatus.queued,
);

class QueueItem {
  const QueueItem({
    this.id,
    required this.url,
    required this.title,
    this.status = QueueStatus.queued,
    this.progress = 0,
    this.error,
    required this.createdAt,
    this.kind,
    this.usedFallback = false,
    this.attempts = 0,
    this.nextRetryAt,
  });

  final int? id;
  final String url;
  final String title;
  final QueueStatus status;
  final double progress;
  final String? error;
  final int createdAt;
  final String? kind;

  /// True when a yt-dlp link was rescued by its Reddit-hosted preview.
  final bool usedFallback;

  /// Number of automatic retry attempts already scheduled for this item.
  final int attempts;

  /// When queued automatic retry should run next, in milliseconds.
  final int? nextRetryAt;

  bool get isActive =>
      status == QueueStatus.queued ||
      status == QueueStatus.resolving ||
      status == QueueStatus.downloading ||
      status == QueueStatus.processing;

  QueueItem copyWith({
    int? id,
    String? url,
    String? title,
    QueueStatus? status,
    double? progress,
    String? error,
    bool clearError = false,
    int? createdAt,
    String? kind,
    bool? usedFallback,
    int? attempts,
    int? nextRetryAt,
    bool clearNextRetryAt = false,
  }) => QueueItem(
    id: id ?? this.id,
    url: url ?? this.url,
    title: title ?? this.title,
    status: status ?? this.status,
    progress: progress ?? this.progress,
    error: clearError ? null : (error ?? this.error),
    createdAt: createdAt ?? this.createdAt,
    kind: kind ?? this.kind,
    usedFallback: usedFallback ?? this.usedFallback,
    attempts: attempts ?? this.attempts,
    nextRetryAt: clearNextRetryAt ? null : (nextRetryAt ?? this.nextRetryAt),
  );

  /// True while queued for a delayed automatic retry at [nowMs].
  bool isWaitingRetryAt(int nowMs) =>
      status == QueueStatus.queued &&
      nextRetryAt != null &&
      nextRetryAt! > nowMs;

  bool get isWaitingRetry =>
      isWaitingRetryAt(DateTime.now().millisecondsSinceEpoch);

  Map<String, Object?> toMap() => {
    'id': id,
    'url': url,
    'title': title,
    'status': status.name,
    'progress': progress,
    'error': error,
    'created': createdAt,
    'kind': kind,
    'usedFallback': usedFallback ? 1 : 0,
    'attempts': attempts,
    'nextRetryAt': nextRetryAt,
  };

  static QueueItem fromMap(Map<String, Object?> map) => QueueItem(
    id: map['id'] as int?,
    url: (map['url'] as String?) ?? '',
    title: (map['title'] as String?) ?? '',
    status: queueStatusFromDb(map['status'] as String?),
    progress: ((map['progress'] as num?) ?? 0).toDouble(),
    error: map['error'] as String?,
    createdAt: (map['created'] as int?) ?? 0,
    kind: map['kind'] as String?,
    usedFallback: (map['usedFallback'] as int?) == 1,
    attempts: (map['attempts'] as int?) ?? 0,
    nextRetryAt: map['nextRetryAt'] as int?,
  );
}

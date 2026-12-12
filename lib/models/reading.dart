enum ReadingStatus { pending, ready, failed, deferred }

class Reading {
  const Reading({
    required this.status,
    this.artifactId = '',
    this.mode = '',
    this.readingUrl = '',
  });

  final ReadingStatus status;
  final String artifactId;
  final String mode;
  final String readingUrl;

  bool get waiting => switch (status) {
    ReadingStatus.pending || ReadingStatus.deferred => true,
    _ => false,
  };

  @override
  bool operator ==(Object other) =>
      other is Reading &&
      status == other.status &&
      artifactId == other.artifactId &&
      mode == other.mode &&
      readingUrl == other.readingUrl;

  @override
  int get hashCode => Object.hash(status, artifactId, mode, readingUrl);

  // Treat the ID as a single opaque URL path segment.
  bool get canOpen =>
      status == ReadingStatus.ready &&
      RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(artifactId);

  static Reading? fromJson(Object? value) {
    if (value is! Map) return null;
    final status = switch (value['status']) {
      'pending' => ReadingStatus.pending,
      'ready' => ReadingStatus.ready,
      'failed' => ReadingStatus.failed,
      'deferred' => ReadingStatus.deferred,
      _ => null,
    };
    if (status == null) return null;
    return Reading(
      status: status,
      artifactId: _string(value['artifact_id']),
      mode: _string(value['mode']),
      readingUrl: _string(value['reading_url']),
    );
  }

  static String _string(Object? value) => value is String ? value : '';
}

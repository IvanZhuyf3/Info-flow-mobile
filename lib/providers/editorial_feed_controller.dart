import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/client.dart';
import '../models/reading.dart';

enum EditorialBucket { feed, later, history, favorites }

enum EditorialAction {
  like,
  dislike,
  known,
  likeKnown,
  clear,
  save,
  unsave,
  favorite,
  unfavorite,
  seen,
  open;

  String get wireName => this == likeKnown ? 'like_known' : name;
}

enum DislikeReason {
  uninterested('不感兴趣'),
  done('暂时不需要'),
  known('已经知道'),
  duplicate('内容重复'),
  stale('信息过时'),
  quality('质量低下');

  const DislikeReason(this.label);
  final String label;
}

enum EditorialFeedStatus { ready, refilling, idle, unavailable }

enum EditorialRefillPhase {
  idle,
  collecting,
  ranking,
  evidence,
  transcribing,
  reviewing,
  ready,
  empty,
  quota,
  unavailable;

  bool get isActive => switch (this) {
    collecting || ranking || evidence || transcribing || reviewing => true,
    _ => false,
  };
}

class EditorialRefill {
  const EditorialRefill({
    required this.phase,
    this.canRefill = false,
    this.reserveReady,
    this.unlimitedReviews = false,
    required this.pendingTranscripts,
    required this.reviewsRemaining,
    required this.retryAfterSeconds,
    required this.added,
    required this.target,
  });

  static EditorialRefill? fromJson(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final phase = EditorialRefillPhase.values.asNameMap()[value['phase']];
    if (phase == null) return null;
    int? count(String key) {
      final number = value[key];
      return number is int && number >= 0 ? number : null;
    }

    return EditorialRefill(
      phase: phase,
      canRefill: value['can_refill'] == true,
      reserveReady: count('reserve_ready'),
      pendingTranscripts: count('pending_transcripts') ?? 0,
      reviewsRemaining: count('reviews_remaining'),
      retryAfterSeconds: count('retry_after_seconds') ?? 0,
      added: count('added') ?? 0,
      target: count('target') ?? 0,
      unlimitedReviews:
          value.containsKey('reviews_remaining') &&
          value['reviews_remaining'] == null,
    );
  }

  final EditorialRefillPhase phase;
  final bool canRefill;
  final int? reserveReady;
  final int pendingTranscripts;
  final int? reviewsRemaining;
  final bool unlimitedReviews;
  final int retryAfterSeconds;
  final int added;
  final int target;

  bool get supportsReserve => reserveReady != null;
}

class EditorialItem {
  const EditorialItem({
    required this.id,
    required this.title,
    required this.url,
    required this.platform,
    required this.author,
    required this.summary,
    required this.imageUrl,
    required this.liked,
    required this.saved,
    this.favorited = false,
    this.known = false,
    this.disliked = false,
    this.reason = '',
    this.topic = '',
    this.duration = 0,
    this.reading,
    this.canCreateReading = false,
    this.unreviewed = false,
    this.descriptionOnly = false,
  });

  factory EditorialItem.fromJson(Map<String, dynamic> json) {
    String read(String key) => json[key]?.toString().trim() ?? '';
    final duration = json['duration'];
    final unreviewed = json['unreviewed'] == true;
    final platform = read('platform');
    return EditorialItem(
      id: read('id'),
      title: read('title'),
      url: read('url'),
      platform: platform,
      author: read('author'),
      summary: read('summary'),
      imageUrl: read('image_url'),
      liked: json['liked'] == true,
      saved: json['saved'] == true,
      favorited: json['favorited'] == true,
      known: json['known'] == true,
      disliked: json['disliked'] == true,
      reason: read('reason'),
      topic: read('topic'),
      duration: duration is num && duration.isFinite && duration > 0
          ? duration.toInt()
          : 0,
      reading: unreviewed || platform == 'youtube'
          ? null
          : Reading.fromJson(json['reading']),
      canCreateReading:
          !unreviewed &&
          platform == 'bilibili' &&
          json['can_create_reading'] == true,
      unreviewed: unreviewed,
      descriptionOnly:
          platform == 'youtube' && json['description_only'] == true,
    );
  }

  final String id;
  final String title;
  final String url;
  final String platform;
  final String author;
  final String summary;
  final String imageUrl;
  final bool liked;
  final bool saved;
  final bool favorited;
  final bool known;
  final bool disliked;
  final String reason;
  final String topic;
  final int duration;
  final Reading? reading;
  final bool canCreateReading;
  final bool unreviewed;
  final bool descriptionOnly;

  bool get hasDislike =>
      disliked || (known && (!liked || reason == DislikeReason.known.name));

  DislikeReason? get dislikeReason {
    if (!hasDislike) return null;
    if (known && reason.isEmpty) return DislikeReason.known;
    return DislikeReason.values.asNameMap()[reason];
  }

  EditorialItem withFeedback({
    bool? liked,
    bool? saved,
    bool? favorited,
    bool? known,
    bool? disliked,
    String? reason,
  }) => _copy(
    liked: liked,
    saved: saved,
    favorited: favorited,
    known: known,
    disliked: disliked,
    reason: reason,
    reading: reading,
  );

  EditorialItem withReading(Reading? reading) => _copy(reading: reading);

  EditorialItem _copy({
    bool? liked,
    bool? saved,
    bool? favorited,
    bool? known,
    bool? disliked,
    String? reason,
    required Reading? reading,
  }) => EditorialItem(
    id: id,
    title: title,
    url: url,
    platform: platform,
    author: author,
    summary: summary,
    imageUrl: imageUrl,
    liked: liked ?? this.liked,
    saved: saved ?? this.saved,
    favorited: favorited ?? this.favorited,
    known: known ?? this.known,
    disliked: disliked ?? this.disliked,
    reason: reason ?? this.reason,
    topic: topic,
    duration: duration,
    reading: unreviewed || platform == 'youtube' ? null : reading,
    canCreateReading: canCreateReading,
    unreviewed: unreviewed,
    descriptionOnly: descriptionOnly,
  );
}

class EditorialPage {
  const EditorialPage({
    required this.items,
    required this.status,
    required this.edition,
    required this.resumeId,
    required this.topics,
    required this.selectedTopics,
    this.hasMore = false,
    this.batchId,
    this.nextAfter,
    this.refill,
  });

  final List<EditorialItem> items;
  final EditorialFeedStatus status;
  final String? edition;
  final String? resumeId;
  final List<String>? topics;
  final List<String>? selectedTopics;
  final bool hasMore;
  final String? batchId;
  final String? nextAfter;
  final EditorialRefill? refill;
}

class EditorialFeedApi {
  EditorialFeedApi(this._client);

  final ApiClient _client;

  Future<EditorialPage> load(
    EditorialBucket bucket, {
    String? after,
    bool checkingProgress = false,
  }) async {
    final cursor = after == null
        ? ''
        : '&after=${Uri.encodeQueryComponent(after)}';
    final json = await _client.get(
      '/info-flow/feed?bucket=${bucket.name}$cursor',
      retryTransient: !checkingProgress,
    );
    final items = json['items'];
    final status = EditorialFeedStatus.values.asNameMap()[json['state']];
    final refill = EditorialRefill.fromJson(json['refill']);
    if (items is! List &&
        !(json.containsKey('items') &&
            items == null &&
            (status != null || refill != null))) {
      throw const FormatException('Unexpected Info Flow feed response');
    }

    List<String>? strings(Object? values) => values is List
        ? values
              .whereType<String>()
              .where((value) => value.isNotEmpty)
              .toSet()
              .toList()
        : null;
    String? nonempty(Object? value) =>
        value is String && value.isNotEmpty ? value : null;

    return EditorialPage(
      items: (items as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(EditorialItem.fromJson)
          .where((item) => item.id.isNotEmpty)
          .toList(),
      status: status ?? EditorialFeedStatus.ready,
      edition: nonempty(json['edition']),
      resumeId: nonempty(json['resume_id']),
      topics: strings(json['topics']),
      selectedTopics: strings(json['selected_topics']),
      hasMore: json['has_more'] == true,
      batchId: json['batch_id'] is String ? json['batch_id'] as String : null,
      nextAfter: nonempty(json['next_after']),
      refill: refill,
    );
  }

  Future<void> feedback(
    String id,
    EditorialAction action, {
    DislikeReason? reason,
    EditorialBucket? bucket,
  }) async {
    final response = await _client.post(
      '/info-flow/feedback',
      body: {
        'id': id,
        'action': action.wireName,
        'reason': ?reason?.name,
        'bucket': ?bucket?.name,
      },
    );
    if (response['ok'] == false) {
      throw const FormatException('Feedback was rejected');
    }
  }

  Future<Reading> createReading(String id) async {
    final response = await _client.post('/info-flow/reading', body: {'id': id});
    final reading = Reading.fromJson(response['reading']);
    if (reading == null) {
      throw const FormatException('Unexpected reading response');
    }
    return reading;
  }

  Future<Map<String, Reading>> readingStatuses(List<String> ids) async {
    final query = ids
        .map((id) => 'id=${Uri.encodeQueryComponent(id)}')
        .join('&');
    final response = await _client.get(
      '/info-flow/readings?$query',
      retryTransient: false,
    );
    final readings = response['readings'];
    if (readings is! Map<String, dynamic>) {
      throw const FormatException('Unexpected reading status response');
    }
    return {for (final id in ids) id: ?Reading.fromJson(readings[id])};
  }

  Future<void> refill(
    String? after, {
    bool? manual,
    bool whileTranscribing = false,
  }) async {
    final response = await _client.post(
      '/info-flow/refill',
      body: {
        'after': ?(whileTranscribing ? (after ?? '') : after),
        'manual': ?manual,
        if (whileTranscribing) 'while_transcribing': true,
      },
    );
    if (response['ok'] == false) {
      throw const FormatException('Refill was rejected');
    }
  }

  Future<void> setTopics(List<String> topics) async {
    final response = await _client.post(
      '/info-flow/topics',
      body: {'topics': topics},
    );
    if (response['ok'] == false) {
      throw const FormatException('Topics were rejected');
    }
  }
}

typedef _EditorialRating = (EditorialAction, DislikeReason?);

class _DislikeEdit {
  _DislikeEdit(EditorialItem item, this.bucket)
    : confirmed = _currentRating(item),
      previous = item.hasDislike
          ? (item.liked ? EditorialAction.like : EditorialAction.clear, null)
          : _currentRating(item),
      reason = item.dislikeReason;

  final _EditorialRating previous;
  _EditorialRating? confirmed;
  EditorialBucket bucket;
  DislikeReason? reason;
  bool open = true;
  bool collapseOnSave = false;
  bool undoing = false;
  bool sending = false;
  bool failed = false;

  static _EditorialRating _currentRating(EditorialItem item) => (
    switch ((item.hasDislike, item.liked, item.known)) {
      (true, true, true) => EditorialAction.likeKnown,
      (true, _, _) => EditorialAction.dislike,
      (false, true, true) => EditorialAction.likeKnown,
      (false, true, false) => EditorialAction.like,
      (false, false, true) => EditorialAction.known,
      _ => EditorialAction.clear,
    },
    item.dislikeReason,
  );

  _EditorialRating get desired {
    if (undoing) return previous;
    final wasLiked =
        previous.$1 == EditorialAction.like ||
        previous.$1 == EditorialAction.likeKnown;
    return (
      reason == DislikeReason.known && wasLiked
          ? EditorialAction.likeKnown
          : EditorialAction.dislike,
      reason,
    );
  }
}

class EditorialFeedController extends ChangeNotifier {
  EditorialFeedController(this._api, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final EditorialFeedApi _api;
  final DateTime Function() _now;
  final _feed = <String, EditorialItem>{};
  final _later = <String, EditorialItem>{};
  final _history = <String, EditorialItem>{};
  final _favorites = <String, EditorialItem>{};
  final _removed = <String>{};
  final _loading = <EditorialBucket>{};
  final _loaded = <EditorialBucket>{};
  final _errors = <EditorialBucket, String>{};
  final _loggedOut = <EditorialBucket>{};
  final _dislikes = <String, _DislikeEdit>{};
  final _editedDislikes = <String>{};
  final _rating = <String>{};
  final _saving = <String>{};
  final _favoriting = <String>{};
  final _creatingReadings = <String>{};
  final _checkingReadings = <String>{};
  final _readingUpdates = <String, ({int revision, Reading reading})>{};
  int _readingRevision = 0;
  final _ratingsLocally =
      <String, ({bool liked, bool known, bool disliked, String reason})>{};
  final _savedLocally = <String, bool>{};
  final _favoritesLocally = <String, bool>{};
  final _lastRatingRevision = <String, int>{};
  final _lastSaveRevision = <String, int>{};
  final _lastFavoriteRevision = <String, int>{};
  int _feedbackRevision = 0;
  final _lastProgress = <(EditorialBucket, EditorialAction), String>{};
  final _queuedSeen = <EditorialBucket, int>{};
  Future<void> _progressQueue = Future<void>.value();
  EditorialFeedStatus status = EditorialFeedStatus.idle;
  EditorialRefill? refill;
  DateTime? _refillRetryAt;
  String? edition;
  String? batchId;
  final resumeIds = <EditorialBucket, String>{};
  List<String> topics = const [];
  List<String> selectedTopics = const [];
  String? _notice;
  bool _refilling = false;
  bool _feedRefreshPending = false;
  bool _reconcileFeedPending = false;
  bool _changingTopics = false;
  bool _supportsRatingReasons = false;
  String? _cursor;
  String? _historyAfter;
  int _historyRevision = 0;
  bool _disposed = false;

  Map<String, EditorialItem> _cards(EditorialBucket bucket) => switch (bucket) {
    EditorialBucket.feed => _feed,
    EditorialBucket.later => _later,
    EditorialBucket.history => _history,
    EditorialBucket.favorites => _favorites,
  };

  EditorialItem? _item(String id, EditorialBucket bucket) =>
      _cards(bucket)[id] ??
      _feed[id] ??
      _later[id] ??
      _history[id] ??
      _favorites[id];

  bool get supportsBatches => batchId != null;
  bool get hasHistoryMore => _historyAfter != null;

  List<EditorialItem> items(EditorialBucket bucket) =>
      _cards(bucket).values.toList();

  Set<String> get pendingReadingIds => {
    for (final bucket in EditorialBucket.values)
      for (final item in _cards(bucket).values)
        if (item.reading?.waiting == true) item.id,
  };

  Iterable<EditorialBucket> get _readingRefreshBuckets =>
      EditorialBucket.values.where(
        (bucket) =>
            !loading(bucket) &&
            !requiresLogin(bucket) &&
            (bucket != EditorialBucket.feed || !refilling) &&
            error(bucket) == null &&
            _cards(bucket).values.any(
              (item) => !item.canCreateReading && item.reading?.waiting == true,
            ),
      );

  bool get canRefreshReadings =>
      !_disposed &&
      (_managedPendingReadings.isNotEmpty || _readingRefreshBuckets.isNotEmpty);

  Future<void> refreshReadings() async {
    if (_disposed) return;
    await Future.wait([
      _checkReadingStatuses(_managedPendingReadings),
      ..._readingRefreshBuckets.map(_refreshLegacyReadings),
    ]);
  }

  Set<String> get _managedPendingReadings => {
    for (final bucket in EditorialBucket.values)
      if (!requiresLogin(bucket))
        for (final item in _cards(bucket).values)
          if (item.canCreateReading && item.reading?.waiting == true) item.id,
  };

  bool readingBusy(String id) =>
      _creatingReadings.contains(id) || _checkingReadings.contains(id);

  Future<void> createReading(EditorialItem item) async {
    final id = item.id;
    final current = _item(id, EditorialBucket.feed);
    if (_disposed ||
        current == null ||
        !current.canCreateReading ||
        (current.reading != null &&
            current.reading!.status != ReadingStatus.failed) ||
        !_creatingReadings.add(id)) {
      return;
    }
    notifyListeners();
    try {
      final reading = await _api.createReading(id);
      if (!_disposed) _mergeManagedReading(id, reading);
    } catch (_) {
      if (!_disposed) _notice = '阅读版请求失败，请重试。';
    } finally {
      _creatingReadings.remove(id);
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> checkReading(String id) async {
    final item = _item(id, EditorialBucket.feed);
    if (item == null || !item.canCreateReading || item.unreviewed) return;
    await _checkReadingStatuses({id}, manual: true);
  }

  Future<void> _checkReadingStatuses(
    Set<String> ids, {
    bool manual = false,
  }) async {
    final pending = ids.where((id) => !readingBusy(id)).toList();
    if (_disposed || pending.isEmpty) return;
    _checkingReadings.addAll(pending);
    final revision = _readingRevision;
    if (manual) notifyListeners();
    try {
      for (var i = 0; i < pending.length; i += 30) {
        final readings = await _api.readingStatuses(
          pending.skip(i).take(30).toList(),
        );
        if (_disposed) return;
        for (final entry in readings.entries) {
          _mergeManagedReading(
            entry.key,
            entry.value,
            requestRevision: revision,
          );
        }
      }
    } catch (_) {
      if (manual && !_disposed) _notice = '暂时无法检查阅读版，请重试。';
    } finally {
      _checkingReadings.removeAll(pending);
      if (!_disposed) notifyListeners();
    }
  }

  Reading? _mergeManagedReading(
    String id,
    Reading? reading, {
    int? requestRevision,
  }) {
    final current = _readingUpdates[id];
    if (current != null &&
        (reading == null ||
            (requestRevision != null && current.revision > requestRevision) ||
            (current.reading.canOpen && !reading.canOpen))) {
      return current.reading;
    }
    if (reading == null || current?.reading == reading) return reading;
    _readingUpdates[id] = (revision: ++_readingRevision, reading: reading);
    for (final bucket in EditorialBucket.values) {
      final cards = _cards(bucket);
      if (cards[id] case final item?) cards[id] = item.withReading(reading);
    }
    return reading;
  }

  Future<void> _refreshLegacyReadings(EditorialBucket bucket) async {
    final cards = _cards(bucket);
    final waiting = {
      for (final item in cards.values)
        if (!item.canCreateReading && item.reading?.waiting == true)
          item.id: item.reading,
    };
    final EditorialPage page;
    try {
      page = await _api.load(bucket, checkingProgress: true);
    } catch (_) {
      // Keep the displayed cards and retry with the next scheduled refresh.
      return;
    }
    if (_disposed || loading(bucket)) return;
    var changed = false;
    for (final latest in page.items) {
      final item = cards[latest.id];
      final previous = waiting[latest.id];
      // A regular list load can replace metadata during this request.
      if (item == null ||
          previous == null ||
          !identical(item.reading, previous) ||
          latest.reading == previous) {
        continue;
      }
      cards[item.id] = item.withReading(latest.reading);
      changed = true;
    }
    if (changed) notifyListeners();
  }

  bool loaded(EditorialBucket bucket) => _loaded.contains(bucket);
  bool loading(EditorialBucket bucket) => _loading.contains(bucket);
  String? error(EditorialBucket bucket) => _errors[bucket];
  bool requiresLogin(EditorialBucket bucket) => _loggedOut.contains(bucket);
  bool pending(String id, {EditorialBucket? bucket}) {
    final edit = _dislikes[id];
    return edit != null &&
        edit.open &&
        (bucket == null || edit.bucket == bucket);
  }

  bool canCloseDislike(String id) {
    final edit = _dislikes[id];
    return edit != null && !edit.sending && !edit.failed && !edit.undoing;
  }

  bool undoingDislike(String id) => _dislikes[id]?.undoing == true;
  bool failedDislike(String id) => _dislikes[id]?.failed == true;
  DislikeReason? dislikeReason(String id) => _dislikes[id]?.reason;
  bool rating(String id) => _rating.contains(id);
  bool saving(String id) => _saving.contains(id);
  bool favoriting(String id) => _favoriting.contains(id);
  bool get sendingFeedback =>
      _dislikes.values.any((entry) => entry.sending) ||
      _rating.isNotEmpty ||
      _saving.isNotEmpty ||
      _favoriting.isNotEmpty;
  bool get waitingForRefill =>
      refill?.phase.isActive ?? (status == EditorialFeedStatus.refilling);
  bool get canRefillWhileTranscribing =>
      refill?.phase == EditorialRefillPhase.transcribing &&
      refill?.canRefill == true &&
      refillCooldown == Duration.zero;
  bool get supportsReserve => refill?.supportsReserve == true;
  bool get feedRefreshPending => _feedRefreshPending;
  bool get reconcileFeedPending => _reconcileFeedPending;
  bool get refilling => _refilling || waitingForRefill;
  bool get canStartDailyRefill =>
      supportsEditions &&
      !supportsBatches &&
      !supportsReserve &&
      _feed.isEmpty &&
      (refill?.phase == EditorialRefillPhase.idle ||
          (refill == null && status == EditorialFeedStatus.idle)) &&
      refillCooldown == Duration.zero;
  bool get quotaReached =>
      refill?.phase == EditorialRefillPhase.quota &&
      refill?.unlimitedReviews != true;
  Duration get refillCooldown {
    final remaining = _refillRetryAt?.difference(_now());
    return remaining == null || remaining.isNegative
        ? Duration.zero
        : remaining;
  }

  bool get changingTopics => _changingTopics;
  bool get submittingRefill => _refilling;
  bool get supportsEditions => edition != null;
  bool get supportsRatingReasons => _supportsRatingReasons;

  String? takeNotice() {
    final result = _notice;
    _notice = null;
    return result;
  }

  void queueFeedRefresh({bool reconcileExpired = false}) {
    if (_disposed || (!supportsReserve && !supportsBatches)) return;
    if (reconcileExpired) {
      if (_reconcileFeedPending) return;
      _reconcileFeedPending = true;
    } else {
      if (_feedRefreshPending) return;
      _feedRefreshPending = true;
    }
    notifyListeners();
  }

  Future<void> refreshFeed() async {
    if ((!_feedRefreshPending && !_reconcileFeedPending) ||
        _disposed ||
        loading(EditorialBucket.feed)) {
      return;
    }
    final reconcileExpired = _reconcileFeedPending;
    _feedRefreshPending = false;
    _reconcileFeedPending = false;
    await load(
      EditorialBucket.feed,
      checkingProgress: true,
      reconcileExpired: reconcileExpired,
    );
  }

  Future<int?> load(
    EditorialBucket bucket, {
    bool checkingProgress = false,
    bool reconcileExpired = false,
    bool loadMore = false,
  }) async {
    if (loadMore && (bucket != EditorialBucket.history || !hasHistoryMore)) {
      return null;
    }
    if (_disposed || !_loading.add(bucket)) return null;
    final requestRevision = _feedbackRevision;
    final readingRevision = _readingRevision;
    final requestHistoryRevision = _historyRevision;
    notifyListeners();
    try {
      final after = loadMore
          ? _historyAfter
          : bucket == EditorialBucket.feed &&
                !supportsBatches &&
                !supportsEditions &&
                !supportsReserve
          ? _cursor
          : null;
      final page = await _api.load(
        bucket,
        after: after,
        checkingProgress: checkingProgress,
      );
      if (_disposed) return null;
      if (bucket == EditorialBucket.history &&
          _historyRevision != requestHistoryRevision) {
        return null;
      }
      if (page.edition != null || page.batchId != null) {
        _supportsRatingReasons = true;
      }
      // Modern pages include all writes completed before this request.
      bool preserve(int? revision) =>
          (page.edition == null && !supportsBatches && page.batchId == null) ||
          (revision ?? 0) > requestRevision;
      EditorialItem reconcile(EditorialItem item) {
        final local = pending(item.id) || preserve(_lastRatingRevision[item.id])
            ? _ratingsLocally[item.id]
            : null;
        final current = item.canCreateReading
            ? item.withReading(
                _mergeManagedReading(
                  item.id,
                  item.reading,
                  requestRevision: readingRevision,
                ),
              )
            : item;
        return current.withFeedback(
          liked: local?.liked,
          known: local?.known,
          disliked: local?.disliked,
          reason: local?.reason,
          saved: preserve(_lastSaveRevision[item.id])
              ? _savedLocally[item.id]
              : null,
          favorited: preserve(_lastFavoriteRevision[item.id])
              ? _favoritesLocally[item.id]
              : null,
        );
      }

      if (page.resumeId case final id?) {
        resumeIds[bucket] = id;
      } else {
        resumeIds.remove(bucket);
      }
      if (bucket == EditorialBucket.feed) {
        final newBatch = page.batchId;
        if (newBatch != null) {
          if (newBatch != batchId &&
              newBatch.isNotEmpty &&
              page.items.isNotEmpty) {
            _feed.clear();
            _cursor = null;
          }
          if (page.items.any((item) => !_feed.containsKey(item.id))) {
            _historyRevision++;
            _loaded.remove(EditorialBucket.history);
            _historyAfter = null;
          }
          if (newBatch.isNotEmpty && page.items.isNotEmpty) {
            batchId = newBatch;
          } else {
            batchId ??= '';
          }
        }
        final wasWaiting = waitingForRefill;
        final hadReserve = supportsReserve;
        status = page.status;
        refill = page.refill;
        final retryAfterSeconds = refill?.retryAfterSeconds ?? 0;
        _refillRetryAt = retryAfterSeconds > 0
            ? _now().add(Duration(seconds: retryAfterSeconds))
            : null;
        if (page.edition != null) {
          final nextSelectedTopics = page.selectedTopics ?? selectedTopics;
          final sameTopics = supportsReserve
              ? setEquals(selectedTopics.toSet(), nextSelectedTopics.toSet())
              : listEquals(selectedTopics, nextSelectedTopics);
          final scopeChanged =
              hadReserve != supportsReserve ||
              (!supportsReserve && edition != page.edition) ||
              !sameTopics;
          final keepItems =
              checkingProgress ||
              supportsReserve ||
              wasWaiting ||
              waitingForRefill ||
              page.items.isEmpty ||
              _feed.keys.any(_editedDislikes.contains);
          if (!supportsBatches && (scopeChanged || !keepItems)) {
            _feed.clear();
            _cursor = null;
          }
          edition = page.edition;
          topics = page.topics ?? topics;
          selectedTopics = nextSelectedTopics;
        }
        if (page.items.isNotEmpty) _cursor = page.items.last.id;
        if (reconcileExpired &&
            supportsReserve &&
            !supportsBatches &&
            !page.hasMore) {
          final available = page.items.map((item) => item.id).toSet();
          _feed.removeWhere((id, _) {
            final edit = _dislikes[id];
            return !available.contains(id) &&
                edit?.sending != true &&
                edit?.failed != true &&
                !rating(id) &&
                !saving(id);
          });
          if (page.items.isEmpty) _cursor = null;
        }
        for (final item in page.items) {
          if (!preserve(_lastRatingRevision[item.id]) ||
              !_removed.contains(item.id)) {
            _feed[item.id] = reconcile(item);
          }
        }
      } else if (bucket == EditorialBucket.history) {
        if (!loadMore) _history.clear();
        for (final item in page.items) {
          _history[item.id] = reconcile(item);
        }
        final next = page.nextAfter ?? page.items.lastOrNull?.id;
        _historyAfter = page.hasMore && next != after ? next : null;
      } else if (bucket == EditorialBucket.favorites) {
        final next = <String, EditorialItem>{
          for (final item in _favorites.values)
            if (preserve(_lastFavoriteRevision[item.id]) &&
                _favoritesLocally[item.id] == true)
              item.id: item,
          for (final item in page.items)
            if (!preserve(_lastFavoriteRevision[item.id]) ||
                _favoritesLocally[item.id] != false)
              item.id: reconcile(item).withFeedback(favorited: true),
        };
        _favorites
          ..clear()
          ..addAll(next);
      } else {
        final next = <String, EditorialItem>{};
        for (final item in page.items) {
          if (!preserve(_lastSaveRevision[item.id]) ||
              _savedLocally[item.id] != false) {
            next[item.id] = reconcile(item).withFeedback(saved: true);
          }
        }
        for (final item in _later.values) {
          if (_editedDislikes.contains(item.id) ||
              (preserve(_lastSaveRevision[item.id]) &&
                  _savedLocally[item.id] == true)) {
            next.putIfAbsent(item.id, () => item);
          }
        }
        final preserveOrder = _later.keys.any(_editedDislikes.contains);
        final ordered = preserveOrder
            ? {
                for (final id in _later.keys)
                  if (next.containsKey(id)) id: next[id]!,
                ...next,
              }
            : next;
        _later
          ..clear()
          ..addAll(ordered);
      }
      _errors.remove(bucket);
      _loggedOut.remove(bucket);
      _loaded.add(bucket);
      return page.items.length;
    } catch (error) {
      if (_disposed) return null;
      _setError(bucket, error);
      return null;
    } finally {
      if (!_disposed) {
        _loading.remove(bucket);
        notifyListeners();
      }
    }
  }

  void _setError(EditorialBucket bucket, Object error) {
    if (error is ApiException && error.statusCode == 401) {
      _loggedOut.add(bucket);
    } else {
      _loggedOut.remove(bucket);
    }
    final hasItems = _cards(bucket).isNotEmpty;
    _errors[bucket] = switch (error) {
      ApiException(statusCode: 401) => '会话已失效，请重新登录。',
      ApiException(statusCode: 403) => '后端拒绝访问，请检查连接权限。',
      ApiException(statusCode: 404 || 405 || 501) =>
        '当前后端版本不支持 Info Flow 信息流。请检查连接设置或更新后端。',
      ApiException(statusCode: 429) => '请求过于频繁，请稍后重试。',
      ApiException() => '后端暂时无法处理请求，请稍后重试。',
      FormatException() => '后端返回的信息流数据无法读取，请重试。',
      TimeoutException() => hasItems ? '刷新超时，已加载的内容仍可浏览。' : '后端响应超时，请重试。',
      _ => hasItems ? '暂时无法刷新，已加载的内容仍可浏览。' : '无法连接后端，请检查连接后重试。',
    };
  }

  Future<void> requestRefill({required bool manual}) async {
    const bucket = EditorialBucket.feed;
    final whileTranscribing = manual && canRefillWhileTranscribing;
    if (_disposed ||
        _refilling ||
        (waitingForRefill && !whileTranscribing) ||
        loading(bucket) ||
        quotaReached ||
        refillCooldown > Duration.zero) {
      return;
    }
    _refilling = true;
    notifyListeners();
    try {
      if (!supportsEditions &&
          !supportsBatches &&
          manual &&
          !whileTranscribing) {
        final count = await load(bucket, checkingProgress: true);
        if (count != 0 ||
            waitingForRefill ||
            quotaReached ||
            refillCooldown > Duration.zero) {
          return;
        }
      }
      if (_disposed) return;
      await _api.refill(
        manual ? _cursor : null,
        manual: supportsEditions || supportsBatches || whileTranscribing
            ? manual
            : null,
        whileTranscribing: whileTranscribing,
      );
      if (!_disposed) await load(bucket, checkingProgress: true);
    } catch (error) {
      if (!_disposed) _setError(bucket, error);
    } finally {
      _refilling = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<bool> updateTopics(List<String> next) async {
    if (_disposed || _changingTopics || !supportsEditions) return false;
    _changingTopics = true;
    notifyListeners();
    try {
      await _api.setTopics(next);
      if (_disposed) return false;
      selectedTopics = next;
      resumeIds.remove(EditorialBucket.feed);
      _queuedSeen[EditorialBucket.feed] =
          (_queuedSeen[EditorialBucket.feed] ?? 0) + 1;
      _lastProgress.remove((EditorialBucket.feed, EditorialAction.seen));
      if (!supportsBatches) {
        _feed.clear();
        _cursor = null;
      }
      _loaded.remove(EditorialBucket.feed);
      status = EditorialFeedStatus.idle;
      refill = null;
      _refillRetryAt = null;
      return true;
    } catch (_) {
      _notice = '主题更新失败，请稍后重试。';
      return false;
    } finally {
      _changingTopics = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> dislike(
    String id, {
    EditorialBucket bucket = EditorialBucket.feed,
  }) async {
    final item = _item(id, bucket);
    final existing = _dislikes[id];
    if (_disposed ||
        item == null ||
        pending(id, bucket: bucket) ||
        existing?.sending == true ||
        rating(id)) {
      return;
    }
    if (existing?.open == true) {
      existing!.bucket = bucket;
      notifyListeners();
      return;
    }
    if (item.hasDislike) {
      final edit = _dislikes.putIfAbsent(id, () => _DislikeEdit(item, bucket));
      edit
        ..bucket = bucket
        ..reason = item.dislikeReason
        ..confirmed = _DislikeEdit._currentRating(item)
        ..open = true;
      _editedDislikes.add(id);
      notifyListeners();
      return;
    }
    final entry = _DislikeEdit(item, bucket);
    _dislikes[id] = entry;
    _editedDislikes.add(id);
    await _sendDislike(id, entry);
  }

  Future<void> selectReason(String id, DislikeReason reason) async {
    final entry = _dislikes[id];
    if (entry == null || !entry.open || entry.undoing) return;
    entry
      ..reason = reason
      ..collapseOnSave = true;
    await _sendDislike(id, entry);
  }

  void closeDislike(String id) {
    if (!canCloseDislike(id)) return;
    _dislikes[id]!.open = false;
    notifyListeners();
  }

  Future<void> undo(String id) async {
    final entry = _dislikes[id];
    if (entry == null || entry.undoing) return;
    entry.undoing = true;
    await _sendDislike(id, entry);
  }

  Future<void> retryDislike(String id) async {
    final entry = _dislikes[id];
    if (entry == null || !entry.failed) return;
    await _sendDislike(id, entry);
  }

  Future<void> _sendDislike(String id, _DislikeEdit entry) async {
    if (_disposed) return;
    if (entry.sending) {
      notifyListeners();
      return;
    }
    entry.sending = true;
    entry.failed = false;
    notifyListeners();
    var changed = false;
    try {
      while (!_disposed) {
        final (action, reason) = entry.desired;
        if ((action, reason) == entry.confirmed) break;
        // Older servers accept basic ratings without reason metadata.
        final wireAction = supportsRatingReasons
            ? action
            : switch (action) {
                EditorialAction.likeKnown => EditorialAction.like,
                EditorialAction.dislike when reason == DislikeReason.known =>
                  EditorialAction.known,
                _ => action,
              };
        final wireReason = supportsRatingReasons ? reason : null;
        try {
          await _api.feedback(
            id,
            wireAction,
            reason: wireReason,
            bucket: supportsBatches ? entry.bucket : null,
          );
        } catch (_) {
          entry.confirmed = null;
          if ((action, reason) != entry.desired) continue;
          entry.failed = true;
          return;
        }
        if (_disposed) return;
        changed = true;
        entry.confirmed = (action, reason);
        _applyRating(
          id,
          liked:
              wireAction == EditorialAction.like ||
              wireAction == EditorialAction.likeKnown,
          known:
              wireAction == EditorialAction.known ||
              wireAction == EditorialAction.likeKnown ||
              wireReason == DislikeReason.known,
          disliked:
              wireAction == EditorialAction.dislike &&
              wireReason != DislikeReason.known,
          reason: wireReason?.name ?? '',
        );
        // Finish the current request before sending the latest edit for this item.
        if ((action, reason) == entry.desired) break;
      }
      if (_disposed) return;
      if (entry.undoing) {
        _dislikes.remove(id);
      } else if (entry.collapseOnSave) {
        entry
          ..collapseOnSave = false
          ..open = false;
      }
      if (changed) queueFeedRefresh();
    } finally {
      entry.sending = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _applyRating(
    String id, {
    required bool liked,
    required bool known,
    bool disliked = false,
    String reason = '',
  }) {
    _lastRatingRevision[id] = ++_feedbackRevision;
    _ratingsLocally[id] = (
      liked: liked,
      known: known,
      disliked: disliked,
      reason: reason,
    );
    for (final bucket in EditorialBucket.values) {
      final cards = _cards(bucket);
      if (cards[id] case final item?) {
        cards[id] = item.withFeedback(
          liked: liked,
          known: known,
          disliked: disliked,
          reason: reason,
        );
      }
    }
  }

  Future<void> togglePositive(
    String id,
    EditorialAction action, {
    EditorialBucket bucket = EditorialBucket.feed,
  }) async {
    if (action != EditorialAction.like && action != EditorialAction.likeKnown) {
      throw ArgumentError.value(action, 'action', 'Expected a positive rating');
    }
    final item = _item(id, bucket);
    if (_disposed ||
        item == null ||
        (action == EditorialAction.likeKnown && !supportsRatingReasons) ||
        _dislikes[id]?.sending == true) {
      return;
    }
    final positive = item.known && supportsRatingReasons
        ? EditorialAction.likeKnown
        : EditorialAction.like;
    final selected = item.liked && action == positive;
    await rate(id, selected ? EditorialAction.clear : action, bucket: bucket);
  }

  Future<void> rate(
    String id,
    EditorialAction action, {
    EditorialBucket bucket = EditorialBucket.feed,
  }) async {
    if (_item(id, bucket) == null ||
        (action == EditorialAction.likeKnown && !supportsRatingReasons) ||
        pending(id) ||
        !_rating.add(id)) {
      return;
    }
    notifyListeners();
    try {
      await _api.feedback(id, action, bucket: supportsBatches ? bucket : null);
      if (_disposed) return;
      final liking =
          action == EditorialAction.like || action == EditorialAction.likeKnown;
      final knowing =
          action == EditorialAction.known ||
          action == EditorialAction.likeKnown;
      if (action == EditorialAction.like) _removed.remove(id);
      final priorLike = _item(id, bucket)?.liked ?? false;
      if (knowing && !supportsReserve && !supportsBatches) {
        _removed.add(id);
        _feed.remove(id);
      }
      final liked = liking || (knowing && supportsEditions && priorLike);
      _dislikes.remove(id);
      _applyRating(id, liked: liked, known: knowing);
      queueFeedRefresh();
    } catch (_) {
      _notice = '反馈发送失败，请稍后重试。';
    } finally {
      _rating.remove(id);
      if (!_disposed) notifyListeners();
    }
  }

  void recordProgress(
    EditorialBucket bucket,
    String id,
    EditorialAction action,
  ) {
    if (_disposed || (!supportsEditions && !supportsBatches)) return;
    final sequence = (_queuedSeen[bucket] ?? 0) + 1;
    if (action == EditorialAction.seen) _queuedSeen[bucket] = sequence;
    final key = (bucket, action);
    _progressQueue = _progressQueue.then((_) async {
      if (_disposed ||
          (action == EditorialAction.seen && _queuedSeen[bucket] != sequence)) {
        return;
      }
      if (action == EditorialAction.seen && _lastProgress[key] == id) return;
      try {
        await _api.feedback(id, action, bucket: bucket);
        if (action == EditorialAction.seen) {
          _lastProgress[key] = id;
        } else {
          _lastProgress.remove((bucket, EditorialAction.seen));
          queueFeedRefresh();
        }
      } catch (_) {
        // Reading and navigation remain available when tracking fails.
      }
    });
  }

  Future<void> toggleSaved(
    EditorialItem item, {
    EditorialBucket bucket = EditorialBucket.feed,
  }) async {
    final id = item.id;
    if (!_saving.add(id)) return;
    final next = supportsEditions
        ? !item.saved
        : !(_savedLocally[id] ?? item.saved);
    notifyListeners();
    try {
      await _api.feedback(
        id,
        next ? EditorialAction.save : EditorialAction.unsave,
        bucket: supportsBatches ? bucket : null,
      );
      if (_disposed) return;
      _lastSaveRevision[id] = ++_feedbackRevision;
      _savedLocally[id] = next;
      final current = _item(id, bucket) ?? item;
      for (final source in EditorialBucket.values) {
        final cards = _cards(source);
        if (cards[id] case final copy?) {
          cards[id] = copy.withFeedback(saved: next);
        }
      }
      if (next) {
        _later[id] = current.withFeedback(saved: true);
      } else {
        _later.remove(id);
      }
    } catch (_) {
      _notice = '稍后看更新失败，请稍后重试。';
    } finally {
      _saving.remove(id);
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> toggleFavorite(
    EditorialItem item,
    EditorialBucket bucket,
  ) async {
    final id = item.id;
    if (!supportsBatches || !_favoriting.add(id)) return;
    final next = !(_item(id, bucket) ?? item).favorited;
    notifyListeners();
    try {
      await _api.feedback(
        id,
        next ? EditorialAction.favorite : EditorialAction.unfavorite,
        bucket: bucket,
      );
      if (_disposed) return;
      _lastFavoriteRevision[id] = ++_feedbackRevision;
      _favoritesLocally[id] = next;
      final current = _item(id, bucket) ?? item;
      for (final source in EditorialBucket.values) {
        final cards = _cards(source);
        if (cards[id] case final copy?) {
          cards[id] = copy.withFeedback(favorited: next);
        }
      }
      if (next) {
        final updated = {
          id: current.withFeedback(favorited: true),
          ..._favorites,
        };
        _favorites
          ..clear()
          ..addAll(updated);
      } else {
        _favorites.remove(id);
      }
    } catch (_) {
      _notice = '收藏更新失败，请稍后重试。';
    } finally {
      _favoriting.remove(id);
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

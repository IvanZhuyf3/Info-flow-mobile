import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../api/client.dart';
import '../models/reading.dart';

enum EditorialBucket { feed, later }

enum EditorialAction {
  like,
  dislike,
  known,
  likeKnown,
  save,
  unsave,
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
    this.known = false,
    this.topic = '',
    this.duration = 0,
    this.reading,
  });

  factory EditorialItem.fromJson(Map<String, dynamic> json) {
    String read(String key) => json[key]?.toString().trim() ?? '';
    final duration = json['duration'];
    return EditorialItem(
      id: read('id'),
      title: read('title'),
      url: read('url'),
      platform: read('platform'),
      author: read('author'),
      summary: read('summary'),
      imageUrl: read('image_url'),
      liked: json['liked'] == true,
      saved: json['saved'] == true,
      known: json['known'] == true,
      topic: read('topic'),
      duration: duration is num && duration.isFinite && duration > 0
          ? duration.toInt()
          : 0,
      reading: Reading.fromJson(json['reading']),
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
  final bool known;
  final String topic;
  final int duration;
  final Reading? reading;

  EditorialItem withFeedback({bool? liked, bool? saved, bool? known}) =>
      _copy(liked: liked, saved: saved, known: known, reading: reading);

  EditorialItem withReading(Reading? reading) => _copy(reading: reading);

  EditorialItem _copy({
    bool? liked,
    bool? saved,
    bool? known,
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
    known: known ?? this.known,
    topic: topic,
    duration: duration,
    reading: reading,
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
  });

  final List<EditorialItem> items;
  final EditorialFeedStatus status;
  final String? edition;
  final String? resumeId;
  final List<String> topics;
  final List<String> selectedTopics;
}

class EditorialFeedApi {
  EditorialFeedApi(this._client);

  final ApiClient _client;

  Future<EditorialPage> load(EditorialBucket bucket, {String? after}) async {
    final cursor = after == null
        ? ''
        : '&after=${Uri.encodeQueryComponent(after)}';
    final json = await _client.get(
      '/info-flow/feed?bucket=${bucket.name}$cursor',
    );
    final items = json['items'];
    final status = EditorialFeedStatus.values.asNameMap()[json['state']];
    if (items is! List || status == null) {
      throw const FormatException('Unexpected Info Flow feed response');
    }

    List<String> strings(Object? values) => values is List
        ? values
              .whereType<String>()
              .where((value) => value.isNotEmpty)
              .toSet()
              .toList()
        : const [];
    String? nonempty(Object? value) =>
        value is String && value.isNotEmpty ? value : null;

    return EditorialPage(
      items: items
          .whereType<Map<String, dynamic>>()
          .map(EditorialItem.fromJson)
          .where((item) => item.id.isNotEmpty)
          .toList(),
      status: status,
      edition: nonempty(json['edition']),
      resumeId: nonempty(json['resume_id']),
      topics: strings(json['topics']),
      selectedTopics: strings(json['selected_topics']),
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

  Future<void> refill(String? after, {bool? manual}) async {
    final response = await _client.post(
      '/info-flow/refill',
      body: {'after': ?after, 'manual': ?manual},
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

class _PendingDislike {
  _PendingDislike(this.deadline);

  final DateTime deadline;
  late final Timer timer;
  DislikeReason? reason;
  int seconds = EditorialFeedController.undoDuration.inSeconds;
  bool committing = false;
}

class EditorialFeedController extends ChangeNotifier {
  EditorialFeedController(this._api, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  static const undoDuration = Duration(seconds: 5);
  final EditorialFeedApi _api;
  final DateTime Function() _now;
  final _feed = <String, EditorialItem>{};
  final _later = <String, EditorialItem>{};
  final _removed = <String>{};
  final _loading = <EditorialBucket>{};
  final _loaded = <EditorialBucket>{};
  final _errors = <EditorialBucket, String>{};
  final _loggedOut = <EditorialBucket>{};
  final _dislikes = <String, _PendingDislike>{};
  final _rating = <String>{};
  final _saving = <String>{};
  final _likedLocally = <String, bool>{};
  final _knownLocally = <String, bool>{};
  final _savedLocally = <String, bool>{};
  final _lastRatingRevision = <String, int>{};
  final _lastSaveRevision = <String, int>{};
  int _feedbackRevision = 0;
  final _lastProgress = <(EditorialBucket, EditorialAction), String>{};
  final _queuedSeen = <EditorialBucket, int>{};
  Future<void> _progressQueue = Future<void>.value();
  EditorialFeedStatus status = EditorialFeedStatus.idle;
  String? edition;
  final resumeIds = <EditorialBucket, String>{};
  List<String> topics = const [];
  List<String> selectedTopics = const [];
  String? _notice;
  bool _refilling = false;
  bool _changingTopics = false;
  String? _cursor;
  bool _disposed = false;

  Map<String, EditorialItem> _cards(EditorialBucket bucket) =>
      bucket == EditorialBucket.feed ? _feed : _later;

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
            _cards(bucket).values.any((item) => item.reading?.waiting == true),
      );

  bool get canRefreshReadings =>
      !_disposed && _readingRefreshBuckets.isNotEmpty;

  Future<void> refreshReadings() async {
    if (_disposed) return;
    await Future.wait(_readingRefreshBuckets.map(_refreshReadings));
  }

  Future<void> _refreshReadings(EditorialBucket bucket) async {
    final cards = _cards(bucket);
    final waiting = {
      for (final item in cards.values)
        if (item.reading?.waiting == true) item.id: item.reading,
    };
    final EditorialPage page;
    try {
      page = await _api.load(bucket);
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
  bool pending(String id) => _dislikes.containsKey(id);
  bool canUndo(String id) => _dislikes[id]?.committing == false;
  int? pendingSeconds(String id) => _dislikes[id]?.seconds;
  DislikeReason? pendingReason(String id) => _dislikes[id]?.reason;
  bool rating(String id) => _rating.contains(id);
  bool saving(String id) => _saving.contains(id);
  bool get sendingFeedback =>
      _dislikes.isNotEmpty || _rating.isNotEmpty || _saving.isNotEmpty;
  bool get refilling => _refilling || status == EditorialFeedStatus.refilling;
  bool get changingTopics => _changingTopics;
  bool get submittingRefill => _refilling;
  bool get supportsEditions => edition != null;

  String? takeNotice() {
    final result = _notice;
    _notice = null;
    return result;
  }

  Future<int?> load(EditorialBucket bucket) async {
    if (_disposed || !_loading.add(bucket)) return null;
    final requestRevision = _feedbackRevision;
    _errors.remove(bucket);
    _loggedOut.remove(bucket);
    notifyListeners();
    try {
      final after = bucket == EditorialBucket.feed && !supportsEditions
          ? _cursor
          : null;
      final page = await _api.load(bucket, after: after);
      if (_disposed) return null;
      // Modern pages include all writes completed before this request.
      bool preserve(int? revision) =>
          page.edition == null || (revision ?? 0) > requestRevision;
      EditorialItem reconcile(EditorialItem item) => item.withFeedback(
        liked: preserve(_lastRatingRevision[item.id])
            ? _likedLocally[item.id]
            : null,
        known: preserve(_lastRatingRevision[item.id])
            ? _knownLocally[item.id]
            : null,
        saved: preserve(_lastSaveRevision[item.id])
            ? _savedLocally[item.id]
            : null,
      );
      if (page.resumeId case final id?) {
        resumeIds[bucket] = id;
      } else {
        resumeIds.remove(bucket);
      }
      if (bucket == EditorialBucket.feed) {
        status = page.status;
        if (page.edition != null) {
          _feed.clear();
          _cursor = null;
          edition = page.edition;
          topics = page.topics;
          selectedTopics = page.selectedTopics;
        }
        if (page.items.isNotEmpty) _cursor = page.items.last.id;
        for (final item in page.items) {
          if (!preserve(_lastRatingRevision[item.id]) ||
              !_removed.contains(item.id)) {
            _feed[item.id] = reconcile(item);
          }
        }
      } else {
        final next = <String, EditorialItem>{};
        for (final item in page.items) {
          if (!preserve(_lastSaveRevision[item.id]) ||
              _savedLocally[item.id] != false) {
            next[item.id] = reconcile(item).withFeedback(saved: true);
          }
        }
        for (final item in _later.values) {
          if (preserve(_lastSaveRevision[item.id]) &&
              _savedLocally[item.id] == true) {
            next.putIfAbsent(item.id, () => item);
          }
        }
        _later
          ..clear()
          ..addAll(next);
      }
      _loaded.add(bucket);
      return page.items.length;
    } catch (error) {
      if (_disposed) return null;
      if (error is ApiException && error.statusCode == 401) {
        _loggedOut.add(bucket);
      }
      _errors[bucket] = switch (error) {
        ApiException(statusCode: 401) => '请重新登录后重试。',
        ApiException(statusCode: 404 || 405 || 501) ||
        FormatException() => '当前后端版本不支持 Info Flow 信息流。请检查连接设置或更新后端。',
        _ => '无法加载内容，请检查连接后重试。',
      };
      return null;
    } finally {
      if (!_disposed) {
        _loading.remove(bucket);
        notifyListeners();
      }
    }
  }

  Future<void> requestRefill({required bool manual}) async {
    if (_disposed || refilling) return;
    _refilling = true;
    notifyListeners();
    try {
      if (!supportsEditions && manual) {
        final count = await load(EditorialBucket.feed);
        if (count != 0 || status == EditorialFeedStatus.refilling) return;
      }
      if (_disposed) return;
      await _api.refill(
        manual ? _cursor : null,
        manual: supportsEditions ? manual : null,
      );
      if (!_disposed) await load(EditorialBucket.feed);
    } catch (_) {
      _notice = '无法补充内容，请稍后重试。';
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
      _feed.clear();
      _cursor = null;
      _loaded.remove(EditorialBucket.feed);
      status = EditorialFeedStatus.idle;
      return true;
    } catch (_) {
      _notice = '主题更新失败，请稍后重试。';
      return false;
    } finally {
      _changingTopics = false;
      if (!_disposed) notifyListeners();
    }
  }

  void dislike(String id) {
    if ((!_feed.containsKey(id) && !_later.containsKey(id)) ||
        pending(id) ||
        rating(id)) {
      return;
    }
    final entry = _PendingDislike(_now().add(undoDuration));
    _dislikes[id] = entry;
    entry.timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final wallTime = entry.deadline.difference(_now()).inMilliseconds;
      entry.seconds = math.min(
        undoDuration.inSeconds - timer.tick,
        (wallTime / 1000).ceil(),
      );
      if (entry.seconds <= 0) {
        unawaited(_commitDislike(id, entry));
      } else {
        notifyListeners();
      }
    });
    notifyListeners();
  }

  void selectReason(String id, DislikeReason reason) {
    final entry = _dislikes[id];
    if (entry == null || entry.committing) return;
    if (!_now().isBefore(entry.deadline)) {
      unawaited(_commitDislike(id, entry));
      return;
    }
    entry.reason = entry.reason == reason ? null : reason;
    notifyListeners();
  }

  void undo(String id) {
    final entry = _dislikes[id];
    if (entry == null || entry.committing) return;
    if (!_now().isBefore(entry.deadline)) {
      unawaited(_commitDislike(id, entry));
      return;
    }
    entry.timer.cancel();
    _dislikes.remove(id);
    notifyListeners();
  }

  void settleExpiredDislikes() {
    final now = _now();
    for (final entry in _dislikes.entries.toList()) {
      if (!now.isBefore(entry.value.deadline)) {
        unawaited(_commitDislike(entry.key, entry.value));
      }
    }
  }

  Future<void> _commitDislike(String id, _PendingDislike entry) async {
    if (_disposed || _dislikes[id] != entry || entry.committing) return;
    entry.committing = true;
    entry.timer.cancel();
    notifyListeners();
    try {
      await _api.feedback(
        id,
        EditorialAction.dislike,
        reason: supportsEditions ? entry.reason : null,
      );
      if (_disposed) return;
      final liked = (_feed[id] ?? _later[id])?.liked ?? false;
      _lastRatingRevision[id] = ++_feedbackRevision;
      _removed.add(id);
      _feed.remove(id);
      if (entry.reason == DislikeReason.known && supportsEditions) {
        _likedLocally[id] = liked;
        _knownLocally[id] = true;
        _updateCards(id, liked: liked, known: true);
      } else {
        _likedLocally[id] = false;
        _knownLocally[id] = false;
        _updateCards(id, liked: false, known: false);
      }
    } catch (_) {
      _notice = '不喜欢提交失败，已恢复这条内容。';
    } finally {
      _dislikes.remove(id);
      if (!_disposed) notifyListeners();
    }
  }

  void _updateCards(String id, {bool? liked, bool? known}) {
    if (_feed[id] case final item?) {
      _feed[id] = item.withFeedback(liked: liked, known: known);
    }
    if (_later[id] case final item?) {
      _later[id] = item.withFeedback(liked: liked, known: known);
    }
  }

  Future<void> rate(String id, EditorialAction action) async {
    if ((!_feed.containsKey(id) && !_later.containsKey(id)) ||
        (action == EditorialAction.likeKnown && !supportsEditions) ||
        pending(id) ||
        !_rating.add(id)) {
      return;
    }
    notifyListeners();
    try {
      await _api.feedback(id, action);
      if (_disposed) return;
      final liking =
          action == EditorialAction.like || action == EditorialAction.likeKnown;
      final knowing =
          action == EditorialAction.known ||
          action == EditorialAction.likeKnown;
      _lastRatingRevision[id] = ++_feedbackRevision;
      if (action == EditorialAction.like) _removed.remove(id);
      final priorLike = (_feed[id] ?? _later[id])?.liked ?? false;
      if (knowing) {
        _removed.add(id);
        _feed.remove(id);
      }
      final liked = liking || (knowing && supportsEditions && priorLike);
      _likedLocally[id] = liked;
      final known = knowing
          ? true
          : liking
          ? false
          : null;
      if (known != null) _knownLocally[id] = known;
      _updateCards(id, liked: liked, known: known);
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
    if (_disposed || !supportsEditions) return;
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
        }
      } catch (_) {
        // Reading and navigation remain available when tracking fails.
      }
    });
  }

  Future<void> toggleSaved(EditorialItem item) async {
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
      );
      if (_disposed) return;
      _lastSaveRevision[id] = ++_feedbackRevision;
      _savedLocally[id] = next;
      final feedItem = _feed[id];
      if (feedItem != null) _feed[id] = feedItem.withFeedback(saved: next);
      if (next) {
        _later[id] = (feedItem ?? item).withFeedback(saved: true);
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

  @override
  void dispose() {
    _disposed = true;
    for (final entry in _dislikes.values) {
      entry.timer.cancel();
    }
    super.dispose();
  }
}

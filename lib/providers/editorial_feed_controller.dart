import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/client.dart';

enum EditorialBucket { feed, later }

enum EditorialAction { like, dislike, known, save, unsave }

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
  });

  factory EditorialItem.fromJson(Map<String, dynamic> json) {
    String read(String key) => json[key]?.toString().trim() ?? '';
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

  EditorialItem withFeedback({bool? liked, bool? saved}) => EditorialItem(
    id: id,
    title: title,
    url: url,
    platform: platform,
    author: author,
    summary: summary,
    imageUrl: imageUrl,
    liked: liked ?? this.liked,
    saved: saved ?? this.saved,
  );
}

class EditorialFeedApi {
  EditorialFeedApi(this._client);

  final ApiClient _client;

  Future<(List<EditorialItem>, EditorialFeedStatus)> load(
    EditorialBucket bucket, {
    String? after,
  }) async {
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
    return (
      items
          .whereType<Map<String, dynamic>>()
          .map(EditorialItem.fromJson)
          .where((item) => item.id.isNotEmpty)
          .toList(),
      status,
    );
  }

  Future<void> feedback(String id, EditorialAction action) async {
    final response = await _client.post(
      '/info-flow/feedback',
      body: {'id': id, 'action': action.name},
    );
    if (response['ok'] == false) {
      throw const FormatException('Feedback was rejected');
    }
  }

  Future<void> refill(String? after) async {
    final response = await _client.post(
      '/info-flow/refill',
      body: {'after': ?after},
    );
    if (response['ok'] == false) {
      throw const FormatException('Refill was rejected');
    }
  }
}

class _PendingDislike {
  _PendingDislike(this.deadline);

  final DateTime deadline;
  late final Timer timer;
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
  final _likedLocally = <String>{};
  final _savedLocally = <String, bool>{};
  EditorialFeedStatus status = EditorialFeedStatus.idle;
  String? _notice;
  bool _refilling = false;
  String? _cursor;
  bool _disposed = false;

  List<EditorialItem> items(EditorialBucket bucket) =>
      (bucket == EditorialBucket.feed ? _feed : _later).values.toList();

  bool loaded(EditorialBucket bucket) => _loaded.contains(bucket);
  bool loading(EditorialBucket bucket) => _loading.contains(bucket);
  String? error(EditorialBucket bucket) => _errors[bucket];
  bool requiresLogin(EditorialBucket bucket) => _loggedOut.contains(bucket);
  bool pending(String id) => _dislikes.containsKey(id);
  bool canUndo(String id) => _dislikes[id]?.committing == false;
  bool rating(String id) => _rating.contains(id);
  bool saving(String id) => _saving.contains(id);
  bool get sendingFeedback =>
      _dislikes.isNotEmpty || _rating.isNotEmpty || _saving.isNotEmpty;
  bool get refilling => _refilling || status == EditorialFeedStatus.refilling;
  String? get cursor => _cursor;

  String? takeNotice() {
    final result = _notice;
    _notice = null;
    return result;
  }

  Future<int?> load(EditorialBucket bucket) async {
    if (!_loading.add(bucket)) return null;
    _errors.remove(bucket);
    _loggedOut.remove(bucket);
    notifyListeners();
    try {
      final after = bucket == EditorialBucket.feed ? _cursor : null;
      final (incoming, nextStatus) = await _api.load(bucket, after: after);
      if (_disposed) return null;
      if (bucket == EditorialBucket.feed) {
        status = nextStatus;
        if (incoming.isNotEmpty) _cursor = incoming.last.id;
        for (final item in incoming) {
          if (!_removed.contains(item.id)) {
            _feed.putIfAbsent(item.id, () => _applyLocalFeedback(item));
          }
        }
      } else {
        final next = <String, EditorialItem>{};
        for (final item in incoming) {
          final updated = _applyLocalFeedback(item);
          if (_savedLocally[item.id] != false) {
            next[item.id] = updated.withFeedback(saved: true);
          }
        }
        for (final item in _later.values) {
          if (_savedLocally[item.id] == true) next[item.id] = item;
        }
        _later
          ..clear()
          ..addAll(next);
      }
      _loaded.add(bucket);
      return incoming.length;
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

  EditorialItem _applyLocalFeedback(EditorialItem item) => item.withFeedback(
    liked: _likedLocally.contains(item.id) ? true : null,
    saved: _savedLocally[item.id],
  );

  Future<void> requestRefill() async {
    if (refilling) return;
    _refilling = true;
    notifyListeners();
    try {
      await _api.refill(_cursor);
      if (!_disposed) await load(EditorialBucket.feed);
    } catch (_) {
      _notice = '无法补充内容，请稍后重试。';
    } finally {
      _refilling = false;
      if (!_disposed) notifyListeners();
    }
  }

  void dislike(String id) {
    if (!_feed.containsKey(id) || pending(id) || rating(id)) return;
    final entry = _PendingDislike(_now().add(undoDuration));
    _dislikes[id] = entry;
    entry.timer = Timer(
      undoDuration,
      () => unawaited(_commitDislike(id, entry)),
    );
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
      await _api.feedback(id, EditorialAction.dislike);
      if (_disposed) return;
      _removed.add(id);
      _feed.remove(id);
    } catch (_) {
      _notice = '不喜欢提交失败，已恢复这条内容。';
    } finally {
      _dislikes.remove(id);
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> rate(String id, EditorialAction action) async {
    final item = _feed[id];
    if (item == null || pending(id) || !_rating.add(id)) return;
    notifyListeners();
    try {
      await _api.feedback(id, action);
      if (_disposed) return;
      if (action == EditorialAction.like) {
        _likedLocally.add(id);
        _feed[id] = _feed[id]!.withFeedback(liked: true);
        final saved = _later[id];
        if (saved != null) _later[id] = saved.withFeedback(liked: true);
      } else {
        _removed.add(id);
        _feed.remove(id);
      }
    } catch (_) {
      _notice = '反馈发送失败，请稍后重试。';
    } finally {
      _rating.remove(id);
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> toggleSaved(EditorialItem item) async {
    final id = item.id;
    if (!_saving.add(id)) return;
    final next = !(_savedLocally[id] ?? item.saved);
    notifyListeners();
    try {
      await _api.feedback(
        id,
        next ? EditorialAction.save : EditorialAction.unsave,
      );
      if (_disposed) return;
      _savedLocally[id] = next;
      final feedItem = _feed[id];
      if (feedItem != null) _feed[id] = feedItem.withFeedback(saved: next);
      if (next) {
        _later[id] = _applyLocalFeedback(feedItem ?? item);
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

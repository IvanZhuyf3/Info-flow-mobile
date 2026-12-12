import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/client.dart';
import '../models/reading.dart';
import '../providers/auth_provider.dart';
import '../providers/editorial_feed_controller.dart';
import '../services/content_launcher.dart';
import '../widgets/editorial_card.dart';
import 'settings_view.dart';

typedef _CardSlot = ({String id, double leading, double extent});

class EditorialHomeView extends StatefulWidget {
  const EditorialHomeView({super.key});

  @override
  State<EditorialHomeView> createState() => _EditorialHomeViewState();
}

class _EditorialHomeViewState extends State<EditorialHomeView>
    with WidgetsBindingObserver {
  static const _listTop = 12.0;
  static const _pollBudget = 120;
  static const _quickPolls = 15;
  static const _readingPollBudget = 12;
  static const _readingPollInterval = Duration(seconds: 30);
  late final ApiClient _client = context.read<ApiClient>();
  late EditorialFeedController _feed;
  final _scrolls = {
    for (final bucket in EditorialBucket.values) bucket: ScrollController(),
  };
  final _lists = <EditorialBucket, List<_CardSlot>>{};
  final _resizedOffsets = <EditorialBucket, double>{};
  final _resumed = <EditorialBucket>{};
  final _lastAnchor = <EditorialBucket, String>{};
  EditorialBucket _selected = EditorialBucket.feed;
  Timer? _poll;
  Timer? _reserveRefresh;
  Timer? _cooldownTimer;
  Timer? _readingPoll;
  Timer? _visibilityTimer;
  int _pollsRemaining = 0;
  int _quickPollsRemaining = 0;
  EditorialRefillPhase? _lastRefillPhase;
  int _readingPollsRemaining = 0;
  Set<String> _readingPollIds = {};
  bool _refreshingReadings = false;
  String? _requestedDailyEdition;
  (String?, String)? _shownScope;
  String? _shownBatchId;
  DateTime? _lastEditionCheck;
  bool _foreground = true;
  bool _overlayOpen = false;
  bool _opening = false;
  bool _layoutScheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    for (final scroll in _scrolls.values) {
      scroll.addListener(_scheduleSeen);
    }
    _createFeed();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadInitial());
    });
  }

  void _createFeed() {
    _feed = EditorialFeedController(EditorialFeedApi(_client))
      ..addListener(_onFeedChanged);
    _resumed.clear();
    _lastAnchor.clear();
    _lists.clear();
    _resizedOffsets.clear();
    _requestedDailyEdition = null;
    _shownScope = null;
    _shownBatchId = null;
    _lastEditionCheck = null;
    _lastRefillPhase = null;
    _readingPollIds = {};
    _readingPollsRemaining = 0;
  }

  Future<void> _loadInitial({bool checkingDay = false}) async {
    if (!checkingDay) _resetPolls();
    final feed = _feed;
    final count = await feed.load(EditorialBucket.feed);
    if (!mounted || !identical(feed, _feed) || count == null) return;
    if (feed.supportsEditions) {
      _lastEditionCheck = DateTime.now();
      if (_foreground &&
          feed.canStartDailyRefill &&
          _requestedDailyEdition != feed.edition) {
        _requestedDailyEdition = feed.edition;
        _resetPolls();
        await feed.requestRefill(manual: false);
      }
    }
    _schedulePoll();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pauseTracking();
    _feed.dispose();
    for (final scroll in _scrolls.values) {
      scroll.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      _checkDayOnReturn();
      _schedulePoll();
      _scheduleSeen();
    } else {
      _pauseTracking();
    }
  }

  void _pauseTracking() {
    _poll?.cancel();
    _poll = null;
    _reserveRefresh?.cancel();
    _reserveRefresh = null;
    _cooldownTimer?.cancel();
    _cooldownTimer = null;
    _readingPoll?.cancel();
    _readingPoll = null;
    _visibilityTimer?.cancel();
  }

  void _checkDayOnReturn() {
    if (_feed.supportsReserve || _feed.supportsBatches) {
      if (!_overlayOpen && !_opening) {
        _feed.queueFeedRefresh(reconcileExpired: true);
      }
      return;
    }
    final checked = _lastEditionCheck;
    if (!_overlayOpen &&
        !_opening &&
        _feed.supportsEditions &&
        !_feed.refilling &&
        (checked == null ||
            DateTime.now().difference(checked) >= const Duration(minutes: 1))) {
      unawaited(_loadInitial(checkingDay: true));
    }
  }

  void _onFeedChanged() {
    if (!mounted) return;
    final phase = _feed.refill?.phase;
    if (phase == EditorialRefillPhase.collecting && phase != _lastRefillPhase) {
      _resetPolls();
    }
    _lastRefillPhase = phase;
    final batchId = _feed.batchId;
    final changedBatch = _shownBatchId != null && _shownBatchId != batchId;
    _shownBatchId = batchId;
    final topics = _feed.supportsReserve
        ? (_feed.selectedTopics.toList()..sort())
        : _feed.selectedTopics;
    final scope = (
      _feed.supportsReserve ? null : _feed.edition,
      topics.join('|'),
    );
    if (changedBatch) {
      const bucket = EditorialBucket.feed;
      _lists.remove(bucket);
      _resizedOffsets.remove(bucket);
      _resumed.add(bucket);
      _lastAnchor.remove(bucket);
      final scroll = _scrollFor(bucket);
      if (scroll.hasClients) scroll.jumpTo(0);
    } else if (_shownScope != scope && !_feed.supportsBatches) {
      _resumed.remove(EditorialBucket.feed);
      _lastAnchor.remove(EditorialBucket.feed);
    }
    _shownScope = scope;
    setState(() {});
    final notice = _feed.takeNotice();
    if (notice != null) _showNotice(notice);
    _schedulePoll();
    if (_selected == EditorialBucket.history &&
        !_feed.loaded(_selected) &&
        !_feed.loading(_selected) &&
        _feed.error(_selected) == null) {
      unawaited(_feed.load(_selected));
    }
  }

  void _showNotice(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _schedulePoll() {
    _scheduleReadingPoll();
    _scheduleCooldownWake();
    if (mounted &&
        _foreground &&
        !_overlayOpen &&
        !_opening &&
        _selected == EditorialBucket.feed &&
        (_feed.supportsReserve || _feed.supportsBatches)) {
      _reserveRefresh ??= Timer.periodic(const Duration(minutes: 1), (_) {
        _feed.queueFeedRefresh(reconcileExpired: true);
      });
    } else {
      _reserveRefresh?.cancel();
      _reserveRefresh = null;
    }
    if (!mounted ||
        !_foreground ||
        _overlayOpen ||
        _opening ||
        _selected != EditorialBucket.feed ||
        _feed.submittingRefill ||
        _feed.changingTopics ||
        _feed.loading(EditorialBucket.feed)) {
      _poll?.cancel();
      _poll = null;
      return;
    }
    if (_feed.feedRefreshPending || _feed.reconcileFeedPending) {
      _poll?.cancel();
      _poll = Timer(Duration.zero, () {
        _poll = null;
        if (_feed.feedRefreshPending) _resetPolls();
        unawaited(_feed.refreshFeed());
      });
      return;
    }
    if (_pollsRemaining == 0 ||
        _feed.error(EditorialBucket.feed) != null ||
        !_feed.waitingForRefill) {
      _poll?.cancel();
      _poll = null;
      return;
    }
    if (_poll != null) return;
    final seconds = _quickPollsRemaining > 0
        ? 2
        : _feed.refill?.phase == EditorialRefillPhase.transcribing
        ? 10
        : 5;
    _poll = Timer(Duration(seconds: seconds), () {
      _poll = null;
      _pollsRemaining--;
      if (_quickPollsRemaining > 0) _quickPollsRemaining--;
      unawaited(_feed.load(EditorialBucket.feed, checkingProgress: true));
    });
  }

  void _resetPolls() {
    _pollsRemaining = _pollBudget;
    _quickPollsRemaining = _quickPolls;
  }

  void _scheduleCooldownWake() {
    _cooldownTimer?.cancel();
    _cooldownTimer = null;
    if (!_foreground ||
        _overlayOpen ||
        _opening ||
        _selected != EditorialBucket.feed ||
        _feed.quotaReached ||
        _feed.waitingForRefill) {
      return;
    }
    final remaining = _feed.refillCooldown;
    if (remaining > Duration.zero) {
      _cooldownTimer = Timer(remaining, () {
        _cooldownTimer = null;
        if (mounted) setState(() {});
      });
    }
  }

  void _scheduleReadingPoll() {
    if (!mounted || !_foreground || _overlayOpen || _opening) return;
    final pending = _feed.pendingReadingIds;
    if (pending.any((id) => !_readingPollIds.contains(id))) {
      _readingPollsRemaining = _readingPollBudget;
    }
    _readingPollIds = pending;
    if (!_feed.canRefreshReadings) {
      _readingPoll?.cancel();
      _readingPoll = null;
      return;
    }
    if (_readingPollsRemaining == 0 ||
        _readingPoll != null ||
        _refreshingReadings) {
      return;
    }
    _readingPoll = Timer(_readingPollInterval, _pollReadings);
  }

  Future<void> _pollReadings() async {
    _readingPoll = null;
    _readingPollsRemaining--;
    _refreshingReadings = true;
    try {
      await _feed.refreshReadings();
    } finally {
      _refreshingReadings = false;
      _scheduleReadingPoll();
    }
  }

  ScrollController _scrollFor(EditorialBucket bucket) => _scrolls[bucket]!;

  void _scheduleAfterLayout() {
    if (_layoutScheduled) return;
    _layoutScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _layoutScheduled = false;
      if (!mounted) return;
      final bucket = _selected;
      final scroll = _scrollFor(bucket);
      final list = _lists[bucket];
      for (final entry in _resizedOffsets.entries) {
        final controller = _scrollFor(entry.key);
        if (!controller.hasClients) continue;
        final position = controller.position;
        position.jumpTo(entry.value.clamp(0.0, position.maxScrollExtent));
      }
      _resizedOffsets.clear();
      if (_feed.loaded(bucket) &&
          !_resumed.contains(bucket) &&
          scroll.hasClients &&
          list != null &&
          list.isNotEmpty) {
        final index = list.indexWhere(
          (slot) => slot.id == _feed.resumeIds[bucket],
        );
        _resumed.add(bucket);
        if (index >= 0) {
          final slot = list[index];
          final position = scroll.position;
          final centered =
              slot.leading +
              (slot.extent - editorialCardGap - position.viewportDimension) / 2;
          scroll.jumpTo(centered.clamp(0.0, position.maxScrollExtent));
          _lastAnchor[bucket] = _visibleAnchor(bucket) ?? slot.id;
        } else if (scroll.offset != 0 && _feed.supportsEditions) {
          scroll.jumpTo(0);
        }
      }
      _scheduleSeen();
    });
  }

  String? _visibleAnchor(EditorialBucket bucket) {
    final scroll = _scrollFor(bucket);
    final list = _lists[bucket];
    if (list == null || list.isEmpty || !scroll.hasClients) return null;
    final position = scroll.position;
    final top = position.pixels;
    final bottom = top + position.viewportDimension;
    final center = (top + bottom) / 2;
    String? anchor;
    var distance = double.infinity;
    for (final slot in list) {
      final leading = slot.leading;
      if (leading >= bottom) break;
      final trailing = leading + slot.extent - editorialCardGap;
      final visible = math.min(bottom, trailing) - math.max(top, leading);
      if (visible <
              math.min(trailing - leading, position.viewportDimension) * 0.55 ||
          _feed.pending(slot.id, bucket: bucket)) {
        continue;
      }
      final nextDistance = ((leading + trailing) / 2 - center).abs();
      if (nextDistance < distance) {
        distance = nextDistance;
        anchor = slot.id;
      }
    }
    return anchor;
  }

  void _scheduleSeen() {
    _visibilityTimer?.cancel();
    if (!_foreground ||
        _opening ||
        _overlayOpen ||
        (!_feed.supportsEditions && !_feed.supportsBatches) ||
        !_resumed.contains(_selected) ||
        !_scrollFor(_selected).hasClients) {
      return;
    }
    final bucket = _selected;
    _visibilityTimer = Timer(const Duration(milliseconds: 450), () {
      if (_selected != bucket ||
          _scrollFor(bucket).position.isScrollingNotifier.value) {
        return;
      }
      final id = _visibleAnchor(bucket);
      if (id == null || _lastAnchor[bucket] == id) return;
      _lastAnchor[bucket] = id;
      _feed.recordProgress(bucket, id, EditorialAction.seen);
    });
  }

  Future<void> _more() async {
    _resetPolls();
    await _feed.requestRefill(manual: true);
    _schedulePoll();
  }

  void _select(EditorialBucket bucket) {
    if (_selected == bucket) return;
    _pauseTracking();
    setState(() => _selected = bucket);
    if (bucket == EditorialBucket.feed) {
      _checkDayOnReturn();
      _schedulePoll();
    } else if (bucket != EditorialBucket.history || !_feed.loaded(bucket)) {
      unawaited(_feed.load(bucket));
    }
  }

  void _setOverlay(bool open) {
    if (!mounted) return;
    _overlayOpen = open;
    if (open) {
      _pauseTracking();
    } else {
      _schedulePoll();
      _scheduleSeen();
    }
  }

  Future<void> _topics() async {
    _setOverlay(true);
    final current = _feed.topics.where(_feed.selectedTopics.contains).toList();
    final next = await showModalBottomSheet<List<String>>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => _TopicSheet(
        topics: _feed.topics,
        selected: current.isEmpty ? _feed.topics : current,
      ),
    );
    if (!mounted) return;
    if (next != null && !listEquals(next, current)) {
      final changed = await _feed.updateTopics(next);
      if (!mounted) return;
      if (changed) {
        _requestedDailyEdition = null;
        if (!_feed.supportsBatches) {
          _resumed.remove(EditorialBucket.feed);
          _lastAnchor.remove(EditorialBucket.feed);
          final scroll = _scrollFor(EditorialBucket.feed);
          if (scroll.hasClients) scroll.jumpTo(0);
        }
        unawaited(_loadInitial());
      }
    }
    _setOverlay(false);
  }

  Future<void> _settings() async {
    _setOverlay(true);
    final previous = (_client.baseUrl, _client.connectionMode);
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => const SettingsView(connectionOnly: true),
      ),
    );
    if (!mounted) return;
    _setOverlay(false);
    if (saved == true) {
      if (previous != (_client.baseUrl, _client.connectionMode)) {
        _pauseTracking();
        _feed.dispose();
        for (final scroll in _scrolls.values) {
          if (scroll.hasClients) scroll.jumpTo(0);
        }
        if (_selected == EditorialBucket.history ||
            _selected == EditorialBucket.favorites) {
          setState(() => _selected = EditorialBucket.feed);
        }
        _createFeed();
      }
      await context.read<AuthProvider>().checkStatus();
      if (!mounted) return;
      unawaited(_loadInitial());
      if (_selected == EditorialBucket.later) {
        unawaited(_feed.load(EditorialBucket.later));
      }
    }
  }

  Future<void> _open(EditorialItem item, {Reading? reading}) async {
    if (_opening) return;
    _opening = true;
    _pauseTracking();
    final bucket = _selected;
    final feed = _feed;
    final parsed = Uri.tryParse(item.url);
    final verified =
        parsed != null &&
        parsed.scheme == 'https' &&
        parsed.host.isNotEmpty &&
        parsed.userInfo.isEmpty;
    final fromVideoUrl =
        verified &&
        (parsed.host == 'bilibili.com' ||
            parsed.host.endsWith('.bilibili.com')) &&
        parsed.pathSegments.length >= 2 &&
        parsed.pathSegments.first == 'video';
    final contentId = fromVideoUrl ? parsed.pathSegments[1] : item.id;
    final contentUrl = verified ? item.url : '';

    void recordOpen() {
      _lastAnchor[bucket] = _visibleAnchor(bucket) ?? item.id;
      feed.recordProgress(bucket, item.id, EditorialAction.open);
    }

    try {
      if (reading != null) {
        recordOpen();
        await ContentLauncher.openReading(
          context,
          reading: reading,
          sourcePlatform: item.platform,
          contentId: contentId,
          contentUrl: contentUrl,
        );
        return;
      }
      final opened = await ContentLauncher.open(
        sourcePlatform: item.platform,
        contentId: contentId,
        contentUrl: contentUrl,
      );
      if (!mounted || !identical(_feed, feed)) return;
      if (opened) {
        recordOpen();
      } else {
        _showNotice('无法打开原内容。');
      }
    } finally {
      _opening = false;
      if (mounted) {
        if (_foreground && !_feed.supportsReserve && !_feed.supportsBatches) {
          _checkDayOnReturn();
        }
        _schedulePoll();
        _scheduleSeen();
      }
    }
  }

  Future<void> _retry(EditorialBucket bucket) async {
    if (_feed.requiresLogin(bucket)) {
      final auth = context.read<AuthProvider>();
      await auth.checkStatus();
      if (!mounted || auth.needsLogin) return;
    }
    if (bucket != EditorialBucket.feed) {
      await _feed.load(
        bucket,
        loadMore: bucket == EditorialBucket.history && _feed.hasHistoryMore,
      );
    } else if (!_feed.loaded(bucket)) {
      await _loadInitial();
    } else if (_feed.error(bucket) != null ||
        (_feed.waitingForRefill && !_feed.canRefillWhileTranscribing) ||
        _feed.quotaReached) {
      await _checkRefillProgress();
    } else {
      await _more();
    }
  }

  Future<void> _checkRefillProgress() async {
    _resetPolls();
    await _feed.load(EditorialBucket.feed, checkingProgress: true);
  }

  @override
  Widget build(BuildContext context) {
    final busy = _feed.sendingFeedback || _feed.changingTopics;
    final buckets = [
      EditorialBucket.feed,
      if (_feed.supportsBatches) EditorialBucket.history,
      EditorialBucket.later,
      if (_feed.supportsBatches) EditorialBucket.favorites,
    ];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        title: const Text('Info Flow'),
        actions: [
          if (_feed.topics.isNotEmpty && _selected == EditorialBucket.feed)
            IconButton(
              tooltip: '主题',
              onPressed:
                  busy ||
                      _feed.submittingRefill ||
                      _feed.loading(EditorialBucket.feed)
                  ? null
                  : _topics,
              icon: const Icon(Icons.tune),
            ),
          IconButton(
            tooltip: '连接设置',
            onPressed: busy ? null : _settings,
            icon: const Icon(Icons.settings_outlined),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: IndexedStack(
          index: buckets.indexOf(_selected),
          children: [
            for (final bucket in buckets)
              KeyedSubtree(key: ValueKey(bucket), child: _buildList(bucket)),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: buckets.indexOf(_selected),
        onDestinationSelected: (index) => _select(buckets[index]),
        destinations: [
          for (final bucket in buckets)
            switch (bucket) {
              EditorialBucket.feed => const NavigationDestination(
                icon: Icon(Icons.view_agenda_outlined),
                selectedIcon: Icon(Icons.view_agenda),
                label: '信息流',
              ),
              EditorialBucket.history => const NavigationDestination(
                icon: Icon(Icons.history),
                label: '历史',
              ),
              EditorialBucket.later => const NavigationDestination(
                icon: Icon(Icons.bookmark_outline),
                selectedIcon: Icon(Icons.bookmark),
                label: '稍后看',
              ),
              EditorialBucket.favorites => const NavigationDestination(
                icon: Icon(Icons.star_border),
                selectedIcon: Icon(Icons.star),
                label: '收藏夹',
              ),
            },
        ],
      ),
    );
  }

  Widget _buildList(EditorialBucket bucket) {
    final items = _feed.items(bucket);
    final indexes = {for (final (index, item) in items.indexed) item.id: index};
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final side = constraints.maxWidth < 350 ? 10.0 : 14.0;
            final metrics = EditorialCardMetrics(
              context,
              constraints.maxWidth - 2 * side,
            );
            final slots = <_CardSlot>[];
            var leading = _listTop;
            for (final item in items) {
              final extent = metrics.height(item) + editorialCardGap;
              slots.add((id: item.id, leading: leading, extent: extent));
              leading += extent;
            }
            _rememberLayout(bucket, slots, indexes);
            _scheduleAfterLayout();
            return CustomScrollView(
              key: PageStorageKey(bucket),
              controller: _scrollFor(bucket),
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(side, _listTop, side, 0),
                  sliver: SliverVariedExtentList(
                    itemExtentBuilder: (index, _) =>
                        index < slots.length ? slots[index].extent : null,
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final item = items[index];
                        final rating = _feed.rating(item.id);
                        final favorite = _feed.supportsBatches
                            ? IconButton(
                                tooltip: item.favorited ? '取消收藏' : '收藏',
                                onPressed: _feed.favoriting(item.id)
                                    ? null
                                    : () => _feed.toggleFavorite(item, bucket),
                                icon: Icon(
                                  item.favorited
                                      ? Icons.star
                                      : Icons.star_border,
                                  color: item.favorited
                                      ? Theme.of(context).colorScheme.primary
                                      : null,
                                ),
                              )
                            : null;
                        return Padding(
                          key: ValueKey(item.id),
                          padding: const EdgeInsets.only(
                            bottom: editorialCardGap,
                          ),
                          child: _feed.pending(item.id, bucket: bucket)
                              ? EditorialDislikeCard(
                                  metrics: metrics,
                                  selected: _feed.dislikeReason(item.id),
                                  undoing: _feed.undoingDislike(item.id),
                                  retry: _feed.failedDislike(item.id)
                                      ? () => _feed.retryDislike(item.id)
                                      : null,
                                  undo: () => _feed.undo(item.id),
                                  close: _feed.canCloseDislike(item.id)
                                      ? () => _feed.closeDislike(item.id)
                                      : null,
                                  choose: (reason) =>
                                      _feed.selectReason(item.id, reason),
                                  favorite: favorite,
                                )
                              : EditorialCard(
                                  item: item,
                                  metrics: metrics,
                                  open: () => _open(item),
                                  readingAction: _readingAction(item),
                                  save: _feed.saving(item.id)
                                      ? null
                                      : () => _feed.toggleSaved(
                                          item,
                                          bucket: bucket,
                                        ),
                                  favorite: favorite,
                                  like: rating
                                      ? null
                                      : () => _feed.rate(
                                          item.id,
                                          EditorialAction.like,
                                          bucket: bucket,
                                        ),
                                  dislike: rating
                                      ? null
                                      : () => _feed.dislike(
                                          item.id,
                                          bucket: bucket,
                                        ),
                                  known: rating
                                      ? null
                                      : () => _feed.rate(
                                          item.id,
                                          EditorialAction.known,
                                          bucket: bucket,
                                        ),
                                  likeKnown:
                                      rating || !_feed.supportsRatingReasons
                                      ? null
                                      : () => _feed.rate(
                                          item.id,
                                          EditorialAction.likeKnown,
                                          bucket: bucket,
                                        ),
                                  onMenuVisibility: _setOverlay,
                                ),
                        );
                      },
                      childCount: items.length,
                      findChildIndexCallback: (key) =>
                          key is ValueKey<String> ? indexes[key.value] : null,
                    ),
                  ),
                ),
                SliverToBoxAdapter(child: _end(bucket, items.isEmpty)),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget? _readingAction(EditorialItem item) {
    if (item.unreviewed) return null;
    final reading = item.reading;
    if (reading != null && ContentLauncher.canRead(reading)) {
      return IconButton(
        tooltip: '阅读版',
        onPressed: () => _open(item, reading: reading),
        icon: const Icon(Icons.article_outlined),
      );
    }
    if (!item.canCreateReading) return null;

    final busy = _feed.readingBusy(item.id);
    return switch (reading?.status) {
      ReadingStatus.pending || ReadingStatus.deferred => IconButton(
        tooltip: reading!.status == ReadingStatus.deferred
            ? '阅读版等待处理，点击查看进度'
            : '阅读版生成中，点击查看进度',
        onPressed: busy ? null : () => _feed.checkReading(item.id),
        icon: Icon(
          reading.status == ReadingStatus.deferred
              ? Icons.schedule
              : Icons.timelapse,
        ),
      ),
      null || ReadingStatus.failed => IconButton(
        tooltip: busy
            ? '正在请求阅读版'
            : reading == null
            ? '生成阅读版'
            : '重试生成阅读版',
        onPressed: busy ? null : () => _feed.createReading(item),
        icon: Icon(reading == null ? Icons.note_add_outlined : Icons.refresh),
      ),
      ReadingStatus.ready => null,
    };
  }

  void _rememberLayout(
    EditorialBucket bucket,
    List<_CardSlot> slots,
    Map<String, int> indexes,
  ) {
    final previous = _lists[bucket];
    _lists[bucket] = slots;
    final scroll = _scrollFor(bucket);
    if (previous == null ||
        previous.isEmpty ||
        !scroll.hasClients ||
        scroll.offset <= _listTop) {
      return;
    }
    final offset = scroll.offset;
    final oldIndex = previous.indexWhere(
      (slot) => slot.leading + slot.extent > offset,
    );
    if (oldIndex < 0) return;
    final anchor = previous[oldIndex];
    final newIndex = indexes[anchor.id];
    if (newIndex == null) return;
    final slot = slots[newIndex];
    final nextOffset =
        slot.leading + (offset - anchor.leading).clamp(0.0, slot.extent);
    if (nextOffset != offset) _resizedOffsets[bucket] = nextOffset;
  }

  Widget _end(EditorialBucket bucket, bool empty) {
    final theme = Theme.of(context);
    final isFeed = bucket == EditorialBucket.feed;
    final submitting = isFeed && _feed.submittingRefill;
    final changingTopics = isFeed && _feed.changingTopics;
    final busy = _feed.loading(bucket) || submitting || changingTopics;
    final error = _feed.error(bucket);
    final waiting = isFeed && _feed.waitingForRefill;
    final refill = isFeed ? _feed.refill : null;
    final reserveReady = refill?.reserveReady;
    final moreLabel = _feed.supportsBatches
        ? '换一批'
        : reserveReady != null
        ? '再来一批'
        : '再取一批';
    final moreHistory =
        bucket == EditorialBucket.history && _feed.hasHistoryMore;
    final canRefillWhileTranscribing =
        isFeed && _feed.canRefillWhileTranscribing;
    final quota = isFeed && _feed.quotaReached;
    final cooling = isFeed && _feed.refillCooldown > Duration.zero;
    final emptyMessage = !empty
        ? null
        : !_feed.loaded(bucket)
        ? '正在连接…'
        : switch (bucket) {
            EditorialBucket.feed =>
              reserveReady == null && !_feed.supportsBatches
                  ? '暂时没有新内容。'
                  : '点击「$moreLabel」加载推荐。',
            EditorialBucket.later => '还没有稍后看的内容。',
            EditorialBucket.history => '还没有历史推荐。',
            EditorialBucket.favorites => '还没有收藏内容。',
          };
    final message =
        error ??
        (submitting && !waiting
            ? '正在请求新内容…'
            : changingTopics
            ? '正在更新主题…'
            : (isFeed ? _refillMessage() : null) ?? emptyMessage);
    final showProgress =
        empty &&
        _feed.loading(bucket) &&
        !_feed.loaded(bucket) &&
        error == null;
    final showButton =
        !showProgress &&
        (isFeed || error != null || moreHistory) &&
        (!waiting ||
            canRefillWhileTranscribing ||
            error != null ||
            _pollsRemaining == 0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        children: [
          if (message != null)
            Semantics(
              liveRegion: true,
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          if (reserveReady != null)
            Text(
              '已备好 $reserveReady 条',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          if (showProgress)
            const Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator.adaptive(strokeWidth: 2),
              ),
            ),
          if (showButton)
            OutlinedButton(
              onPressed:
                  busy || (cooling && error == null && !quota && !waiting)
                  ? null
                  : () => _retry(bucket),
              child: Text(
                _feed.requiresLogin(bucket)
                    ? '重新登录'
                    : waiting && (!canRefillWhileTranscribing || error != null)
                    ? '查看准备进度'
                    : error != null
                    ? '重试'
                    : quota
                    ? '刷新状态'
                    : moreHistory
                    ? '加载更多'
                    : moreLabel,
              ),
            ),
          if (canRefillWhileTranscribing &&
              error == null &&
              _pollsRemaining == 0)
            OutlinedButton(
              onPressed: busy ? null : _checkRefillProgress,
              child: const Text('查看准备进度'),
            ),
        ],
      ),
    );
  }

  String? _refillMessage() {
    final refill = _feed.refill;
    final pending = refill?.pendingTranscripts ?? 0;
    return switch (refill?.phase) {
      EditorialRefillPhase.collecting => '正在收集候选内容…',
      EditorialRefillPhase.ranking => '正在筛选推荐…',
      EditorialRefillPhase.evidence => '正在准备审阅材料…',
      EditorialRefillPhase.transcribing =>
        pending > 0 ? '还有 $pending 条视频正在转写' : '正在等待视频转写…',
      EditorialRefillPhase.reviewing => '正在审阅候选内容…',
      EditorialRefillPhase.empty => '暂时没有新内容。',
      EditorialRefillPhase.quota when _feed.quotaReached => '当日审阅额度已用完，明天可以继续。',
      EditorialRefillPhase.unavailable => '暂时无法审阅新内容，请稍后重试。',
      null when _feed.waitingForRefill => '正在准备内容…',
      null when _feed.status == EditorialFeedStatus.unavailable => '暂时无法补充内容。',
      _ => null,
    };
  }
}

class _TopicSheet extends StatefulWidget {
  const _TopicSheet({required this.topics, required this.selected});

  final List<String> topics;
  final List<String> selected;

  @override
  State<_TopicSheet> createState() => _TopicSheetState();
}

class _TopicSheetState extends State<_TopicSheet> {
  late final Set<String> _selected = widget.selected.toSet();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('信息流主题', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final topic in widget.topics)
                  FilterChip(
                    label: Text(topic),
                    selected: _selected.contains(topic),
                    onSelected: (selected) => setState(() {
                      if (selected) {
                        _selected.add(topic);
                      } else {
                        _selected.remove(topic);
                      }
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton(
                  onPressed: () =>
                      setState(() => _selected.addAll(widget.topics)),
                  child: const Text('全选'),
                ),
                FilledButton(
                  onPressed: _selected.isEmpty
                      ? null
                      : () => Navigator.pop(
                          context,
                          widget.topics.where(_selected.contains).toList(),
                        ),
                  child: const Text('应用'),
                ),
              ],
            ),
            if (_selected.isEmpty)
              Text(
                '请至少选择一个主题。',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
  }
}

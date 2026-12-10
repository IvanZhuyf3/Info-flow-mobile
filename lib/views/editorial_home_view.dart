import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/client.dart';
import '../models/recommendation.dart';
import '../providers/auth_provider.dart';
import '../providers/editorial_feed_controller.dart';
import '../services/content_launcher.dart';
import '../widgets/cover_image.dart';
import 'settings_view.dart';

class EditorialHomeView extends StatefulWidget {
  const EditorialHomeView({super.key});

  @override
  State<EditorialHomeView> createState() => _EditorialHomeViewState();
}

class _EditorialHomeViewState extends State<EditorialHomeView>
    with WidgetsBindingObserver {
  late final ApiClient _client = context.read<ApiClient>();
  late EditorialFeedController _feed;
  final _feedScroll = ScrollController();
  final _laterScroll = ScrollController();
  EditorialBucket _selected = EditorialBucket.feed;
  Timer? _poll;
  int _pollsRemaining = 0;
  String? _lastAutomaticCursor;
  bool _foreground = true;
  bool _settingsOpen = false;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _feedScroll.addListener(_nearEnd);
    _createFeed();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadInitial());
    });
  }

  void _createFeed() {
    _feed = EditorialFeedController(EditorialFeedApi(_client))
      ..addListener(_onFeedChanged);
  }

  Future<void> _loadInitial() async {
    _pollsRemaining = 6;
    await _feed.load(EditorialBucket.feed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _feed.dispose();
    _feedScroll.dispose();
    _laterScroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      _feed.settleExpiredDislikes();
      _schedulePoll();
    } else {
      _poll?.cancel();
      _poll = null;
    }
  }

  void _onFeedChanged() {
    if (!mounted) return;
    setState(() {});
    final notice = _feed.takeNotice();
    if (notice != null) _showNotice(notice);
    _schedulePoll();
  }

  void _showNotice(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _schedulePoll() {
    if (!_foreground ||
        _settingsOpen ||
        _opening ||
        _selected != EditorialBucket.feed ||
        _pollsRemaining == 0 ||
        _poll != null ||
        _feed.loading(EditorialBucket.feed) ||
        _feed.error(EditorialBucket.feed) != null ||
        _feed.status != EditorialFeedStatus.refilling) {
      return;
    }
    _poll = Timer(const Duration(seconds: 3), () {
      _poll = null;
      _pollsRemaining--;
      unawaited(_feed.load(EditorialBucket.feed));
    });
  }

  void _nearEnd() {
    if (!_foreground ||
        _opening ||
        _settingsOpen ||
        _selected != EditorialBucket.feed ||
        !_feedScroll.hasClients ||
        !_feedScroll.position.isScrollingNotifier.value ||
        _feedScroll.position.extentAfter > 320 ||
        _feed.cursor == null ||
        _feed.cursor == _lastAutomaticCursor ||
        _feed.loading(EditorialBucket.feed) ||
        _feed.refilling ||
        _feed.status == EditorialFeedStatus.unavailable) {
      return;
    }
    _lastAutomaticCursor = _feed.cursor;
    unawaited(_more());
  }

  Future<void> _more() async {
    _pollsRemaining = 6;
    final feed = _feed;
    final count = await feed.load(EditorialBucket.feed);
    if (!mounted || !identical(feed, _feed)) return;
    if (count == 0 &&
        (feed.status == EditorialFeedStatus.idle ||
            feed.status == EditorialFeedStatus.ready)) {
      await feed.requestRefill();
    }
    _schedulePoll();
  }

  void _select(EditorialBucket bucket) {
    if (_selected == bucket) return;
    _poll?.cancel();
    _poll = null;
    setState(() => _selected = bucket);
    if (bucket == EditorialBucket.later) {
      unawaited(_feed.load(bucket));
    } else {
      _schedulePoll();
    }
  }

  Future<void> _settings() async {
    _poll?.cancel();
    _poll = null;
    _settingsOpen = true;
    final previous = (_client.baseUrl, _client.connectionMode);
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => const SettingsView(connectionOnly: true),
      ),
    );
    if (!mounted) return;
    _settingsOpen = false;
    if (saved == true) {
      if (previous != (_client.baseUrl, _client.connectionMode)) {
        _feed.dispose();
        if (_feedScroll.hasClients) _feedScroll.jumpTo(0);
        if (_laterScroll.hasClients) _laterScroll.jumpTo(0);
        _createFeed();
        _lastAutomaticCursor = null;
      }
      await context.read<AuthProvider>().checkStatus();
      if (!mounted) return;
      unawaited(_loadInitial());
      if (_selected == EditorialBucket.later) {
        unawaited(_feed.load(EditorialBucket.later));
      }
    } else {
      _schedulePoll();
    }
  }

  Future<void> _open(EditorialItem item) async {
    if (_opening) return;
    _opening = true;
    _poll?.cancel();
    _poll = null;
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
    final opened = await ContentLauncher.open(
      sourcePlatform: item.platform,
      contentId: fromVideoUrl ? parsed.pathSegments[1] : item.id,
      contentUrl: verified ? item.url : '',
    );
    if (!mounted) return;
    _opening = false;
    if (!opened) _showNotice('无法打开原内容。');
    _schedulePoll();
  }

  Future<void> _retry(EditorialBucket bucket) async {
    if (_feed.requiresLogin(bucket)) {
      final auth = context.read<AuthProvider>();
      await auth.checkStatus();
      if (!mounted || auth.needsLogin) return;
    }
    if (bucket == EditorialBucket.later) {
      unawaited(_feed.load(bucket));
    } else if (_feed.error(bucket) != null) {
      unawaited(_loadInitial());
    } else {
      unawaited(_more());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        title: const Text('Info Flow'),
        actions: [
          IconButton(
            tooltip: '连接设置',
            onPressed: _feed.sendingFeedback ? null : _settings,
            icon: const Icon(Icons.settings_outlined),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: IndexedStack(
          index: _selected.index,
          children: [
            _buildList(EditorialBucket.feed, _feedScroll),
            _buildList(EditorialBucket.later, _laterScroll),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selected.index,
        onDestinationSelected: (index) =>
            _select(EditorialBucket.values[index]),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.view_agenda_outlined),
            selectedIcon: Icon(Icons.view_agenda),
            label: '信息流',
          ),
          NavigationDestination(
            icon: Icon(Icons.bookmark_outline),
            selectedIcon: Icon(Icons.bookmark),
            label: '稍后看',
          ),
        ],
      ),
    );
  }

  Widget _buildList(EditorialBucket bucket, ScrollController scroll) {
    final items = _feed.items(bucket);
    final isFeed = bucket == EditorialBucket.feed;
    final scale = MediaQuery.textScalerOf(context);
    final height = 156.0 + (scale.scale(100.0) - 100.0).clamp(0.0, 216.0);
    final indexes = {for (final (index, item) in items.indexed) item.id: index};
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView.builder(
          key: PageStorageKey(bucket),
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          itemCount: items.length + 1,
          findChildIndexCallback: (key) =>
              key is ValueKey<String> ? indexes[key.value] : null,
          itemBuilder: (context, index) {
            if (index == items.length) return _end(bucket, items.isEmpty);
            final item = items[index];
            final dislike = isFeed ? () => _feed.dislike(item.id) : null;
            final like = isFeed
                ? () => _feed.rate(item.id, EditorialAction.like)
                : null;
            final known = isFeed
                ? () => _feed.rate(item.id, EditorialAction.known)
                : null;
            return SizedBox(
              key: ValueKey(item.id),
              height: height + 10,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _feed.pending(item.id) && isFeed
                    ? _UndoCard(
                        item: item,
                        undo: _feed.canUndo(item.id)
                            ? () => _feed.undo(item.id)
                            : null,
                      )
                    : _EditorialCard(
                        item: item,
                        open: () => _open(item),
                        save: _feed.saving(item.id)
                            ? null
                            : () => _feed.toggleSaved(item),
                        like: _feed.rating(item.id) ? null : like,
                        dislike: _feed.rating(item.id) ? null : dislike,
                        known: _feed.rating(item.id) ? null : known,
                      ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _end(EditorialBucket bucket, bool empty) {
    final theme = Theme.of(context);
    final isFeed = bucket == EditorialBucket.feed;
    final busy = _feed.loading(bucket) || (isFeed && _feed.refilling);
    final error = _feed.error(bucket);
    final waiting = isFeed && _feed.status == EditorialFeedStatus.refilling;
    final unavailable =
        isFeed && _feed.status == EditorialFeedStatus.unavailable;
    final message =
        error ??
        (waiting
            ? '正在补充内容…'
            : unavailable
            ? '暂时无法补充内容。'
            : empty && !_feed.loaded(bucket)
            ? '正在连接…'
            : empty
            ? isFeed
                  ? '暂时没有新内容。'
                  : '还没有稍后看的内容。'
            : null);
    final showProgress = busy && (!waiting || _pollsRemaining > 0);
    final showButton = !showProgress && (isFeed || error != null);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 12),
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
          if (showProgress)
            const Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator.adaptive(strokeWidth: 2),
              ),
            ),
          if (showButton)
            TextButton(
              onPressed: () => _retry(bucket),
              child: Text(
                error != null || waiting || unavailable ? '重试' : '加载更多',
              ),
            ),
        ],
      ),
    );
  }
}

class _UndoCard extends StatelessWidget {
  const _UndoCard({required this.item, required this.undo});

  final EditorialItem item;
  final VoidCallback? undo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card.outlined(
      margin: EdgeInsets.zero,
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                undo == null ? '正在提交不喜欢…' : '已暂时隐藏',
                style: theme.textTheme.labelLarge,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (undo != null)
              TextButton.icon(
                onPressed: undo,
                icon: const Icon(Icons.undo),
                label: const Text('撤销'),
              ),
          ],
        ),
      ),
    );
  }
}

class _EditorialCard extends StatelessWidget {
  const _EditorialCard({
    required this.item,
    required this.open,
    required this.save,
    required this.like,
    required this.dislike,
    required this.known,
  });

  final EditorialItem item;
  final VoidCallback open;
  final VoidCallback? save;
  final VoidCallback? like;
  final VoidCallback? dislike;
  final VoidCallback? known;

  Future<void> _showActions(BuildContext context) async {
    final action = await showModalBottomSheet<VoidCallback>(
      context: context,
      useSafeArea: true,
      builder: (sheet) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: Icon(
                item.liked ? Icons.favorite : Icons.favorite_border,
              ),
              title: Text(item.liked ? '已喜欢' : '喜欢'),
              enabled: !item.liked && like != null,
              onTap: () => Navigator.pop(sheet, like),
            ),
            ListTile(
              leading: const Icon(Icons.thumb_down_outlined),
              title: const Text('不喜欢'),
              enabled: dislike != null,
              onTap: () => Navigator.pop(sheet, dislike),
            ),
            ListTile(
              leading: const Icon(Icons.school_outlined),
              title: const Text('已懂，想看进阶'),
              enabled: known != null,
              onTap: () => Navigator.pop(sheet, known),
            ),
          ],
        ),
      ),
    );
    if (context.mounted) action?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final source = sourcePlatformLabel(item.platform);
    final attribution = [
      source,
      item.author,
    ].where((text) => text.isNotEmpty).join(' · ');
    final card = Card.outlined(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: theme.colorScheme.surface,
      child: InkWell(
        onTap: open,
        onLongPress: known == null ? null : () => _showActions(context),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 4),
          child: Column(
            children: [
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (attribution.isNotEmpty)
                            Text(
                              attribution,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          const SizedBox(height: 4),
                          Text(
                            item.title.isEmpty ? '未命名内容' : item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              height: 1.18,
                            ),
                          ),
                          if (item.summary.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Flexible(
                              child: Text(
                                item.summary,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (item.imageUrl.isNotEmpty &&
                        MediaQuery.sizeOf(context).width > 340 &&
                        MediaQuery.textScalerOf(context).scale(1) <= 1.5)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 0, 6, 0),
                        child: ExcludeSemantics(
                          child: CoverImage(
                            url: item.imageUrl,
                            sourcePlatform: item.platform,
                            width: 90,
                            height: 68,
                            borderRadius: 8,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (like != null || item.liked)
                    IconButton(
                      tooltip: item.liked ? '已喜欢' : '喜欢',
                      onPressed: item.liked ? null : like,
                      icon: Icon(
                        item.liked ? Icons.favorite : Icons.favorite_border,
                        color: item.liked ? theme.colorScheme.primary : null,
                      ),
                    ),
                  IconButton(
                    tooltip: item.saved ? '移出稍后看' : '加入稍后看',
                    onPressed: save,
                    icon: Icon(
                      item.saved ? Icons.bookmark : Icons.bookmark_outline,
                    ),
                  ),
                  if (known != null)
                    IconButton(
                      tooltip: '更多操作',
                      onPressed: () => _showActions(context),
                      icon: const Icon(Icons.more_horiz),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (like == null && dislike == null) return card;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Dismissible(
        key: ValueKey('swipe-${item.id}'),
        direction: DismissDirection.horizontal,
        dismissThresholds: const {
          DismissDirection.startToEnd: 0.25,
          DismissDirection.endToStart: 0.25,
        },
        background: _swipeBackground(context, positive: true),
        secondaryBackground: _swipeBackground(context, positive: false),
        confirmDismiss: (direction) async {
          switch (direction) {
            case DismissDirection.startToEnd:
              if (!item.liked) like?.call();
            case DismissDirection.endToStart:
              dislike?.call();
            default:
              break;
          }
          return false;
        },
        child: card,
      ),
    );
  }

  Widget _swipeBackground(BuildContext context, {required bool positive}) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: positive ? colors.primaryContainer : colors.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Align(
        alignment: positive ? Alignment.centerLeft : Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Icon(
            positive ? Icons.favorite_outline : Icons.thumb_down_outlined,
            color: positive
                ? colors.onPrimaryContainer
                : colors.onErrorContainer,
          ),
        ),
      ),
    );
  }
}

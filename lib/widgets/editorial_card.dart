import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/recommendation.dart';
import '../providers/editorial_feed_controller.dart';
import 'cover_image.dart';

const editorialCardGap = 10.0;

class EditorialCardMetrics {
  EditorialCardMetrics(BuildContext context, double width)
    : scaler = MediaQuery.textScalerOf(context),
      direction = Directionality.of(context),
      insightStyle = Theme.of(context).textTheme.titleMedium!
          .copyWith(fontWeight: FontWeight.w700, height: 1.28),
      titleStyle = Theme.of(context).textTheme.bodySmall!.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        height: 1.25,
      ),
      metaStyle = Theme.of(context).textTheme.labelMedium!
          .copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      reasonColumns =
          width >= 330 && MediaQuery.textScalerOf(context).scale(1) <= 1.3
          ? 3
          : 2,
      withImage =
          width >= 385 && MediaQuery.textScalerOf(context).scale(1) <= 1.3,
      _width = width;

  static const horizontalPadding = 14.0;
  static const topPadding = 12.0;
  static const bottomPadding = 8.0;
  static const imageWidth = 80.0;
  static const imageGap = 10.0;
  final TextScaler scaler;
  final TextDirection direction;
  final TextStyle insightStyle;
  final TextStyle titleStyle;
  final TextStyle metaStyle;
  final int reasonColumns;
  final bool withImage;
  final double _width;

  double get reasonHeight => math.max(44, scaler.scale(14) + 22);
  double get pendingHeaderHeight => math.max(48, scaler.scale(16) + 25);
  double get toolbarHeight => math.max(48, scaler.scale(12) + 16);

  double height(Iterable<EditorialItem> items) {
    final rows = (DislikeReason.values.length / reasonColumns).ceil();
    final panelHeight = 2 * 10 + pendingHeaderHeight + rows * reasonHeight;
    var cardHeight = panelHeight;
    for (final item in items) {
      final hasImage = withImage && item.imageUrl.isNotEmpty;
      final contentWidth =
          _width -
          2 * horizontalPadding -
          (hasImage ? imageWidth + imageGap : 0);
      final contentHeight =
          _measure(
            item.summary.isEmpty ? _title(item) : item.summary,
            insightStyle,
            contentWidth,
          ) +
          (item.summary.isEmpty
              ? 0
              : 5 +
                    _measure(
                      _title(item),
                      titleStyle,
                      contentWidth,
                      maxLines: 2,
                    )) +
          5 +
          _measure('测', metaStyle, contentWidth, maxLines: 1);
      cardHeight = math.max(
        cardHeight,
        topPadding +
            math.max(hasImage ? 60 : 0, contentHeight) +
            toolbarHeight +
            bottomPadding,
      );
    }
    return cardHeight.ceilToDouble();
  }

  double _measure(
    String value,
    TextStyle style,
    double width, {
    int? maxLines,
  }) {
    final painter = TextPainter(
      text: TextSpan(text: value, style: style),
      textScaler: scaler,
      textDirection: direction,
      maxLines: maxLines,
      ellipsis: maxLines == null ? null : '…',
    )..layout(maxWidth: math.max(1, width));
    final height = painter.height;
    painter.dispose();
    return height;
  }
}

String _title(EditorialItem item) => item.title.isEmpty ? '未命名内容' : item.title;

String _duration(int seconds) {
  if (seconds == 0) return '';
  final hours = seconds ~/ 3600;
  final minutes = seconds ~/ 60 % 60;
  final remainder = seconds % 60;
  if (hours > 0) return minutes > 0 ? '$hours 小时 $minutes 分' : '$hours 小时';
  if (minutes == 0) return '$seconds 秒';
  return remainder > 0 ? '$minutes 分 $remainder 秒' : '$minutes 分';
}

class EditorialDislikeCard extends StatelessWidget {
  const EditorialDislikeCard({
    super.key,
    required this.metrics,
    required this.remaining,
    required this.selected,
    required this.undo,
    required this.choose,
  });

  final EditorialCardMetrics metrics;
  final int remaining;
  final DislikeReason? selected;
  final VoidCallback? undo;
  final ValueChanged<DislikeReason> choose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reasons = DislikeReason.values;
    return Card.outlined(
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: undo == null
            ? Center(child: Text('正在提交不喜欢…', style: theme.textTheme.labelLarge))
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    height: metrics.pendingHeaderHeight,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '原因可选 · ${remaining}s',
                            style: theme.textTheme.labelLarge,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: undo,
                          icon: const Icon(Icons.undo, size: 18),
                          label: const Text('撤销'),
                        ),
                      ],
                    ),
                  ),
                  for (
                    var start = 0;
                    start < reasons.length;
                    start += metrics.reasonColumns
                  )
                    SizedBox(
                      height: metrics.reasonHeight,
                      child: Row(
                        children: [
                          for (final reason
                              in reasons
                                  .skip(start)
                                  .take(metrics.reasonColumns))
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                ),
                                child: ChoiceChip(
                                  showCheckmark: false,
                                  selected: reason == selected,
                                  onSelected: (_) => choose(reason),
                                  label: Text(
                                    reason.label,
                                    textAlign: TextAlign.center,
                                  ),
                                  labelStyle: theme.textTheme.labelMedium,
                                  labelPadding: EdgeInsets.zero,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class EditorialCard extends StatelessWidget {
  const EditorialCard({
    super.key,
    required this.item,
    required this.metrics,
    required this.open,
    this.openReading,
    required this.save,
    required this.like,
    required this.dislike,
    required this.known,
    required this.likeKnown,
    required this.onMenuVisibility,
  });

  final EditorialItem item;
  final EditorialCardMetrics metrics;
  final VoidCallback open;
  final VoidCallback? openReading;
  final VoidCallback? save;
  final VoidCallback? like;
  final VoidCallback? dislike;
  final VoidCallback? known;
  final VoidCallback? likeKnown;
  final ValueChanged<bool> onMenuVisibility;

  Future<void> _showActions(BuildContext context) async {
    onMenuVisibility(true);
    final action = await showModalBottomSheet<VoidCallback>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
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
                title: Text(item.known ? '已懂' : '已懂，想看进阶'),
                enabled: !item.known && known != null,
                onTap: () => Navigator.pop(sheet, known),
              ),
              if (likeKnown != null)
                ListTile(
                  leading: const Icon(Icons.favorite_outline),
                  title: const Text('喜欢且已懂'),
                  enabled: !item.liked || !item.known,
                  onTap: () => Navigator.pop(sheet, likeKnown),
                ),
            ],
          ),
        ),
      ),
    );
    onMenuVisibility(false);
    if (context.mounted) action?.call();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final attribution = [
      switch (item.platform) {
        'github' => 'GitHub',
        'rss' => 'RSS',
        _ => sourcePlatformLabel(item.platform),
      },
      item.author,
      item.topic,
    ].where((text) => text.isNotEmpty).join(' · ');
    final duration = _duration(item.duration);
    final actionsEnabled = like != null || dislike != null || known != null;
    final card = Card.outlined(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: colors.surface,
      child: InkWell(
        onTap: open,
        onLongPress: actionsEnabled ? () => _showActions(context) : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            EditorialCardMetrics.horizontalPadding,
            EditorialCardMetrics.topPadding,
            EditorialCardMetrics.horizontalPadding,
            EditorialCardMetrics.bottomPadding,
          ),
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
                          Text(
                            item.summary.isEmpty ? _title(item) : item.summary,
                            style: metrics.insightStyle,
                          ),
                          if (item.summary.isNotEmpty) ...[
                            const SizedBox(height: 5),
                            Text(
                              _title(item),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: metrics.titleStyle,
                            ),
                          ],
                          const SizedBox(height: 5),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  attribution,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: metrics.metaStyle,
                                ),
                              ),
                              if (duration.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsetsDirectional.only(
                                    start: 6,
                                  ),
                                  child: Text(
                                    duration,
                                    style: metrics.metaStyle,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (metrics.withImage && item.imageUrl.isNotEmpty)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          start: EditorialCardMetrics.imageGap,
                        ),
                        child: ExcludeSemantics(
                          child: CoverImage(
                            url: item.imageUrl,
                            sourcePlatform: item.platform,
                            width: EditorialCardMetrics.imageWidth,
                            height: 60,
                            borderRadius: 8,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              SizedBox(
                height: metrics.toolbarHeight,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (openReading != null)
                      IconButton(
                        tooltip: '阅读版',
                        onPressed: openReading,
                        icon: const Icon(Icons.article_outlined),
                      ),
                    IconButton(
                      tooltip: item.liked ? '已喜欢' : '喜欢',
                      onPressed: item.liked ? null : like,
                      icon: Icon(
                        item.liked ? Icons.favorite : Icons.favorite_border,
                        color: item.liked ? colors.primary : null,
                      ),
                    ),
                    IconButton(
                      tooltip: item.saved ? '移出稍后看' : '加入稍后看',
                      onPressed: save,
                      icon: Icon(
                        item.saved ? Icons.bookmark : Icons.bookmark_outline,
                        color: item.saved ? colors.primary : null,
                      ),
                    ),
                    IconButton(
                      tooltip: '更多操作',
                      onPressed: actionsEnabled
                          ? () => _showActions(context)
                          : null,
                      icon: const Icon(Icons.more_horiz),
                    ),
                  ],
                ),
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

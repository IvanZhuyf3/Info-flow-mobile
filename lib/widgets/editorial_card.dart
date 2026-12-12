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
      titleStyle = Theme.of(context).textTheme.titleLarge!.copyWith(
        fontWeight: FontWeight.w700,
        height: 1.28,
      ),
      summaryStyle = Theme.of(context).textTheme.bodyMedium!.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        height: 1.35,
      ),
      metaStyle = Theme.of(context).textTheme.labelMedium!.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      statusStyle = Theme.of(context).textTheme.labelMedium!.copyWith(
        color: Theme.of(context).colorScheme.tertiary,
        fontWeight: FontWeight.w600,
      ),
      reasonColumns = switch (MediaQuery.textScalerOf(context).scale(1)) {
        > 2.5 => 1,
        <= 1.3 when width >= 330 => 3,
        _ => 2,
      },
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
  final TextStyle titleStyle;
  final TextStyle summaryStyle;
  final TextStyle metaStyle;
  final TextStyle statusStyle;
  final int reasonColumns;
  final bool withImage;
  final double _width;

  late final double reasonHeight = _reasonHeight();

  double _reasonHeight() {
    final labelWidth = (_width - 24) / reasonColumns - 24;
    final labelHeight = DislikeReason.values
        .map((reason) => _measure(reason.label, metaStyle, labelWidth))
        .reduce(math.max);
    return math.max(44, labelHeight + 26);
  }

  double get reasonHeaderHeight => math.max(48, scaler.scale(14) * 2.5 + 16);
  double get toolbarHeight => math.max(48, scaler.scale(12) + 16);

  late final double _panelHeight =
      2 * 10 +
      reasonHeaderHeight +
      (DislikeReason.values.length / reasonColumns).ceil() * reasonHeight;

  double height(EditorialItem item) {
    final hasImage = withImage && item.imageUrl.isNotEmpty;
    final status = _reviewStatus(item);
    final contentWidth =
        _width - 2 * horizontalPadding - (hasImage ? imageWidth + imageGap : 0);
    final contentHeight =
        _measure(_title(item), titleStyle, contentWidth) +
        (status != null ? 5 + _measure(status, statusStyle, contentWidth) : 0) +
        (item.summary.isEmpty
            ? 0
            : 5 + _measure(item.summary, summaryStyle, contentWidth)) +
        5 +
        _measure('测', metaStyle, contentWidth, maxLines: 1);
    return math
        .max(
          _panelHeight,
          topPadding +
              math.max(hasImage ? 60 : 0, contentHeight) +
              toolbarHeight +
              bottomPadding,
        )
        .ceilToDouble();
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

String? _reviewStatus(EditorialItem item) {
  if (item.unreviewed) return '未审阅 · 阅读版不可用';
  if (item.descriptionOnly) return '仅据简介审阅';
  return null;
}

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
    required this.selected,
    required this.undoing,
    required this.retry,
    required this.undo,
    this.close,
    required this.choose,
    this.favorite,
  });

  final EditorialCardMetrics metrics;
  final DislikeReason? selected;
  final bool undoing;
  final VoidCallback? retry;
  final VoidCallback undo;
  final VoidCallback? close;
  final ValueChanged<DislikeReason> choose;
  final Widget? favorite;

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
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              height: metrics.reasonHeaderHeight,
              child: Row(
                children: [
                  Expanded(
                    child: retry == null
                        ? Text(
                            undoing ? '正在撤销…' : '原因可选',
                            style: theme.textTheme.labelLarge,
                          )
                        : Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: TextButton(
                              onPressed: retry,
                              child: Text(undoing ? '撤销失败，重试' : '保存失败，重试'),
                            ),
                          ),
                  ),
                  TextButton.icon(
                    onPressed: undoing ? null : undo,
                    icon: const Icon(Icons.undo, size: 18),
                    label: const Text('撤销'),
                  ),
                  TextButton(
                    onPressed: close,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: const Text('收起'),
                  ),
                  ?favorite,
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
                        in reasons.skip(start).take(metrics.reasonColumns))
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: ChoiceChip(
                            showCheckmark: false,
                            selected: reason == selected,
                            onSelected: undoing ? null : (_) => choose(reason),
                            label: Text(
                              reason.label,
                              textAlign: TextAlign.center,
                            ),
                            labelStyle: theme.textTheme.labelMedium,
                            labelPadding: EdgeInsets.zero,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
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
    this.readingAction,
    required this.save,
    this.favorite,
    required this.like,
    required this.dislike,
    required this.known,
    required this.likeKnown,
    required this.onMenuVisibility,
  });

  final EditorialItem item;
  final EditorialCardMetrics metrics;
  final VoidCallback open;
  final Widget? readingAction;
  final VoidCallback? save;
  final Widget? favorite;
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
                leading: Icon(
                  item.hasDislike ? Icons.check : Icons.thumb_down_outlined,
                ),
                title: Text(item.hasDislike ? _dislikeLabel : '不喜欢'),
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

  String get _dislikeLabel => '✓ ${item.dislikeReason?.label ?? '不喜欢'}';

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
    final status = _reviewStatus(item);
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
                          Text(_title(item), style: metrics.titleStyle),
                          if (status != null) ...[
                            const SizedBox(height: 5),
                            Text(status, style: metrics.statusStyle),
                          ],
                          if (item.summary.isNotEmpty) ...[
                            const SizedBox(height: 5),
                            Text(item.summary, style: metrics.summaryStyle),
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
                    ?readingAction,
                    if (item.hasDislike)
                      Flexible(
                        child: Semantics(
                          selected: true,
                          child: OutlinedButton(
                            onPressed: dislike,
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                            ),
                            child: FittedBox(child: Text(_dislikeLabel)),
                          ),
                        ),
                      )
                    else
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
                    ?favorite,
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

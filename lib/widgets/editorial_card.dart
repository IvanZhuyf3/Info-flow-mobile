import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/recommendation.dart';
import '../providers/editorial_feed_controller.dart';
import 'cover_image.dart';
import 'hold_label_button.dart';

const editorialCardGap = 10.0;

enum EditorialReadingControl {
  ready('阅读版', Icons.article_outlined),
  create('创建阅读版', Icons.note_add_outlined),
  retry('重试阅读版', Icons.refresh),
  submitting('正在提交阅读版…', Icons.timelapse),
  pending('正在生成阅读版…', Icons.timelapse),
  deferred('等待生成阅读版…', Icons.schedule);

  const EditorialReadingControl(this.label, this.icon);
  final String label;
  final IconData icon;
}

typedef EditorialReadingAction = (
  EditorialReadingControl control,
  VoidCallback? onPressed,
);

enum _ReasonControl {
  status(['原因可选', '正在撤销…', '撤销失败，重试', '保存失败，重试']),
  undo(['撤销']),
  close(['收起']);

  const _ReasonControl(this.labels);
  final List<String> labels;
}

class EditorialCardMetrics {
  EditorialCardMetrics(
    BuildContext context,
    double width, {
    required this.showFavorite,
    required this.showLikeKnown,
  }) : scaler = MediaQuery.textScalerOf(context),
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
       actionStyle = Theme.of(context).textTheme.labelLarge!,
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
  static const _actionPadding = 8.0;
  static const _iconSize = Size.square(48);
  static const _runGap = 4.0;
  static const _panelGap = 4.0;
  static const _panelHorizontalPadding = 12.0;
  static const _panelVerticalPadding = 10.0;
  final TextScaler scaler;
  final TextDirection direction;
  final TextStyle titleStyle;
  final TextStyle summaryStyle;
  final TextStyle metaStyle;
  final TextStyle statusStyle;
  final TextStyle actionStyle;
  final int reasonColumns;
  final bool withImage;
  final bool showFavorite;
  final bool showLikeKnown;
  final double _width;

  double get _actionWidth => _width - 2 * horizontalPadding;
  double get _panelWidth => _width - 2 * _panelHorizontalPadding;
  Size get _collectionSize => Size(_iconSize.width * 2, _iconSize.height);
  bool get _groupCollection =>
      showFavorite && _actionWidth >= _collectionSize.width;

  late final _panelButtonSizes = {
    for (final control in _ReasonControl.values)
      control: _buttonSize(control.labels, _panelWidth),
  };

  late final _reasonButtonSizes = {
    for (final reason in DislikeReason.values)
      reason: _buttonSize([
        _checkedReasonLabel(reason),
      ], math.max(_iconSize.width, _actionWidth - 2 * _iconSize.width)),
  };

  Size _buttonSize(List<String> labels, double availableWidth) {
    final width = labels
        .map((label) => _measure(label, actionStyle, double.infinity).width)
        .reduce(math.max);
    final totalWidth = math.min(
      availableWidth,
      math.max(48.0, width.ceilToDouble() + 2 * _actionPadding),
    );
    final height = labels
        .map(
          (label) => _measure(
            label,
            actionStyle,
            totalWidth - 2 * _actionPadding,
          ).height,
        )
        .reduce(math.max);
    return Size(totalWidth, math.max(48.0, height.ceilToDouble() + 8));
  }

  double _wrapHeight(Iterable<Size> sizes, double width, {double spacing = 0}) {
    var height = 0.0;
    var runWidth = 0.0;
    var runHeight = 0.0;
    for (final size in sizes) {
      if (runWidth + spacing + size.width > width && runWidth > 0) {
        height += runHeight + _runGap;
        runWidth = 0;
        runHeight = 0;
      }
      runWidth += (runWidth > 0 ? spacing : 0) + size.width;
      runHeight = math.max(runHeight, size.height);
    }
    return height + runHeight;
  }

  Iterable<Size> _actionSizes(EditorialItem item, bool hasReading) => [
    if (hasReading) _iconSize,
    _iconSize,
    _reasonButtonSizes[item.dislikeReason] ?? _iconSize,
    if (showLikeKnown) _iconSize,
    if (_groupCollection)
      _collectionSize
    else ...[
      _iconSize,
      if (showFavorite) _iconSize,
    ],
  ];

  late final double reasonHeight = _reasonHeight();

  double _reasonHeight() {
    final labelWidth = _panelWidth / reasonColumns - 24;
    final labelHeight = DislikeReason.values
        .map((reason) => _measure(reason.label, metaStyle, labelWidth).height)
        .reduce(math.max);
    return math.max(44, labelHeight + 26);
  }

  late final double _panelHeight =
      2 * _panelVerticalPadding +
      _wrapHeight(
        [..._panelButtonSizes.values, if (showFavorite) _iconSize],
        _panelWidth,
        spacing: _panelGap,
      ) +
      (DislikeReason.values.length / reasonColumns).ceil() * reasonHeight;

  double height(EditorialItem item, {required bool hasReading}) {
    final hasImage = withImage && item.imageUrl.isNotEmpty;
    final status = _reviewStatus(item);
    final contentWidth =
        _width - 2 * horizontalPadding - (hasImage ? imageWidth + imageGap : 0);
    final contentHeight =
        _measure(_title(item), titleStyle, contentWidth).height +
        (status != null
            ? 5 + _measure(status, statusStyle, contentWidth).height
            : 0) +
        (item.summary.isEmpty
            ? 0
            : 5 + _measure(item.summary, summaryStyle, contentWidth).height) +
        5 +
        _measure('测', metaStyle, contentWidth, maxLines: 1).height;
    return math
        .max(
          _panelHeight,
          topPadding +
              math.max(hasImage ? 60 : 0, contentHeight) +
              _wrapHeight(_actionSizes(item, hasReading), _actionWidth) +
              bottomPadding,
        )
        .ceilToDouble();
  }

  Size _measure(String value, TextStyle style, double width, {int? maxLines}) {
    final painter = TextPainter(
      text: TextSpan(text: value, style: style),
      textScaler: scaler,
      textDirection: direction,
      maxLines: maxLines,
      ellipsis: maxLines == null ? null : '…',
    )..layout(maxWidth: math.max(1, width));
    final size = painter.size;
    painter.dispose();
    return size;
  }
}

String _title(EditorialItem item) => item.title.isEmpty ? '未命名内容' : item.title;

String _checkedReasonLabel(DislikeReason reason) => '✓ ${reason.label}';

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

Widget _reasonControlButton(
  BuildContext context,
  EditorialCardMetrics metrics,
  _ReasonControl control,
  String label,
  VoidCallback? onPressed,
) {
  final colors = Theme.of(context).colorScheme;
  return SizedBox.fromSize(
    size: metrics._panelButtonSizes[control]!,
    child: OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: colors.outlineVariant),
        minimumSize: Size.zero,
        padding: const EdgeInsets.symmetric(
          horizontal: EditorialCardMetrics._actionPadding,
          vertical: 4,
        ),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: metrics.actionStyle,
      ),
      child: Text(label, textAlign: TextAlign.center),
    ),
  );
}

Widget _iconControl(
  BuildContext context,
  String label,
  IconData icon,
  VoidCallback? onPressed, {
  bool selected = false,
}) => SizedBox.fromSize(
  size: EditorialCardMetrics._iconSize,
  child: HoldLabelButton(
    label: label,
    onPressed: onPressed,
    selected: selected,
    child: Icon(
      icon,
      color: selected && onPressed != null
          ? Theme.of(context).colorScheme.primary
          : null,
    ),
  ),
);

Widget _favoriteControl(
  BuildContext context,
  EditorialItem item,
  VoidCallback? favorite,
) => _iconControl(
  context,
  item.favorited ? '取消收藏' : '收藏',
  item.favorited ? Icons.star : Icons.star_border,
  favorite,
  selected: item.favorited,
);

class EditorialDislikeCard extends StatelessWidget {
  const EditorialDislikeCard({
    super.key,
    required this.item,
    required this.metrics,
    required this.selected,
    required this.undoing,
    required this.retry,
    required this.undo,
    this.close,
    required this.choose,
    this.favorite,
  });

  final EditorialItem item;
  final EditorialCardMetrics metrics;
  final DislikeReason? selected;
  final bool undoing;
  final VoidCallback? retry;
  final VoidCallback undo;
  final VoidCallback? close;
  final ValueChanged<DislikeReason> choose;
  final VoidCallback? favorite;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reasons = DislikeReason.values;
    return Card.outlined(
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: EditorialCardMetrics._panelHorizontalPadding,
          vertical: EditorialCardMetrics._panelVerticalPadding,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Wrap(
              spacing: EditorialCardMetrics._panelGap,
              runSpacing: EditorialCardMetrics._runGap,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (retry != null)
                  _reasonControlButton(
                    context,
                    metrics,
                    _ReasonControl.status,
                    undoing ? '撤销失败，重试' : '保存失败，重试',
                    retry,
                  )
                else
                  SizedBox.fromSize(
                    size: metrics._panelButtonSizes[_ReasonControl.status],
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        undoing ? '正在撤销…' : '原因可选',
                        style: metrics.actionStyle,
                      ),
                    ),
                  ),
                _reasonControlButton(
                  context,
                  metrics,
                  _ReasonControl.undo,
                  '撤销',
                  undoing ? null : undo,
                ),
                _reasonControlButton(
                  context,
                  metrics,
                  _ReasonControl.close,
                  '收起',
                  close,
                ),
                if (metrics.showFavorite)
                  _favoriteControl(context, item, favorite),
              ],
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
    required this.swipeLike,
    required this.dislike,
    required this.likeKnown,
  });

  final EditorialItem item;
  final EditorialCardMetrics metrics;
  final VoidCallback open;
  final EditorialReadingAction? readingAction;
  final VoidCallback? save;
  final VoidCallback? favorite;
  final VoidCallback? like;
  final VoidCallback? swipeLike;
  final VoidCallback? dislike;
  final VoidCallback? likeKnown;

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
    final likedOnly = item.liked && (!item.known || !metrics.showLikeKnown);
    final likedAndKnown = item.liked && item.known;
    final dislikeReason = item.dislikeReason;
    final collectionControls = [
      _iconControl(
        context,
        item.saved ? '取消稍后看' : '稍后看',
        item.saved ? Icons.bookmark : Icons.bookmark_outline,
        save,
        selected: item.saved,
      ),
      if (metrics.showFavorite) _favoriteControl(context, item, favorite),
    ];
    final card = Card.outlined(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: colors.surface,
      child: InkWell(
        onTap: open,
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
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  runSpacing: EditorialCardMetrics._runGap,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (readingAction case (final control, final onPressed))
                      _iconControl(
                        context,
                        control.label,
                        control.icon,
                        onPressed,
                      ),
                    _iconControl(
                      context,
                      likedOnly ? '撤销喜欢' : '喜欢',
                      likedOnly ? Icons.favorite : Icons.favorite_border,
                      like,
                      selected: likedOnly,
                    ),
                    if (dislikeReason != null)
                      _checkedDislikeControl(context, dislikeReason)
                    else
                      _iconControl(
                        context,
                        item.hasDislike ? '修改或撤销不喜欢' : '不喜欢',
                        item.hasDislike
                            ? Icons.thumb_down
                            : Icons.thumb_down_outlined,
                        dislike,
                        selected: item.hasDislike,
                      ),
                    if (metrics.showLikeKnown)
                      _iconControl(
                        context,
                        likedAndKnown ? '撤销喜欢且已懂' : '喜欢且已懂',
                        likedAndKnown ? Icons.school : Icons.school_outlined,
                        likeKnown,
                        selected: likedAndKnown,
                      ),
                    if (metrics._groupCollection)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: collectionControls,
                      )
                    else
                      ...collectionControls,
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (swipeLike == null && dislike == null) return card;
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
              if (!item.liked) swipeLike?.call();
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

  Widget _checkedDislikeControl(BuildContext context, DislikeReason reason) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox.fromSize(
      size: metrics._reasonButtonSizes[reason]!,
      child: HoldLabelButton(
        label: '${reason.label}，修改或撤销不喜欢',
        onPressed: dislike,
        selected: true,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            shape: StadiumBorder(
              side: BorderSide(color: colors.outlineVariant),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: EditorialCardMetrics._actionPadding,
              vertical: 4,
            ),
            child: Text(
              _checkedReasonLabel(reason),
              style: metrics.actionStyle.copyWith(color: colors.primary),
              textAlign: TextAlign.center,
            ),
          ),
        ),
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

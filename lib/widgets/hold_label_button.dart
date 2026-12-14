import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../services/hold_label_preferences.dart';
import '../theme/app_theme.dart';

class HoldLabelButton extends StatefulWidget {
  const HoldLabelButton({
    super.key,
    required this.label,
    required this.child,
    required this.onPressed,
    this.selected = false,
  });

  final String label;
  final Widget child;
  final VoidCallback? onPressed;
  final bool selected;

  @override
  State<HoldLabelButton> createState() => _HoldLabelButtonState();
}

class _HoldLabelButtonState extends State<HoldLabelButton> {
  static _HoldLabelButtonState? _activeOwner;
  final _tooltipKey = GlobalKey<TooltipState>();
  Timer? _dismissTimer;
  bool _pointerInside = false;
  bool _showing = false;

  void _hideLabel() {
    _dismissTimer?.cancel();
    _dismissTimer = null;
    if (identical(_activeOwner, this)) {
      _activeOwner = null;
      Tooltip.dismissAllToolTips();
    }
    _showing = false;
  }

  void _showLabel() {
    if (!_pointerInside || !mounted) return;
    _dismissTimer?.cancel();
    final previous = _activeOwner;
    if (previous != null && !identical(previous, this)) previous._hideLabel();
    _showing = _tooltipKey.currentState?.ensureTooltipVisible() ?? false;
    if (_showing) _activeOwner = this;
  }

  void _endHold() {
    _pointerInside = false;
    if (_showing) {
      _dismissTimer?.cancel();
      _dismissTimer = Timer(const Duration(milliseconds: 700), _hideLabel);
    }
  }

  @override
  void didUpdateWidget(covariant HoldLabelButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.label != widget.label) _hideLabel();
  }

  @override
  void dispose() {
    _hideLabel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return ValueListenableBuilder<Duration>(
      valueListenable: HoldLabelPreferences.delay,
      builder: (context, delay, child) => Semantics(
        button: true,
        label: widget.label,
        enabled: widget.onPressed != null,
        selected: widget.selected,
        onTap: widget.onPressed,
        child: ExcludeSemantics(
          child: Tooltip(
            key: _tooltipKey,
            message: widget.label,
            triggerMode: TooltipTriggerMode.manual,
            preferBelow: false,
            verticalOffset: 32,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: dark ? AppPalette.light.line : AppPalette.light.ink,
              borderRadius: BorderRadius.circular(8),
            ),
            textStyle: theme.textTheme.bodySmall?.copyWith(
              color: dark ? AppPalette.light.ink : AppPalette.light.surface,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
            excludeFromSemantics: true,
            ignorePointer: true,
            child: Listener(
              onPointerDown: (_) {
                _hideLabel();
                _pointerInside = true;
              },
              onPointerMove: (event) {
                final box = context.findRenderObject() as RenderBox?;
                if (box != null &&
                    !(Offset.zero & box.size).contains(event.localPosition)) {
                  _pointerInside = false;
                  _hideLabel();
                }
              },
              onPointerCancel: (_) {
                _pointerInside = false;
                _hideLabel();
              },
              child: RawGestureDetector(
                key: ValueKey(delay),
                behavior: HitTestBehavior.opaque,
                gestures: <Type, GestureRecognizerFactory>{
                  LongPressGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                        LongPressGestureRecognizer
                      >(() => LongPressGestureRecognizer(duration: delay), (
                        recognizer,
                      ) {
                        recognizer.onLongPress = _showLabel;
                        recognizer.onLongPressEnd = (_) => _endHold();
                        recognizer.onLongPressCancel = () {
                          _pointerInside = false;
                          _hideLabel();
                        };
                      }),
                },
                child: InkResponse(
                  // Disabled actions still consume taps so the card cannot open.
                  onTap: () => widget.onPressed?.call(),
                  containedInkWell: true,
                  highlightShape: BoxShape.rectangle,
                  radius: 24,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    child: Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: widget.child,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

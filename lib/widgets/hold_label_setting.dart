import 'package:flutter/material.dart';

import '../services/hold_label_preferences.dart';

class HoldLabelSetting extends StatefulWidget {
  const HoldLabelSetting({super.key});

  @override
  State<HoldLabelSetting> createState() => _HoldLabelSettingState();
}

class _HoldLabelSettingState extends State<HoldLabelSetting> {
  int? _previewMilliseconds;
  bool _saving = false;

  static String _seconds(int milliseconds) =>
      '${(milliseconds / 1000).toStringAsFixed(1)} 秒';

  Future<void> _save(double value) async {
    final milliseconds = value.round();
    if (milliseconds == HoldLabelPreferences.delay.value.inMilliseconds) {
      setState(() => _previewMilliseconds = null);
      return;
    }
    setState(() => _saving = true);
    final saved = await HoldLabelPreferences.setMilliseconds(milliseconds);
    if (!mounted) return;
    setState(() {
      _previewMilliseconds = null;
      _saving = false;
    });
    if (!saved) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('长按时长保存失败，请重试')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hintStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return ValueListenableBuilder<Duration>(
      valueListenable: HoldLabelPreferences.delay,
      builder: (context, delay, _) {
        final milliseconds = _previewMilliseconds ?? delay.inMilliseconds;
        return Card.outlined(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '图标长按时长',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      _seconds(milliseconds),
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text('按住图标查看操作名称，松手不会执行。', style: hintStyle),
                Semantics(
                  label: '图标长按时长',
                  child: Slider(
                    value: milliseconds.toDouble(),
                    min: 200,
                    max: 1200,
                    divisions: 10,
                    semanticFormatterCallback: (value) =>
                        _seconds(value.round()),
                    onChanged: _saving
                        ? null
                        : (value) => setState(
                            () => _previewMilliseconds = value.round(),
                          ),
                    onChangeEnd: _saving ? null : _save,
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(_seconds(200), style: hintStyle),
                    Text(_seconds(1200), style: hintStyle),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class HoldLabelPreferences {
  HoldLabelPreferences._();

  static const _key = 'hold_label_delay_ms';
  static const _defaultMilliseconds = 500;
  static final ValueNotifier<Duration> delay = ValueNotifier(
    const Duration(milliseconds: _defaultMilliseconds),
  );
  static Future<void> _queue = Future<void>.value();

  static Future<T> _serial<T>(Future<T> Function() operation) {
    final result = _queue.then((_) => operation());
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  static Future<void> load() => _serial(() async {
    var milliseconds = _defaultMilliseconds;
    try {
      final preferences = await SharedPreferences.getInstance();
      milliseconds = preferences.getInt(_key) ?? _defaultMilliseconds;
    } catch (_) {
      // A damaged or unavailable preference should not prevent startup.
    }
    delay.value = Duration(milliseconds: milliseconds.clamp(200, 1200));
  });

  static Future<bool> setMilliseconds(int value) => _serial(() async {
    final milliseconds = value.clamp(200, 1200);
    try {
      final preferences = await SharedPreferences.getInstance();
      final saved = await preferences.setInt(_key, milliseconds);
      if (saved) delay.value = Duration(milliseconds: milliseconds);
      return saved;
    } catch (_) {
      return false;
    }
  });
}

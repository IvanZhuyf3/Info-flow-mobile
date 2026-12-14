import 'package:flutter_test/flutter_test.dart';
import 'package:openbiliclaw_app/services/hold_label_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    HoldLabelPreferences.delay.value = const Duration(milliseconds: 500);
  });

  test('defaults and persists bounded milliseconds', () async {
    await HoldLabelPreferences.load();
    expect(HoldLabelPreferences.delay.value.inMilliseconds, 500);
    expect(await HoldLabelPreferences.setMilliseconds(1600), isTrue);
    expect(HoldLabelPreferences.delay.value.inMilliseconds, 1200);
    HoldLabelPreferences.delay.value = const Duration(milliseconds: 500);
    await HoldLabelPreferences.load();
    expect(HoldLabelPreferences.delay.value.inMilliseconds, 1200);
  });

  test('concurrent writes are committed in order', () async {
    final results = await Future.wait([
      HoldLabelPreferences.setMilliseconds(300),
      HoldLabelPreferences.setMilliseconds(900),
    ]);
    expect(results, [true, true]);
    expect(HoldLabelPreferences.delay.value.inMilliseconds, 900);
    await HoldLabelPreferences.load();
    expect(HoldLabelPreferences.delay.value.inMilliseconds, 900);
  });

  test('invalid stored type safely resets to default', () async {
    SharedPreferences.setMockInitialValues({'hold_label_delay_ms': 'invalid'});
    await HoldLabelPreferences.load();
    expect(HoldLabelPreferences.delay.value.inMilliseconds, 500);
  });
}

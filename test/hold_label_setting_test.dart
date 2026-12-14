import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openbiliclaw_app/api/client.dart';
import 'package:openbiliclaw_app/services/hold_label_preferences.dart';
import 'package:openbiliclaw_app/services/tailnet_service.dart';
import 'package:openbiliclaw_app/services/tailnet_service_stub.dart' as stub;
import 'package:openbiliclaw_app/views/settings_view.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'long-press timing previews while dragging and saves on release',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      HoldLabelPreferences.delay.value = const Duration(milliseconds: 500);
      addTearDown(() {
        HoldLabelPreferences.delay.value = const Duration(milliseconds: 500);
      });
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final client = ApiClient(
        directClientFactory: () =>
            throw StateError('Unexpected backend request'),
      );
      final tailnet = stub.createTailnetService();
      addTearDown(tailnet.dispose);
      final app = MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: client),
          ChangeNotifierProvider<TailnetService>.value(value: tailnet),
        ],
        child: const MaterialApp(home: SettingsView(connectionOnly: true)),
      );

      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      expect(find.text('设置'), findsOneWidget);
      expect(find.text('按住图标查看操作名称，松手不会执行。'), findsOneWidget);
      expect(find.text('0.5 秒'), findsOneWidget);
      final slider = find.byType(Slider);
      final bounds = tester.getRect(slider);
      expect(bounds.top, greaterThan(tester.getBottomLeft(find.text('保存')).dy));
      final gesture = await tester.startGesture(bounds.center);
      await gesture.moveTo(Offset(bounds.right - 1, bounds.center.dy));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(slider).value, 1200);
      expect(find.text('1.2 秒'), findsNWidgets(2));
      expect(HoldLabelPreferences.delay.value.inMilliseconds, 500);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(HoldLabelPreferences.delay.value.inMilliseconds, 1200);

      await tester.pumpWidget(const SizedBox.shrink());
      HoldLabelPreferences.delay.value = const Duration(milliseconds: 500);
      await HoldLabelPreferences.load();
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(slider).value, 1200);
      expect(tester.takeException(), isNull);
    },
  );
}

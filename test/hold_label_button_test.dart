import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openbiliclaw_app/services/hold_label_preferences.dart';
import 'package:openbiliclaw_app/widgets/hold_label_button.dart';

void main() {
  setUp(
    () => HoldLabelPreferences.delay.value = const Duration(milliseconds: 500),
  );

  Widget button(VoidCallback? onPressed, {VoidCallback? onCard}) => MaterialApp(
    home: Scaffold(
      body: Center(
        child: GestureDetector(
          onTap: onCard,
          child: HoldLabelButton(
            label: 'Action label',
            onPressed: onPressed,
            child: const Icon(Icons.star),
          ),
        ),
      ),
    ),
  );

  testWidgets('custom threshold reveals label; release never taps', (
    tester,
  ) async {
    HoldLabelPreferences.delay.value = const Duration(milliseconds: 800);
    var taps = 0;
    await tester.pumpWidget(button(() => taps++));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldLabelButton)),
    );
    await tester.pump(const Duration(milliseconds: 799));
    expect(find.text('Action label'), findsNothing);
    await tester.pump(const Duration(milliseconds: 2));
    expect(find.text('Action label'), findsOneWidget);
    await gesture.up();
    await tester.pump();
    expect(taps, 0);
    await tester.pump(const Duration(milliseconds: 701));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Action label'), findsNothing);
  });

  testWidgets('short tap activates only action, including after a long hold', (
    tester,
  ) async {
    var taps = 0;
    var cards = 0;
    await tester.pumpWidget(button(() => taps++, onCard: () => cards++));
    var gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldLabelButton)),
    );
    await tester.pump(const Duration(milliseconds: 510));
    await gesture.up();
    await tester.pump();
    expect(taps, 0);
    await tester.tap(find.byType(HoldLabelButton));
    await tester.pump();
    expect(taps, 1);
    expect(cards, 0);
  });

  testWidgets('dragging to scroll cancels hold', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              HoldLabelButton(
                label: 'Action label',
                onPressed: () => taps++,
                child: const Icon(Icons.star),
              ),
              const SizedBox(height: 1800),
            ],
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldLabelButton)),
    );
    await gesture.moveBy(const Offset(0, -100));
    await tester.pump(const Duration(milliseconds: 700));
    await gesture.up();
    await tester.pump();
    expect(find.text('Action label'), findsNothing);
    expect(taps, 0);
  });

  testWidgets('dispose removes visible overlay and delayed timer', (
    tester,
  ) async {
    await tester.pumpWidget(button(() {}));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldLabelButton)),
    );
    await tester.pump(const Duration(milliseconds: 510));
    expect(find.text('Action label'), findsOneWidget);
    await gesture.up();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Action label'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long label near right edge stays on screen', (tester) async {
    const label = 'A long action label near the right screen edge';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.centerRight,
            child: HoldLabelButton(
              label: label,
              onPressed: () {},
              child: const Icon(Icons.star),
            ),
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldLabelButton)),
    );
    await tester.pump(const Duration(milliseconds: 510));
    await tester.pump(const Duration(milliseconds: 200));
    final rect = tester.getRect(find.text(label));
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(
      rect.right,
      lessThanOrEqualTo(
        tester.view.physicalSize.width / tester.view.devicePixelRatio,
      ),
    );
    await gesture.up();
    await tester.pump(const Duration(seconds: 1));
  });

  for (final removePrevious in [false, true]) {
    testWidgets(
      'previous tooltip cannot dismiss next (removed: $removePrevious)',
      (tester) async {
        Widget screen(bool showFirst) => MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                if (showFirst)
                  HoldLabelButton(
                    key: const ValueKey('first'),
                    label: 'First label',
                    onPressed: () {},
                    child: const Icon(Icons.star),
                  ),
                HoldLabelButton(
                  key: const ValueKey('second'),
                  label: 'Second label',
                  onPressed: () {},
                  child: const Icon(Icons.favorite),
                ),
              ],
            ),
          ),
        );
        await tester.pumpWidget(screen(true));
        final first = await tester.startGesture(
          tester.getCenter(find.byKey(const ValueKey('first'))),
        );
        await tester.pump(const Duration(milliseconds: 510));
        await first.up();
        await tester.pump();
        final second = await tester.startGesture(
          tester.getCenter(find.byKey(const ValueKey('second'))),
        );
        await tester.pump(const Duration(milliseconds: 510));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('Second label'), findsOneWidget);
        if (removePrevious) {
          await tester.pumpWidget(screen(false));
        }
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Second label'), findsOneWidget);
        await second.up();
        await tester.pump(const Duration(milliseconds: 701));
        await tester.pump(const Duration(milliseconds: 250));
      },
    );
  }
  testWidgets('disabled action remains inspectable and consumes taps', (
    tester,
  ) async {
    var cards = 0;
    await tester.pumpWidget(button(null, onCard: () => cards++));
    await tester.tap(find.byType(HoldLabelButton));
    expect(cards, 0);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldLabelButton)),
    );
    await tester.pump(const Duration(milliseconds: 510));
    expect(find.text('Action label'), findsOneWidget);
    await gesture.up();
    await tester.pump(const Duration(seconds: 1));
  });
}

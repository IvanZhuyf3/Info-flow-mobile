import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openbiliclaw_app/api/client.dart';
import 'package:openbiliclaw_app/providers/editorial_feed_controller.dart';
import 'package:openbiliclaw_app/views/editorial_home_view.dart';
import 'package:openbiliclaw_app/views/reader_web_view.dart';
import 'package:provider/provider.dart';

const _bvid = 'BV1234567890';
const _source = 'https://www.bilibili.com/video/$_bvid?p=2';
const _ready = {
  'status': 'ready',
  'mode': 'text',
  'artifact_id': 'test_article-03',
  'reading_url': 'https://example.com/unused?token=untrusted',
};

Map<String, dynamic> _item(String id, {Object? reading}) => {
  'id': id,
  'title': 'Card $id',
  'url': _source,
  'platform': 'bilibili',
  'reading': ?reading,
};

http.Response _json(Map<String, Object?> body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Widget _app(ApiClient client) => Provider.value(
  value: client,
  child: const MaterialApp(home: EditorialHomeView()),
);

void main() {
  test('retains ready artifacts when applying local feedback', () {
    for (final mode in ['text', 'illustrated']) {
      final item = EditorialItem.fromJson(
        _item('a', reading: {..._ready, 'mode': mode}),
      );
      final updated = item.withFeedback(saved: true, liked: true, known: true);
      expect(updated.reading?.canOpen, isTrue);
      expect(updated.reading?.mode, mode);
      expect(updated.reading?.artifactId, 'test_article-03');
    }
  });

  test('a late reading refresh cannot override a newer list load', () async {
    final stale = Completer<http.Response>();
    var requests = 0;
    final client = ApiClient(
      directClientFactory: () => MockClient((_) async {
        requests++;
        if (requests == 2) return stale.future;
        return _json({
          'state': 'ready',
          'edition': 'current',
          'items': [
            _item(
              'item',
              reading: requests == 1 ? {'status': 'pending'} : _ready,
            ),
          ],
        });
      }),
    );
    final controller = EditorialFeedController(EditorialFeedApi(client));
    addTearDown(controller.dispose);
    await controller.load(EditorialBucket.feed);

    final refresh = controller.refreshReadings();
    await controller.load(EditorialBucket.feed);
    stale.complete(
      _json({
        'state': 'ready',
        'items': [
          _item('item', reading: {..._ready, 'artifact_id': 'older'}),
        ],
      }),
    );
    await refresh;
    expect(
      controller.items(EditorialBucket.feed).single.reading?.artifactId,
      _ready['artifact_id'],
    );
    expect(controller.canRefreshReadings, isFalse);
  });

  testWidgets('refreshes pending readings in place only in the foreground', (
    tester,
  ) async {
    final loads = <String, int>{};
    var refillRequests = 0;
    var ready = false;
    final client = ApiClient(
      directClientFactory: () => MockClient((request) async {
        if (request.method == 'POST') {
          if (request.url.path.endsWith('/refill')) refillRequests++;
          return _json({'ok': true});
        }
        final bucket = request.url.queryParameters['bucket']!;
        loads.update(bucket, (count) => count + 1, ifAbsent: () => 1);
        final cards = [
          for (var i = 0; i < 7; i++)
            _item(
              '$bucket-$i',
              reading: i != 4
                  ? null
                  : ready
                  ? _ready
                  : {'status': bucket == 'feed' ? 'pending' : 'deferred'},
            ),
        ];
        return _json({
          'state': ready ? 'refilling' : 'ready',
          'edition': ready ? 'different' : 'current',
          if (ready) 'resume_id': '$bucket-0',
          'items': ready
              ? [
                  _item('new-$bucket'),
                  for (final card in cards.reversed)
                    {...card, 'title': 'Changed ${card['id']}'},
                ]
              : cards,
        });
      }),
    );
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    final positions = <String, Rect>{};
    for (final bucket in ['feed', 'later']) {
      if (bucket == 'later') {
        await tester.tap(find.text('稍后看'));
        await tester.pumpAndSettle();
      }
      final card = find.text('Card $bucket-4');
      await tester.scrollUntilVisible(card, 260);
      await tester.pumpAndSettle();
      positions[bucket] = tester.getRect(card);
    }
    expect(refillRequests, 1);
    expect(find.byTooltip('阅读版'), findsNothing);
    final initialLoads = Map<String, int>.of(loads);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    ready = true;
    await tester.pump(const Duration(minutes: 2));
    expect(loads, initialLoads);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 29));
    expect(loads, initialLoads);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(loads, {
      for (final entry in initialLoads.entries) entry.key: entry.value + 1,
    });

    for (final bucket in ['later', 'feed']) {
      if (bucket == 'feed') {
        await tester.tap(find.text('信息流'));
        await tester.pumpAndSettle();
      }
      expect(find.byTooltip('阅读版'), findsOneWidget);
      expect(tester.getRect(find.text('Card $bucket-4')), positions[bucket]);
      expect(find.text('Card new-$bucket'), findsNothing);
      expect(find.textContaining('Changed'), findsNothing);
    }
    final finishedLoads = Map<String, int>.of(loads);
    await tester.pump(const Duration(minutes: 2));
    expect(loads, finishedLoads);
    expect(refillRequests, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('limits requests for readings that stay deferred', (
    tester,
  ) async {
    var reads = 0;
    final client = ApiClient(
      directClientFactory: () => MockClient((request) async {
        expect(request.method, 'GET');
        reads++;
        return _json({
          'state': 'ready',
          'items': [
            _item('waiting', reading: {'status': 'deferred'}),
          ],
        });
      }),
    );
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    for (var i = 0; i < 18; i++) {
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
    }
    expect(reads, 13);
    expect(find.text('Card waiting'), findsOneWidget);
  });

  testWidgets('omits the entry on old and unusable reading metadata', (
    tester,
  ) async {
    final client = ApiClient(
      directClientFactory: () => MockClient(
        (_) async => _json({
          'state': 'ready',
          'items': [
            _item('legacy'),
            _item('malformed', reading: 'ready'),
            for (final status in ['pending', 'failed', 'deferred', 'unknown'])
              _item(status, reading: {..._ready, 'status': status}),
            _item('invalid', reading: {..._ready, 'artifact_id': '../other'}),
          ],
        }),
      ),
    );
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    expect(find.text('Card legacy'), findsOneWidget);
    expect(find.byTooltip('阅读版'), findsNothing);
    await tester.scrollUntilVisible(find.text('Card invalid'), 350);
    await tester.pumpAndSettle();
    expect(find.byTooltip('阅读版'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('opens ready articles from both lists and keeps video separate', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final events = <Map<String, dynamic>>[];
    final client = ApiClient(
      scheme: 'https',
      host: 'reader.example',
      port: 8443,
      basePath: '/info-flow/',
      directClientFactory: () => MockClient((request) async {
        if (request.method == 'POST') {
          events.add(jsonDecode(request.body) as Map<String, dynamic>);
          return _json({'ok': true});
        }
        final later = request.url.queryParameters['bucket'] == 'later';
        return _json({
          'state': 'ready',
          'edition': '2026-12-11',
          'items': [_item(later ? 'later' : 'feed', reading: _ready)],
        });
      }),
    );

    const bilibili = MethodChannel('io.infoflow.personal/bilibili');
    final nativeCalls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(bilibili, (call) async {
      nativeCalls.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(bilibili, null));

    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    final card = find.text('Card feed');
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(nativeCalls.single.method, 'openVideo');
    expect(nativeCalls.single.arguments, {'url': _source});
    expect(find.byType(ReaderWebView), findsNothing);
    events.clear();

    for (final bucket in ['feed', 'later']) {
      if (bucket == 'later') {
        await tester.tap(find.text('稍后看'));
        await tester.pumpAndSettle();
        expect(find.text('Card later'), findsOneWidget);
      }
      await tester.tap(find.byTooltip('阅读版'));
      await tester.pumpAndSettle();
      final route = tester.widget<ReaderWebView>(find.byType(ReaderWebView));
      expect(route.client, same(client));
      expect(route.originalBvid, _bvid);
      expect(
        ReaderWebView.pageUri(route.client, route.reading).toString(),
        'https://reader.example:8443/info-flow/api/reading/test_article-03/page',
      );
      expect(nativeCalls, hasLength(1));
      expect(
        events.singleWhere(
          (event) => event['action'] == 'open' && event['bucket'] == bucket,
        ),
        {'id': bucket, 'bucket': bucket, 'action': 'open'},
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Card $bucket'), findsOneWidget);
    }

    await tester.drag(find.text('Card later'), const Offset(250, 0));
    await tester.pumpAndSettle();
    expect(events.where((event) => event['action'] == 'like'), hasLength(1));
    expect(find.byTooltip('阅读版'), findsOneWidget);
    await tester.drag(find.text('Card later'), const Offset(-250, 0));
    await tester.pumpAndSettle();
    expect(find.text('撤销'), findsOneWidget);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('阅读版'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}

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
import 'package:openbiliclaw_app/widgets/hold_label_button.dart';
import 'package:provider/provider.dart';

Finder _cardAction(String label) => find.byWidgetPredicate(
  (widget) => widget is HoldLabelButton && widget.label == label,
  description: 'card action "$label"',
);

const _bvid = 'BV1234567890';
const _source = 'https://www.bilibili.com/video/$_bvid?p=2';
const _ready = {
  'status': 'ready',
  'mode': 'text',
  'artifact_id': 'test_article-03',
  'reading_url': 'https://example.com/unused?token=untrusted',
};

Map<String, dynamic> _item(
  String id, {
  Object? reading,
  bool eligible = false,
  String platform = 'bilibili',
}) => {
  'id': id,
  'title': 'Card $id',
  'url': _source,
  'platform': platform,
  'reading': ?reading,
  if (eligible) 'can_create_reading': true,
};

http.Response _json(Map<String, Object?> body, [int status = 200]) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

Widget _app(ApiClient client) => Provider.value(
  value: client,
  child: const MaterialApp(home: EditorialHomeView()),
);

void main() {
  testWidgets(
    'YouTube shows the review evidence and keeps playback available',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const id = 'youtube:Ab9-efgh_jK';
      const url = 'https://www.youtube.com/watch?v=Ab9-efgh_jK';
      final payload = {
        ..._item(id, eligible: true, platform: 'youtube', reading: _ready),
        'url': url,
        'title': 'YouTube 视频原题',
        'summary': '依据简介撰写的推荐词',
        'description_only': true,
      };
      final item = EditorialItem.fromJson(payload).withFeedback(saved: true);
      expect(item.descriptionOnly, isTrue);
      expect(item.unreviewed, isFalse);
      expect(item.reading, isNull);
      expect(item.canCreateReading, isFalse);
      final client = ApiClient(
        directClientFactory: () => MockClient(
          (_) async => _json({
            'state': 'ready',
            'items': [payload],
          }),
        ),
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const youtube = MethodChannel('io.infoflow.personal/youtube');
      final nativeCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(youtube, (call) async {
        nativeCalls.add(call);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(youtube, null));
      await tester.pumpWidget(
        Provider.value(
          value: client,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: const EditorialHomeView(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final title = find.text('YouTube 视频原题');
      final status = find.text('仅据简介审阅');
      final summary = find.text('依据简介撰写的推荐词');
      expect(find.text('YouTube'), findsOneWidget);
      expect(
        tester.getTopLeft(status).dy,
        greaterThan(tester.getTopLeft(title).dy),
      );
      expect(
        tester.getTopLeft(status).dy,
        lessThan(tester.getTopLeft(summary).dy),
      );
      expect(find.text('未审阅 · 阅读版不可用'), findsNothing);
      expect(_cardAction('创建阅读版'), findsNothing);
      expect(_cardAction('阅读版'), findsNothing);
      expect(_cardAction('稍后看'), findsOneWidget);
      await tester.tap(title);
      await tester.pumpAndSettle();
      expect(nativeCalls.single.method, 'openVideo');
      expect(nativeCalls.single.arguments, {'url': url});
      expect(find.byType(ReaderWebView), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  test(
    'unreviewed cards drop conflicting reading metadata and creation flags',
    () {
      for (final status in ['pending', 'deferred', 'ready', 'failed']) {
        final item = EditorialItem.fromJson({
          ..._item(
            'unreviewed',
            eligible: true,
            reading: {..._ready, 'status': status},
          ),
          'unreviewed': true,
          'summary': '原视频简介',
        });
        final updated = item.withFeedback(saved: true);
        expect(updated.unreviewed, isTrue);
        expect(updated.reading, isNull);
        expect(updated.canCreateReading, isFalse);
        expect(updated.summary, '原视频简介');
      }
    },
  );

  testWidgets('unreviewed video keeps original playback on a narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final requests = <String>[];
    final client = ApiClient(
      directClientFactory: () => MockClient((request) async {
        requests.add('${request.method} ${request.url.path}');
        return _json({
          'state': 'ready',
          'items': [
            {
              ..._item(
                'untouched',
                eligible: true,
                reading: {'status': 'pending'},
              ),
              'unreviewed': true,
              'summary': '原视频简介',
            },
          ],
        });
      }),
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const bilibili = MethodChannel('io.infoflow.personal/bilibili');
    final nativeCalls = <MethodCall>[];
    messenger.setMockMethodCallHandler(bilibili, (call) async {
      nativeCalls.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(bilibili, null));
    await tester.pumpWidget(
      Provider.value(
        value: client,
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: const EditorialHomeView(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final title = find.text('Card untouched');
    final status = find.text('未审阅 · 阅读版不可用');
    final intro = find.text('原视频简介');
    expect(
      tester.getTopLeft(status).dy,
      greaterThan(tester.getTopLeft(title).dy),
    );
    expect(tester.getTopLeft(status).dy, lessThan(tester.getTopLeft(intro).dy));
    expect(_cardAction('创建阅读版'), findsNothing);
    expect(_cardAction('正在生成阅读版…'), findsNothing);
    expect(_cardAction('阅读版'), findsNothing);
    expect(_cardAction('稍后看'), findsOneWidget);
    await tester.pump(const Duration(seconds: 31));
    expect(requests, ['GET /api/info-flow/feed']);
    await tester.tap(title);
    await tester.pumpAndSettle();
    expect(nativeCalls.single.method, 'openVideo');
    expect(nativeCalls.single.arguments, {'url': _source});
    expect(find.byType(ReaderWebView), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  test(
    'managed polling uses at most thirty IDs and includes later history pages',
    () async {
      final checks = <List<String>>[];
      final pending = {'status': 'pending', 'mode': 'text'};
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.url.path.endsWith('/readings')) {
            final ids = request.url.queryParametersAll['id']!;
            checks.add(ids);
            return _json({
              'readings': {for (final id in ids) id: _ready},
            });
          }
          final bucket = request.url.queryParameters['bucket'];
          final history = bucket == 'history';
          final first = request.url.queryParameters['after'] == null;
          return _json({
            'state': 'ready',
            'edition': 'current',
            if (!history) 'batch_id': 'test',
            if (history && first) 'has_more': true,
            'items': [
              if (history && !first)
                _item(
                  'bilibili:history/older',
                  eligible: true,
                  reading: pending,
                )
              else if (history)
                _item('item-0', eligible: true, reading: pending)
              else
                for (var i = 0; i < 30; i++)
                  _item('item-$i', eligible: true, reading: pending),
            ],
          });
        }),
      );
      final controller = EditorialFeedController(EditorialFeedApi(client));
      addTearDown(controller.dispose);
      await controller.load(EditorialBucket.feed);
      await controller.load(EditorialBucket.history);
      await controller.load(EditorialBucket.history, loadMore: true);
      await controller.refreshReadings();

      expect(checks.map((ids) => ids.length), [30, 1]);
      expect(checks.last, ['bilibili:history/older']);
      expect(
        controller
            .items(EditorialBucket.history)
            .every((item) => item.reading!.canOpen),
        isTrue,
      );
      expect(controller.pendingReadingIds, isEmpty);
    },
  );

  test('a delayed list cannot reset a newly requested reading', () async {
    final stale = Completer<http.Response>();
    final created = Completer<http.Response>();
    final requests = <Map<String, dynamic>>[];
    var laterLoads = 0;
    final client = ApiClient(
      directClientFactory: () => MockClient((request) async {
        if (request.method == 'POST') {
          requests.add(jsonDecode(request.body) as Map<String, dynamic>);
          return created.future;
        }
        if (request.url.queryParameters['bucket'] == 'later' &&
            laterLoads++ == 1) {
          return stale.future;
        }
        return _json({
          'state': 'ready',
          'items': [_item('shared', eligible: true)],
        });
      }),
    );
    final controller = EditorialFeedController(EditorialFeedApi(client));
    addTearDown(controller.dispose);
    await controller.load(EditorialBucket.feed);
    await controller.load(EditorialBucket.later);
    final oldLoad = controller.load(EditorialBucket.later);
    final card = controller.items(EditorialBucket.feed).single;
    final create = controller.createReading(card);
    await controller.createReading(card);
    created.complete(
      _json({
        'reading': {'status': 'pending', 'mode': 'text'},
      }, 202),
    );
    await create;
    stale.complete(
      _json({
        'state': 'ready',
        'items': [
          _item('shared', eligible: true, reading: {'status': 'failed'}),
        ],
      }),
    );
    await oldLoad;

    expect(requests, [
      {'id': 'shared'},
    ]);
    for (final bucket in [EditorialBucket.feed, EditorialBucket.later]) {
      expect(controller.items(bucket).single.reading?.status.name, 'pending');
    }
  });

  testWidgets(
    'narrow cards can create, check after the budget and retry readings',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final writes = <Map<String, dynamic>>[];
      var reads = 0;
      var feedLoads = 0;
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.method == 'POST') {
            expect(request.url.path, endsWith('/info-flow/reading'));
            writes.add(jsonDecode(request.body) as Map<String, dynamic>);
            return _json({
              'reading': {'status': 'pending', 'mode': 'text'},
            }, 202);
          }
          if (request.url.path.endsWith('/readings')) {
            expect(request.url.queryParametersAll['id'], ['eligible']);
            reads++;
            return _json({
              'readings': {
                'eligible': switch (reads) {
                  13 => {'status': 'failed', 'mode': 'text'},
                  14 => _ready,
                  _ => {'status': 'deferred', 'mode': 'text'},
                },
              },
            });
          }
          feedLoads++;
          return _json({
            'state': 'ready',
            'items': [
              _item('eligible', eligible: true),
              _item('other-platform', eligible: true, platform: 'zhihu'),
            ],
          });
        }),
      );
      await tester.pumpWidget(_app(client));
      await tester.pumpAndSettle();
      final generate = _cardAction('创建阅读版');
      expect(generate, findsOneWidget);
      final card = find.text('Card eligible');
      final position = tester.getRect(card);
      await tester.tap(generate);
      await tester.pumpAndSettle();
      expect(_cardAction('正在生成阅读版…'), findsOneWidget);
      expect(tester.getRect(card), position);
      expect(find.byType(ReaderWebView), findsNothing);
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
      }
      expect(reads, 12);
      await tester.tap(_cardAction('等待生成阅读版…'));
      await tester.pumpAndSettle();
      expect(reads, 13);
      await tester.tap(_cardAction('重试阅读版'));
      await tester.pumpAndSettle();
      await tester.tap(_cardAction('正在生成阅读版…'));
      await tester.pumpAndSettle();
      expect(reads, 14);
      expect(_cardAction('阅读版'), findsOneWidget);
      expect(tester.getRect(card), position);
      expect(feedLoads, 1);
      expect(writes, [
        {'id': 'eligible'},
        {'id': 'eligible'},
      ]);
      expect(tester.takeException(), isNull);
    },
  );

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
        await tester.tap(find.widgetWithText(NavigationDestination, '稍后看'));
        await tester.pumpAndSettle();
      }
      final card = find.text('Card $bucket-4');
      await tester.scrollUntilVisible(card, 260);
      await tester.pumpAndSettle();
      positions[bucket] = tester.getRect(card);
    }
    expect(refillRequests, 0);
    expect(_cardAction('阅读版'), findsNothing);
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
      expect(_cardAction('阅读版'), findsOneWidget);
      expect(tester.getRect(find.text('Card $bucket-4')), positions[bucket]);
      expect(find.text('Card new-$bucket'), findsNothing);
      expect(find.textContaining('Changed'), findsNothing);
    }
    final finishedLoads = Map<String, int>.of(loads);
    await tester.pump(const Duration(minutes: 2));
    expect(loads, finishedLoads);
    expect(refillRequests, 0);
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
    expect(_cardAction('阅读版'), findsNothing);
    await tester.scrollUntilVisible(find.text('Card invalid'), 350);
    await tester.pumpAndSettle();
    expect(_cardAction('阅读版'), findsNothing);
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
        await tester.tap(find.widgetWithText(NavigationDestination, '稍后看'));
        await tester.pumpAndSettle();
        expect(find.text('Card later'), findsOneWidget);
      }
      await tester.tap(_cardAction('阅读版'));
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
    expect(_cardAction('阅读版'), findsOneWidget);
    await tester.drag(find.text('Card later'), const Offset(-250, 0));
    await tester.pumpAndSettle();
    expect(find.text('撤销'), findsOneWidget);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(_cardAction('阅读版'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}

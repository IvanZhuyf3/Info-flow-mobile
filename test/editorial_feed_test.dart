import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openbiliclaw_app/api/client.dart';
import 'package:openbiliclaw_app/providers/editorial_feed_controller.dart';
import 'package:openbiliclaw_app/theme/app_theme.dart';
import 'package:openbiliclaw_app/views/editorial_home_view.dart';
import 'package:openbiliclaw_app/widgets/hold_label_button.dart';
import 'package:provider/provider.dart';

Finder _cardAction(String label) => find.byWidgetPredicate(
  (widget) => widget is HoldLabelButton && widget.label == label,
  description: 'card action "$label"',
);

Map<String, dynamic> _item(String id) => {
  'id': id,
  'title': 'Card $id',
  'url': 'https://example.com/$id',
  'platform': 'web',
  'author': 'Author',
  'summary': 'Preview',
  'saved': false,
  'liked': false,
};

http.Response _json(Map<String, dynamic> body, [int status = 200]) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  personalEditionTests();
  test(
    'each positive switch writes one absolute rating across all buckets',
    () async {
      final writes = <Map<String, dynamic>>[];
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.method == 'POST') {
            writes.add(jsonDecode(request.body) as Map<String, dynamic>);
            return _json({'ok': true});
          }
          return _json({
            ..._edition([
              {
                ..._item('a'),
                'saved': true,
                'favorited': true,
                'disliked': true,
                'reason': 'quality',
              },
            ]),
            'batch_id': 'current',
          });
        }),
      );
      final feed = EditorialFeedController(EditorialFeedApi(client));
      addTearDown(feed.dispose);
      for (final bucket in EditorialBucket.values) {
        await feed.load(bucket);
      }
      const heart = EditorialAction.like;
      const cap = EditorialAction.knownOnly;
      for (final (control, wire, liked, known) in [
        (heart, 'like', true, false),
        (cap, 'like_known', true, true),
        (heart, 'known_only', false, true),
        (cap, 'clear', false, false),
        (cap, 'known_only', false, true),
        (heart, 'like_known', true, true),
        (cap, 'like', true, false),
        (heart, 'clear', false, false),
      ]) {
        final previous = writes.length;
        await feed.togglePositive(
          'a',
          control,
          bucket: EditorialBucket.history,
        );
        expect(writes.skip(previous), [
          {'id': 'a', 'action': wire, 'bucket': 'history'},
        ]);
        for (final bucket in EditorialBucket.values) {
          final item = feed.items(bucket).single;
          expect(
            (item.liked, item.known, item.disliked, item.reason),
            (liked, known, false, ''),
          );
          expect((item.saved, item.favorited), (true, true));
        }
      }
    },
  );

  test(
    'positive rating ignores duplicate writes and preserves state on failure',
    () async {
      final writes = <Map<String, dynamic>>[];
      final response = Completer<http.Response>();
      final received = Completer<void>();
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.method == 'GET') {
            return _json(
              _edition([
                {..._item('a'), 'liked': true, 'saved': true},
              ]),
            );
          }
          writes.add(jsonDecode(request.body) as Map<String, dynamic>);
          received.complete();
          return response.future;
        }),
      );
      final feed = EditorialFeedController(EditorialFeedApi(client));
      addTearDown(feed.dispose);
      await feed.load(EditorialBucket.feed);
      final first = feed.togglePositive('a', EditorialAction.like);
      await received.future;
      await feed.togglePositive('a', EditorialAction.knownOnly);
      expect(writes, [
        {'id': 'a', 'action': 'clear'},
      ]);
      response.complete(_json({'ok': false}, 500));
      await first;
      final item = feed.items(EditorialBucket.feed).single;
      expect((item.liked, item.known, item.saved), (true, false, true));
      expect(feed.rating('a'), isFalse);
    },
  );

  test(
    'pages without rating reasons still accept basic feedback and dislike edits',
    () async {
      final writes = <Map<String, dynamic>>[];
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.method == 'GET') {
            return _json({
              'state': 'ready',
              'items': [_item('a')],
            });
          }
          writes.add(jsonDecode(request.body) as Map<String, dynamic>);
          return _json({'ok': true});
        }),
      );
      final feed = EditorialFeedController(EditorialFeedApi(client));
      addTearDown(feed.dispose);
      await feed.load(EditorialBucket.feed);
      await feed.togglePositive('a', EditorialAction.knownOnly);
      await feed.togglePositive('a', EditorialAction.like);
      await feed.togglePositive('a', EditorialAction.like);
      await feed.dislike('a');
      await feed.selectReason('a', DislikeReason.quality);
      final item = feed.items(EditorialBucket.feed).single;
      expect(item.disliked, isTrue);
      expect(item.dislikeReason, isNull);
      await feed.dislike('a');
      await feed.undo('a');
      expect(feed.items(EditorialBucket.feed).single.disliked, isFalse);
      expect(writes.map((event) => event['action']), [
        'like',
        'clear',
        'dislike',
        'dislike',
        'clear',
      ]);
      expect(writes.every((event) => !event.containsKey('reason')), isTrue);
    },
  );

  testWidgets('status-bar icons contrast with the feed background', (
    tester,
  ) async {
    final client = ApiClient(
      directClientFactory: () =>
          MockClient((_) async => _json({'state': 'idle', 'items': []})),
    );

    final appBarOverlay = find.descendant(
      of: find.byType(AppBar),
      matching: find.byWidgetPredicate(
        (widget) => widget is AnnotatedRegion<SystemUiOverlayStyle>,
      ),
    );
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      await tester.pumpWidget(
        Provider.value(
          value: client,
          child: MaterialApp(theme: theme, home: const EditorialHomeView()),
        ),
      );
      await tester.pumpAndSettle();
      final overlay = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
        appBarOverlay,
      );
      expect(
        overlay.value.statusBarIconBrightness,
        theme.brightness == Brightness.light
            ? Brightness.dark
            : Brightness.light,
      );
    }
  });

  testWidgets('opens the Bilibili app and keeps scroll offset on resume', (
    tester,
  ) async {
    int loads = 0;
    final client = ApiClient(
      directClientFactory: () => MockClient((request) async {
        loads++;
        return _json({
          'state': 'ready',
          'items': [
            for (var index = 0; index < 12; index++)
              {
                ..._item('item-$index'),
                'platform': 'bilibili',
                'url': 'https://www.bilibili.com/video/BV1234567890?p=2',
              },
          ],
        });
      }),
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('io.infoflow.personal/bilibili');
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      Provider.value(
        value: client,
        child: const MaterialApp(home: EditorialHomeView()),
      ),
    );
    await tester.pumpAndSettle();
    final card = find.text('Card item-5');
    expect(find.text('历史'), findsNothing);
    expect(find.text('收藏夹'), findsNothing);
    await tester.scrollUntilVisible(card, 210);
    await tester.pumpAndSettle();
    final position = tester.getRect(card);
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(calls.single.method, 'openVideo');
    expect(calls.single.arguments, {
      'url': 'https://www.bilibili.com/video/BV1234567890?p=2',
    });

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(loads, 1);
    expect(tester.getRect(card), position);
  });

  testWidgets('reports unsupported server with connection settings available', (
    tester,
  ) async {
    final client = ApiClient(
      directClientFactory: () =>
          MockClient((_) async => _json({'detail': 'Not Found'}, 404)),
    );
    await tester.pumpWidget(
      Provider.value(
        value: client,
        child: const MaterialApp(home: EditorialHomeView()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('当前后端版本不支持'), findsOneWidget);
    expect(find.byTooltip('设置'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('horizontal swipes save immediately and preserve slots', (
    tester,
  ) async {
    final events = <Map<String, dynamic>>[];
    final fail = Completer<http.Response>();
    final client = ApiClient(
      directClientFactory: () => MockClient((request) async {
        if (request.method == 'GET') {
          return _json({
            'state': 'ready',
            'items': [
              for (final id in ['a', 'b', 'c']) _item(id),
            ],
          });
        }
        final event = jsonDecode(request.body) as Map<String, dynamic>;
        events.add(event);
        if (event['id'] == 'b' &&
            event['action'] == 'dislike' &&
            events.where((event) => event['id'] == 'b').length == 1) {
          return fail.future;
        }
        return _json({'ok': true});
      }),
    );
    await tester.pumpWidget(
      Provider.value(
        value: client,
        child: const MaterialApp(home: EditorialHomeView()),
      ),
    );
    await tester.pumpAndSettle();
    final a = find.byKey(const ValueKey('a'));
    final b = find.byKey(const ValueKey('b'));
    final c = find.byKey(const ValueKey('c'));
    final original = tester.getRect(c);

    await tester.drag(find.text('Card a'), const Offset(-430, 0));
    await tester.pumpAndSettle();
    expect(events.single, {'id': 'a', 'action': 'dislike'});
    expect(find.text('原因可选'), findsOneWidget);
    expect(tester.getRect(c), original);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    expect(events.last, {'id': 'a', 'action': 'clear'});
    expect(a, findsOneWidget);
    expect(tester.getRect(c), original);

    await tester.drag(find.text('Card a'), const Offset(430, 0));
    await tester.pumpAndSettle();
    expect(events.last, {'id': 'a', 'action': 'like'});
    expect(_cardAction('撤销喜欢'), findsOneWidget);
    expect(tester.getRect(c), original);

    await tester.drag(find.text('Card b'), const Offset(-430, 0));
    await tester.pumpAndSettle();
    expect(events.last, {'id': 'b', 'action': 'dislike'});
    expect(find.text('原因可选'), findsOneWidget);
    expect(find.text('撤销'), findsOneWidget);
    expect(tester.getRect(c), original);
    fail.complete(_json({'ok': false}, 500));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存失败，重试'));
    await tester.pumpAndSettle();
    expect(events.last, {'id': 'b', 'action': 'dislike'});
    expect(find.text('原因可选'), findsOneWidget);
    await tester.pump(const Duration(minutes: 2));
    expect(find.text('原因可选'), findsOneWidget);
    expect(b, findsOneWidget);
    final writes = events.length;
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(find.text('Card b'), findsOneWidget);
    expect(_cardAction('修改或撤销不喜欢'), findsOneWidget);
    expect(find.text('原因可选'), findsNothing);
    await tester.tap(_cardAction('修改或撤销不喜欢'));
    await tester.pumpAndSettle();
    expect(find.text('原因可选'), findsOneWidget);
    expect(events, hasLength(writes));
    expect(tester.getRect(c), original);
  });

  test('several edited items and saved content are independent', () async {
    final events = <Map<String, dynamic>>[];
    final client = ApiClient(
      directClientFactory: () => MockClient((request) async {
        if (request.method == 'GET') {
          return _json({
            'state': 'ready',
            'items': [_item('a'), _item('b')],
          });
        }
        events.add(jsonDecode(request.body) as Map<String, dynamic>);
        return _json({'ok': true});
      }),
    );
    final feed = EditorialFeedController(EditorialFeedApi(client));
    addTearDown(feed.dispose);
    await feed.load(EditorialBucket.feed);
    await feed.toggleSaved(feed.items(EditorialBucket.feed).first);
    await feed.dislike('a');
    await feed.dislike('b');
    await feed.undo('b');

    expect(events, [
      {'id': 'a', 'action': 'save'},
      {'id': 'a', 'action': 'dislike'},
      {'id': 'b', 'action': 'dislike'},
      {'id': 'b', 'action': 'clear'},
    ]);
    expect(feed.items(EditorialBucket.feed).map((item) => item.id), ['a', 'b']);
    expect(feed.items(EditorialBucket.later).single.id, 'a');
    expect(feed.pending('a'), isTrue);
    expect(feed.pending('b'), isFalse);
  });

  test(
    'cursor appends across overlapping refresh and preserves liked card',
    () async {
      final requests = <Uri>[];
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          requests.add(request.url);
          if (request.method == 'POST') return _json({'ok': true});
          final cursor = request.url.queryParameters['after'];
          return _json({
            'state': 'ready',
            'items': cursor == null
                ? [_item('a'), _item('b')]
                : [_item('b'), _item('c')],
          });
        }),
      );
      final feed = EditorialFeedController(EditorialFeedApi(client));
      addTearDown(feed.dispose);
      await feed.load(EditorialBucket.feed);
      await feed.rate('a', EditorialAction.like);
      await feed.load(EditorialBucket.feed);

      expect(requests.first.path, '/api/info-flow/feed');
      expect(requests.last.queryParameters, {'bucket': 'feed', 'after': 'b'});
      expect(feed.items(EditorialBucket.feed).map((item) => item.id), [
        'a',
        'b',
        'c',
      ]);
      expect(feed.items(EditorialBucket.feed).first.liked, isTrue);
    },
  );
}

Map<String, dynamic> _edition(
  Iterable<Map<String, dynamic>> items, {
  String state = 'ready',
  String resume = '',
  List<String> selected = const ['科学', '技术'],
}) => {
  'items': items.toList(),
  'state': state,
  'edition': '2026-12-11',
  'resume_id': resume,
  'topics': ['科学', '技术'],
  'selected_topics': selected,
};

void personalEditionTests() {
  testWidgets(
    'empty batch advertises history and favorites without auto refill',
    (tester) async {
      final posts = <String>[];
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.method == 'POST') posts.add(request.url.path);
          return _json({..._edition([], state: 'idle'), 'batch_id': ''});
        }),
      );
      await tester.pumpWidget(
        Provider.value(
          value: client,
          child: const MaterialApp(home: EditorialHomeView()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(OutlinedButton, '换一批'), findsOneWidget);
      expect(find.text('历史'), findsOneWidget);
      expect(find.text('收藏夹'), findsOneWidget);
      expect(posts, isEmpty);
    },
  );

  testWidgets(
    'an empty swap preserves the old batch and a new batch scrolls to top',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var swaps = 0;
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.url.path.endsWith('/refill')) {
            swaps++;
            return _json({'state': 'refilling'}, 202);
          }
          if (request.method == 'POST') return _json({'ok': true});
          return _json({
            ..._edition(switch (swaps) {
              0 => [for (var i = 0; i < 7; i++) _item('old-$i')],
              1 => [],
              _ => [for (var i = 0; i < 7; i++) _item('new-$i')],
            }, resume: swaps > 1 ? 'new-6' : ''),
            'batch_id': swaps == 0 ? 'before' : 'after',
            'refill': {'phase': 'ready', 'reserve_ready': 10},
          });
        }),
      );
      await tester.pumpWidget(
        Provider.value(
          value: client,
          child: const MaterialApp(home: EditorialHomeView()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('历史'), findsOneWidget);
      expect(find.text('收藏夹'), findsOneWidget);
      final batch = find.widgetWithText(OutlinedButton, '换一批');
      await tester.scrollUntilVisible(batch, 300);
      await tester.pumpAndSettle();
      final scroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView).first)
          .controller!;
      final offset = scroll.offset;
      expect(offset, greaterThan(0));
      await tester.tap(batch);
      await tester.pumpAndSettle();
      expect(find.text('Card old-6'), findsOneWidget);
      expect(scroll.offset, offset);
      await tester.tap(batch);
      await tester.pumpAndSettle();
      expect(find.text('Card new-0'), findsOneWidget);
      expect(find.text('Card old-6'), findsNothing);
      expect(scroll.offset, 0);
      expect(swaps, 2);
    },
  );

  test(
    'batch polling appends within an ID and history paginates newest first',
    () async {
      var feedLoads = 0;
      final cursors = <String?>[];
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.url.queryParameters['bucket'] == 'history') {
            final after = request.url.queryParameters['after'];
            cursors.add(after);
            return _json({
              ..._edition(switch (after) {
                null => [_item('new-2'), _item('new-1')],
                'cursor-1' => [_item('old-2')],
                _ => [_item('old-1')],
              }),
              'has_more': after != 'old-2',
              if (after == null) 'next_after': 'cursor-1',
            });
          }
          feedLoads++;
          return _json({
            ..._edition([
              _item('new-1'),
              if (feedLoads > 1) _item('new-2'),
            ], state: 'refilling'),
            'batch_id': 'current',
          });
        }),
      );
      final controller = EditorialFeedController(EditorialFeedApi(client));
      addTearDown(controller.dispose);
      await controller.load(EditorialBucket.feed);
      await controller.load(EditorialBucket.feed, checkingProgress: true);
      expect(controller.items(EditorialBucket.feed).map((item) => item.id), [
        'new-1',
        'new-2',
      ]);
      await controller.load(EditorialBucket.history);
      await controller.load(EditorialBucket.history, loadMore: true);
      await controller.load(EditorialBucket.history, loadMore: true);
      await controller.load(EditorialBucket.history, loadMore: true);
      expect(cursors, [null, 'cursor-1', 'old-2']);
      expect(controller.hasHistoryMore, isFalse);
      expect(controller.items(EditorialBucket.history).map((item) => item.id), [
        'new-2',
        'new-1',
        'old-2',
        'old-1',
      ]);
    },
  );

  test(
    'favorites synchronize independently of save and rating in every bucket',
    () async {
      final writes = <Map<String, dynamic>>[];
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.method == 'POST') {
            writes.add(jsonDecode(request.body) as Map<String, dynamic>);
            return _json({'ok': true});
          }
          final bucket = request.url.queryParameters['bucket'];
          return _json({
            ..._edition([
              if (bucket != 'favorites')
                {..._item('a'), 'saved': true, 'liked': true},
            ]),
            if (bucket == 'feed') 'batch_id': 'current',
          });
        }),
      );
      final controller = EditorialFeedController(EditorialFeedApi(client));
      addTearDown(controller.dispose);
      for (final bucket in EditorialBucket.values) {
        await controller.load(bucket);
      }
      final historyItem = controller.items(EditorialBucket.history).single;
      await controller.toggleFavorite(historyItem, EditorialBucket.history);
      for (final bucket in EditorialBucket.values) {
        final item = controller.items(bucket).single;
        expect(item.favorited, isTrue);
        expect(item.saved, isTrue);
        expect(item.liked, isTrue);
      }
      await controller.toggleFavorite(
        controller.items(EditorialBucket.favorites).single,
        EditorialBucket.favorites,
      );
      expect(controller.items(EditorialBucket.favorites), isEmpty);
      expect(controller.items(EditorialBucket.later).single.saved, isTrue);
      expect(controller.items(EditorialBucket.feed).single.liked, isTrue);
      expect(writes, [
        {'id': 'a', 'action': 'favorite', 'bucket': 'history'},
        {'id': 'a', 'action': 'unfavorite', 'bucket': 'favorites'},
      ]);
    },
  );

  testWidgets(
    'refreshes the reserve feed on open and dislike without moving cards',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const openChannel = MethodChannel('io.infoflow.personal/bilibili');
      messenger.setMockMethodCallHandler(openChannel, (_) async => true);
      addTearDown(() => messenger.setMockMethodCallHandler(openChannel, null));
      final writes = <String>[];
      final cursors = <String?>[];
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.url.path.endsWith('/refill')) {
            writes.add('refill');
            return _json({'state': 'refilling'}, 202);
          }
          if (request.method == 'POST') {
            writes.add((jsonDecode(request.body) as Map)['action'] as String);
            return _json({'ok': true});
          }
          cursors.add(request.url.queryParameters['after']);
          final loads = cursors.length;
          return _json({
            ..._edition([
              if (loads == 1)
                {
                  ..._item('a'),
                  'platform': 'bilibili',
                  'url': 'https://www.bilibili.com/video/BV1234567890?p=2',
                },
              if (loads >= 2) _item('b'),
              if (loads >= 3) _item('c'),
              if (loads >= 4) _item('d'),
            ], state: loads == 2 ? 'refilling' : 'ready'),
            'refill': {
              'phase': loads == 2
                  ? 'reviewing'
                  : loads == 4
                  ? 'quota'
                  : 'ready',
              'reviews_remaining': null,
              'reserve_ready': loads == 2 ? 29 : 30,
            },
          });
        }),
      );
      await tester.pumpWidget(
        Provider.value(
          value: client,
          child: const MaterialApp(home: EditorialHomeView()),
        ),
      );
      await tester.pumpAndSettle();
      final first = find.byKey(const ValueKey('a'));
      final position = tester.getRect(first);
      expect(find.text('已备好 30 条'), findsOneWidget);
      expect(find.text('再来一批'), findsOneWidget);
      await tester.tap(find.text('Card a'));
      await tester.pumpAndSettle();
      expect(writes, contains('open'));
      expect(find.text('已备好 29 条'), findsOneWidget);
      expect(find.text('Card b'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Card c'), findsOneWidget);
      await tester.tap(_cardAction('不喜欢').first);
      await tester.pumpAndSettle();
      expect(writes, contains('dislike'));
      expect(find.text('原因可选'), findsOneWidget);
      expect(find.text('Card d'), findsOneWidget);
      expect(tester.getRect(first), position);
      expect(find.textContaining('审阅额度'), findsNothing);
      expect(find.text('再来一批'), findsOneWidget);
      expect(cursors, [null, null, null, null]);
      expect(writes, isNot(contains('refill')));
    },
  );

  test(
    'explicit reserve refills can be repeated and coalesce double taps',
    () async {
      final post = Completer<http.Response>();
      final refills = <Map<String, dynamic>>[];
      var reserve = 0;
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.url.path.endsWith('/refill')) {
            refills.add(jsonDecode(request.body) as Map<String, dynamic>);
            return post.future;
          }
          return _json({
            ..._edition(reserve > 0 ? [_item('a')] : [], state: 'idle'),
            'refill': {'phase': 'idle', 'reserve_ready': reserve},
          });
        }),
      );
      final feed = EditorialFeedController(EditorialFeedApi(client));
      addTearDown(feed.dispose);
      await feed.load(EditorialBucket.feed);
      expect(feed.canStartDailyRefill, isFalse);
      final first = feed.requestRefill(manual: true);
      await feed.requestRefill(manual: true);
      reserve = 50;
      post.complete(_json({'state': 'refilling'}, 202));
      await first;
      await feed.requestRefill(manual: true);
      expect(refills, [
        {'manual': true},
        {'after': 'a', 'manual': true},
      ]);
    },
  );

  testWidgets(
    'reserve checks keep the reading position at midnight and expire committed dislikes',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var loads = 0;
      var refills = 0;
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.url.path.endsWith('/refill')) refills++;
          if (request.method == 'POST') return _json({'ok': true});
          loads++;
          return _json({
            ..._edition(
              [
                if (loads < 4)
                  {..._item('aged'), if (loads > 1) 'disliked': true},
                _item('current'),
              ],
              state: 'idle',
              resume: loads >= 3 ? 'current' : '',
              selected: loads >= 3 ? ['技术', '科学'] : ['科学', '技术'],
            ),
            if (loads >= 3) 'edition': '2026-12-12',
            'refill': {'phase': 'idle', 'reserve_ready': loads < 4 ? 0 : 15},
          });
        }),
      );
      await tester.pumpWidget(
        Provider.value(
          value: client,
          child: const MaterialApp(home: EditorialHomeView()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Card aged'), findsOneWidget);
      expect(find.text('已备好 0 条'), findsOneWidget);
      final current = find.byKey(const ValueKey('current'));
      await tester.tap(_cardAction('不喜欢').first);
      await tester.pumpAndSettle();
      expect(find.text('原因可选'), findsOneWidget);
      final position = tester.getRect(current);
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(find.text('原因可选'), findsOneWidget);
      expect(tester.getRect(current), position);
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(find.text('原因可选'), findsNothing);
      expect(find.byKey(const ValueKey('aged')), findsNothing);
      expect(find.text('已备好 15 条'), findsOneWidget);
      expect(find.text('再来一批'), findsOneWidget);
      expect(loads, 4);
      expect(refills, 0);
    },
  );

  test('expiry keeps a dislike while it is sending or failed', () async {
    final post = Completer<http.Response>();
    var loads = 0;
    final client = ApiClient(
      directClientFactory: () => MockClient((request) async {
        if (request.method == 'POST') return post.future;
        loads++;
        return _json({
          ..._edition(loads == 1 ? [_item('a')] : []),
          'refill': {'phase': 'ready', 'reserve_ready': 1},
        });
      }),
    );
    final feed = EditorialFeedController(EditorialFeedApi(client));
    addTearDown(feed.dispose);
    const bucket = EditorialBucket.feed;
    await feed.load(bucket);
    final write = feed.dislike('a');
    await feed.load(bucket, reconcileExpired: true);
    expect(feed.items(bucket).single.id, 'a');
    post.complete(_json({'detail': 'Write error'}, 500));
    await write;
    expect(feed.failedDislike('a'), isTrue);
    await feed.load(bucket, reconcileExpired: true);
    expect(feed.items(bucket).single.id, 'a');
  });

  test(
    'rapid reason edits and undo serialize against the original rating',
    () async {
      final events = <Map<String, dynamic>>[];
      final responses = List.generate(3, (_) => Completer<http.Response>());
      final received = List.generate(3, (_) => Completer<void>());
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.method == 'GET') {
            return _json(
              _edition([
                {..._item('a'), 'liked': true, 'known': true},
              ]),
            );
          }
          final index = events.length;
          events.add(jsonDecode(request.body) as Map<String, dynamic>);
          received[index].complete();
          return responses[index].future;
        }),
      );
      final feed = EditorialFeedController(EditorialFeedApi(client));
      addTearDown(feed.dispose);
      await feed.load(EditorialBucket.feed);
      final write = feed.dislike('a');
      await received[0].future;
      await feed.selectReason('a', DislikeReason.quality);
      await feed.selectReason('a', DislikeReason.duplicate);
      expect(events.single, {'id': 'a', 'action': 'dislike'});
      responses[0].complete(_json({'ok': true}));
      await received[1].future;
      expect(events.last, {
        'id': 'a',
        'action': 'dislike',
        'reason': 'duplicate',
      });
      await feed.undo('a');
      expect(feed.undoingDislike('a'), isTrue);
      expect(events, hasLength(2));
      responses[1].complete(_json({'ok': false}, 500));
      await received[2].future;
      expect(events.last, {'id': 'a', 'action': 'like_known'});
      responses[2].complete(_json({'ok': true}));
      await write;
      expect(feed.pending('a'), isFalse);
      final item = feed.items(EditorialBucket.feed).single;
      expect((item.liked, item.known, item.disliked), (true, true, false));
    },
  );

  test(
    'legacy known reasons become cap selections and dislike undo survives refresh',
    () async {
      final restore = <Map<String, dynamic>>[];
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.method == 'GET') {
            return _json(
              _edition([
                {..._item('known'), 'disliked': true, 'reason': 'known'},
                {
                  ..._item('both'),
                  'liked': true,
                  'known': true,
                  'reason': 'known',
                },
                {..._item('disliked'), 'disliked': true, 'reason': 'quality'},
              ]),
            );
          }
          restore.add(jsonDecode(request.body) as Map<String, dynamic>);
          return _json({'ok': true});
        }),
      );
      final feed = EditorialFeedController(EditorialFeedApi(client));
      addTearDown(feed.dispose);
      await feed.load(EditorialBucket.later);
      for (final item in feed.items(EditorialBucket.later)) {
        final writesBeforeOpen = restore.length;
        final hasPositive = item.id != 'disliked';
        expect(item.known, hasPositive);
        expect(item.disliked, !hasPositive);
        expect(item.dislikeReason, hasPositive ? null : DislikeReason.quality);
        await feed.dislike(item.id);
        expect(restore, hasLength(writesBeforeOpen + (hasPositive ? 1 : 0)));
        if (hasPositive) {
          final disliked = feed
              .items(EditorialBucket.later)
              .firstWhere((current) => current.id == item.id);
          expect(
            (disliked.liked, disliked.known, disliked.disliked),
            (false, false, true),
          );
        }
        await feed.load(EditorialBucket.later);
        await feed.undo(item.id);
        final restored = feed
            .items(EditorialBucket.later)
            .firstWhere((current) => current.id == item.id);
        expect(
          (restored.liked, restored.known, restored.disliked),
          (item.liked, item.known, false),
        );
      }
      expect(restore, [
        {'id': 'known', 'action': 'dislike'},
        {'id': 'known', 'action': 'known_only'},
        {'id': 'both', 'action': 'dislike'},
        {'id': 'both', 'action': 'like_known'},
        {'id': 'disliked', 'action': 'clear'},
      ]);
      expect(
        feed.items(EditorialBucket.later).every((item) => item.saved),
        isTrue,
      );
    },
  );

  testWidgets('reason stays readable across polling, tabs, and reload', (
    tester,
  ) async {
    final events = <Map<String, dynamic>>[];
    var disliked = false;
    String? reason;
    var feedLoads = 0;
    var laterLoads = 0;
    final client = ApiClient(
      directClientFactory: () => MockClient((request) async {
        if (request.method == 'POST') {
          final event = jsonDecode(request.body) as Map<String, dynamic>;
          if (event['action'] == 'dislike') {
            disliked = true;
            reason = event['reason'] as String?;
            events.add(event);
          }
          return _json({'ok': true});
        }
        final later = request.url.queryParameters['bucket'] == 'later';
        if (later) {
          laterLoads++;
          return _json(
            _edition([
              {..._item('a'), 'disliked': disliked, 'reason': reason},
            ]),
          );
        }
        feedLoads++;
        return _json(
          _edition([
            if (!disliked) _item('a'),
            _item('b'),
            if (feedLoads > 1)
              {
                ..._item('c'),
                'title': List.filled(40, 'Long original title').join(' '),
              },
          ], state: 'refilling'),
        );
      }),
    );
    final app = Provider.value(
      value: client,
      child: const MaterialApp(home: EditorialHomeView()),
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    final a = find.byKey(const ValueKey('a'));
    final b = find.byKey(const ValueKey('b'));
    final initialA = tester.getRect(a);
    final initialB = tester.getRect(b);
    await tester.tap(_cardAction('不喜欢').first);
    await tester.pumpAndSettle();
    expect(events.single, {'id': 'a', 'action': 'dislike'});

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(minutes: 2));
    expect(feedLoads, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(feedLoads, 2);
    expect(find.text('原因可选'), findsOneWidget);
    expect(tester.getRect(a), initialA);
    expect(tester.getRect(b), initialB);

    await tester.tap(find.widgetWithText(NavigationDestination, '稍后看'));
    await tester.pumpAndSettle();
    expect(laterLoads, 1);
    expect(find.text('Card a'), findsOneWidget);
    expect(find.text('原因可选'), findsNothing);
    await tester.tap(_cardAction('修改或撤销不喜欢'));
    await tester.pumpAndSettle();
    expect(find.text('原因可选'), findsOneWidget);
    expect(events, hasLength(1));
    await tester.tap(find.text('内容重复'));
    await tester.pumpAndSettle();
    expect(events.last, {
      'id': 'a',
      'action': 'dislike',
      'reason': 'duplicate',
    });
    await tester.tap(find.text('信息流'));
    await tester.pumpAndSettle();
    expect(find.text('✓ 内容重复'), findsOneWidget);
    expect(find.text('原因可选'), findsNothing);
    expect(tester.getRect(a), initialA);
    expect(tester.getRect(b), initialB);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    expect(a, findsNothing);
    expect(b, findsOneWidget);
    await tester.tap(find.widgetWithText(NavigationDestination, '稍后看'));
    await tester.pumpAndSettle();
    expect(a, findsOneWidget);
    expect(find.text('✓ 内容重复'), findsOneWidget);
    expect(find.text('原因可选'), findsNothing);
    expect(_cardAction('取消稍后看'), findsOneWidget);
  });

  testWidgets('long card text and wrapped actions fit at large text scale', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const title = '为什么增加样本规模之前要先确定合适的抽样窗口？研究结果对后续实验有什么具体影响？';
    const summary = '作者用六组对照研究追踪这些差异，最后发现改变抽样窗口比增加样本更有效。研究同时讨论了这项结论的适用条件。';
    final client = ApiClient(
      directClientFactory: () => MockClient(
        (_) async => _json({
          ..._edition([
            {
              ..._item('a'),
              'title': title,
              'summary': summary,
              'platform': 'bilibili',
              'can_create_reading': true,
            },
          ]),
          'batch_id': 'large-text',
        }),
      ),
    );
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
    final card = find.byKey(const ValueKey('a'));
    for (final value in [title, summary]) {
      final text = find.text(value);
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: text, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(
        tester.getBottomRight(text).dy,
        lessThan(tester.getBottomRight(card).dy),
      );
    }
    const actions = {
      '创建阅读版': Icons.note_add_outlined,
      '喜欢': Icons.favorite_border,
      '不喜欢': Icons.thumb_down_outlined,
      '已懂': Icons.school_outlined,
      '稍后看': Icons.bookmark_outline,
      '收藏': Icons.star_border,
    };
    for (final (width, rows) in [(360.0, 1), (320.0, 2)]) {
      await tester.binding.setSurfaceSize(Size(width, 800));
      await tester.pumpAndSettle();
      final cardRect = tester.getRect(card);
      final actionPositions = <Offset>[];
      for (final MapEntry(key: label, value: icon) in actions.entries) {
        final action = find.descendant(of: card, matching: _cardAction(label));
        final actionRect = tester.getRect(action);
        expect(actionRect.size, const Size(48, 48));
        expect(actionRect.left, greaterThan(cardRect.left));
        expect(actionRect.right, lessThan(cardRect.right));
        expect(actionRect.bottom, lessThan(cardRect.bottom));
        expect(
          find.descendant(of: action, matching: find.byIcon(icon)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card, matching: find.text(label)),
          findsNothing,
        );
        actionPositions.add(actionRect.topLeft);
      }
      expect(
        actionPositions.map((position) => position.dy).toSet(),
        hasLength(rows),
      );
      if (rows == 2) {
        expect(
          actionPositions.take(4).map((position) => position.dy),
          everyElement(actionPositions.first.dy),
        );
        expect(actionPositions[4].dy, greaterThan(actionPositions[3].dy));
        expect(actionPositions[4].dy, actionPositions[5].dy);
      }
      for (var index = 1; index < actionPositions.length; index++) {
        final previous = actionPositions[index - 1];
        final current = actionPositions[index];
        expect(
          current.dy > previous.dy ||
              (current.dy == previous.dy && current.dx > previous.dx),
          isTrue,
        );
      }
    }
    expect(find.byIcon(Icons.more_horiz), findsNothing);
    await tester.drag(find.text(title), const Offset(-150, 0));
    await tester.pumpAndSettle();
    expect(find.byType(ChoiceChip), findsNWidgets(5));
    expect(tester.takeException(), isNull);
  });

  test(
    'modern pages reconcile remote edits without dropping in-flight writes',
    () async {
      Completer<http.Response>? blockedFeed;
      Completer<http.Response>? blockedLater;
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.method == 'POST') return _json({'ok': true});
          if (request.url.queryParameters['bucket'] == 'later') {
            return blockedLater == null
                ? _json(_edition([]))
                : blockedLater.future;
          }
          return blockedFeed == null
              ? _json(_edition([_item('a')]))
              : blockedFeed.future;
        }),
      );
      final feed = EditorialFeedController(EditorialFeedApi(client));
      addTearDown(feed.dispose);
      await feed.load(EditorialBucket.feed);
      blockedFeed = Completer<http.Response>();
      final staleFeed = feed.load(EditorialBucket.feed);
      await feed.rate('a', EditorialAction.like);
      blockedFeed.complete(_json(_edition([_item('a')])));
      await staleFeed;
      expect(feed.items(EditorialBucket.feed).single.liked, isTrue);

      blockedFeed = null;
      await feed.load(EditorialBucket.feed);
      expect(feed.items(EditorialBucket.feed).single.liked, isFalse);
      await feed.rate('a', EditorialAction.known);
      expect(feed.items(EditorialBucket.feed), isEmpty);

      await feed.load(EditorialBucket.feed);
      final item = feed.items(EditorialBucket.feed).single;
      expect(item.known, isFalse);
      blockedLater = Completer<http.Response>();
      final staleLater = feed.load(EditorialBucket.later);
      await feed.toggleSaved(item);
      blockedLater.complete(_json(_edition([])));
      await staleLater;
      expect(feed.items(EditorialBucket.later).single.id, 'a');
      expect(feed.items(EditorialBucket.later).single.liked, isFalse);

      blockedLater = null;
      await feed.load(EditorialBucket.later);
      expect(feed.items(EditorialBucket.later), isEmpty);
    },
  );

  test(
    'edition rollover replaces the feed with the backend-visible items',
    () async {
      var edition = '2026-12-11';
      var ids = ['read', 'unread'];
      final client = ApiClient(
        directClientFactory: () => MockClient(
          (request) async => _json({
            ..._edition(ids.map(_item), resume: ids.last),
            'edition': edition,
          }),
        ),
      );
      final feed = EditorialFeedController(EditorialFeedApi(client));
      addTearDown(feed.dispose);
      await feed.load(EditorialBucket.feed);
      expect(feed.items(EditorialBucket.feed).map((item) => item.id), [
        'read',
        'unread',
      ]);

      edition = '2026-12-12';
      ids = ['unread', 'fresh'];
      await feed.load(EditorialBucket.feed);
      expect(feed.edition, edition);
      expect(feed.resumeIds[EditorialBucket.feed], 'fresh');
      expect(feed.items(EditorialBucket.feed).map((item) => item.id), ids);
    },
  );

  testWidgets(
    'narrow cards show the original title first and keep the editing slot',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const title = '为什么增加样本规模之前要先确定合适的抽样窗口？';
      const insight =
          '数据表明，连续三天只看同一个来源会错过关键差异。作者用六组对照研究追踪这些差异，最后发现改变抽样窗口比增加样本更有效。';
      final events = <Map<String, dynamic>>[];
      final items = [
        {
          ..._item('a'),
          'title': title,
          'platform': 'zhihu',
          'summary': insight,
          'duration': 93,
          'topic': '光谱',
          'saved': true,
        },
        _item('b'),
        _item('c'),
      ];
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.method == 'GET') {
            return _json(
              _edition(
                request.url.queryParameters['bucket'] == 'later'
                    ? items.take(1)
                    : items,
              ),
            );
          }
          if (request.url.path.endsWith('/feedback')) {
            events.add(jsonDecode(request.body) as Map<String, dynamic>);
          }
          return _json({'ok': true});
        }),
      );
      await tester.pumpWidget(
        Provider.value(
          value: client,
          child: const MaterialApp(home: EditorialHomeView()),
        ),
      );
      await tester.pumpAndSettle();
      final slot = find.byKey(const ValueKey('a'));
      final next = find.byKey(const ValueKey('b'));
      final slotBefore = tester.getRect(slot);
      final nextBefore = tester.getRect(next);
      final titleText = tester.widget<Text>(find.text(title));
      final insightText = tester.widget<Text>(find.text(insight));
      expect(titleText.maxLines, isNull);
      expect(insightText.maxLines, isNull);
      expect(titleText.style!.fontWeight, FontWeight.w700);
      expect(
        titleText.style!.fontSize,
        greaterThan(insightText.style!.fontSize!),
      );
      expect(
        tester.getTopLeft(find.text(title)).dy,
        lessThan(tester.getTopLeft(find.text(insight)).dy),
      );
      expect(find.text('1 分 33 秒'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.drag(find.text(insight), const Offset(-150, 0));
      await tester.pumpAndSettle();
      expect(find.byType(ChoiceChip), findsNWidgets(5));
      expect(find.text('已经知道'), findsNothing);
      expect(find.text('原因可选'), findsOneWidget);
      expect(tester.getRect(slot), slotBefore);
      expect(tester.getRect(next), nextBefore);
      await tester.tap(find.text('不感兴趣'));
      await tester.pumpAndSettle();
      expect(find.text(insight), findsOneWidget);
      await tester.tap(find.text('✓ 不感兴趣'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('质量低下'));
      await tester.pumpAndSettle();
      expect(find.text(insight), findsOneWidget);
      await tester.pump(const Duration(minutes: 2));
      expect(find.text('✓ 质量低下'), findsOneWidget);
      expect(find.text('原因可选'), findsNothing);
      await tester.tap(find.text('✓ 质量低下'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '质量低下'))
            .selected,
        isTrue,
      );
      await tester.tap(find.text('质量低下'));
      await tester.pumpAndSettle();
      expect(find.text('✓ 质量低下'), findsOneWidget);
      expect(find.text('原因可选'), findsNothing);
      await tester.tap(find.text('✓ 质量低下'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect(events.where((event) => event['action'] == 'dislike'), [
        {'id': 'a', 'action': 'dislike'},
        {'id': 'a', 'action': 'dislike', 'reason': 'uninterested'},
        {'id': 'a', 'action': 'dislike', 'reason': 'quality'},
      ]);
      expect(events.where((event) => event['action'] == 'clear'), [
        {'id': 'a', 'action': 'clear'},
      ]);
      expect(tester.getRect(next), nextBefore);

      await tester.tap(find.widgetWithText(NavigationDestination, '稍后看'));
      await tester.pumpAndSettle();
      await tester.drag(find.text(insight), const Offset(-150, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('内容重复'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('✓ 内容重复'));
      await tester.pumpAndSettle();
      expect(find.text('原因可选'), findsOneWidget);
      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect(find.text(insight), findsOneWidget);
      expect(_cardAction('取消稍后看'), findsOneWidget);

      final beforeHold = events.length;
      final cap = await tester.startGesture(
        tester.getCenter(_cardAction('已懂')),
      );
      await tester.pump(const Duration(milliseconds: 1250));
      await tester.pumpAndSettle();
      expect(find.text('已懂'), findsOneWidget);
      await cap.up();
      await tester.pumpAndSettle();
      expect(events, hasLength(beforeHold));
      expect(_cardAction('已懂'), findsOneWidget);

      await tester.tap(_cardAction('已懂'));
      await tester.pumpAndSettle();
      expect(events.last, {'id': 'a', 'action': 'known_only'});
      expect(_cardAction('撤销已懂'), findsOneWidget);
      expect(_cardAction('撤销喜欢'), findsNothing);

      await tester.drag(find.text(insight), const Offset(150, 0));
      await tester.pumpAndSettle();
      expect(events.last, {'id': 'a', 'action': 'like_known'});
      for (final label in ['撤销喜欢', '撤销已懂']) {
        expect(
          tester.widget<HoldLabelButton>(_cardAction(label)).selected,
          isTrue,
        );
      }
      expect(
        find.descendant(
          of: _cardAction('撤销已懂'),
          matching: find.byIcon(Icons.school),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _cardAction('撤销喜欢'),
          matching: find.byIcon(Icons.favorite),
        ),
        findsOneWidget,
      );
      final afterCombined = events.length;
      await tester.drag(find.text(insight), const Offset(150, 0));
      await tester.pumpAndSettle();
      expect(events, hasLength(afterCombined));

      await tester.tap(_cardAction('撤销喜欢'));
      await tester.pumpAndSettle();
      expect(events.last, {'id': 'a', 'action': 'known_only'});
      expect(_cardAction('撤销喜欢'), findsNothing);
      expect(_cardAction('撤销已懂'), findsOneWidget);
      await tester.tap(_cardAction('撤销已懂'));
      await tester.pumpAndSettle();
      expect(events.last, {'id': 'a', 'action': 'clear'});
      expect(_cardAction('撤销已懂'), findsNothing);

      await tester.tap(_cardAction('喜欢'));
      await tester.pumpAndSettle();
      await tester.tap(_cardAction('已懂'));
      await tester.pumpAndSettle();
      expect(events.last, {'id': 'a', 'action': 'like_known'});
      expect(_cardAction('撤销已懂'), findsOneWidget);
      expect(_cardAction('撤销喜欢'), findsOneWidget);
      await tester.tap(_cardAction('撤销已懂'));
      await tester.pumpAndSettle();
      expect(events.last, {'id': 'a', 'action': 'like'});
      expect(_cardAction('撤销喜欢'), findsOneWidget);
      expect(_cardAction('撤销已懂'), findsNothing);
      expect(_cardAction('取消稍后看'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'resumes an edition and only requests manual content at the footer',
    (tester) async {
      final refillRequests = <Map<String, dynamic>>[];
      final feedback = <Map<String, dynamic>>[];
      final queries = <Map<String, String>>[];
      var count = 8;
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.method == 'GET') {
            queries.add(request.url.queryParameters);
            return _json(
              _edition([
                for (var index = 0; index < count; index++)
                  {
                    ..._item('entry-$index'),
                    'platform': 'bilibili',
                    'url': 'https://www.bilibili.com/video/BV1234567890?p=2',
                  },
              ], resume: 'entry-4'),
            );
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (request.url.path.endsWith('/refill')) {
            refillRequests.add(body);
            if (body['manual'] == true) count++;
          } else {
            feedback.add(body);
          }
          return _json({'ok': true});
        }),
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('io.infoflow.personal/bilibili');
      messenger.setMockMethodCallHandler(channel, (_) async => true);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        Provider.value(
          value: client,
          child: const MaterialApp(home: EditorialHomeView()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Card entry-4').hitTestable(), findsOneWidget);
      expect(find.text('Card entry-0').hitTestable(), findsNothing);
      expect(refillRequests, isEmpty);
      final loadsAfterEntry = queries.length;

      final resumed = find.text('Card entry-4');
      final beforeOpen = tester.getRect(resumed);
      await tester.tap(resumed);
      await tester.pumpAndSettle();
      expect(
        feedback,
        contains(equals({'id': 'entry-4', 'action': 'open', 'bucket': 'feed'})),
      );
      expect(tester.getRect(resumed), beforeOpen);

      await tester.scrollUntilVisible(find.text('再取一批'), 250);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 550));
      expect(queries, hasLength(loadsAfterEntry));
      expect(refillRequests, isEmpty);
      final seen = feedback
          .where((event) => event['action'] == 'seen')
          .toList();
      expect(seen, isNotEmpty);
      expect(seen.last['bucket'], 'feed');
      final visibleCard = tester.getRect(
        find.byKey(ValueKey<String>(seen.last['id'] as String)),
      );
      final viewport = tester.getRect(find.byType(CustomScrollView));
      expect(
        visibleCard.intersect(viewport).height,
        greaterThan(visibleCard.height / 2),
      );

      final existing = find.text('Card entry-7');
      final previousPlace = tester.getRect(existing);
      await tester.tap(find.text('再取一批'));
      await tester.pumpAndSettle();
      expect(refillRequests.last, {'after': 'entry-7', 'manual': true});
      expect(tester.getRect(existing), previousPlace);
      expect(find.text('Card entry-8'), findsOneWidget);
    },
  );

  testWidgets('topics can be edited after a rejected update', (tester) async {
    var attempts = 0;
    final requested = <Map<String, dynamic>>[];
    final client = ApiClient(
      directClientFactory: () => MockClient((request) async {
        if (request.method == 'GET') {
          return _json(
            _edition([
              _item(attempts >= 2 ? 'new' : 'original'),
            ], selected: attempts >= 2 ? ['技术'] : ['科学', '技术']),
          );
        }
        if (request.url.path.endsWith('/topics')) {
          attempts++;
          requested.add(jsonDecode(request.body) as Map<String, dynamic>);
          if (attempts == 1) return _json({'detail': 'unknown'}, 422);
        }
        return _json({'ok': true});
      }),
    );
    await tester.pumpWidget(
      Provider.value(
        value: client,
        child: const MaterialApp(home: EditorialHomeView()),
      ),
    );
    await tester.pumpAndSettle();
    for (var attempt = 0; attempt < 2; attempt++) {
      await tester.tap(find.byTooltip('主题'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, '科学'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      if (attempt == 0) expect(find.text('Card original'), findsOneWidget);
    }
    expect(requested, [
      {
        'topics': ['技术'],
      },
      {
        'topics': ['技术'],
      },
    ]);
    expect(find.text('Card new'), findsOneWidget);
    expect(find.text('Card original'), findsNothing);
  });

  testWidgets('edition polling stops after 120 checks without a refill loop', (
    tester,
  ) async {
    var loads = 0;
    var refills = 0;
    final client = ApiClient(
      directClientFactory: () => MockClient((request) async {
        if (request.method == 'GET') {
          loads++;
          return _json(_edition([], state: loads == 1 ? 'idle' : 'refilling'));
        }
        if (request.url.path.endsWith('/refill')) refills++;
        return _json({'ok': true});
      }),
    );
    await tester.pumpWidget(
      Provider.value(
        value: client,
        child: const MaterialApp(home: EditorialHomeView()),
      ),
    );
    await tester.pump();
    await tester.pump();
    for (var i = 0; i < 120; i++) {
      await tester.pump(Duration(milliseconds: i < 15 ? 1999 : 4999));
      expect(loads, i + 2);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
    }
    await tester.pump(const Duration(seconds: 15));
    expect(refills, 1);
    expect(loads, 122);
    expect(find.text('查看准备进度'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.tap(find.text('查看准备进度'));
    await tester.pump();
    await tester.pump();
    expect(loads, 123);
    expect(refills, 1);
  });

  testWidgets(
    'offers one manual refill while background transcripts continue',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final post = Completer<http.Response>();
      final refills = <Map<String, dynamic>>[];
      var loads = 0;
      final client = ApiClient(
        directClientFactory: () => MockClient((request) async {
          if (request.url.path.endsWith('/refill')) {
            refills.add(jsonDecode(request.body) as Map<String, dynamic>);
            return post.future;
          }
          if (request.method != 'GET') return _json({'ok': true});
          loads++;
          return _json({
            ..._edition([
              _item('a'),
              if (loads >= 2) _item('b'),
              if (loads >= 4) _item('c'),
            ], state: 'refilling'),
            'refill': {
              'phase': loads <= 2 ? 'transcribing' : 'reviewing',
              if (loads <= 2) 'can_refill': true,
            },
          });
        }),
      );
      await tester.pumpWidget(
        Provider.value(
          value: client,
          child: const MaterialApp(home: EditorialHomeView()),
        ),
      );
      await tester.pumpAndSettle();
      final first = find.text('Card a');
      final position = tester.getRect(first);
      final manual = find.widgetWithText(OutlinedButton, '再取一批');
      expect(manual, findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Card b'), findsOneWidget);
      expect(tester.getRect(first), position);
      await tester.tap(manual);
      await tester.tap(manual);
      await tester.pump(const Duration(seconds: 2));
      expect(loads, 2);
      expect(refills, [
        {'after': 'b', 'manual': true, 'while_transcribing': true},
      ]);
      post.complete(_json({'state': 'refilling'}, 202));
      await tester.pumpAndSettle();
      expect(manual, findsNothing);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Card c'), findsOneWidget);
      expect(tester.getRect(first), position);
      expect(refills, hasLength(1));
    },
  );

  testWidgets('keeps visible cards and pauses phase checks in the background', (
    tester,
  ) async {
    var loads = 0;
    var refills = 0;
    var response = {
      ..._edition([_item('existing')], state: 'refilling'),
      'refill': {'phase': 'transcribing', 'pending_transcripts': 3},
    };
    final client = ApiClient(
      directClientFactory: () => MockClient((request) async {
        if (request.url.path.endsWith('/refill')) refills++;
        if (request.method == 'GET') loads++;
        return _json(response);
      }),
    );
    await tester.pumpWidget(
      Provider.value(
        value: client,
        child: const MaterialApp(home: EditorialHomeView()),
      ),
    );
    await tester.pumpAndSettle();
    final card = find.text('Card existing');
    final rect = tester.getRect(card);
    expect(find.text('还有 3 条视频正在转写'), findsOneWidget);
    expect(find.text('再取一批'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 30));
    expect(loads, 1);

    response = {
      ..._edition([], state: 'refilling'),
      'items': null,
      'selected_topics': null,
      'refill': {'phase': 'reviewing'},
    };
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('正在审阅候选内容…'), findsOneWidget);
    expect(tester.getRect(card), rect);

    response = {
      ..._edition([], state: 'refilling'),
      'refill': {'phase': 'quota', 'pending_transcripts': 4},
    };
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('当日审阅额度已用完，明天可以继续。'), findsOneWidget);
    expect(find.text('正在审阅候选内容…'), findsNothing);
    expect(find.text('再取一批'), findsNothing);
    expect(tester.getRect(card), rect);
    await tester.pump(const Duration(seconds: 30));
    expect(loads, 3);
    await tester.tap(find.text('刷新状态'));
    await tester.pumpAndSettle();
    expect(loads, 4);
    expect(refills, 0);
  });

  testWidgets('a phase check timeout keeps cards and retries with a GET', (
    tester,
  ) async {
    var loads = 0;
    var refills = 0;
    final client = ApiClient(
      directClientFactory: () => MockClient((request) async {
        if (request.url.path.endsWith('/refill')) refills++;
        if (request.method != 'GET') return _json({'ok': true});
        loads++;
        if (loads == 2) throw TimeoutException('test timeout');
        return _json({
          ..._edition([_item('a')], state: 'refilling'),
          'state': null,
          'refill': {'phase': loads == 1 ? 'ranking' : 'ready'},
        });
      }),
    );
    await tester.pumpWidget(
      Provider.value(
        value: client,
        child: const MaterialApp(home: EditorialHomeView()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('正在筛选推荐…'), findsOneWidget);
    final card = find.text('Card a');
    final previousPlace = tester.getRect(card);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.text('刷新超时，已加载的内容仍可浏览。'), findsOneWidget);
    expect(tester.getRect(card), previousPlace);
    await tester.tap(find.text('查看准备进度'));
    await tester.pumpAndSettle();
    expect(find.text('再取一批'), findsOneWidget);
    expect(find.text('刷新超时，已加载的内容仍可浏览。'), findsNothing);
    expect(tester.getRect(card), previousPlace);
    expect(loads, 3);
    expect(refills, 0);
  });

  testWidgets('a successful cold-load retry starts one daily batch', (
    tester,
  ) async {
    var loads = 0;
    final refills = <Map<String, dynamic>>[];
    final client = ApiClient(
      directClientFactory: () => MockClient((request) async {
        if (request.url.path.endsWith('/refill')) {
          refills.add(jsonDecode(request.body) as Map<String, dynamic>);
          return _json({'state': 'refilling'}, 202);
        }
        if (request.method == 'GET' && ++loads == 1) {
          throw http.ClientException('offline');
        }
        return _json(_edition([], state: loads == 2 ? 'idle' : 'refilling'));
      }),
    );
    await tester.pumpWidget(
      Provider.value(
        value: client,
        child: const MaterialApp(home: EditorialHomeView()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('无法连接后端，请检查连接后重试。'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('正在准备内容…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(refills, [
      {'manual': false},
    ]);
    expect(loads, 4);
  });
}

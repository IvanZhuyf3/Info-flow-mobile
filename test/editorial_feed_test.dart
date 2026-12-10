import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openbiliclaw_app/api/client.dart';
import 'package:openbiliclaw_app/providers/editorial_feed_controller.dart';
import 'package:openbiliclaw_app/theme/app_theme.dart';
import 'package:openbiliclaw_app/views/editorial_home_view.dart';
import 'package:provider/provider.dart';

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
    expect(find.byTooltip('连接设置'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('horizontal swipes preserve slots and defer feedback', (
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
        if (event['id'] == 'b' && event['action'] == 'dislike') {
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
    expect(events, isEmpty);
    expect(tester.getRect(c), original);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    expect(events, isEmpty);
    expect(a, findsOneWidget);
    expect(tester.getRect(c), original);

    await tester.drag(find.text('Card a'), const Offset(430, 0));
    await tester.pumpAndSettle();
    expect(events.single, {'id': 'a', 'action': 'like'});
    expect(find.byTooltip('已喜欢'), findsOneWidget);
    expect(tester.getRect(c), original);

    await tester.drag(find.text('Card b'), const Offset(-430, 0));
    await tester.pumpAndSettle();
    expect(events.length, 1);
    await tester.pump(const Duration(seconds: 5));
    expect(events.last, {'id': 'b', 'action': 'dislike'});
    expect(find.text('正在提交不喜欢…'), findsOneWidget);
    expect(tester.getRect(c), original);
    fail.complete(_json({'ok': false}, 500));
    await tester.pumpAndSettle();
    expect(find.text('不喜欢提交失败，已恢复这条内容。'), findsOneWidget);
    expect(b, findsOneWidget);
    expect(tester.getRect(c), original);
  });

  testWidgets('several pending items and saved content are independent', (
    tester,
  ) async {
    final events = <Map<String, dynamic>>[];
    var time = DateTime(2026);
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
    final feed = EditorialFeedController(
      EditorialFeedApi(client),
      now: () => time,
    );
    addTearDown(feed.dispose);
    await feed.load(EditorialBucket.feed);
    await feed.toggleSaved(feed.items(EditorialBucket.feed).first);
    feed.dislike('a');
    feed.dislike('b');
    feed.undo('b');

    time = time.add(const Duration(seconds: 6));
    feed.settleExpiredDislikes();
    feed.settleExpiredDislikes();
    await tester.pump();

    expect(events, [
      {'id': 'a', 'action': 'save'},
      {'id': 'a', 'action': 'dislike'},
    ]);
    expect(feed.items(EditorialBucket.feed).map((item) => item.id), ['b']);
    expect(feed.items(EditorialBucket.later).single.id, 'a');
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

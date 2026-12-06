import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openbiliclaw_app/api/client.dart';
import 'package:openbiliclaw_app/models/content_history.dart';
import 'package:openbiliclaw_app/models/reading.dart';
import 'package:openbiliclaw_app/models/recommendation.dart';
import 'package:openbiliclaw_app/models/saved_item.dart';
import 'package:openbiliclaw_app/views/reader_web_view.dart';
import 'package:openbiliclaw_app/widgets/recommendation_card.dart';

void main() {
  const ready = {
    'status': 'ready',
    'artifact_id': 'article_01-2',
    'mode': 'article',
    'reading_url': 'https://example.com/ignored',
  };

  test('reading metadata is additive on all three library card models', () {
    for (final json in <Map<String, dynamic>>[
      {},
      {'reading': false},
      {
        'reading': {'status': 'unknown'},
      },
    ]) {
      expect(Recommendation.fromJson(json).reading, isNull);
      expect(SavedItem.fromJson(json).reading, isNull);
      expect(ContentHistoryItem.fromJson(json).reading, isNull);
    }

    final json = {'reading': ready};
    final recommendation = Recommendation.fromJson(json);
    expect(recommendation.reading?.canOpen, isTrue);
    expect(SavedItem.fromJson(json).reading?.canOpen, isTrue);
    expect(ContentHistoryItem.fromJson(json).reading?.canOpen, isTrue);
    expect(
      SavedItem.fromRecommendation(recommendation).reading?.canOpen,
      isTrue,
    );
  });

  test('only ready artifacts with safe opaque IDs can open', () {
    for (final status in ['pending', 'failed', 'deferred']) {
      expect(Reading.fromJson({...ready, 'status': status})?.canOpen, isFalse);
    }
    for (final id in ['', '../other', 'a/b', 'a%2fb', 'a?b', 'a#b', '中文']) {
      expect(Reading.fromJson({...ready, 'artifact_id': id})?.canOpen, isFalse);
    }
  });

  test('reader uses the configured origin and proxy prefix', () {
    final client = ApiClient(
      scheme: 'https',
      host: 'host.example',
      port: 8443,
      basePath: '/info-flow/',
    );
    final reading = Reading.fromJson(ready)!;
    final page = ReaderWebView.pageUri(client, reading);
    expect(
      page.toString(),
      'https://host.example:8443/info-flow/api/reading/article_01-2/page',
    );
    expect(
      ReaderWebView.allowsPageNavigation(page, page.replace(fragment: 'part1')),
      isTrue,
    );
    for (final target in [
      page.replace(scheme: 'http'),
      page.replace(host: 'other.example'),
      page.replace(port: 443),
      page.replace(path: '/other'),
      page.replace(query: 'other=1'),
      page.replace(userInfo: 'host'),
      Uri.parse('javascript:alert(1)'),
    ]) {
      expect(ReaderWebView.allowsPageNavigation(page, target), isFalse);
    }
  });

  testWidgets('the reader button and original card have separate actions', (
    tester,
  ) async {
    var opened = 0;
    var read = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RecommendationCard(
            rec: Recommendation(id: 1, bvid: 'BV1234567890', title: 'Example'),
            onTap: () => opened++,
            onRead: () => read++,
          ),
        ),
      ),
    );

    await tester.tap(find.text('阅读版'));
    expect(read, 1);
    expect(opened, 0);

    await tester.tap(find.text('Example'));
    expect(read, 1);
    expect(opened, 1);
  });

  test('timestamp must point to the matching Bilibili original', () {
    const bvid = 'BV1234567890';
    Duration? timestamp(String url) =>
        ReaderWebView.originalTimestamp(bvid, Uri.parse(url));

    expect(
      timestamp('https://www.bilibili.com/video/$bvid?t=12.5'),
      const Duration(milliseconds: 12500),
    );
    expect(
      timestamp('https://www.bilibili.com/video/$bvid?t=0'),
      Duration.zero,
    );
    for (final url in [
      'https://www.bilibili.com/video/BVother?t=2',
      'https://www.bilibili.com/video/$bvid?t=-1',
      'https://www.bilibili.com/video/$bvid?t=NaN',
      'https://www.bilibili.com:8443/video/$bvid?t=12',
      'https://www.bilibili.com.example/video/$bvid?t=12',
      'https://www.bilibili.com/video/$bvid',
    ]) {
      expect(timestamp(url), isNull);
    }
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openbiliclaw_app/api/client.dart';
import 'package:openbiliclaw_app/models/content_history.dart';
import 'package:openbiliclaw_app/models/reading.dart';
import 'package:openbiliclaw_app/models/recommendation.dart';
import 'package:openbiliclaw_app/models/saved_item.dart';
import 'package:openbiliclaw_app/services/tailnet_reading.dart';
import 'package:openbiliclaw_app/services/tailnet_service.dart';
import 'package:openbiliclaw_app/views/reader_web_view.dart';
import 'package:openbiliclaw_app/widgets/recommendation_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Tailnet extends Fake implements TailnetService {
  _Tailnet(this.httpClient);

  @override
  final http.Client httpClient;

  @override
  bool get supported => true;

  @override
  Future<bool> connect({String authKey = ''}) async => true;
}

const _session = 'fixture-session-sent-to-backend-only';
const _prefix = '/info-flow/api/reading/article_01-2';
const _backend = 'windows.example';

Future<ApiClient> _embeddedClient(http.Client transport) async {
  SharedPreferences.setMockInitialValues({
    'api_scheme': 'https',
    'api_host': _backend,
    'api_port': 8443,
    'api_base_path': '/info-flow/',
    'session_token': _session,
    'connection_mode': 'tailscale',
  });
  final client = ApiClient(
    tailnetService: _Tailnet(transport),
    directClientFactory: () => throw StateError('Unexpected direct request'),
  );
  await client.loadSettings();
  return client;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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

  test(
    'tailnet reading renders only the artifact and inline raster assets',
    () async {
      final reading = Reading.fromJson(ready)!;
      const bvid = 'BV1234567890';
      const timestamp = 'https://www.bilibili.com/video/$bvid?p=2&amp;t=18';
      final paths = <String>[];
      final client = await _embeddedClient(
        MockClient((request) async {
          expect(request.url.host, _backend);
          expect(request.url.port, 8443);
          expect(request.url.scheme, 'https');
          expect(request.url.hasQuery, isFalse);
          expect(request.followRedirects, isFalse);
          expect(request.headers['cookie'], 'obc_session=$_session');
          paths.add(request.url.path);
          return switch (request.url.path) {
            '$_prefix/page' => http.Response(
              '''<!doctype html><html><head><meta http-equiv="refresh" content="0;url=https://untrusted.example/">
<base href="https://untrusted.example/"><link rel="prefetch" href="https://untrusted.example/">
<style>p{font-weight:bold}</style></head>
<body><p onclick="alert(1)">Article <math display="inline"><mfrac><mn>1</mn><mn>2</mn></mfrac></math></p>
<a href="$timestamp" ping="https://untrusted.example/">18 seconds</a>
<a href="https://www.bilibili.com/video/BV0000000000?t=2">Other video</a>
<img src="assets/cover" alt="First"><img src='assets/cover' alt="Duplicate">
<img src="assets/jpeg" srcset="https://untrusted.example/photo">
<img src="assets/webp">
<img src="assets/redirect"><img src="assets/svg">
<img src="assets/../asset"><img src="assets/a%2fb"><img src="assets/secret?token=x">
<img src="/info-flow/api/reading/other/assets/leak">
<img src="//untrusted.example/asset"><img src="https://windows.example/info-flow/api/reading/article_01-2/assets/absolute">
<iframe src="https://untrusted.example/frame"></iframe><script src="https://untrusted.example/script"></script>
</body></html>''',
              200,
            ),
            '$_prefix/assets/cover' => MockClient.pngResponse(),
            '$_prefix/assets/jpeg' => http.Response.bytes([
              0xff,
              0xd8,
              0xff,
              0x00,
            ], 200),
            '$_prefix/assets/webp' => http.Response.bytes(
              'RIFF0000WEBP'.codeUnits,
              200,
            ),
            '$_prefix/assets/redirect' => http.Response(
              '',
              302,
              headers: {'location': 'https://untrusted.example/image'},
            ),
            '$_prefix/assets/svg' => http.Response('<svg/>', 200),
            _ => throw StateError('Unexpected request'),
          };
        }),
      );
      final rendered = await loadTailnetReading(
        client: client,
        reading: reading,
        page: ReaderWebView.pageUri(client, reading),
        isTimestampLink: (uri) =>
            ReaderWebView.originalTimestamp(bvid, uri) != null,
      );
      final document = html.parse(rendered);
      final policy = document.head!.children.first.attributes['content']!;
      expect(policy, contains("default-src 'none'"));
      expect(policy, contains('img-src data:'));
      expect(document.querySelector('mfrac')?.text, '12');
      expect(document.querySelector('style')?.text, 'p{font-weight:bold}');
      expect(
        document
            .querySelectorAll('a')
            .map((anchor) => anchor.attributes['href']),
        ['https://www.bilibili.com/video/$bvid?p=2&t=18', null],
      );
      final sources = document
          .querySelectorAll('img[src]')
          .map((element) => element.attributes['src']!)
          .toList();
      expect(sources, hasLength(4));
      expect(sources[0], startsWith('data:image/png;base64,'));
      expect(sources[1], sources[0]);
      expect(sources[2], startsWith('data:image/jpeg;base64,'));
      expect(sources[3], startsWith('data:image/webp;base64,'));
      for (final removed in [
        'untrusted.example',
        _backend,
        _session,
        'srcset',
        'onclick',
        '"refresh"',
      ]) {
        expect(rendered, isNot(contains(removed)));
      }
      expect(paths, [
        '$_prefix/page',
        '$_prefix/assets/cover',
        '$_prefix/assets/jpeg',
        '$_prefix/assets/webp',
        '$_prefix/assets/redirect',
        '$_prefix/assets/svg',
      ]);
    },
  );

  test(
    'tailnet reading rejects a redirect or an unexpected page URI',
    () async {
      final reading = Reading.fromJson(ready)!;
      final requests = <Uri>[];
      final client = await _embeddedClient(
        MockClient((request) async {
          requests.add(request.url);
          expect(request.followRedirects, isFalse);
          return http.Response(
            '',
            307,
            headers: {'location': 'https://untrusted.example/redirect'},
          );
        }),
      );
      final page = ReaderWebView.pageUri(client, reading);
      Future<String> load(Uri uri) => loadTailnetReading(
        client: client,
        reading: reading,
        page: uri,
        isTimestampLink: (_) => false,
      );
      await expectLater(
        load(page),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 307)),
      );
      await expectLater(
        load(page.replace(host: 'untrusted.example')),
        throwsStateError,
      );
      await expectLater(load(page.replace(path: '/other')), throwsStateError);
      expect(requests, [page]);
    },
  );

  test('tailnet reading stops if settings change in flight', () async {
    final reading = Reading.fromJson(ready)!;
    final requests = <Uri>[];
    late final ApiClient client;
    client = await _embeddedClient(
      MockClient((request) async {
        requests.add(request.url);
        await client.saveSettings('different.example', 8443, scheme: 'https');
        return http.Response('<img src="assets/private">', 200);
      }),
    );
    final page = ReaderWebView.pageUri(client, reading);
    await expectLater(
      loadTailnetReading(
        client: client,
        reading: reading,
        page: page,
        isTimestampLink: (_) => false,
      ),
      throwsStateError,
    );
    expect(requests, [page]);
  });

  test('tailnet screenshot byte limit preserves the article text', () async {
    final reading = Reading.fromJson(ready)!;
    final client = await _embeddedClient(
      MockClient.streaming((request, _) async {
        if (request.url.path.endsWith('/page')) {
          return http.StreamedResponse(
            Stream.value('<p>Article</p><img src="assets/large">'.codeUnits),
            200,
          );
        }
        return http.StreamedResponse(
          Stream.fromIterable([
            [0xff, 0xd8, 0xff],
            List<int>.filled(3 * 1024 * 1024, 0),
          ]),
          200,
        );
      }),
    );
    final rendered = await loadTailnetReading(
      client: client,
      reading: reading,
      page: ReaderWebView.pageUri(client, reading),
      isTimestampLink: (_) => false,
    );
    expect(rendered, contains('<p>Article</p>'));
    expect(rendered, isNot(contains('data:image')));
  });
}

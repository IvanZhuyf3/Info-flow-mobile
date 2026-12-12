import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/client.dart';
import '../models/delight.dart';
import '../models/reading.dart';
import '../models/recommendation.dart';
import '../models/saved_item.dart';
import '../views/reader_web_view.dart';

class ContentLauncher {
  const ContentLauncher._();

  static bool canRead(Reading? reading) =>
      reading?.canOpen == true && ReaderWebView.supported;

  static Future<void> openReading(
    BuildContext context, {
    required Reading reading,
    required String sourcePlatform,
    required String contentId,
    String contentUrl = '',
    String fallbackId = '',
    String title = '',
    String coverUrl = '',
    String contentType = 'video',
    String recommendationReason = '',
  }) async {
    if (!canRead(reading)) return;
    final client = context.read<ApiClient>();
    final source = normalizeSourcePlatform(
      sourcePlatform,
      contentUrl: contentUrl,
      bvid: fallbackId,
    );
    final id = _canonicalId(contentId, fallbackId, source);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderWebView(
          client: client,
          reading: reading,
          originalBvid: source == 'bilibili' ? id : '',
          onOpenOriginal: (readerContext, start) => open(
            sourcePlatform: sourcePlatform,
            contentId: contentId,
            contentUrl: contentUrl,
            fallbackId: fallbackId,
            title: title,
            coverUrl: coverUrl,
            contentType: contentType,
            recommendationReason: recommendationReason,
            context: readerContext,
            initialPosition: start,
          ),
        ),
      ),
    );
  }

  static Future<bool> openRecommendation(
    Recommendation item, {
    BuildContext? context,
  }) {
    return open(
      sourcePlatform: item.sourcePlatform,
      contentId: item.contentId,
      contentUrl: item.contentUrl,
      fallbackId: item.bvid,
      title: item.displayTitle,
      coverUrl: item.coverUrl,
      contentType: item.contentType,
      recommendationReason: item.expression.isNotEmpty
          ? item.expression
          : item.bodyText,
      context: context,
    );
  }

  static Future<bool> openDelight(Delight item, {BuildContext? context}) {
    return open(
      sourcePlatform: item.sourcePlatform,
      contentId: item.contentId,
      contentUrl: item.contentUrl,
      fallbackId: item.bvid,
      title: item.title,
      coverUrl: item.coverUrl,
      contentType: item.contentType,
      recommendationReason: item.reason,
      context: context,
    );
  }

  static Future<bool> openSaved(SavedItem item, {BuildContext? context}) {
    return open(
      sourcePlatform: item.sourcePlatform,
      contentId: item.contentId,
      contentUrl: item.contentUrl,
      title: item.title,
      coverUrl: item.coverUrl,
      contentType: item.contentType,
      context: context,
    );
  }

  static Future<bool> open({
    required String sourcePlatform,
    required String contentId,
    String contentUrl = '',
    String fallbackId = '',
    String title = '',
    String coverUrl = '',
    String contentType = 'video',
    String recommendationReason = '',
    BuildContext? context,
    Duration? initialPosition,
  }) async {
    final source = normalizeSourcePlatform(
      sourcePlatform,
      contentUrl: contentUrl,
      bvid: fallbackId,
    );
    final id = _canonicalId(contentId, fallbackId, source);
    final isVideo =
        contentType.trim().isEmpty ||
        contentType.trim().toLowerCase() == 'video';
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        source == 'bilibili' &&
        isVideo) {
      final uri = bilibiliVideoUri(id, contentUrl, initialPosition);
      if (uri != null) {
        try {
          if (await const MethodChannel(
                'io.infoflow.personal/bilibili',
              ).invokeMethod<bool>('openVideo', {'url': uri.toString()}) ==
              true) {
            return true;
          }
        } catch (_) {
          // Missing client or platform support falls through to HTTPS.
        }
        try {
          return await launchUrl(uri, mode: LaunchMode.externalApplication);
        } catch (_) {
          return false;
        }
      }
      // Unknown identifiers must not be interpolated into a custom scheme.
      final fallback = Uri.tryParse(contentUrl.trim());
      if (fallback != null &&
          const {'http', 'https'}.contains(fallback.scheme.toLowerCase()) &&
          fallback.host.isNotEmpty &&
          fallback.userInfo.isEmpty) {
        try {
          return await launchUrl(
            fallback,
            mode: LaunchMode.externalApplication,
          );
        } catch (_) {
          return false;
        }
      }
      return false;
    }
    for (final candidate in buildLaunchUris(
      sourcePlatform: sourcePlatform,
      contentId: contentId,
      contentUrl: contentUrl,
      fallbackId: fallbackId,
      initialPosition: initialPosition,
    )) {
      if (source == 'youtube' &&
          isVideo &&
          !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android) {
        try {
          if (await const MethodChannel(
                'io.infoflow.personal/youtube',
              ).invokeMethod<bool>('openVideo', {
                'url': candidate.toString(),
              }) ==
              true) {
            return true;
          }
        } catch (_) {
          // The Android handoff is optional. Let the system open the HTTPS link.
        }
      }
      try {
        if (await launchUrl(candidate, mode: LaunchMode.externalApplication)) {
          return true;
        }
      } catch (_) {
        // Native platform apps are optional. Continue through the candidates
        // until the canonical web URL is reached.
      }
    }
    return false;
  }

  /// Restrict the Android app handoff to canonical video IDs and parameters.
  static Uri? bilibiliVideoUri(String id, String contentUrl, Duration? start) {
    if (!RegExp(
      r'^(?:BV[0-9A-Za-z]{10}|av[0-9]+)$',
      caseSensitive: false,
    ).hasMatch(id)) {
      return null;
    }
    final original = Uri.tryParse(contentUrl);
    final matchingVideo =
        original != null &&
        original.scheme == 'https' &&
        (original.host == 'bilibili.com' ||
            original.host.endsWith('.bilibili.com')) &&
        original.userInfo.isEmpty &&
        original.pathSegments.length >= 2 &&
        original.pathSegments[0] == 'video' &&
        original.pathSegments[1].toLowerCase() == id.toLowerCase();
    final query = <String, String>{};
    if (matchingVideo) {
      for (final key in const ['p', 't']) {
        final value = original.queryParameters[key];
        final valid = key == 'p'
            ? RegExp(r'^[1-9][0-9]*$')
            : RegExp(r'^[0-9]+(?:\.[0-9]+)?$');
        if (value != null && valid.hasMatch(value)) query[key] = value;
      }
    }
    if (start != null && !start.isNegative) {
      query['t'] = (start.inMilliseconds / 1000).toString();
    }
    return Uri.https(
      'www.bilibili.com',
      '/video/$id',
      query.isEmpty ? null : query,
    );
  }

  /// Pure launch plan shared by the runtime and regression tests. Native app
  /// links come first; the canonical web URL is always the last candidate.
  static List<Uri> buildLaunchUris({
    required String sourcePlatform,
    required String contentId,
    String contentUrl = '',
    String fallbackId = '',
    Duration? initialPosition,
  }) {
    final source = normalizeSourcePlatform(
      sourcePlatform,
      contentUrl: contentUrl,
      bvid: fallbackId,
    );
    final id = _canonicalId(contentId, fallbackId, source);
    if (source == 'youtube') {
      final video = _youtubeVideoUri(id, contentUrl);
      return [?video];
    }
    if (source == 'bilibili') {
      final video = bilibiliVideoUri(id, contentUrl, initialPosition);
      if (video != null) {
        return [
          Uri(
            scheme: 'bilibili',
            host: 'video',
            path: '/$id',
            queryParameters: video.queryParameters.isEmpty
                ? null
                : video.queryParameters,
          ),
          video,
        ];
      }
    }
    final candidates = _deepLinks(source, id, contentUrl);
    final fallbackText = contentUrl.trim().isNotEmpty
        ? contentUrl.trim()
        : _webUrl(source, id);
    final fallback = Uri.tryParse(fallbackText);
    if (fallback != null &&
        const {'http', 'https'}.contains(fallback.scheme.toLowerCase()) &&
        fallback.host.isNotEmpty &&
        fallback.userInfo.isEmpty) {
      candidates.add(fallback);
    }
    return candidates;
  }

  static final _youtubeId = RegExp(r'^[0-9A-Za-z_-]{11}$');

  static Uri? _youtubeVideoUri(String id, String contentUrl) {
    if (!_youtubeId.hasMatch(id)) {
      final original = Uri.tryParse(contentUrl.trim());
      if (original == null ||
          original.scheme != 'https' ||
          original.port != 443 ||
          original.userInfo.isNotEmpty) {
        return null;
      }
      final segments = original.pathSegments;
      if (original.host == 'youtu.be' && segments.length == 1) {
        id = segments.single;
      } else if (const {
        'youtube.com',
        'www.youtube.com',
        'm.youtube.com',
      }.contains(original.host)) {
        id = switch (segments) {
          ['watch'] => original.queryParametersAll['v']?.singleOrNull ?? '',
          ['shorts' || 'live' || 'embed', final videoId] => videoId,
          _ => '',
        };
      }
    }
    if (!_youtubeId.hasMatch(id)) return null;
    return Uri.https('www.youtube.com', '/watch', {'v': id});
  }

  static String _canonicalId(
    String contentId,
    String fallbackId,
    String source,
  ) {
    var id = contentId.trim();
    if (id.isEmpty) id = fallbackId.trim();
    final prefix = '$source:';
    if (id.toLowerCase().startsWith(prefix)) id = id.substring(prefix.length);
    if (id.contains(':') && contentId.trim().isEmpty) {
      id = id.split(':').skip(1).join(':');
    }
    return id;
  }

  static List<Uri> _deepLinks(String source, String id, String contentUrl) {
    if (source == 'zhihu') {
      final uri = _zhihuDeepLink(contentUrl, id);
      return uri == null ? <Uri>[] : [uri];
    }
    if (id.isEmpty) return <Uri>[];
    return switch (source) {
      'bilibili' => [Uri(scheme: 'bilibili', host: 'video', path: '/$id')],
      'douyin' => [
        Uri(scheme: 'snssdk1128', host: 'aweme', path: '/detail/$id'),
      ],
      'xiaohongshu' => [_xiaohongshuDeepLink(id, contentUrl)],
      'twitter' => [
        Uri(scheme: 'twitter', host: 'status', queryParameters: {'id': id}),
      ],
      'reddit' => [
        Uri(scheme: 'reddit', host: 'reddit.com', path: '/comments/$id'),
      ],
      _ => <Uri>[],
    };
  }

  static Uri _xiaohongshuDeepLink(String id, String contentUrl) {
    final source = Uri.tryParse(contentUrl);
    final query = <String, String>{};
    for (final key in const ['xsec_token', 'xsec_source']) {
      final value = source?.queryParameters[key];
      if (value != null && value.isNotEmpty) query[key] = value;
    }
    return Uri(
      scheme: 'xhsdiscover',
      host: 'item',
      path: '/$id',
      queryParameters: query.isEmpty ? null : query,
    );
  }

  static Uri? _zhihuDeepLink(String contentUrl, String fallbackId) {
    final source = Uri.tryParse(contentUrl);
    final segments = source?.pathSegments ?? const <String>[];
    final questionIndex = segments.indexOf('question');
    final answerIndex = segments.indexOf('answer');
    if (answerIndex >= 0 && answerIndex + 1 < segments.length) {
      return Uri(
        scheme: 'zhihu',
        host: 'answers',
        path: '/${segments[answerIndex + 1]}',
      );
    }
    final articleIndex = segments.indexOf('p');
    if (source?.host.startsWith('zhuanlan.') == true &&
        articleIndex >= 0 &&
        articleIndex + 1 < segments.length) {
      return Uri(
        scheme: 'zhihu',
        host: 'articles',
        path: '/${segments[articleIndex + 1]}',
      );
    }
    final questionId = questionIndex >= 0 && questionIndex + 1 < segments.length
        ? segments[questionIndex + 1]
        : fallbackId;
    if (questionId.isEmpty) return null;
    return Uri(scheme: 'zhihu', host: 'questions', path: '/$questionId');
  }

  static String _webUrl(String source, String id) {
    if (id.isEmpty) return '';
    return switch (source) {
      'bilibili' => 'https://www.bilibili.com/video/$id',
      'douyin' => 'https://www.douyin.com/video/$id',
      'xiaohongshu' => 'https://www.xiaohongshu.com/explore/$id',
      'twitter' => 'https://x.com/i/status/$id',
      'zhihu' => 'https://www.zhihu.com/question/$id',
      'reddit' => 'https://www.reddit.com/comments/$id',
      'bangumi' => 'https://bgm.tv/subject/$id',
      'linuxdo' => _linuxDoUrl(id),
      'v2ex' => 'https://www.v2ex.com/t/$id',
      'weibo' => 'https://m.weibo.cn/detail/$id',
      _ => '',
    };
  }

  static String _linuxDoUrl(String id) {
    final topicId = id.replaceFirst(
      RegExp(r'^topic[:_]', caseSensitive: false),
      '',
    );
    return RegExp(r'^[1-9]\d*$').hasMatch(topicId)
        ? 'https://linux.do/t/$topicId'
        : '';
  }
}

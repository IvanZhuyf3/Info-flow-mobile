import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../api/client.dart';
import '../models/reading.dart';
import '../services/tailnet_reading.dart';

/// Displays HTML and images from one authenticated reading artifact.
class ReaderWebView extends StatefulWidget {
  const ReaderWebView({
    super.key,
    required this.client,
    required this.reading,
    required this.onOpenOriginal,
    this.originalBvid = '',
  });

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Uri pageUri(ApiClient client, Reading reading) {
    if (!reading.canOpen) throw ArgumentError.value(reading, 'reading');
    // The optional server URL is display metadata. Use the configured origin
    // and proxy prefix for both the HTML and all relative assets.
    return client.apiUri('/reading/${reading.artifactId}/page');
  }

  static bool allowsPageNavigation(Uri page, Uri? target) =>
      target != null &&
      target.userInfo.isEmpty &&
      target.scheme == page.scheme &&
      target.host == page.host &&
      target.port == page.port &&
      target.path == page.path &&
      target.query == page.query;

  // Only timestamp links for this artifact's own original video are routed to
  // playback. The player receives a duration, never a URL from reader HTML.
  static Duration? originalTimestamp(String bvid, Uri? target) {
    if (bvid.isEmpty ||
        target == null ||
        target.scheme != 'https' ||
        target.port != 443 ||
        target.userInfo.isNotEmpty ||
        !const {'www.bilibili.com', 'bilibili.com'}.contains(target.host) ||
        !{'/video/$bvid', '/video/$bvid/'}.contains(target.path)) {
      return null;
    }
    final seconds = double.tryParse(target.queryParameters['t'] ?? '');
    if (seconds == null ||
        !seconds.isFinite ||
        seconds < 0 ||
        seconds > 86400) {
      return null;
    }
    return Duration(milliseconds: (seconds * 1000).round());
  }

  final ApiClient client;
  final Reading reading;
  final Future<bool> Function(BuildContext, Duration?) onOpenOriginal;
  final String originalBvid;

  @override
  State<ReaderWebView> createState() => _ReaderWebViewState();
}

class _ReaderWebViewState extends State<ReaderWebView> {
  static const _channel = MethodChannel('io.infoflow.personal/reader');
  late final Uri _page;
  late final bool _embedded;
  late final Uri _displayPage = _embedded
      ? Uri.https('infoflow-reader.invalid', '/reading/')
      : _page;
  WebViewController? _controller;
  bool _loading = true;
  bool _openingOriginal = false;
  bool _hasCookie = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _page = ReaderWebView.pageUri(widget.client, widget.reading);
    _embedded = widget.client.usesTailscale;
    unawaited(_load());
  }

  bool get _matchesBackend =>
      ReaderWebView.pageUri(widget.client, widget.reading) == _page &&
      widget.client.usesTailscale == _embedded;

  Future<void> _load() async {
    final client = widget.client;
    if (!ReaderWebView.supported) {
      _fail('此设备暂不支持阅读版。');
      return;
    }
    if (client.sessionToken.isEmpty) {
      _fail('登录后即可查看阅读版。');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final controller = WebViewController();
      await controller.setJavaScriptMode(JavaScriptMode.disabled);
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _onNavigation,
          onPageFinished: (url) {
            if (mounted &&
                ReaderWebView.allowsPageNavigation(
                  _displayPage,
                  Uri.tryParse(url),
                )) {
              setState(() => _loading = false);
            }
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == true) _fail('无法加载阅读版。');
          },
          onHttpError: (error) {
            final request = error.request;
            if (request != null &&
                ReaderWebView.allowsPageNavigation(_displayPage, request.uri)) {
              _fail(
                error.response?.statusCode == 401
                    ? '阅读版登录已过期，请重新登录。'
                    : '阅读版暂时无法打开。',
              );
            }
          },
        ),
      );
      if (!mounted) return;
      if (!_matchesBackend) {
        _fail('后端地址已更改，请返回后重新打开。');
        return;
      }
      if (_embedded) {
        final session = client.sessionToken;
        final html = await loadTailnetReading(
          client: client,
          reading: widget.reading,
          page: _page,
          isTimestampLink: (uri) =>
              ReaderWebView.originalTimestamp(widget.originalBvid, uri) != null,
        );
        if (!mounted) return;
        if (!_matchesBackend || client.sessionToken != session) {
          _fail('后端连接已更改，请返回后重新打开。');
          return;
        }
        await controller.loadHtmlString(html, baseUrl: _displayPage.toString());
        if (!mounted) return;
        setState(() {
          _controller = controller;
          _loading = false;
        });
        return;
      }
      await _channel.invokeMethod<void>('setSession', {
        'url': _page.toString(),
        'token': client.sessionToken,
      });
      _hasCookie = true;
      if (!mounted) {
        unawaited(_clearCookie());
        return;
      }
      setState(() => _controller = controller);
      await controller.loadRequest(_page);
    } on ApiException catch (error) {
      _fail(error.statusCode == 401 ? '阅读版登录已过期，请重新登录。' : '阅读版暂时无法打开。');
    } catch (_) {
      _fail('无法加载阅读版。');
    }
  }

  NavigationDecision _onNavigation(NavigationRequest request) {
    final target = Uri.tryParse(request.url);
    if (request.isMainFrame &&
        ReaderWebView.allowsPageNavigation(_displayPage, target)) {
      return NavigationDecision.navigate;
    }
    if (request.isMainFrame) {
      final start = ReaderWebView.originalTimestamp(
        widget.originalBvid,
        target,
      );
      if (start != null) {
        unawaited(_openOriginal(start));
      } else if (_loading) {
        _fail('阅读版地址发生变化，请重试。');
      }
    }
    return NavigationDecision.prevent;
  }

  Future<void> _openOriginal([Duration? start]) async {
    if (!mounted || _openingOriginal) return;
    _openingOriginal = true;
    try {
      final opened = await widget.onOpenOriginal(context, start);
      if (!opened && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('没有可打开的原视频链接')));
      }
    } finally {
      _openingOriginal = false;
    }
  }

  void _fail(String message) {
    if (mounted) {
      setState(() {
        _error = message;
        _loading = false;
      });
    }
  }

  Future<void> _clearCookie() async {
    if (!_hasCookie) return;
    _hasCookie = false;
    try {
      await _channel.invokeMethod<void>('clearSession', {
        'url': _page.toString(),
      });
    } on PlatformException {
      // The scoped cookie still has a finite lifetime.
    }
  }

  @override
  void dispose() {
    unawaited(_clearCookie());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final error = _error;
    return Scaffold(
      appBar: AppBar(
        title: const Text('阅读版'),
        actions: [
          TextButton.icon(
            onPressed: _openOriginal,
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('原视频'),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(error, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      OutlinedButton(onPressed: _load, child: const Text('重试')),
                    ],
                  ),
                ),
              )
            : Stack(
                fit: StackFit.expand,
                children: [
                  if (controller != null) WebViewWidget(controller: controller),
                  if (_loading)
                    const Center(child: CircularProgressIndicator.adaptive()),
                ],
              ),
      ),
    );
  }
}

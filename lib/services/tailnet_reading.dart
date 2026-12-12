import 'dart:convert';
import 'dart:typed_data';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import '../api/client.dart';
import '../models/reading.dart';

final _assetSource = RegExp(r'^assets/([A-Za-z0-9_-]{1,128})$');
const _maxPageBytes = 2 * 1024 * 1024;
const _maxAssetBytes = 3 * 1024 * 1024;
const _maxImageBytes = 12 * 1024 * 1024;
const _maxAssets = 40;
const _csp =
    "default-src 'none'; img-src data:; style-src 'unsafe-inline'; "
    "base-uri 'none'; form-action 'none'";

/// Fetches one static reading and its screenshots over the app's tailnet.
Future<String> loadTailnetReading({
  required ApiClient client,
  required Reading reading,
  required Uri page,
  required bool Function(Uri) isTimestampLink,
}) async {
  if (!reading.canOpen) throw ArgumentError.value(reading, 'reading');
  final path = '/reading/${reading.artifactId}/page';
  final session = client.sessionToken;

  void checkConnection() {
    if (!client.usesTailscale ||
        page != client.apiUri(path) ||
        session.isEmpty ||
        session != client.sessionToken) {
      throw StateError('Reading connection changed');
    }
  }

  checkConnection();
  final response = await client.getBytes(
    page,
    followRedirects: false,
    maxBytes: _maxPageBytes,
  );
  checkConnection();
  final document = html.parse(utf8.decode(response));
  final head = document.head!;
  for (final element in document.querySelectorAll('*')) {
    final tag = element.localName;
    if (element.namespaceUri == 'http://www.w3.org/1998/Math/MathML' &&
        _mathElements.contains(tag)) {
      element.attributes.removeWhere(
        (name, _) => !_mathAttributes.contains(name),
      );
      continue;
    }
    if (element.namespaceUri != 'http://www.w3.org/1999/xhtml' ||
        !_htmlElements.contains(tag) ||
        (tag == 'style' && element.parent != head)) {
      element.remove();
      continue;
    }
    element.attributes.removeWhere(
      (name, _) =>
          !const {'class', 'id'}.contains(name) &&
          !(tag == 'img' && const {'alt', 'src'}.contains(name)) &&
          !(tag == 'a' && name == 'href'),
    );
    if (tag == 'a') {
      final link = Uri.tryParse(element.attributes['href'] ?? '');
      if (link == null || !isTimestampLink(link)) {
        element.attributes.remove('href');
      }
    }
  }
  head.nodes.insertAll(0, [
    Element.tag('meta')
      ..attributes['http-equiv'] = 'Content-Security-Policy'
      ..attributes['content'] = _csp,
    Element.tag('meta')..attributes['charset'] = 'utf-8',
    Element.tag('meta')
      ..attributes['name'] = 'viewport'
      ..attributes['content'] = 'width=device-width, initial-scale=1',
    Element.tag('link')
      ..attributes['rel'] = 'icon'
      ..attributes['href'] = 'data:,',
  ]);

  final images = <String, List<Element>>{};
  for (final element in document.querySelectorAll('img')) {
    final source = element.attributes.remove('src') ?? '';
    final id = _assetSource.firstMatch(source)?.group(1);
    if (id != null) images.putIfAbsent(id, () => []).add(element);
  }

  var remaining = _maxImageBytes;
  for (final entry in images.entries.take(_maxAssets)) {
    if (remaining == 0) break;
    checkConnection();
    final source = await _loadAsset(
      client,
      page.resolve('assets/${entry.key}'),
      remaining < _maxAssetBytes ? remaining : _maxAssetBytes,
    );
    checkConnection();
    if (source == null) continue;
    remaining -= source.size;
    for (final element in entry.value) {
      element.attributes['src'] = source.url;
    }
  }
  return '<!doctype html>${document.documentElement!.outerHtml}';
}

Future<({String url, int size})?> _loadAsset(
  ApiClient client,
  Uri uri,
  int maxBytes,
) async {
  try {
    final bytes = await client.getBytes(
      uri,
      followRedirects: false,
      maxBytes: maxBytes,
    );
    final mime = _imageMime(bytes);
    return mime == null
        ? null
        : (url: 'data:$mime;base64,${base64Encode(bytes)}', size: bytes.length);
  } on ApiException catch (error) {
    if (error.statusCode == 401) rethrow;
    return null;
  } on Exception {
    // An unavailable screenshot can be skipped without losing the article.
    return null;
  }
}

String? _imageMime(Uint8List bytes) {
  bool matches(int offset, List<int> signature) =>
      bytes.length >= offset + signature.length &&
      Iterable<int>.generate(
        signature.length,
      ).every((i) => bytes[offset + i] == signature[i]);
  if (matches(0, const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) {
    return 'image/png';
  }
  if (matches(0, const [0xff, 0xd8, 0xff])) return 'image/jpeg';
  if (matches(0, const [0x52, 0x49, 0x46, 0x46]) &&
      matches(8, const [0x57, 0x45, 0x42, 0x50])) {
    return 'image/webp';
  }
  return null;
}

const _htmlElements = {
  'html',
  'head',
  'body',
  'style',
  'title',
  'h1',
  'h2',
  'p',
  'span',
  'small',
  'strong',
  'pre',
  'code',
  'a',
  'img',
};
const _mathElements = {
  'math',
  'mrow',
  'mi',
  'mn',
  'mo',
  'mtext',
  'mspace',
  'mfrac',
  'msqrt',
  'mroot',
  'msub',
  'msup',
  'msubsup',
  'munder',
  'mover',
  'munderover',
  'mtable',
  'mtr',
  'mtd',
  'mlabeledtr',
  'menclose',
  'mstyle',
  'mpadded',
  'mphantom',
  'mmultiscripts',
  'mprescripts',
  'none',
  'merror',
  'mfenced',
};
const _mathAttributes = {
  'display',
  'accent',
  'accentunder',
  'align',
  'columnalign',
  'columnlines',
  'columnspacing',
  'columnspan',
  'depth',
  'displaystyle',
  'fence',
  'form',
  'frame',
  'height',
  'largeop',
  'linebreak',
  'linethickness',
  'lspace',
  'mathsize',
  'mathvariant',
  'maxsize',
  'minsize',
  'movablelimits',
  'notation',
  'open',
  'close',
  'rowalign',
  'rowlines',
  'rowspacing',
  'rowspan',
  'rspace',
  'scriptlevel',
  'separator',
  'separators',
  'stretchy',
  'symmetric',
  'voffset',
  'width',
};

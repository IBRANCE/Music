// Looks up real artist photos from Deezer's public API and stores the result
// in a small local JSON cache, so a missing photo is only searched for once.
// The images themselves go through ImageDiskCache (cached under cache/images).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import '../cache/image_cache.dart';
import '../net/proxy.dart';

class ArtistPhotos {
  ArtistPhotos._();

  static final Map<String, String?> _memory = {};
  static final Map<String, Future<String?>> _inflight = {};
  static Future<Map<String, dynamic>>? _disk;

  static HttpClient _createHttp() {
    final c = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..idleTimeout = const Duration(seconds: 8)
      ..userAgent =
          'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
    final proxy = systemProxy();
    if (proxy != null) c.findProxy = proxy.findProxy;
    return c;
  }

  static final HttpClient _http = _createHttp();

  static String _key(String name) => name.trim().toLowerCase();

  /// Photo URL already looked up for [name], or null when unknown. Used by the
  /// artist detail page for sources that don't provide a photo of their own.
  static String? cachedFor(String name) {
    final hit = _memory[_key(name)];
    return hit is String && hit.isNotEmpty ? hit : null;
  }

  static String _norm(String name) => name
      .toLowerCase()
      .replaceAll(RegExp(r'[\s_\-–—.,()\[\]{}!"]+'), ' ')
      .trim();

  static Future<Map<String, dynamic>> _load(String path) => _disk ??= () async {
    try {
      final raw = jsonDecode(await File(path).readAsString());
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } on Object {
      // Missing or corrupted cache: start fresh.
    }
    return <String, dynamic>{};
  }();

  static Future<void> _save(String path, Map<String, dynamic> data) async {
    try {
      await File(path).writeAsString(jsonEncode(data));
    } on Object {
      // Read-only data dir: the in-memory cache still works for this session.
    }
  }

  /// Returns name → photo URL for the names that have a photo. Names that
  /// failed to match are cached as null so they aren't looked up on every load.
  static Future<Map<String, String>> fetch(
    Iterable<String> names, {
    required String cachePath,
    void Function(String name, String? url)? onResult,
  }) async {
    final cache = await _load(cachePath);
    final todo = <String>[];
    for (final n in names) {
      if (n.trim().isEmpty) continue;
      final k = _key(n);
      if (!cache.containsKey(k)) todo.add(n);
      final hit = _memory[k];
      if (hit != null) cache[k] = hit;
    }
    final fired = <String>{};
    if (todo.isNotEmpty) {
      var done = 0;
      await _pool(todo, (name) async {
        final k = _key(name);
        final inflight = _inflight[k];
        late final String? url;
        if (inflight != null) {
          url = await inflight;
        } else {
          final f = _search(name);
          _inflight[k] = f;
          try {
            url = await f.timeout(const Duration(seconds: 40));
          } on Object {
            url = null;
          } finally {
            _inflight.remove(k);
          }
        }
        cache[k] = url;
        _memory[k] = url;
        onResult?.call(name, url);
        fired.add(k);
        // Don't lose a long batch if the app is closed before it finishes.
        if (++done % 10 == 0) unawaited(_save(cachePath, cache));
        return url;
      });
      unawaited(_save(cachePath, cache));
    }
    final out = <String, String>{};
    for (final n in names) {
      final k = _key(n);
      final hit = cache[k];
      if (hit is String && hit.isNotEmpty) {
        out[n] = hit;
        // Cached entries from a previous run still need to reach the caller.
        if (fired.add(k)) onResult?.call(n, hit);
        _memory[k] = hit;
      }
    }
    return out;
  }

  /// Warms ImageDiskCache so the photos are on disk before the shelf shows them.
  static Future<void> prefetch(Iterable<String> urls) async {
    final fs = [
      for (final url in urls.toSet())
        ImageDiskCache.instance
            .bytes(url)
            .then((_) {})
            .catchError((Object _) {}),
    ];
    await Future.wait(fs);
  }

  static Future<List<String?>> _pool(
    List<String> items,
    Future<String?> Function(String) work, {
    int max = 4,
  }) async {
    final out = List<String?>.filled(items.length, null);
    var next = 0;
    await Future.wait(
      List.generate(items.length < max ? items.length : max, (_) async {
        while (true) {
          final i = next++;
          if (i >= items.length) return;
          out[i] = await work(items[i]);
        }
      }),
    );
    return out;
  }

  /// Query variants: the full credit, the CJK part without a Latin alias
  /// prefix, and each collaborator on its own. A collaboration therefore gets
  /// the first real artist photo instead of staying blank.
  static List<String> _queries(String name) {
    final out = <String>[];
    final latin = RegExp(r'^[A-Za-z0-9.\s\-]+(?=[\u3400-\u9fff])');
    void add(String s) {
      s = s.trim();
      if (s.isNotEmpty && !out.contains(s)) out.add(s);
    }

    void addVariants(String s) {
      add(s);
      add(s.replaceFirst(latin, ''));
    }

    addVariants(name);
    for (final part in name.split(
      RegExp(r'\s*(?:、|,|&|/|feat\.|ft\.)\s*', caseSensitive: false),
    )) {
      addVariants(part);
    }
    return out;
  }

  static bool _hasCjk(String s) => RegExp(r'[\u3400-\u9fff]').hasMatch(s);

  static Future<String?> _search(String name) async {
    final providers = _hasCjk(name)
        ? <Future<String?> Function(String)>[_netease, _deezer]
        : <Future<String?> Function(String)>[_deezer, _netease];
    for (final q in _queries(name)) {
      for (final provider in providers) {
        final url = await provider(q);
        if (url != null && await _usable(url)) return url;
      }
    }
    return null;
  }

  /// Netease's public search returns a portrait for most CJK artists, where
  /// Deezer often has an English transliteration or a blank placeholder.
  static Future<String?> _netease(String name) async {
    final uri = Uri.https('music.163.com', '/api/search/get', {
      's': name,
      'type': '100',
      'limit': '10',
      'offset': '0',
    });
    final req = await _http.getUrl(uri).timeout(const Duration(seconds: 12));
    req.headers.set('Referer', 'https://music.163.com/');
    try {
      final res = await req.close().timeout(const Duration(seconds: 12));
      final body = await utf8
          .decodeStream(res)
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != HttpStatus.ok) return null;
      final json = jsonDecode(body);
      final result = json is Map ? json['result'] : null;
      final arts = result is Map ? result['artists'] : null;
      if (arts is! List) return null;
      final query = _norm(name);
      String? loose;
      for (final a in arts) {
        if (a is! Map) continue;
        final n = a['name'], pic = a['picUrl'];
        if (n is! String || pic is! String || pic.isEmpty) continue;
        final nn = _norm(n);
        if (nn == query) return _neteaseSize(pic);
        if (loose == null &&
            nn.length >= 3 &&
            (query.contains(nn) || nn.contains(query))) {
          loose = _neteaseSize(pic);
        }
      }
      return loose;
    } on Object {
      req.abort();
      return null;
    }
  }

  static String _neteaseSize(String url) {
    final sep = url.contains('?') ? '&' : '?';
    return '$url${sep}param=500y500';
  }

  static Future<String?> _deezer(String name) async {
    final uri = Uri.https('api.deezer.com', '/search/artist', {
      'q': name,
      'limit': '10',
    });
    final req = await _http.getUrl(uri).timeout(const Duration(seconds: 12));
    try {
      final res = await req.close().timeout(const Duration(seconds: 12));
      final body = await utf8
          .decodeStream(res)
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != HttpStatus.ok) return null;
      final json = jsonDecode(body);
      final data = json is Map ? json['data'] : null;
      if (data is! List) return null;
      final query = _norm(name);
      for (final a in data) {
        if (a is! Map) continue;
        final n = a['name'];
        if (n is! String || _norm(n) != query) continue;
        // Prefer 500px: the 1000px CDN sometimes returns 403, and 500 is
        // already enough for the 380px card.
        final url = a['picture_big'] ?? a['picture_xl'];
        return url is String && url.isNotEmpty ? url : null;
      }
      return null;
    } on Object {
      req.abort();
      return null;
    }
  }

  /// Reject Deezer's near-uniform placeholder images. Real portraits have a
  /// much higher luminance spread; a blank 1000×1000 placeholder is ~10.
  static Future<bool> _usable(String url) async {
    try {
      final bytes = await ImageDiskCache.instance.bytes(url);
      if (bytes.isEmpty) return false;
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      frame.image.dispose();
      codec.dispose();
      if (data == null) return true;
      final px = data.buffer.asUint8List();
      final n = px.length ~/ 4;
      if (n == 0) return false;
      final step = math.max(1, n ~/ 4096);
      var count = 0;
      var sum = 0.0, sum2 = 0.0;
      for (var i = 0; i < n; i += step) {
        final o = i * 4;
        final lum = 0.2126 * px[o] + 0.7152 * px[o + 1] + 0.0722 * px[o + 2];
        sum += lum;
        sum2 += lum * lum;
        count++;
      }
      final mean = sum / count;
      final variance = sum2 / count - mean * mean;
      return math.sqrt(math.max(0, variance)) >= 12;
    } on Object {
      return false;
    }
  }
}

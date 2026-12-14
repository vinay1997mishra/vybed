// Disk cache for gift / lamp / game media (2026-12-07, Mr. Wrong):
// "Jo ek baar download ho jaye, wo SAVE ho jayega aur DUBARA download
// NAHI hoga." One file per URL, saved forever under the app documents
// dir — never in the temp dir (the OS may wipe that), never re-downloaded
// while the file exists. Only a catalog change (gift removed) deletes a
// file, and only new media is downloaded on the next open.
//
// Areas are separate dirs so one area's cleanup can never touch another:
// gift tiles (gift_media), lamp / Wishing Well page media (lamp_media),
// game art (game_media). Video gifts ARE cached here too (2026-12-13
// perf): downloaded once, then played from disk.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'display_cache.dart';

/// One disk-cache area = one dir under the app documents dir.
enum MediaCacheArea {
  gift('gift_media'),
  lamp('lamp_media'),
  game('game_media');

  const MediaCacheArea(this.dirName);
  final String dirName;
}

class MediaDiskCache {
  const MediaDiskCache._();

  static HttpClient? _sharedClient;
  static HttpClient get _client => _sharedClient ??= HttpClient();

  // In-flight dedupe + in-memory path cache (2026-12-13 perf): many
  // widgets asking for one URL share ONE download, and a file already
  // known on disk shows on the first frame (no async empty flash).
  static final Map<String, Future<File?>> _inFlight =
      <String, Future<File?>>{};
  static final Map<String, File> _knownFiles = <String, File>{};

  static String _key(MediaCacheArea area, String url) =>
      '${area.dirName}|$url';

  /// Synchronous peek: the cached file when already known this run.
  static File? peekCached({
    required MediaCacheArea area,
    required String fileUrl,
  }) =>
      _knownFiles[_key(area, fileUrl)];

  /// File name for a URL: FNV-1a (32-bit) hex of the full URL + the
  /// URL's extension. No new dependency (MD5 would need package:crypto);
  /// the hash only has to be stable per URL, and ~200 media files will
  /// not collide in 32 bits.
  static String fileNameFor(String fileUrl) {
    var hash = 0x811c9dc5;
    for (final byte in utf8.encode(fileUrl)) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    final path = Uri.tryParse(fileUrl)?.path ?? '';
    final dot = path.lastIndexOf('.');
    var ext = '';
    if (dot >= 0 && dot < path.length - 1) {
      final candidate = path.substring(dot).toLowerCase();
      if (RegExp(r'^\.[a-z0-9]{2,5}$').hasMatch(candidate)) ext = candidate;
    }
    return '${hash.toRadixString(16).padLeft(8, '0')}$ext';
  }

  static Future<Directory> _dirFor(MediaCacheArea area) async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/${area.dirName}');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// The cached file for [fileUrl], or null when it was never downloaded.
  static Future<File?> cachedFile({
    required MediaCacheArea area,
    required String fileUrl,
  }) async {
    try {
      final file = File('${(await _dirFor(area)).path}/${fileNameFor(fileUrl)}');
      if (await file.exists() && await file.length() > 0) {
        _knownFiles[_key(area, fileUrl)] = file;
        return file;
      }
      // A zero-byte leftover (killed mid-write) must never pass as
      // cached: it showed a blank tile forever (2026-12-14).
      if (await file.exists()) await file.delete();
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Returns the cached file, downloading it first when missing. A file
  /// that exists is NEVER re-downloaded — the download runs once, then
  /// the same file serves every later open. Null on any failure (the
  /// caller shows its emoji / placeholder fallback instead).
  static Future<File?> download({
    required MediaCacheArea area,
    required String fileUrl,
    Map<String, String> headers = const {},
  }) {
    final key = _key(area, fileUrl);
    final known = _knownFiles[key];
    if (known != null) return Future<File?>.value(known);
    final running = _inFlight[key];
    if (running != null) return running;
    // One retry on a transient failure (2026-12-14): a single dropped
    // thumb download used to leave the tile blank until the box was
    // reopened, even though the file itself was fast on the bucket.
    final future = () async {
      var file =
          await _downloadOnce(area: area, fileUrl: fileUrl, headers: headers);
      if (file == null) {
        await Future<void>.delayed(const Duration(milliseconds: 600));
        file = await _downloadOnce(
            area: area, fileUrl: fileUrl, headers: headers);
      }
      return file;
    }()
        .whenComplete(() => _inFlight.remove(key));
    _inFlight[key] = future;
    return future;
  }

  static Future<File?> _downloadOnce({
    required MediaCacheArea area,
    required String fileUrl,
    Map<String, String> headers = const {},
  }) async {
    final existing = await cachedFile(area: area, fileUrl: fileUrl);
    if (existing != null) return existing;
    try {
      final dir = await _dirFor(area);
      final uri = Uri.parse(fileUrl);
      final request =
          await _client.getUrl(uri).timeout(const Duration(seconds: 20));
      // The public asset bucket rejects any Authorization header
      // (401, verified 2026-12-14): session headers go only to our
      // own backend, never to the bucket host.
      final isPublicBucket = uri.host == 'storage.googleapis.com';
      headers.forEach((name, value) {
        if (isPublicBucket &&
            name.toLowerCase() == HttpHeaders.authorizationHeader) {
          return;
        }
        request.headers.set(name, value);
      });
      request.headers.set('x-app-id', DisplayCache.appId);
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      // Body wait is bounded too: a stalled stream used to hang the
      // tile download forever with no error and no retry.
      final bytes = await response
          .fold<List<int>>(
            <int>[],
            (buffer, chunk) => buffer..addAll(chunk),
          )
          .timeout(const Duration(seconds: 20));
      if (bytes.isEmpty) return null;
      final file = File('${dir.path}/${fileNameFor(fileUrl)}');
      // Write via a temp file + rename so a killed download never
      // leaves a half file that later reads as cached.
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(file.path);
      _knownFiles[_key(area, fileUrl)] = file;
      return file;
    } catch (_) {
      // A half-written file must never pass as cached: drop it so the
      // next open retries the download once.
      try {
        final file = File('${(await _dirFor(area)).path}/${fileNameFor(fileUrl)}');
        if (await file.exists()) await file.delete();
      } catch (_) {}
      return null;
    }
  }

  /// Downloads every missing URL in the background. Already-cached URLs
  /// are skipped without any network call.
  static Future<void> prefetch({
    required MediaCacheArea area,
    required Iterable<String> fileUrls,
    Map<String, String> headers = const {},
    int concurrency = 6,
  }) async {
    // Parallel prefetch (2026-12-13 perf): up to 6 downloads at once
    // instead of one-by-one; already-cached URLs skip the network.
    final urls = fileUrls
        .map((u) => u.trim())
        .where((u) => u.isNotEmpty)
        .toSet()
        .toList(growable: false);
    var next = 0;
    Future<void> worker() async {
      while (next < urls.length) {
        final url = urls[next++];
        await download(area: area, fileUrl: url, headers: headers);
      }
    }

    await Future.wait<void>([
      for (var i = 0; i < concurrency && i < urls.length; i++) worker(),
    ]);
  }

  /// Deletes cached files whose URL is no longer in [keepUrls] (a gift
  /// removed from the catalog, lamp / game media retired). Only files in
  /// this area's own dir are touched.
  static Future<void> pruneRemoved({
    required MediaCacheArea area,
    required Set<String> keepUrls,
  }) async {
    try {
      final dir = await _dirFor(area);
      final keepNames = keepUrls.map(fileNameFor).toSet();
      await for (final entity in dir.list()) {
        if (entity is File) {
          final name = entity.path.split(Platform.pathSeparator).last;
          if (!keepNames.contains(name)) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
  }

  /// Gift-box open: downloads the missing tile PNGs for [gifts] in the
  /// background, plus the effect media (video) of the first/popular
  /// gifts so the first send plays from disk (2026-12-13 perf), then
  /// deletes media of gifts that left the catalog. [tileUrlFor] maps a
  /// gift row to its tile URL (empty = no tile art); [effectUrlFor]
  /// maps to its video URL (empty = none).
  static Future<void> syncGiftTiles({
    required List<Map<String, dynamic>> gifts,
    required String Function(Map<String, dynamic> gift) tileUrlFor,
    String Function(Map<String, dynamic> gift)? effectUrlFor,
    Map<String, String> headers = const {},
  }) async {
    final urls = <String>{};
    for (final gift in gifts) {
      final url = tileUrlFor(gift).trim();
      if (url.isNotEmpty) urls.add(url);
    }
    final effectUrls = <String>{};
    if (effectUrlFor != null) {
      for (final gift in gifts.take(24)) {
        final url = effectUrlFor(gift).trim();
        if (url.isNotEmpty) effectUrls.add(url);
      }
    }
    // Thumbs FIRST, effect videos after (2026-12-14): running both
    // together let 24 big effect videos saturate the connection, so a
    // fresh gift box sat blank for 30-70s even though each 19KB thumb
    // alone loads in about 0.1s. Visible tile photos win the network;
    // effect media trickles in behind them at low concurrency.
    await prefetch(area: MediaCacheArea.gift, fileUrls: urls, headers: headers);
    await prefetch(
        area: MediaCacheArea.gift,
        fileUrls: effectUrls,
        headers: headers,
        concurrency: 2);
    await pruneRemoved(
        area: MediaCacheArea.gift, keepUrls: {...urls, ...effectUrls});
  }

  static const _lampMediaExtensions = <String>{
    '.png', '.jpg', '.jpeg', '.webp', '.gif', '.mp4', '.webm', '.mov', '.svga', '.mp3', '.wav', '.ogg',
  };

  /// Lamp (Coin Wishing Well, H5 page): the page itself is a WebView
  /// document, so its media cannot be served from app files — but the
  /// media files the page references are downloaded once into
  /// lamp_media/ and never again. The page HTML is fetched fresh on
  /// every open (so new media is discovered), while the task data stays
  /// live: the page's JS fetches tasks from the server on every open,
  /// and nothing here touches that.
  static Future<void> precacheLampPageMedia({
    required String pageUrl,
    Map<String, String> headers = const {},
  }) async {
    try {
      final request = await _client.getUrl(Uri.parse(pageUrl));
      headers.forEach(request.headers.set);
      request.headers.set('x-app-id', DisplayCache.appId);
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) return;
      final html = await response.transform(utf8.decoder).join();
      if (html.isEmpty) return;
      final pageUri = Uri.parse(pageUrl);
      final urls = <String>{};
      final srcPattern = RegExp("(?:src|href)\\s*=\\s*[\"']([^\"']+)[\"']", caseSensitive: false);
      final cssUrlPattern = RegExp("url\\(([^)]+)\\)", caseSensitive: false);
      for (final match in srcPattern.allMatches(html)) {
        _addLampMediaUrl(urls, pageUri, match.group(1));
      }
      for (final match in cssUrlPattern.allMatches(html)) {
        _addLampMediaUrl(urls, pageUri, match.group(1)?.trim().replaceAll(RegExp("[\"']"), ''));
      }
      await prefetch(area: MediaCacheArea.lamp, fileUrls: urls, headers: headers);
      await pruneRemoved(area: MediaCacheArea.lamp, keepUrls: urls);
    } catch (_) {
      // Lamp media caching must never break opening the lamp.
    }
  }

  static void _addLampMediaUrl(Set<String> urls, Uri pageUri, String? raw) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) return;
    if (value.startsWith('data:') ||
        value.startsWith('javascript:') ||
        value.startsWith('#')) {
      return;
    }
    Uri resolved;
    try {
      resolved = pageUri.resolve(value);
    } catch (_) {
      return;
    }
    if (resolved.scheme != 'http' && resolved.scheme != 'https') return;
    final ext = resolved.path.toLowerCase();
    final dot = ext.lastIndexOf('.');
    if (dot < 0 || !_lampMediaExtensions.contains(ext.substring(dot))) return;
    urls.add(resolved.toString());
  }
}

/// An image served from the disk cache when present, downloading once
/// when missing. While downloading (and only then) [fallback] shows —
/// never a spinner. A failed download keeps the fallback.
class DiskCachedImage extends StatefulWidget {
  const DiskCachedImage({
    super.key,
    required this.fileUrl,
    required this.area,
    this.headers = const {},
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.fallback = const SizedBox.shrink(),
  });

  final String fileUrl;
  final MediaCacheArea area;
  final Map<String, String> headers;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Widget fallback;

  @override
  State<DiskCachedImage> createState() => _DiskCachedImageState();
}

class _DiskCachedImageState extends State<DiskCachedImage> {
  File? _file;

  @override
  void initState() {
    super.initState();
    _file = MediaDiskCache.peekCached(area: widget.area, fileUrl: widget.fileUrl);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant DiskCachedImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fileUrl != widget.fileUrl || oldWidget.area != widget.area) {
      _file =
          MediaDiskCache.peekCached(area: widget.area, fileUrl: widget.fileUrl);
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final file = await MediaDiskCache.download(
      area: widget.area,
      fileUrl: widget.fileUrl,
      headers: widget.headers,
    );
    if (!mounted) return;
    if (file != null) setState(() => _file = file);
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    if (file != null) {
      return Image.file(
        file,
        fit: widget.fit,
        width: widget.width,
        height: widget.height,
        // Decode at display size, not full size (2026-12-13 perf).
        cacheWidth: widget.width != null && widget.width! > 0
            ? (widget.width! * 2).round()
            : 512,
        errorBuilder: (_, _, _) => widget.fallback,
      );
    }
    return widget.fallback;
  }
}

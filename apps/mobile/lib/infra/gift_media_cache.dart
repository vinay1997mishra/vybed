// Disk cache for gift / lamp / game media (2026-12-07, Mr. Wrong):
// "Jo ek baar download ho jaye, wo SAVE ho jayega aur DUBARA download
// NAHI hoga." One file per URL, saved forever under the app documents
// dir — never in the temp dir (the OS may wipe that), never re-downloaded
// while the file exists. Only a catalog change (gift removed) deletes a
// file, and only new media is downloaded on the next open.
//
// Areas are separate dirs so one area's cleanup can never touch another:
// gift tiles (gift_media), lamp / Wishing Well page media (lamp_media),
// game art (game_media). Video / GLB gifts are NOT cached here — they
// stay network-based, exactly as before.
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
      return await file.exists() ? file : null;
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
  }) async {
    final existing = await cachedFile(area: area, fileUrl: fileUrl);
    if (existing != null) return existing;
    try {
      final dir = await _dirFor(area);
      final request = await _client.getUrl(Uri.parse(fileUrl));
      headers.forEach(request.headers.set);
      request.headers.set('x-app-id', DisplayCache.appId);
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      final bytes = await response.fold<List<int>>(
        <int>[],
        (buffer, chunk) => buffer..addAll(chunk),
      );
      if (bytes.isEmpty) return null;
      final file = File('${dir.path}/${fileNameFor(fileUrl)}');
      await file.writeAsBytes(bytes, flush: true);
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
  }) async {
    for (final url in fileUrls) {
      final trimmed = url.trim();
      if (trimmed.isEmpty) continue;
      await download(area: area, fileUrl: trimmed, headers: headers);
    }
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
  /// background (SVGA is never prefetched — it plays on demand), then
  /// deletes tiles of gifts that left the catalog. [tileUrlFor] maps a
  /// gift row to its tile URL (empty = no tile art).
  static Future<void> syncGiftTiles({
    required List<Map<String, dynamic>> gifts,
    required String Function(Map<String, dynamic> gift) tileUrlFor,
    Map<String, String> headers = const {},
  }) async {
    final urls = <String>{};
    for (final gift in gifts) {
      final url = tileUrlFor(gift).trim();
      if (url.isNotEmpty) urls.add(url);
    }
    await prefetch(area: MediaCacheArea.gift, fileUrls: urls, headers: headers);
    await pruneRemoved(area: MediaCacheArea.gift, keepUrls: urls);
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
      final response = await request.close();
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
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant DiskCachedImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fileUrl != widget.fileUrl || oldWidget.area != widget.area) {
      _file = null;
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
        errorBuilder: (_, _, _) => widget.fallback,
      );
    }
    return widget.fallback;
  }
}

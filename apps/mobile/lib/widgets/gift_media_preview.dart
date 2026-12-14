import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:model_viewer_plus/model_viewer_plus.dart';
import 'package:video_player/video_player.dart';

import '../infra/backend_api.dart';
import '../infra/gift_media_cache.dart';

class GiftMediaPreview extends StatefulWidget {
  const GiftMediaPreview({
    super.key,
    required this.backend,
    required this.videoKey,
    required this.assetKey,
    required this.emoji,
    this.glbKey = '',
    this.localAsset = '',
    this.fit = BoxFit.cover,
    this.fullSize = false,
  });

  final BackendApi backend;
  final String videoKey;
  final String assetKey;
  final String glbKey;
  final String emoji;
  // Bundled image (e.g. the gold lamp): renders even with no network, so
  // a gift never falls back to a flat emoji when its catalog call fails.
  final String localAsset;
  final BoxFit fit;
  // Big seat effect keeps the full-size art; small tiles use the
  // 256px thumb so the gift box never sits blank (2026-12-14).
  final bool fullSize;

  @override
  State<GiftMediaPreview> createState() => _GiftMediaPreviewState();
}

class _GiftMediaPreviewState extends State<GiftMediaPreview> {
  VideoPlayerController? _controller;
  bool _videoReady = false;

  /// Disk-cached tile file (2026-12-07): a gift touched once is saved
  /// permanently and shown from disk afterwards — never re-downloaded.
  /// Null while the first download is still running (empty shows then —
  /// no emoji fallback, Vinay 2026-12-07: "Emoji mat laga").
  File? _cachedTile;

  @override
  void initState() {
    super.initState();
    unawaited(_configureVideo());
    unawaited(_loadCachedTile());
  }

  @override
  void didUpdateWidget(covariant GiftMediaPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoKey != widget.videoKey ||
        oldWidget.assetKey != widget.assetKey) {
      unawaited(_configureVideo());
    }
    if (oldWidget.assetKey != widget.assetKey) {
      _cachedTile = null;
      unawaited(_loadCachedTile());
    }
  }

  Future<void> _loadCachedTile() async {
    final assetKey = widget.assetKey.trim();
    if (assetKey.isEmpty) return;
    final fullUrl = widget.backend.fileUrl(assetKey);
    final thumbUrl = widget.backend.giftThumbUrl(assetKey);
    // Thumb first, always (2026-12-14): the seat effect plays for
    // about 1.4s, so a fresh full-size PNG never arrived in time and
    // the sent gift showed no photo in the room. The 256px thumb is
    // on screen first; the full-size art swaps in when it lands.
    var file = await MediaDiskCache.download(
      area: MediaCacheArea.gift,
      fileUrl: thumbUrl,
      headers: widget.backend.fileHeaders,
    );
    if (!mounted || widget.assetKey.trim() != assetKey) return;
    if (file != null) setState(() => _cachedTile = file);
    if (widget.fullSize || file == null) {
      // Full-size art for the big effect, or the fallback when no
      // thumb exists yet (new upload).
      if (fullUrl == thumbUrl && file != null) return;
      final fullFile = await MediaDiskCache.download(
        area: MediaCacheArea.gift,
        fileUrl: fullUrl,
        headers: widget.backend.fileHeaders,
      );
      if (!mounted || fullFile == null) return;
      if (widget.assetKey.trim() != assetKey) return;
      setState(() => _cachedTile = fullFile);
    }
  }

  Future<void> _configureVideo() async {
    final old = _controller;
    _controller = null;
    _videoReady = false;
    if (mounted) setState(() {});
    if (old != null) {
      await old.dispose();
    }

    // A dedicated gift DP is the static tile art in the gift picker. Do not
    // download or play the animation clip behind that image.
    final key = widget.assetKey.trim().isNotEmpty ? '' : widget.videoKey.trim();
    if (key.isEmpty) return;

    // Video from disk cache (2026-12-13 perf): downloaded once, then
    // played from the phone. Network only as the fallback.
    final cachedVideo = await MediaDiskCache.download(
      area: MediaCacheArea.gift,
      fileUrl: widget.backend.fileUrl(key),
      headers: widget.backend.fileHeaders,
    );
    if (!mounted) return;
    final controller = cachedVideo != null
        ? VideoPlayerController.file(cachedVideo)
        : VideoPlayerController.networkUrl(
            Uri.parse(widget.backend.fileUrl(key)),
            httpHeaders: widget.backend.fileHeaders,
          );
    _controller = controller;
    try {
      await controller.initialize();
      await controller.setLooping(false);
      await controller.setVolume(0);
      await controller.play();
      if (!mounted || _controller != controller) return;
      setState(() => _videoReady = true);
    } catch (_) {
      if (_controller == controller) {
        await controller.dispose();
        _controller = null;
        if (mounted) setState(() => _videoReady = false);
      }
    }
  }

  @override
  void dispose() {
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      unawaited(controller.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Bundled image wins: it renders with no network at all, so the gift
    // never shows a flat emoji when the catalog call fails (Vinay,
    // 2026-11-23: paint ek dum hata de — the Magic Lamp is always gold).
    final localAsset = widget.localAsset.trim();
    if (localAsset.isNotEmpty) {
      return Image.asset(localAsset, fit: widget.fit);
    }

    final assetKey = widget.assetKey.trim();
    if (assetKey.isNotEmpty) {
      // Disk cache first: a tile downloaded once shows from the phone's
      // storage forever. While the first download runs, empty shows
      // (never a spinner, never an emoji); video / GLB gifts keep
      // loading over the network as before.
      final cachedTile = _cachedTile;
      if (cachedTile != null) {
        return Image.file(
          cachedTile,
          fit: widget.fit,
          cacheWidth: 256,
          errorBuilder: (_, __, ___) => _emojiFallback(),
        );
      }
      // Instant thumb (2026-12-14): while the permanent disk copy
      // downloads, the small thumb streams straight from the public
      // bucket so the gift box shows photos at once instead of
      // sitting blank. The disk file replaces it when it lands and
      // serves every later open. No auth header to the bucket host
      // (it answers 401); backend URLs keep their session headers.
      final thumbUrl = widget.backend.giftThumbUrl(assetKey);
      final isPublicBucket =
          Uri.tryParse(thumbUrl)?.host == 'storage.googleapis.com';
      return Image.network(
        thumbUrl,
        fit: widget.fit,
        cacheWidth: 256,
        headers: isPublicBucket ? null : widget.backend.fileHeaders,
        errorBuilder: (_, __, ___) => _emojiFallback(),
      );
    }

    final controller = _controller;
    if (_videoReady && controller != null && controller.value.isInitialized) {
      final size = controller.value.size;
      return ClipRect(
        child: SizedBox.expand(
          child: FittedBox(
            fit: widget.fit,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: size.width <= 0 ? 1 : size.width,
              height: size.height <= 0 ? 1 : size.height,
              child: VideoPlayer(controller),
            ),
          ),
        ),
      );
    }

    final glbKey = widget.glbKey.trim();
    if (glbKey.isNotEmpty) {
      return ModelViewer(
        src: widget.backend.fileUrl(glbKey),
        alt: 'VybeD 3D gift',
        backgroundColor: const Color(0xFF21183F),
        autoRotate: true,
        autoPlay: true,
        ar: false,
        cameraControls: false,
        disableZoom: true,
        shadowIntensity: 0.8,
      );
    }

    return _emojiFallback();
  }

  // No emoji fallback (Vinay, 2026-12-07: "Emoji mat laga" — fallback
  // me bhi nhi dikhna chahiye emoji): a gift with no image shows empty.
  Widget _emojiFallback() => const SizedBox.shrink();
}

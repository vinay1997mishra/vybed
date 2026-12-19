import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:model_viewer_plus/model_viewer_plus.dart';
import 'package:video_player/video_player.dart';

import '../infra/backend_api.dart';
import '../infra/gift_media_cache.dart';

/// Bundled Lucky gifts (Mr. Wrong, 2026-12-18): aam Lucky gift app
/// ke andar hi rakhe hain taaki gift turant dikhe, server se aane ka
/// wait na ho. Bade Normal gift server se hi aate hain, aur server
/// par naya Lucky gift aaye to wo bhi network se dikhega — bundled
/// sirf pehchane hue purane Lucky gift hain, design wahi hai.
const Set<String> bundledLuckyGiftIds = <String>{
    'glass-autumn-leaf',
    'glass-balloon',
    'glass-bee',
    'glass-butterfly',
    'glass-car',
    'glass-castle',
    'glass-cat',
    'glass-cherry',
    'glass-cloud',
    'glass-coral',
    'glass-crab',
    'glass-crown',
    'glass-crystal-ball',
    'glass-cupcake',
    'glass-deer',
    'glass-diamond',
    'glass-dog',
    'glass-dolphin',
    'glass-dragon',
    'glass-elephant',
    'glass-fireworks',
    'glass-fox',
    'glass-frog',
    'glass-golden-key',
    'glass-guitar',
    'glass-heart',
    'glass-horse',
    'glass-hot-air-balloon',
    'glass-ice-cream',
    'glass-jellyfish',
    'glass-koala',
    'glass-lightning',
    'glass-lion',
    'glass-lotus',
    'glass-magic-wand',
    'glass-mango',
    'glass-moon',
    'glass-mushroom',
    'glass-music-note',
    'glass-octopus',
    'glass-owl',
    'glass-panda',
    'glass-peacock',
    'glass-penguin',
    'glass-phoenix',
    'glass-pot',
    'glass-rabbit',
    'glass-rainbow',
    'glass-rocket',
    'glass-rose',
    'glass-seahorse',
    'glass-snowflake',
    'glass-snowman',
    'glass-star',
    'glass-starfish',
    'glass-strawberry',
    'glass-sun',
    'glass-sunflower',
    'glass-swan',
    'glass-tiger',
    'glass-treasure-chest',
    'glass-tulip',
    'glass-turtle',
    'glass-unicorn',
    'glass-whale',
};

/// Bundled asset path for a Lucky gift image key, or '' when this
/// gift is not bundled (server se aayega).
String bundledLuckyAssetForKey(String assetKey) {
  final key = assetKey.trim();
  if (!key.startsWith('gifts/glass/')) return '';
  final file = key.substring('gifts/glass/'.length);
  final dot = file.lastIndexOf('.');
  if (dot <= 0) return '';
  final id = 'glass-${file.substring(0, dot)}';
  if (!bundledLuckyGiftIds.contains(id)) return '';
  return 'assets/gifts/lucky/$id.webp';
}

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
  // Big seat effect (2026-12-14 raat, Mr. Wrong: "Gift send hote
  // huye kyu nhi dikh rahe, pure transparent kyu kar diya"): the
  // sent gift must show saaf-saaf from the first frame. The 256px
  // thumb is plenty for the seat effect, so it stays on screen —
  // swapping thumb -> full-size PNG mid-effect blanked the gift
  // while the big file decoded. Full-size art is only the fallback
  // when no thumb exists yet.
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
    // First frame hi photo (2026-12-14 raat): a gift already on disk
    // shows synchronously — no async empty/transparent flash while
    // the seat effect is playing.
    _cachedTile = _peekTile();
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
      _cachedTile = _peekTile();
      unawaited(_loadCachedTile());
    }
  }

  /// Synchronous disk peek: thumb first, full-size only when the
  /// thumb was never downloaded. Null when nothing is cached yet.
  File? _peekTile() {
    final assetKey = widget.assetKey.trim();
    if (assetKey.isEmpty) return null;
    return MediaDiskCache.peekCached(
          area: MediaCacheArea.gift,
          fileUrl: widget.backend.giftThumbUrl(assetKey),
        ) ??
        MediaDiskCache.peekCached(
          area: MediaCacheArea.gift,
          fileUrl: widget.backend.fileUrl(assetKey),
        );
  }

  Future<void> _loadCachedTile() async {
    final assetKey = widget.assetKey.trim();
    if (assetKey.isEmpty) return;
    // Already showing the disk photo from the first frame: keep it.
    // Never swap thumb -> full-size mid-effect (2026-12-14 raat) —
    // that swap blanked the sent gift (pure transparent) while the
    // big PNG decoded, and the effect was over before it landed.
    if (_cachedTile != null) return;
    final fullUrl = widget.backend.fileUrl(assetKey);
    final thumbUrl = widget.backend.giftThumbUrl(assetKey);
    final file = await MediaDiskCache.download(
      area: MediaCacheArea.gift,
      fileUrl: thumbUrl,
      headers: widget.backend.fileHeaders,
    );
    if (!mounted || widget.assetKey.trim() != assetKey) return;
    if (file != null) {
      setState(() => _cachedTile = file);
      return;
    }
    // No thumb yet (new upload): the full-size art is the fallback.
    if (fullUrl == thumbUrl) return;
    final fullFile = await MediaDiskCache.download(
      area: MediaCacheArea.gift,
      fileUrl: fullUrl,
      headers: widget.backend.fileHeaders,
    );
    if (!mounted || fullFile == null) return;
    if (widget.assetKey.trim() != assetKey) return;
    setState(() => _cachedTile = fullFile);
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
    final localAsset = widget.localAsset.trim().isNotEmpty
        ? widget.localAsset.trim()
        : bundledLuckyAssetForKey(widget.assetKey);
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
          // Gapless (2026-12-14 raat): the old photo stays on screen
          // until the new one is decoded — never a transparent gap.
          gaplessPlayback: true,
          // A broken disk file falls back to the streamed thumb,
          // never to empty/transparent.
          errorBuilder: (_, __, ___) => _networkThumb(assetKey),
        );
      }
      return _networkThumb(assetKey);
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

  // Instant thumb (2026-12-14): while the permanent disk copy
  // downloads, the small thumb streams straight from the public
  // bucket so the gift shows at once instead of sitting blank/
  // transparent. The disk file replaces it gaplessly when it lands.
  // No auth header to the bucket host (it answers 401); backend
  // URLs keep their session headers.
  Widget _networkThumb(String assetKey) {
    final thumbUrl = widget.backend.giftThumbUrl(assetKey);
    final isPublicBucket =
        Uri.tryParse(thumbUrl)?.host == 'storage.googleapis.com';
    return Image.network(
      thumbUrl,
      fit: widget.fit,
      cacheWidth: 256,
      gaplessPlayback: true,
      headers: isPublicBucket ? null : widget.backend.fileHeaders,
      errorBuilder: (_, __, ___) => _emojiFallback(),
    );
  }

  // No emoji fallback (Vinay, 2026-12-07: "Emoji mat laga" — fallback
  // me bhi nhi dikhna chahiye emoji): a gift with no image shows empty.
  Widget _emojiFallback() => const SizedBox.shrink();
}

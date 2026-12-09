import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Returns a chat-density scale for uploaded bubble artwork.
///
/// Owner Panel images are commonly exported at 740-1500+ pixels wide. Without
/// a density scale, their fixed decorative side caps are interpreted as
/// hundreds of logical pixels and Flutter crushes the centre/text area.
/// This keeps each outside cap close to 46 logical pixels at any export size.
double adaptiveArtworkNineSliceScale(int width) {
  if (width < 12) return 1.0;
  return (width / 748 * 5.5).clamp(1.0, 12.0).toDouble();
}

/// Returns the stretchable centre region in source-image pixel coordinates.
/// Flutter's centerSlice uses source pixels; image scale affects only layout size.
Rect? adaptiveArtworkCenterSlice(
  int width,
  int height, {
  double imageScale = 1.0,
}) {
  if (width < 12 || height < 12) return null;
  // Do not divide by ImageInfo.scale/RawImage.scale here. centerSlice is
  // expressed in decoded source pixels, not logical layout coordinates.
  return Rect.fromLTRB(
    width * .34,
    height * .28,
    width * .66,
    height * .72,
  );
}

/// Displays uploaded frame/bubble artwork only when its alpha channel is useful.
/// Broken legacy uploads fall back to vector art instead of painting a square
/// bitmap over the room background or the user's profile photo.
class TransparentArtworkImage extends StatefulWidget {
  const TransparentArtworkImage({
    super.key,
    this.url,
    this.imageProvider,
    required this.fallback,
    this.headers,
    this.fit = BoxFit.contain,
    this.centerSlice,
    this.autoCenterSlice = false,
    this.autoScaleNineSlice = false,
    this.requireTransparentCenter = false,
    this.filterQuality = FilterQuality.high,
  }) : assert(url != null || imageProvider != null);

  final String? url;
  final ImageProvider<Object>? imageProvider;
  final Map<String, String>? headers;
  final BoxFit fit;
  final Rect? centerSlice;
  /// Derive a generic nine-slice from the image's central safe area.
  /// Used by Owner Panel bubble uploads whose exact pixel size is unknown.
  final bool autoCenterSlice;
  /// Decode and paint uploaded chat art at a density-aware scale. This keeps
  /// decorative side caps stable while the transparent centre expands.
  final bool autoScaleNineSlice;
  final bool requireTransparentCenter;
  final FilterQuality filterQuality;
  final Widget fallback;

  @override
  State<TransparentArtworkImage> createState() => _TransparentArtworkImageState();
}

class _TransparentArtworkImageState extends State<TransparentArtworkImage> {
  ImageStream? _stream;
  ImageStreamListener? _listener;
  ImageProvider<Object>? _provider;
  ImageProvider<Object>? _resolvedSourceProvider;
  String _resolvedUrl = '';
  Map<String, String>? _resolvedHeaders;
  bool? _resolvedRequireTransparentCenter;
  bool? _resolvedAutoCenterSlice;
  bool? _resolvedAutoScaleNineSlice;
  bool? _alphaValid;
  Rect? _autoCenterSlice;
  ui.Image? _decodedImage;
  double _renderScale = 1.0;
  bool _checking = false;
  int _generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveArtwork();
  }

  @override
  void didUpdateWidget(covariant TransparentArtworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        !identical(oldWidget.imageProvider, widget.imageProvider) ||
        !mapEquals(oldWidget.headers, widget.headers) ||
        oldWidget.requireTransparentCenter != widget.requireTransparentCenter ||
        oldWidget.autoCenterSlice != widget.autoCenterSlice ||
        oldWidget.autoScaleNineSlice != widget.autoScaleNineSlice) {
      _resolveArtwork();
    }
  }

  void _resolveArtwork() {
    final url = widget.url?.trim() ?? '';
    if (url == _resolvedUrl &&
        identical(widget.imageProvider, _resolvedSourceProvider) &&
        mapEquals(_resolvedHeaders, widget.headers) &&
        _resolvedRequireTransparentCenter == widget.requireTransparentCenter &&
        _resolvedAutoCenterSlice == widget.autoCenterSlice &&
        _resolvedAutoScaleNineSlice == widget.autoScaleNineSlice) {
      return;
    }
    if (_stream != null && _listener != null) {
      _stream!.removeListener(_listener!);
    }
    _generation++;
    final generation = _generation;
    _decodedImage?.dispose();
    _decodedImage = null;
    _renderScale = 1.0;
    _resolvedUrl = url;
    _resolvedSourceProvider = widget.imageProvider;
    _resolvedRequireTransparentCenter = widget.requireTransparentCenter;
    _resolvedAutoCenterSlice = widget.autoCenterSlice;
    _resolvedAutoScaleNineSlice = widget.autoScaleNineSlice;
    _resolvedHeaders = widget.headers == null
        ? null
        : Map<String, String>.from(widget.headers!);
    _alphaValid = null;
    _autoCenterSlice = null;
    _checking = false;
    _provider = null;
    _stream = null;
    _listener = null;
    final provider = widget.imageProvider ??
        (url.isEmpty ? null : NetworkImage(url, headers: widget.headers));
    if (provider == null) {
      _alphaValid = false;
      return;
    }

    _provider = provider;
    final stream = provider.resolve(createLocalImageConfiguration(context));
    _stream = stream;
    _listener = ImageStreamListener(
      (ImageInfo info, bool synchronousCall) {
        if (_alphaValid != null || _checking) {
          info.dispose();
          return;
        }
        _checking = true;
        unawaited(_inspectAlpha(info, url, generation));
      },
      onError: (Object error, StackTrace? stackTrace) {
        if (!mounted || _resolvedUrl != url || _generation != generation) return;
        // Was silent: a failed artwork load fell back to the painted
        // ring with no trace (A1). Log the reason (never the URL — it
        // can carry the Worker asset secret for custom uploads).
        debugPrint(
          'TransparentArtworkImage: artwork failed to load '
          '($error); showing painted fallback.',
        );
        setState(() {
          _checking = false;
          _alphaValid = false;
          _decodedImage?.dispose();
          _decodedImage = null;
          _renderScale = 1.0;
        });
      },
    );
    stream.addListener(_listener!);
  }

  Future<void> _inspectAlpha(ImageInfo info, String url, int generation) async {
    final source = info.image;
    var alphaValid = false;
    ui.Image? sampleImage;
    ui.Picture? picture;
    try {
      const sampleSize = 32;
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(
        recorder,
        ui.Rect.fromLTWH(0, 0, sampleSize.toDouble(), sampleSize.toDouble()),
      );
      canvas.drawImageRect(
        source,
        ui.Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
        ui.Rect.fromLTWH(0, 0, sampleSize.toDouble(), sampleSize.toDouble()),
        ui.Paint()..filterQuality = FilterQuality.none,
      );
      picture = recorder.endRecording();
      final rendered = await picture.toImage(sampleSize, sampleSize);
      sampleImage = rendered;
      final byteData = await rendered.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (byteData != null) {
        final rgba = byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        );
        int alphaAt(int x, int y) => rgba[(y * sampleSize + x) * 4 + 3];
        final corners = <int>[
          alphaAt(1, 1),
          alphaAt(30, 1),
          alphaAt(1, 30),
          alphaAt(30, 30),
        ];
        final outsideClear = corners.every((alpha) => alpha < 16);
        final centreClear =
            !widget.requireTransparentCenter || alphaAt(16, 16) < 16;
        alphaValid = outsideClear && centreClear;
        if (!alphaValid) {
          // Was silent: any opaque corner / opaque centre pixel made
          // the artwork fall back to the thin painted ring with no
          // trace (A1). Log which check failed so a bad upload can be
          // found instead of guessed at. (No URL here — it can carry
          // the Worker asset secret for custom uploads.)
          debugPrint(
            'TransparentArtworkImage: alpha check failed '
            '(cornersClear=$outsideClear, centreClear=$centreClear, '
            'requireTransparentCenter=${widget.requireTransparentCenter}); '
            'showing painted fallback.',
          );
        }
      }
    } catch (_) {
      alphaValid = false;
    } finally {
      sampleImage?.dispose();
      picture?.dispose();
    }
    final renderScale = widget.autoScaleNineSlice
        ? adaptiveArtworkNineSliceScale(source.width)
        : 1.0;
    final autoCenterSlice = alphaValid && widget.autoCenterSlice
        ? adaptiveArtworkCenterSlice(
            source.width,
            source.height,
            imageScale: renderScale,
          )
        : null;
    if (!mounted || _resolvedUrl != url || _generation != generation) {
      source.dispose();
      return;
    }
    setState(() {
      _checking = false;
      _alphaValid = alphaValid;
      _autoCenterSlice = autoCenterSlice;
      if (alphaValid && widget.autoScaleNineSlice) {
        // ImageStreamListener supplies this widget its own ImageInfo clone.
        // Keep that decoded frame for RawImage so the artwork is not fetched
        // or decoded a second time just to apply the density scale.
        _decodedImage = source;
        _renderScale = renderScale;
      } else {
        source.dispose();
        _decodedImage = null;
        _renderScale = 1.0;
      }
    });
  }

  @override
  void dispose() {
    if (_stream != null && _listener != null) {
      _stream!.removeListener(_listener!);
    }
    _decodedImage?.dispose();
    _decodedImage = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_alphaValid != true || _provider == null) return widget.fallback;
    final centerSlice = widget.centerSlice ??
        (widget.autoCenterSlice ? _autoCenterSlice : null);
    if (widget.autoScaleNineSlice) {
      final image = _decodedImage;
      if (image == null) return widget.fallback;
      return RawImage(
        image: image,
        scale: _renderScale,
        fit: widget.fit,
        centerSlice: centerSlice,
        filterQuality: widget.filterQuality,
        isAntiAlias: true,
      );
    }
    return Image(
      image: _provider!,
      fit: widget.fit,
      centerSlice: centerSlice,
      filterQuality: widget.filterQuality,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => widget.fallback,
    );
  }
}

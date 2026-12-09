import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../vip/vip_visual_assets.dart';
import 'transparent_artwork_image.dart';
import 'vip_frame_alpha_video.dart';

const Map<String, String> _rocketFrameStyleAliases = <String, String>{
  'rocket_frame_aurora': 'frame_blue_magic_butterfly',
  'rocket_frame_neon_wings': 'frame_neon_butterfly',
  'rocket_frame_golden_comet': 'frame_golden_butterfly_queen',
  'rocket_frame_purple_nova': 'frame_purple_dream_butterfly',
};

String? _visualFrameStyleId(String? styleId) =>
    _rocketFrameStyleAliases[styleId] ?? styleId;

/// Store frame art loads from the asset store (R2) instead of the bundled
/// base64 data (removed). The H5 store serves these same designs as SVGA;
/// the PNG stills live under store/png/ on R2 (see kStoreFrameR2Png in
/// vip_visual_assets.dart).
ImageProvider? _frameArtwork(String? styleId) {
  final visualStyleId = _visualFrameStyleId(styleId);
  if (visualStyleId == null || visualStyleId.isEmpty) return null;
  final png = kStoreFrameR2Png[visualStyleId];
  if (png == null || png.isEmpty) return null;
  return NetworkImage(storePngUrl(png));
}

const Set<String> _freeAnimatedFrameIds = <String>{
  'frame_golden_crown',
  'frame_pink_heart',
  'frame_blue_butterfly',
  'frame_red_rose',
  'frame_purple_star',
  'frame_golden_flower',
  'frame_pink_blossom',
  'frame_blue_angel_crown',
  'frame_red_black_royal_wings',
  'frame_purple_butterfly',
  'frame_royal_love',
  'frame_green_nature',
  'frame_blue_magic_butterfly',
  'frame_golden_butterfly_queen',
  'frame_purple_dream_butterfly',
  'frame_neon_butterfly',
  'frame_crystal_aurora',
  'frame_neon_comet',
  'frame_rose_galaxy',
  'frame_solar_empress',
  'frame_emerald_dragon',
};

const Set<String> _premiumVectorFrameIds = <String>{
  'frame_crystal_aurora',
  'frame_neon_comet',
  'frame_rose_galaxy',
  'frame_solar_empress',
  'frame_emerald_dragon',
};

const Set<String> _premiumButterflyFrameIds = <String>{
  'frame_blue_magic_butterfly',
  'frame_golden_butterfly_queen',
  'frame_purple_dream_butterfly',
  'frame_neon_butterfly',
};

/// Clips the centre of bitmap frame art out so the user's avatar remains
/// fully visible even when legacy artwork contains a semi-transparent matte.
/// Because the image layer is scaled by [frameScale] after clipping, this
/// radius maps to one half of the avatar diameter in the final composition.
///
/// The cut-out is centred on the artwork's measured DP hole
/// ([centerX]/[centerY] as fractions of the layer — see
/// [frameHoleGeometryFor]), NOT on the image centre: several served PNGs
/// have their hole below centre (VIP13: 0.587), and a centred cut would
/// leave the avatar sitting high inside the frame (A2).
class _TransparentFrameArtworkClipper extends CustomClipper<Path> {
  const _TransparentFrameArtworkClipper({
    required this.frameScale,
    this.centerX = 0.5,
    this.centerY = 0.5,
  });

  final double frameScale;

  /// Measured hole centre as a fraction of the layer width/height.
  final double centerX;
  final double centerY;

  @override
  Path getClip(Size size) {
    final path = Path()..fillType = PathFillType.evenOdd;
    path.addRect(Offset.zero & size);
    path.addOval(
      Rect.fromCircle(
        center: Offset(size.width * centerX, size.height * centerY),
        radius: size.shortestSide / (2 * frameScale),
      ),
    );
    return path;
  }

  @override
  bool shouldReclip(covariant _TransparentFrameArtworkClipper oldClipper) =>
      oldClipper.frameScale != frameScale ||
      oldClipper.centerX != centerX ||
      oldClipper.centerY != centerY;
}

/// Ornate, animated frame used on room seats and profile avatars.
///
/// SIZING (A1/A3): the painted frame is 1.86x (artwork) or 1.42x (ring)
/// the avatar, so a plain [size] box overflows ~30 px on every side.
/// By default the frame keeps the old behaviour (a [size] layout box,
/// artwork overflowing with Clip.none — seats and chat avatars rely on
/// that tight box). Pass [reserveVisualSize] when the caller has room
/// for the whole frame — e.g. the Mine header card — and the outer box
/// becomes size * frameScale so nothing overflows its neighbours.
class VipAnimatedFrame extends StatefulWidget {
  const VipAnimatedFrame({
    super.key,
    required this.size,
    required this.child,
    this.enabled = true,
    this.level = 7,
    this.styleId,
    this.assetUrl,
    this.assetHeaders,
    this.videoUrl,
    this.animationMs,
    this.reserveVisualSize = false,
  })  : _autoSize = false,
        knownSize = null;

  /// Auto-sizing frame: reads the seat/avatar size it is placed on AT
  /// RUNTIME and scales itself to it — no fixed size, no per-seat size
  /// passed by the caller. The same frame code works on a big host seat,
  /// a small guest seat, a room-list avatar, a profile DP and a chat
  /// avatar. Ring, gems, animal head and VIP plate scale proportionally.
  /// Pass [knownSize] when the caller already knows the avatar size
  /// (e.g. a fixed CircleAvatar radius) — the frame then skips the
  /// measure-and-rebuild dance entirely (A4).
  const VipAnimatedFrame.auto({
    super.key,
    required this.child,
    this.enabled = true,
    this.level = 7,
    this.styleId,
    this.assetUrl,
    this.assetHeaders,
    this.videoUrl,
    this.animationMs,
    this.knownSize,
    this.reserveVisualSize = false,
  })  : size = null,
        _autoSize = true;

  /// Fixed path only; null for [VipAnimatedFrame.auto].
  final double? size;

  /// Known avatar diameter for [VipAnimatedFrame.auto]. When set, the
  /// auto frame uses it directly instead of measuring the child.
  final double? knownSize;

  /// Reserve a visual-size outer box (size * frameScale) instead of a
  /// [size] box, so the painted frame never overflows its neighbours.
  /// Default false: seats/chat keep their tight box.
  final bool reserveVisualSize;

  /// Animation cycle length in milliseconds from the server catalog
  /// (frame `animation_ms`). Null = use the built-in duration per style.
  final int? animationMs;

  /// True for [VipAnimatedFrame.auto].
  final bool _autoSize;
  final Widget child;
  final bool enabled;
  final int level;
  final String? styleId;
  final String? assetUrl;
  final Map<String, String>? assetHeaders;

  /// Direct R2 URL of the Tencent VAP alpha-video for this frame
  /// (vap/vip<N>-<animal>.mp4). Null/empty = no video: the PNG still
  /// ([assetUrl]) is shown directly. Only the animal frames (VIP5-18)
  /// have a VAP video; custom/Owner frames pass null and show the still.
  final String? videoUrl;

  @override
  State<VipAnimatedFrame> createState() => _VipAnimatedFrameState();
}

/// Auto-sizing body for [VipAnimatedFrame.auto].
///
/// The frame reads the seat/avatar size it is placed on AT RUNTIME —
/// the caller never passes a size:
/// 1. When the parent gives TIGHT constraints (the seat's diameter
///    container, the chat avatar's 28x28 box, the profile sheet's box),
///    the frame takes min(width, height) from them.
/// 2. Otherwise (loose constraints, e.g. ListTile.leading or a Row) the
///    frame measures its CHILD avatar once (GlobalKey + post-frame) and
///    sizes itself to that.
/// Either way the ring, gems, animal head and VIP plate scale
/// proportionally — every painter and the artwork clipper use fractions
/// of the resolved size, never fixed pixels.
class _VipAnimatedFrameAuto extends StatefulWidget {
  const _VipAnimatedFrameAuto({
    required this.child,
    this.enabled = true,
    this.level = 7,
    this.styleId,
    this.assetUrl,
    this.assetHeaders,
    this.videoUrl,
    this.animationMs,
    this.knownSize,
    this.reserveVisualSize = false,
  });

  final Widget child;
  final bool enabled;
  final int level;
  final String? styleId;
  final String? assetUrl;
  final Map<String, String>? assetHeaders;

  /// Direct R2 URL of the Tencent VAP alpha-video for this frame.
  /// Null/empty = no video: the PNG still is shown directly.
  final String? videoUrl;

  /// Animation cycle length in milliseconds from the server catalog.
  final int? animationMs;

  /// Caller-known avatar diameter: skips child measurement entirely.
  final double? knownSize;

  /// Reserve a visual-size outer box (see [VipAnimatedFrame]).
  final bool reserveVisualSize;

  @override
  State<_VipAnimatedFrameAuto> createState() => _VipAnimatedFrameAutoState();
}

class _VipAnimatedFrameAutoState extends State<_VipAnimatedFrameAuto> {
  final GlobalKey _childKey = GlobalKey();
  double? _measuredSize;

  void _measureChild() {
    final Size? size = _childKey.currentContext?.size;
    if (size != null &&
        size.shortestSide > 0 &&
        size.shortestSide != _measuredSize) {
      setState(() => _measuredSize = size.shortestSide);
    }
  }

  @override
  void didUpdateWidget(covariant _VipAnimatedFrameAuto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.child != widget.child) {
      // A4: NEVER clear _measuredSize here. The Mine page rebuilds on
      // every AppState notify (wallet/room/connectivity polls), so
      // clearing dropped the frame to a bare DP until the post-frame
      // measure ran again — visible flicker/misalignment on every poll.
      // Re-measure after the frame instead; _measureChild only updates
      // state when the size actually changed, so a rebuild alone costs
      // nothing.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _measureChild();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        double? size = widget.knownSize;
        if (size == null &&
            constraints.maxWidth.isFinite &&
            constraints.maxHeight.isFinite) {
          size = math.min(constraints.maxWidth, constraints.maxHeight);
        } else {
          size ??= _measuredSize;
        }
        if (size == null || size <= 0) {
          // Not measured yet: lay the avatar out alone (loose
          // constraints, so its natural size can be measured), then
          // rebuild with the frame on top.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _measureChild();
          });
          return SizedBox(key: _childKey, child: widget.child);
        }
        return VipAnimatedFrame(
          size: size,
          enabled: widget.enabled,
          level: widget.level,
          styleId: widget.styleId,
          assetUrl: widget.assetUrl,
          assetHeaders: widget.assetHeaders,
          videoUrl: widget.videoUrl,
          animationMs: widget.animationMs,
          reserveVisualSize: widget.reserveVisualSize,
          child: widget.child,
        );
      },
    );
  }
}

class _VipAnimatedFrameState extends State<VipAnimatedFrame>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  Duration _durationFor(String? styleId) {
    // Server catalog value wins when the frame carries one.
    final int? catalogMs = widget.animationMs;
    if (catalogMs != null && catalogMs > 0) {
      return Duration(milliseconds: catalogMs);
    }
    return Duration(
      milliseconds: (_freeAnimatedFrameIds.contains(styleId) ||
              _rocketFrameStyleAliases.containsKey(styleId))
          ? 2000
          : 3200,
    );
  }

  @override
  void initState() {
    super.initState();
    // Auto-sizing frames delegate to a nested fixed frame, which owns
    // its own controller; this state needs none.
    if (widget._autoSize) return;
    _controller = AnimationController(
      vsync: this,
      duration: _durationFor(widget.styleId),
    );
    if (widget.enabled) _controller!.repeat();
  }

  @override
  void didUpdateWidget(covariant VipAnimatedFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    final AnimationController? controller = _controller;
    if (controller == null) return;
    if (oldWidget.styleId != widget.styleId ||
        oldWidget.animationMs != widget.animationMs) {
      controller.duration = _durationFor(widget.styleId);
      if (widget.enabled) {
        controller
          ..reset()
          ..repeat();
      }
    }
    if (widget.enabled && !oldWidget.enabled) controller.repeat();
    if (!widget.enabled && oldWidget.enabled) controller.stop();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visualStyleId = _visualFrameStyleId(widget.styleId);
    final artwork = widget.enabled ? _frameArtwork(widget.styleId) : null;
    final customAssetUrl = widget.assetUrl?.trim() ?? '';

    // Auto-sizing frames resolve their size from the seat/avatar at
    // runtime (see _VipAnimatedFrameAuto) and render the fixed frame.
    if (widget._autoSize) {
      return _VipAnimatedFrameAuto(
        enabled: widget.enabled,
        level: widget.level,
        styleId: widget.styleId,
        assetUrl: widget.assetUrl,
        assetHeaders: widget.assetHeaders,
        videoUrl: widget.videoUrl,
        animationMs: widget.animationMs,
        knownSize: widget.knownSize,
        reserveVisualSize: widget.reserveVisualSize,
        child: widget.child,
      );
    }
    final double size = widget.size!;
    final AnimationController controller = _controller!;

    if (widget.enabled && customAssetUrl.isNotEmpty) {
      // Uploaded transparent artwork sits above the DP at the same scale as
      // built-in frames. Keep a true circular cut-out for older assets, and
      // animate light/sparkle ornaments independently from the photo.
      const customFrameScale = 1.86;
      // A1/A2: the artwork's DP hole is NOT always centred (measured per
      // PNG — VIP13 sits at y 0.587). The cut-out follows the hole, and
      // the DP itself is shifted onto the hole centre so the avatar no
      // longer looks pushed up inside the frame.
      final hole = frameHoleGeometryFor(
        styleId: visualStyleId,
        level: widget.level,
        assetUrl: customAssetUrl,
      );
      final holeOffset = Offset(
        (hole.centerX - 0.5) * size * customFrameScale,
        (hole.centerY - 0.5) * size * customFrameScale,
      );
      return SizedBox.square(
        dimension: widget.reserveVisualSize ? size * customFrameScale : size,
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: <Widget>[
            Transform.translate(
              offset: holeOffset,
              child: SizedBox.square(dimension: size, child: widget.child),
            ),
            IgnorePointer(
              child: Transform.scale(
                scale: customFrameScale,
                child: SizedBox.square(
                  dimension: size,
                  child: ClipPath(
                    clipper: _TransparentFrameArtworkClipper(
                      frameScale: customFrameScale,
                      centerX: hole.centerX,
                      centerY: hole.centerY,
                    ),
                    // Animated frame: the Tencent VAP alpha-video plays
                    // once (5 s, ends calmly), with the PNG still as the
                    // poster while it loads and the fallback if the video
                    // errors or finishes. Custom/Owner frames have no VAP
                    // video (videoUrl null) and show the still directly.
                    child: VipFrameAlphaVideo(
                      videoUrl: widget.videoUrl,
                      stillUrl: customAssetUrl,
                      headers: widget.assetHeaders,
                      fallback: artwork == null
                          ? AnimatedBuilder(
                            animation: controller,
                            builder: (context, child) => CustomPaint(
                              painter: _TransparentFrameFallbackPainter(
                                phase: controller.value,
                                level: widget.level,
                                styleId: visualStyleId,
                                holeCenterX: hole.centerX,
                                holeCenterY: hole.centerY,
                              ),
                            ),
                          )
                          : TransparentArtworkImage(
                              imageProvider: artwork,
                              fit: BoxFit.contain,
                              requireTransparentCenter: true,
                              fallback: AnimatedBuilder(
                            animation: controller,
                            builder: (context, child) => CustomPaint(
                              painter: _TransparentFrameFallbackPainter(
                                phase: controller.value,
                                level: widget.level,
                                styleId: visualStyleId,
                                holeCenterX: hole.centerX,
                                holeCenterY: hole.centerY,
                              ),
                            ),
                          ),
                            ),
                    ),
                  ),
                ),
              ),
            ),
            IgnorePointer(
              child: Transform.scale(
                scale: customFrameScale,
                child: SizedBox.square(
                  dimension: size,
                  child: AnimatedBuilder(
                    animation: controller,
                    builder: (context, child) => CustomPaint(
                      painter: _FrameElementPainter(
                        styleId: visualStyleId,
                        phase: controller.value,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (widget.enabled && _premiumVectorFrameIds.contains(widget.styleId)) {
      // These five shop frames use native vector artwork so every ornament can
      // animate smoothly without rotating or shrinking the user's avatar.
      return SizedBox.square(
        dimension: widget.reserveVisualSize ? size * 1.42 : size,
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: <Widget>[
            SizedBox.square(dimension: size, child: widget.child),
            IgnorePointer(
              child: Transform.scale(
                scale: 1.42,
                child: SizedBox.square(
                  dimension: size,
                  child: AnimatedBuilder(
                    animation: controller,
                    builder: (context, child) => CustomPaint(
                      painter: _PremiumVectorFramePainter(
                        styleId: widget.styleId!,
                        phase: controller.value,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (widget.enabled &&
        _premiumButterflyFrameIds.contains(visualStyleId)) {
      // The avatar itself stays at its original size. All ornamental artwork is
      // drawn in a separate layer outside the avatar circle.
      return SizedBox.square(
        dimension: widget.reserveVisualSize ? size * 1.42 : size,
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: <Widget>[
            SizedBox.square(
              dimension: size,
              child: widget.child,
            ),
            IgnorePointer(
              child: Transform.scale(
                scale: 1.42,
                child: SizedBox.square(
                  dimension: size,
                  child: CustomPaint(
                    painter: _ButterflyFrameBasePainter(visualStyleId),
                  ),
                ),
              ),
            ),
            IgnorePointer(
              child: Transform.scale(
                scale: 1.42,
                child: SizedBox.square(
                  dimension: size,
                  child: AnimatedBuilder(
                    animation: controller,
                    builder: (context, child) => CustomPaint(
                      painter: _ButterflyFlightPainter(
                        styleId: visualStyleId,
                        phase: controller.value,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (artwork != null) {
      // The DP stays full-size beneath the transparent artwork overlay.
      // Only the ornaments animate; the photo and frame body do not move.
      const frameScale = 1.86;
      // A1/A2: same measured-hole alignment as the custom branch — the
      // store PNGs' holes sit below centre too (golden crown: 0.566).
      final hole = frameHoleGeometryFor(
        styleId: visualStyleId,
        level: widget.level,
      );
      final holeOffset = Offset(
        (hole.centerX - 0.5) * size * frameScale,
        (hole.centerY - 0.5) * size * frameScale,
      );

      return SizedBox.square(
        dimension: widget.reserveVisualSize ? size * frameScale : size,
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: <Widget>[
            Transform.translate(
              offset: holeOffset,
              child: SizedBox.square(
                dimension: size,
                child: widget.child,
              ),
            ),
            IgnorePointer(
              child: Transform.scale(
                scale: frameScale,
                alignment: Alignment.center,
                child: SizedBox.square(
                  dimension: size,
                  // Preserve the artwork's native alpha channel. Recomputing
                  // alpha from RGB can turn transparent edge pixels opaque and
                  // create square/matte artefacts around the circular frame.
                  child: ClipPath(
                    clipper: _TransparentFrameArtworkClipper(
                      frameScale: frameScale,
                      centerX: hole.centerX,
                      centerY: hole.centerY,
                    ),
                    child: TransparentArtworkImage(
                      imageProvider: artwork,
                      fit: BoxFit.contain,
                      requireTransparentCenter: true,
                      fallback: AnimatedBuilder(
                        animation: controller,
                        builder: (context, child) => CustomPaint(
                          painter: _TransparentFrameFallbackPainter(
                            phase: controller.value,
                            level: widget.level,
                            styleId: visualStyleId,
                            holeCenterX: hole.centerX,
                            holeCenterY: hole.centerY,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            IgnorePointer(
              child: Transform.scale(
                scale: frameScale,
                alignment: Alignment.center,
                child: SizedBox.square(
                  dimension: size,
                  child: AnimatedBuilder(
                    animation: controller,
                    builder: (context, child) => CustomPaint(
                      painter: _FrameElementPainter(
                        styleId: visualStyleId,
                        phase: controller.value,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    // Preserve the avatar's full diameter (0% shrink). Draw the animated
    // ring in a separate enlarged layer so decoration stays outside the DP.
    return SizedBox.square(
      dimension:
          widget.reserveVisualSize && widget.enabled ? size * 1.42 : size,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: <Widget>[
          SizedBox.square(dimension: size, child: widget.child),
          if (widget.enabled)
            IgnorePointer(
              child: Transform.scale(
                scale: 1.42,
                child: SizedBox.square(
                  dimension: size,
                  child: AnimatedBuilder(
                    animation: controller,
                    builder: (context, child) => CustomPaint(
                      painter: _VipRingPainter(
                        controller.value,
                        widget.level,
                        visualStyleId,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}


class _TransparentFrameFallbackPainter extends CustomPainter {
  const _TransparentFrameFallbackPainter({
    required this.phase,
    required this.level,
    required this.styleId,
    this.holeCenterX = 0.5,
    this.holeCenterY = 0.5,
  });

  final double phase;
  final int level;
  final String? styleId;

  /// Measured artwork hole centre (fractions of the layer). The fallback
  /// ring is drawn around the hole, not the image centre, so it stays
  /// just outside the clipper's cut-out instead of being half-clipped
  /// by it on low-hole frames.
  final double holeCenterX;
  final double holeCenterY;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(
      size.width * holeCenterX,
      size.height * holeCenterY,
    );
    // This painter is inside a 1.86x frame layer and its DP cut-out clip.
    // Keep the source ring just outside that clip so the fallback never covers
    // the user's photo while still remaining visible beyond the avatar edge.
    final radius = size.shortestSide * .30;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final colors = _themeFor(styleId, level).colors;
    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.shortestSide * .055
      ..color = colors[1].withValues(alpha: .26)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
    canvas.drawCircle(center, radius, glow);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.shortestSide * .026
      ..shader = SweepGradient(
        transform: GradientRotation(phase * math.pi * 2),
        colors: <Color>[colors.first, colors[1], colors.last, colors.first],
      ).createShader(rect);
    canvas.drawCircle(center, radius, ring);

    for (var index = 0; index < 5; index++) {
      final angle = phase * math.pi * 2 + index * math.pi * 2 / 5;
      final point = center +
          Offset(math.cos(angle), math.sin(angle)) *
              (radius + size.shortestSide * .035);
      final sparkleRadius = size.shortestSide * .025;
      canvas.drawCircle(
        point,
        sparkleRadius * 2,
        Paint()
          ..color = colors[1].withValues(alpha: .30)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
      );
      canvas.drawCircle(
        point,
        sparkleRadius,
        Paint()..color = Colors.white.withValues(alpha: .82),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TransparentFrameFallbackPainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.level != level ||
      oldDelegate.styleId != styleId ||
      oldDelegate.holeCenterX != holeCenterX ||
      oldDelegate.holeCenterY != holeCenterY;
}

class _PremiumVectorPalette {
  const _PremiumVectorPalette({
    required this.light,
    required this.accent,
    required this.deep,
  });

  final Color light;
  final Color accent;
  final Color deep;

  static _PremiumVectorPalette forStyle(String styleId) => switch (styleId) {
        'frame_crystal_aurora' => const _PremiumVectorPalette(
            light: Color(0xFFE3FDFF),
            accent: Color(0xFF5AD7FF),
            deep: Color(0xFF5645F5),
          ),
        'frame_neon_comet' => const _PremiumVectorPalette(
            light: Color(0xFFD7FFFF),
            accent: Color(0xFF00E9FF),
            deep: Color(0xFF1263FF),
          ),
        'frame_rose_galaxy' => const _PremiumVectorPalette(
            light: Color(0xFFFFE0F5),
            accent: Color(0xFFFF54C8),
            deep: Color(0xFF8A35EF),
          ),
        'frame_solar_empress' => const _PremiumVectorPalette(
            light: Color(0xFFFFF7C3),
            accent: Color(0xFFFFC247),
            deep: Color(0xFFE56A11),
          ),
        'frame_emerald_dragon' => const _PremiumVectorPalette(
            light: Color(0xFFD8FFE8),
            accent: Color(0xFF36F39B),
            deep: Color(0xFF087B59),
          ),
        _ => const _PremiumVectorPalette(
            light: Color(0xFFC7F8FF),
            accent: Color(0xFF36B6FF),
            deep: Color(0xFF344CEB),
          ),
      };
}

/// Premium circular vector frames with distinct, seamless 2-second motifs.
class _PremiumVectorFramePainter extends CustomPainter {
  const _PremiumVectorFramePainter({
    required this.styleId,
    required this.phase,
  });

  final String styleId;
  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    if (side <= 0) return;
    final palette = _PremiumVectorPalette.forStyle(styleId);
    final center = Offset(size.width / 2, size.height / 2);
    final radius = side * .385;
    final cycle = phase * math.pi * 2;
    final pulse = .88 + .12 * ((math.sin(cycle) + 1) / 2);
    final ringRect = Rect.fromCircle(center: center, radius: radius);

    // Layered metallic annulus: shadow extrusion, beveled face and inner lip.
    final outerRadius = radius + side * .045;
    final innerRadius = radius - side * .045;
    final outerRect = Rect.fromCircle(center: center, radius: outerRadius);
    final innerRect = Rect.fromCircle(center: center, radius: innerRadius);
    final annulus = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(outerRect)
      ..addOval(innerRect);

    canvas.drawCircle(
      center,
      outerRadius + side * .008,
      Paint()
        ..color = palette.deep.withValues(alpha: .72)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, side * .025),
    );
    canvas.drawPath(
      annulus,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            palette.light,
            palette.accent,
            palette.deep,
            palette.accent,
            palette.light.withValues(alpha: .94),
          ],
          stops: const <double>[0, .20, .48, .76, 1],
        ).createShader(outerRect),
    );
    canvas.drawCircle(
      center,
      outerRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = side * .008
        ..color = palette.light.withValues(alpha: .94),
    );
    canvas.drawCircle(
      center,
      outerRadius - side * .012,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = side * .006
        ..color = palette.deep.withValues(alpha: .85),
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = side * .012
        ..shader = SweepGradient(
          startAngle: cycle,
          endAngle: cycle + math.pi * 2,
          colors: <Color>[
            palette.deep,
            palette.light,
            palette.accent,
            palette.light,
            palette.deep,
          ],
        ).createShader(ringRect),
    );
    canvas.drawCircle(
      center,
      innerRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = side * .010
        ..color = palette.deep.withValues(alpha: .88)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, side * .008),
    );
    canvas.drawCircle(
      center,
      innerRadius + side * .006,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = side * .005
        ..color = palette.light.withValues(alpha: .96),
    );

    // A moving specular highlight glides around the circular metal lip.
    canvas.drawArc(
      outerRect,
      cycle - .20,
      math.pi * .28,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = side * .024
        ..color = palette.light.withValues(alpha: .48 * pulse)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, side * .018),
    );
    canvas.drawArc(
      outerRect,
      cycle - .14,
      math.pi * .17,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = side * .008
        ..color = Colors.white.withValues(alpha: .96),
    );

    _paintRingRivets(canvas, center, radius, side, cycle, palette);

    switch (styleId) {
      case 'frame_crystal_aurora':
        _paintAuroraCrystals(canvas, center, radius, side, cycle, palette);
        break;
      case 'frame_neon_comet':
        _paintComets(canvas, center, radius, side, cycle, palette);
        break;
      case 'frame_rose_galaxy':
        _paintRoseOrbit(canvas, center, radius, side, cycle, palette);
        break;
      case 'frame_solar_empress':
        _paintSolarCrown(canvas, center, radius, side, cycle, palette);
        break;
      case 'frame_emerald_dragon':
        _paintDragonWings(canvas, center, radius, side, cycle, palette);
        break;
    }

    _paintOrbitingSparkles(canvas, center, radius, side, cycle, palette);
  }

  void _paintRingRivets(
    Canvas canvas,
    Offset center,
    double radius,
    double side,
    double cycle,
    _PremiumVectorPalette palette,
  ) {
    for (var i = 0; i < 12; i++) {
      final angle = i * math.pi / 6 - math.pi / 2;
      final point = center +
          Offset(math.cos(angle), math.sin(angle)) * radius;
      final shine = .62 + .32 * ((math.sin(cycle + i * .72) + 1) / 2);
      canvas.drawCircle(
        point + Offset(side * .002, side * .003),
        side * .012,
        Paint()..color = palette.deep.withValues(alpha: .9),
      );
      canvas.drawCircle(
        point,
        side * .0085,
        Paint()
          ..shader = RadialGradient(
            colors: <Color>[
              palette.light.withValues(alpha: shine),
              palette.accent,
              palette.deep,
            ],
            stops: const <double>[0, .42, 1],
          ).createShader(
            Rect.fromCircle(center: point, radius: side * .009),
          ),
      );
      canvas.drawCircle(
        point + Offset(-side * .002, -side * .002),
        side * .0024,
        Paint()..color = Colors.white.withValues(alpha: .9 * shine),
      );
    }
  }

  void _paintAuroraCrystals(
    Canvas canvas,
    Offset center,
    double radius,
    double side,
    double cycle,
    _PremiumVectorPalette palette,
  ) {
    for (var i = 0; i < 8; i++) {
      final angle = cycle / 8 + i * math.pi / 4;
      final point = center +
          Offset(math.cos(angle), math.sin(angle)) * (radius * 1.105);
      _drawDiamond(canvas, point, side * .030, palette.light, palette.accent);
    }
    _drawDiamond(
      canvas,
      center + Offset(0, -radius * 1.015),
      side * .071,
      palette.light,
      palette.accent,
    );
    _drawDiamond(
      canvas,
      center + Offset(0, radius * 1.015),
      side * .058,
      palette.light,
      palette.deep,
    );
  }

  void _paintComets(
    Canvas canvas,
    Offset center,
    double radius,
    double side,
    double cycle,
    _PremiumVectorPalette palette,
  ) {
    for (var i = 0; i < 3; i++) {
      final angle = -math.pi / 2 + cycle + i * math.pi * 2 / 3;
      for (var trail = 4; trail >= 1; trail--) {
        final trailAngle = angle - trail * .075;
        final point = center +
            Offset(math.cos(trailAngle), math.sin(trailAngle)) *
                (radius * 1.12);
        final alpha = .12 + .12 * (5 - trail);
        canvas.drawCircle(
          point,
          side * (.008 + .0018 * (5 - trail)),
          Paint()
            ..color = palette.accent.withValues(alpha: alpha)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
        );
      }
      final head = center +
          Offset(math.cos(angle), math.sin(angle)) * (radius * 1.12);
      canvas.drawCircle(
        head,
        side * .027,
        Paint()
          ..color = palette.accent.withValues(alpha: .26)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
      canvas.drawCircle(
        head,
        side * .012,
        Paint()..color = Colors.white.withValues(alpha: .96),
      );
    }
  }

  void _paintRoseOrbit(
    Canvas canvas,
    Offset center,
    double radius,
    double side,
    double cycle,
    _PremiumVectorPalette palette,
  ) {
    for (var i = 0; i < 6; i++) {
      final angle = cycle / 6 + i * math.pi / 3;
      final point = center +
          Offset(math.cos(angle), math.sin(angle)) * (radius * 1.075);
      canvas.save();
      canvas.translate(point.dx, point.dy);
      canvas.rotate(angle + math.pi / 2);
      final petal = Rect.fromCenter(
        center: Offset.zero,
        width: side * .034,
        height: side * .069,
      );
      canvas.drawOval(
        petal,
        Paint()
          ..color = palette.accent.withValues(alpha: .25)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      );
      canvas.drawOval(
        petal,
        Paint()..color = palette.accent.withValues(alpha: .78),
      );
      canvas.drawOval(
        petal,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = side * .004
          ..color = palette.light,
      );
      canvas.restore();
    }
    final bloom = center + Offset(0, -radius * 1.02);
    canvas.drawCircle(
      bloom,
      side * (.026 + .005 * math.sin(cycle).abs()),
      Paint()
        ..color = palette.accent.withValues(alpha: .28)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawCircle(
      bloom,
      side * .011,
      Paint()..color = palette.light.withValues(alpha: .96),
    );
  }

  void _paintSolarCrown(
    Canvas canvas,
    Offset center,
    double radius,
    double side,
    double cycle,
    _PremiumVectorPalette palette,
  ) {
    final crownCenter = center + Offset(0, -radius * .935);
    for (var i = 0; i < 7; i++) {
      final angle = -math.pi / 2 + (i - 3) * .22;
      final ray = crownCenter +
          Offset(math.cos(angle), math.sin(angle)) * side * .13;
      final rayPath = Path()
        ..moveTo(crownCenter.dx, crownCenter.dy)
        ..lineTo(ray.dx, ray.dy);
      canvas.drawPath(
        rayPath,
        Paint()
          ..color = palette.light.withValues(alpha: .55)
          ..strokeWidth = side * .005
          ..strokeCap = StrokeCap.round,
      );
    }
    final crown = Path()
      ..moveTo(crownCenter.dx - side * .125, crownCenter.dy + side * .035)
      ..lineTo(crownCenter.dx - side * .105, crownCenter.dy - side * .035)
      ..lineTo(crownCenter.dx - side * .045, crownCenter.dy + side * .005)
      ..lineTo(crownCenter.dx - side * .018, crownCenter.dy - side * .082)
      ..lineTo(crownCenter.dx + side * .025, crownCenter.dy + side * .002)
      ..lineTo(crownCenter.dx + side * .077, crownCenter.dy - side * .040)
      ..lineTo(crownCenter.dx + side * .112, crownCenter.dy + side * .035)
      ..close();
    canvas.drawPath(
      crown,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[palette.light, palette.accent, palette.deep],
        ).createShader(crown.getBounds()),
    );
    canvas.drawPath(
      crown,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = side * .006
        ..color = palette.light.withValues(alpha: .92),
    );
    for (var i = 0; i < 5; i++) {
      final x = crownCenter.dx + side * (-.09 + i * .045);
      final y = crownCenter.dy + side * (.012 + math.sin(cycle + i) * .006);
      canvas.drawCircle(
        Offset(x, y),
        side * .009,
        Paint()
          ..color = palette.light.withValues(alpha: .4 + .5 * ((math.sin(cycle + i) + 1) / 2)),
      );
    }
  }

  void _paintDragonWings(
    Canvas canvas,
    Offset center,
    double radius,
    double side,
    double cycle,
    _PremiumVectorPalette palette,
  ) {
    void wing(bool left) {
      final anchor = center +
          Offset(left ? -radius * .65 : radius * .65, -radius * .57);
      canvas.save();
      canvas.translate(anchor.dx, anchor.dy);
      canvas.scale(left ? -1.0 : 1.0, 1);
      final flap = .90 + .10 * math.sin(cycle * 2);
      canvas.scale(flap, 1);
      final path = Path()
        ..moveTo(0, 0)
        ..cubicTo(side * .025, -side * .100, side * .085, -side * .205, side * .175, -side * .220)
        ..cubicTo(side * .226, -side * .214, side * .194, -side * .145, side * .230, -side * .106)
        ..cubicTo(side * .188, -side * .070, side * .193, -side * .035, side * .144, -side * .008)
        ..cubicTo(side * .090, side * .026, side * .035, side * .028, 0, 0)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[palette.light, palette.accent, palette.deep],
          ).createShader(path.getBounds()),
      );
      // Veins catch the light along the layered dragon-wing membranes.
      for (var i = 1; i <= 3; i++) {
        final veinPath = Path()
          ..moveTo(side * (.025 * i), side * .006)
          ..lineTo(side * (.052 * i), -side * (.045 * i));
        canvas.drawPath(
          veinPath,
          Paint()
            ..color = palette.light.withValues(alpha: .82)
            ..strokeWidth = side * .003
            ..strokeCap = StrokeCap.round,
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = side * .006
          ..color = palette.light.withValues(alpha: .92),
      );
      for (var i = 1; i <= 3; i++) {
        canvas.drawCircle(
          Offset(side * (.035 * i), -side * (.015 + .014 * i)),
          side * .0045,
          Paint()..color = palette.light.withValues(alpha: .9),
        );
      }
      canvas.restore();
    }

    wing(true);
    wing(false);
    for (var i = 0; i < 4; i++) {
      final angle = -math.pi / 2 + cycle / 4 + i * math.pi / 2;
      final point = center +
          Offset(math.cos(angle), math.sin(angle)) * (radius * 1.08);
      canvas.drawCircle(
        point,
        side * .021,
        Paint()
          ..color = palette.accent.withValues(alpha: .22)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
      canvas.drawCircle(
        point,
        side * .009,
        Paint()..color = palette.light.withValues(alpha: .96),
      );
    }
  }

  void _paintOrbitingSparkles(
    Canvas canvas,
    Offset center,
    double radius,
    double side,
    double cycle,
    _PremiumVectorPalette palette,
  ) {
    for (var i = 0; i < 8; i++) {
      final angle = cycle / 8 + i * math.pi / 4;
      final point = center +
          Offset(math.cos(angle), math.sin(angle)) * (radius * 1.13);
      final twinkle = .20 + .60 * ((math.sin(cycle * 2 + i) + 1) / 2);
      _drawDiamond(
        canvas,
        point,
        side * (.008 + .004 * twinkle),
        palette.light.withValues(alpha: twinkle),
        palette.accent.withValues(alpha: twinkle),
      );
    }
  }

  void _drawDiamond(
    Canvas canvas,
    Offset center,
    double length,
    Color fill,
    Color edge,
  ) {
    final path = Path()
      ..moveTo(center.dx, center.dy - length)
      ..lineTo(center.dx + length * .62, center.dy)
      ..lineTo(center.dx, center.dy + length)
      ..lineTo(center.dx - length * .62, center.dy)
      ..close();
    final bounds = path.getBounds();
    canvas.drawPath(
      path.shift(Offset(0, length * .12)),
      Paint()
        ..color = edge.withValues(alpha: .55)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, length * .18),
    );
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Colors.white, fill, edge, fill],
        ).createShader(bounds),
    );
    final leftFacet = Path()
      ..moveTo(center.dx, center.dy - length)
      ..lineTo(center.dx - length * .62, center.dy)
      ..lineTo(center.dx, center.dy + length)
      ..lineTo(center.dx + length * .04, center.dy)
      ..close();
    canvas.drawPath(
      leftFacet,
      Paint()..color = Colors.white.withValues(alpha: .34),
    );
    final rightFacet = Path()
      ..moveTo(center.dx, center.dy - length)
      ..lineTo(center.dx + length * .62, center.dy)
      ..lineTo(center.dx + length * .04, center.dy)
      ..close();
    canvas.drawPath(
      rightFacet,
      Paint()..color = edge.withValues(alpha: .58),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = length * .10
        ..color = edge,
    );
    final facetGlint = Path()
      ..moveTo(center.dx - length * .12, center.dy - length * .52)
      ..lineTo(center.dx - length * .02, center.dy - length * .12);
    canvas.drawPath(
      facetGlint,
      Paint()
        ..color = Colors.white.withValues(alpha: .95)
        ..strokeWidth = length * .12
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _PremiumVectorFramePainter oldDelegate) =>
      oldDelegate.styleId != styleId || oldDelegate.phase != phase;
}

class _FrameElementPainter extends CustomPainter {
  const _FrameElementPainter({
    required this.styleId,
    required this.phase,
  });

  final String? styleId;
  final double phase;

  bool get _butterfly =>
      styleId == 'frame_blue_butterfly' ||
      styleId == 'frame_purple_butterfly' ||
      styleId == 'frame_neon_butterfly';

  bool get _crown =>
      styleId == 'frame_golden_crown' ||
      styleId == 'frame_blue_angel_crown';

  bool get _heart =>
      styleId == 'frame_pink_heart' ||
      styleId == 'frame_royal_love';

  bool get _royalWings => styleId == 'frame_red_black_royal_wings';
  bool get _rose => styleId == 'frame_red_rose';
  bool get _star => styleId == 'frame_purple_star';
  bool get _flower => styleId == 'frame_golden_flower' || styleId == 'frame_pink_blossom';
  bool get _nature => styleId == 'frame_green_nature';

  Color get _accent => switch (styleId) {
        'frame_blue_butterfly' => const Color(0xFF8CEBFF),
        'frame_purple_butterfly' => const Color(0xFFD8A7FF),
        'frame_red_rose' => const Color(0xFFFF8EC9),
        'frame_golden_crown' => const Color(0xFFFFE36A),
        'frame_blue_angel_crown' => const Color(0xFFAAD9FF),
        'frame_pink_heart' => const Color(0xFFFF8EC7),
        'frame_royal_love' => const Color(0xFFFF6C8E),
        'frame_red_black_royal_wings' => const Color(0xFFFF7A55),
        'frame_purple_star' => const Color(0xFFD6A8FF),
        'frame_golden_flower' => const Color(0xFFFFC84A),
        'frame_pink_blossom' => const Color(0xFFFFB6DA),
        'frame_green_nature' => const Color(0xFF8DFFB0),
        'frame_neon_butterfly' => const Color(0xFF56F0FF),
        _ => const Color(0xFFFFD86B),
      };

  @override
  void paint(Canvas canvas, Size size) {
    if (styleId == null || styleId!.isEmpty) return;
    _paintOnce(canvas, size);
    // A2: every ornament used to live at the TOP of the frame only
    // (butterfly y 0.18, crown jewels y 0.095, ...), which made the DP
    // look pushed up. Paint the same motif mirrored across the
    // horizontal centre line so the frame is balanced top AND bottom.
    canvas.save();
    canvas.translate(0, size.height);
    canvas.scale(1, -1);
    _paintOnce(canvas, size);
    canvas.restore();
  }

  void _paintOnce(Canvas canvas, Size size) {
    if (_butterfly) {
      _paintButterfly(canvas, size);
      _paintSparkles(canvas, size, count: 5);
      return;
    }
    if (_crown) {
      _paintCrownShine(canvas, size);
      _paintSparkles(canvas, size, count: 4);
      return;
    }
    if (_heart) {
      _paintHeartPulse(canvas, size);
      _paintSparkles(canvas, size, count: 4);
      return;
    }
    if (_royalWings) {
      _paintWingShimmer(canvas, size);
      _paintSparkles(canvas, size, count: 6);
      return;
    }
    if (_rose) {
      _paintRoseBloom(canvas, size);
      _paintSparkles(canvas, size, count: 4);
      return;
    }
    if (_star) {
      _paintStarPulse(canvas, size);
      _paintSparkles(canvas, size, count: 6);
      return;
    }
    if (_flower) {
      _paintFlowerOrbit(canvas, size);
      _paintSparkles(canvas, size, count: 5);
      return;
    }
    if (_nature) {
      _paintNatureGlow(canvas, size);
      _paintSparkles(canvas, size, count: 4);
      return;
    }
    _paintPetalGlow(canvas, size);
    _paintSparkles(canvas, size, count: 5);
  }

  void _paintButterfly(Canvas canvas, Size size) {
    final t = phase * math.pi * 2;
    final flap = .48 + .38 * (math.sin(t * 2).abs());
    final center = Offset(size.width * .50, size.height * .18);
    final wingPaint = Paint()
      ..color = _accent.withValues(alpha: .38)
      ..style = PaintingStyle.fill;
    final edgePaint = Paint()
      ..color = Colors.white.withValues(alpha: .55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * .012;

    void wing(bool left) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      final direction = left ? -1.0 : 1.0;
      canvas.scale(direction, 1);
      canvas.rotate((1 - flap) * .42);
      final path = Path()
        ..moveTo(0, 0)
        ..cubicTo(
          size.width * .045,
          -size.height * .10,
          size.width * .16,
          -size.height * .09,
          size.width * .17,
          size.height * .005,
        )
        ..cubicTo(
          size.width * .15,
          size.height * .10,
          size.width * .055,
          size.height * .115,
          0,
          size.height * .025,
        )
        ..close();
      canvas.drawPath(path, wingPaint);
      canvas.drawPath(path, edgePaint);
      canvas.restore();
    }

    wing(true);
    wing(false);
    canvas.drawOval(
      Rect.fromCenter(
        center: center + Offset(0, size.height * .012),
        width: size.width * .028,
        height: size.height * .11,
      ),
      Paint()..color = _accent.withValues(alpha: .72),
    );
  }

  void _paintCrownShine(Canvas canvas, Size size) {
    // Crown jewels twinkle softly; do not sweep a hard line across the DP.
    final t = phase * math.pi * 2;
    for (var i = 0; i < 5; i++) {
      final bob = math.sin(t + i * 1.4);
      final point = Offset(size.width * (.20 + i * .15),
          size.height * (.095 + bob * .012));
      final radius = size.width * (.018 + .006 * ((bob + 1) / 2));
      canvas.drawCircle(point, radius * 2.4, Paint()
        ..color = _accent.withValues(alpha: .22)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
      final jewel = Path()
        ..moveTo(point.dx, point.dy - radius * 1.6)
        ..lineTo(point.dx + radius, point.dy)
        ..lineTo(point.dx, point.dy + radius * 1.6)
        ..lineTo(point.dx - radius, point.dy)
        ..close();
      canvas.drawPath(jewel, Paint()
        ..color = Colors.white.withValues(alpha: .4 + .4 * ((bob + 1) / 2)));
    }
  }

  void _paintHeartPulse(Canvas canvas, Size size) {
    final pulse = .86 + .16 * ((math.sin(phase * math.pi * 2) + 1) / 2);
    final center = Offset(size.width * .50, size.height * .16);
    final r = size.width * .055 * pulse;
    final path = Path()
      ..moveTo(center.dx, center.dy + r * .9)
      ..cubicTo(
        center.dx - r * 1.8,
        center.dy - r * .2,
        center.dx - r * .9,
        center.dy - r * 1.3,
        center.dx,
        center.dy - r * .45,
      )
      ..cubicTo(
        center.dx + r * .9,
        center.dy - r * 1.3,
        center.dx + r * 1.8,
        center.dy - r * .2,
        center.dx,
        center.dy + r * .9,
      )
      ..close();
    canvas.drawPath(
      path,
      Paint()..color = _accent.withValues(alpha: .32),
    );
  }

  void _paintWingShimmer(Canvas canvas, Size size) {
    // Soft light beads drift along both wings; no straight moving lines.
    final t = phase * math.pi * 2;
    for (var i = 0; i < 4; i++) {
      final progress = (phase + i * .26) % 1.0;
      final drift = math.sin(t + i * 1.7) * .035;
      final y = .22 + .54 * progress;
      for (final point in <Offset>[
        Offset(size.width * (.18 + drift), size.height * y),
        Offset(size.width * (.82 - drift), size.height * (y - .035)),
      ]) {
        canvas.drawCircle(point, size.width * .060, Paint()
          ..color = _accent.withValues(alpha: .18)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));
        canvas.drawCircle(point, size.width * .018,
          Paint()..color = Colors.white.withValues(alpha: .52));
      }
    }
  }

  void _paintRoseBloom(Canvas canvas, Size size) {
    final t = phase * math.pi * 2;
    final center = Offset(size.width * .50, size.height * .16);
    for (var i = 0; i < 7; i++) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(i * math.pi * 2 / 7 + math.sin(t) * .08);
      final petal = Rect.fromCenter(center: Offset(0, -size.height * .026),
          width: size.width * .065, height: size.height * .080);
      canvas.drawOval(petal, Paint()..color = _accent.withValues(alpha: .18)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
      canvas.drawOval(petal, Paint()..color = _accent.withValues(alpha: .64));
      canvas.restore();
    }
    canvas.drawCircle(center, size.width * (.016 + .004 * math.sin(t).abs()),
      Paint()..color = const Color(0xFFFFF1B5).withValues(alpha: .92));
  }

  void _paintStarPulse(Canvas canvas, Size size) {
    final t = phase * math.pi * 2;
    final center = Offset(size.width * .50, size.height * .16);
    for (var i = 0; i < 3; i++) {
      final angle = t * .3 + i * math.pi * 2 / 3;
      final point = center + Offset(math.cos(angle), math.sin(angle)) * size.width * .075;
      final radius = size.width * (.022 + .008 * ((math.sin(t + i) + 1) / 2));
      final star = Path()
        ..moveTo(point.dx, point.dy - radius)
        ..lineTo(point.dx + radius * .35, point.dy - radius * .35)
        ..lineTo(point.dx + radius, point.dy)
        ..lineTo(point.dx + radius * .35, point.dy + radius * .35)
        ..lineTo(point.dx, point.dy + radius)
        ..lineTo(point.dx - radius * .35, point.dy + radius * .35)
        ..lineTo(point.dx - radius, point.dy)
        ..lineTo(point.dx - radius * .35, point.dy - radius * .35)
        ..close();
      canvas.drawCircle(point, radius * 2.4, Paint()
        ..color = _accent.withValues(alpha: .2)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
      canvas.drawPath(star, Paint()..color = Colors.white.withValues(alpha: .8));
    }
  }

  void _paintFlowerOrbit(Canvas canvas, Size size) {
    final t = phase * math.pi * 2;
    final center = Offset(size.width * .50, size.height * .16);
    final orbit = size.width * (.06 + .01 * math.sin(t));
    for (var i = 0; i < 6; i++) {
      final angle = i * math.pi * 2 / 6 + t * .12;
      final point = center + Offset(math.cos(angle), math.sin(angle)) * orbit;
      canvas.save();
      canvas.translate(point.dx, point.dy);
      canvas.rotate(angle + math.pi / 2);
      final petal = Rect.fromCenter(center: Offset.zero,
          width: size.width * .024, height: size.height * .048);
      canvas.drawOval(petal, Paint()..color = _accent.withValues(alpha: .2)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
      canvas.drawOval(petal, Paint()..color = _accent.withValues(alpha: .7));
      canvas.restore();
    }
    canvas.drawCircle(center, size.width * .014,
      Paint()..color = Colors.white.withValues(alpha: .8));
  }

  void _paintNatureGlow(Canvas canvas, Size size) {
    final t = phase * math.pi * 2;
    final center = Offset(size.width * .50, size.height * .18);
    for (var i = 0; i < 4; i++) {
      final side = i.isEven ? -1.0 : 1.0;
      final point = center + Offset(side * size.width * (.045 + .012 * (i ~/ 2)),
          math.sin(t + i) * size.height * .018);
      canvas.save();
      canvas.translate(point.dx, point.dy);
      canvas.rotate(side * (.42 + .1 * math.sin(t + i)));
      final leaf = Path()
        ..moveTo(0, 0)
        ..quadraticBezierTo(size.width * side * .07, -size.height * .055,
            size.width * side * .105, 0)
        ..quadraticBezierTo(size.width * side * .045, size.height * .045, 0, 0)
        ..close();
      canvas.drawPath(leaf, Paint()..color = _accent.withValues(alpha: .18)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
      canvas.drawPath(leaf, Paint()..color = _accent.withValues(alpha: .58));
      canvas.restore();
    }
    final dew = center + Offset(0, size.height * .045);
    canvas.drawCircle(dew, size.width * .026, Paint()
      ..color = const Color(0xFFD2FFE1).withValues(alpha: .36)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));
    canvas.drawCircle(dew, size.width * .010,
      Paint()..color = Colors.white.withValues(alpha: .82));
  }

  void _paintPetalGlow(Canvas canvas, Size size) {
    final t = phase * math.pi * 2;
    final center = Offset(size.width * .50, size.height * .17);
    for (var i = 0; i < 5; i++) {
      final a = t * .35 + i * math.pi * 2 / 5;
      final distance = size.width * (.07 + .01 * math.sin(t + i));
      final p = center + Offset(math.cos(a), math.sin(a)) * distance;
      canvas.drawCircle(p, size.width * (.012 + .004 * ((math.sin(t * 2 + i) + 1) / 2)),
        Paint()..color = _accent.withValues(alpha: .34)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5));
    }
  }

  void _paintSparkles(Canvas canvas, Size size, {required int count}) {
    final t = phase * math.pi * 2;
    for (var i = 0; i < count; i++) {
      final a = i * 2.399963 + phase * .7;
      final radius = size.width * (.34 + .06 * math.sin(t + i));
      final center = Offset(size.width / 2, size.height / 2);
      final p = center + Offset(math.cos(a), math.sin(a)) * radius;
      final alpha = (.12 + .38 * ((math.sin(t * 2 + i) + 1) / 2)).clamp(.12, .50).toDouble();
      final r = size.width * (.010 + .006 * ((math.sin(t + i) + 1) / 2));
      canvas.drawCircle(p, r * 2.1, Paint()..color = _accent.withValues(alpha: alpha * .42)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
      final diamond = Path()
        ..moveTo(p.dx, p.dy - r * 1.6)
        ..lineTo(p.dx + r * .65, p.dy)
        ..lineTo(p.dx, p.dy + r * 1.6)
        ..lineTo(p.dx - r * .65, p.dy)
        ..close();
      canvas.drawPath(diamond, Paint()..color = _accent.withValues(alpha: alpha));
      canvas.drawCircle(p, r * .30,
        Paint()..color = Colors.white.withValues(alpha: alpha * .85));
    }
  }

  @override
  bool shouldRepaint(covariant _FrameElementPainter oldDelegate) =>
      oldDelegate.styleId != styleId || oldDelegate.phase != phase;
}

class _ButterflyPalette {
  const _ButterflyPalette({
    required this.light,
    required this.accent,
    required this.deep,
  });

  final Color light;
  final Color accent;
  final Color deep;

  static _ButterflyPalette forStyle(String? styleId) => switch (styleId) {
        'frame_golden_butterfly_queen' => const _ButterflyPalette(
            light: Color(0xFFFFF5BB),
            accent: Color(0xFFFFB52E),
            deep: Color(0xFF9B4C05),
          ),
        'frame_purple_dream_butterfly' => const _ButterflyPalette(
            light: Color(0xFFF8D6FF),
            accent: Color(0xFFC15AFF),
            deep: Color(0xFF5A22C0),
          ),
        _ => const _ButterflyPalette(
            light: Color(0xFFC7F8FF),
            accent: Color(0xFF36B6FF),
            deep: Color(0xFF344CEB),
          ),
      };
}

/// Static jewelry and ring work: separated from the animated motif so the
/// frame body never rotates or shakes while the butterfly wings are moving.
class _ButterflyFrameBasePainter extends CustomPainter {
  const _ButterflyFrameBasePainter(this.styleId);

  final String? styleId;

  @override
  void paint(Canvas canvas, Size size) {
    final palette = _ButterflyPalette.forStyle(styleId);
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide * .385;
    final ringRect = Rect.fromCircle(center: center, radius: radius);

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.shortestSide * .055
        ..color = palette.accent.withValues(alpha: .24)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.shortestSide * .030
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[palette.light, palette.accent, palette.deep, palette.light],
        ).createShader(ringRect),
    );
    canvas.drawCircle(
      center,
      radius - size.shortestSide * .025,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.shortestSide * .007
        ..color = palette.light.withValues(alpha: .88),
    );

    final flourish = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.shortestSide * .012
      ..strokeCap = StrokeCap.round
      ..color = palette.accent.withValues(alpha: .9);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius * 1.10),
      math.pi * 1.05,
      math.pi * .31,
      false,
      flourish,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius * 1.10),
      -math.pi * .26,
      math.pi * .31,
      false,
      flourish,
    );

    _drawDiamond(
      canvas,
      Offset(center.dx, center.dy - radius),
      size.shortestSide * .072,
      palette,
    );
    _drawDiamond(
      canvas,
      Offset(center.dx, center.dy + radius),
      size.shortestSide * .072,
      palette,
    );

    for (var i = 0; i < 8; i++) {
      final angle = i * math.pi / 4;
      final point = center +
          Offset(math.cos(angle), math.sin(angle)) * (radius * 1.045);
      canvas.drawCircle(
        point,
        size.shortestSide * .012,
        Paint()..color = palette.light.withValues(alpha: .88),
      );
    }
  }

  void _drawDiamond(
    Canvas canvas,
    Offset center,
    double length,
    _ButterflyPalette palette,
  ) {
    final path = Path()
      ..moveTo(center.dx, center.dy - length)
      ..lineTo(center.dx + length * .58, center.dy)
      ..lineTo(center.dx, center.dy + length)
      ..lineTo(center.dx - length * .58, center.dy)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          colors: <Color>[palette.light, palette.accent, palette.deep],
        ).createShader(
          Rect.fromCenter(center: center, width: length * 1.2, height: length * 2),
        ),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = length * .08
        ..color = Colors.white.withValues(alpha: .8),
    );
  }

  @override
  bool shouldRepaint(covariant _ButterflyFrameBasePainter oldDelegate) =>
      oldDelegate.styleId != styleId;
}

/// Only the butterfly wings, the orbiting small butterfly and sparkles animate.
class _ButterflyFlightPainter extends CustomPainter {
  const _ButterflyFlightPainter({
    required this.styleId,
    required this.phase,
  });

  final String? styleId;
  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final palette = _ButterflyPalette.forStyle(styleId);
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide * .385;
    final cycle = phase * math.pi * 2;

    // Large butterfly rests on the upper-left edge; its wings flap twice
    // during the two-second cycle while its body remains close to stationary.
    final mainAnchor = center +
        Offset(
          math.cos(-2.28) * radius * 1.055,
          math.sin(-2.28) * radius * 1.055 +
              math.sin(cycle) * size.shortestSide * .006,
        );
    final flap = .22 + .78 * ((math.sin(cycle * 2) + 1) / 2);
    _drawButterfly(canvas, mainAnchor, size.shortestSide * .205, flap, palette);

    // A smaller butterfly flies a complete circular path around the frame.
    final flyAngle = -math.pi / 2 + cycle;
    final flyingAnchor = center +
        Offset(
          math.cos(flyAngle) * radius * 1.18,
          math.sin(flyAngle) * radius * 1.18,
        );
    final smallFlap = .28 + .72 * ((math.sin(cycle * 2 + .7) + 1) / 2);
    _drawButterfly(
      canvas,
      flyingAnchor,
      size.shortestSide * .075,
      smallFlap,
      palette,
    );

    // Blurred light beads orbit the ring instead of crossing hairline flashes.
    for (var i = 0; i < 6; i++) {
      final angle = cycle * .4 + i * math.pi / 3;
      final point = center + Offset(math.cos(angle), math.sin(angle)) * radius * 1.13;
      final alpha = .20 + .48 * ((math.sin(cycle * 2 + i) + 1) / 2);
      final glowRadius = size.shortestSide * .018;
      canvas.drawCircle(point, glowRadius * 2.1, Paint()
        ..color = palette.light.withValues(alpha: alpha * .42)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
      final diamond = Path()
        ..moveTo(point.dx, point.dy - glowRadius)
        ..lineTo(point.dx + glowRadius * .58, point.dy)
        ..lineTo(point.dx, point.dy + glowRadius)
        ..lineTo(point.dx - glowRadius * .58, point.dy)
        ..close();
      canvas.drawPath(diamond, Paint()..color = palette.light.withValues(alpha: alpha));
    }
  }

  void _drawButterfly(
    Canvas canvas,
    Offset center,
    double size,
    double flap,
    _ButterflyPalette palette,
  ) {
    final wingFill = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomRight,
        colors: <Color>[
          palette.light.withValues(alpha: .96),
          palette.accent.withValues(alpha: .91),
          palette.deep.withValues(alpha: .90),
        ],
      ).createShader(
        Rect.fromCenter(
          center: center,
          width: size * 1.45,
          height: size * 1.2,
        ),
      );
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size * .035
      ..color = Colors.white.withValues(alpha: .72);

    final wingPath = Path()
      ..moveTo(0, 0)
      ..cubicTo(size * .10, -size * .47, size * .63, -size * .42,
          size * .52, -size * .025)
      ..cubicTo(size * .46, size * .24, size * .15, size * .22, 0, size * .09)
      ..close();
    final lowerWingPath = Path()
      ..moveTo(0, size * .045)
      ..cubicTo(size * .18, size * .02, size * .40, size * .24,
          size * .20, size * .34)
      ..cubicTo(size * .08, size * .35, size * .02, size * .20, 0, size * .12)
      ..close();

    for (final direction in <double>[-1, 1]) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(direction * (1 - flap) * .48);
      canvas.scale(direction * flap, 1);
      canvas.drawPath(wingPath, wingFill);
      canvas.drawPath(wingPath, outline);
      canvas.drawPath(lowerWingPath, wingFill);
      canvas.drawPath(lowerWingPath, outline);
      canvas.restore();
    }

    final body = Paint()..color = palette.deep;
    canvas.drawOval(
      Rect.fromCenter(
        center: center + Offset(0, size * .055),
        width: size * .075,
        height: size * .42,
      ),
      body,
    );
    final antenna = Paint()
      ..color = palette.light
      ..strokeWidth = size * .022
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final antennaPath = Path()
      ..moveTo(center.dx, center.dy - size * .12)
      ..quadraticBezierTo(
        center.dx - size * .10,
        center.dy - size * .25,
        center.dx - size * .16,
        center.dy - size * .22,
      )
      ..moveTo(center.dx, center.dy - size * .12)
      ..quadraticBezierTo(
        center.dx + size * .10,
        center.dy - size * .25,
        center.dx + size * .16,
        center.dy - size * .22,
      );
    canvas.drawPath(antennaPath, antenna);
  }

  @override
  bool shouldRepaint(covariant _ButterflyFlightPainter oldDelegate) =>
      oldDelegate.styleId != styleId || oldDelegate.phase != phase;
}

class _FrameTheme {
  const _FrameTheme(this.colors, this.motif);
  final List<Color> colors;
  final String motif;
}

_FrameTheme _themeFor(String? styleId, int level) => switch (styleId) {
      'frame_blue_magic_butterfly' => const _FrameTheme(
          <Color>[Color(0xFFB9F7FF), Color(0xFF27A8FF), Color(0xFF384FEA)],
          'butterfly',
        ),
      'frame_golden_butterfly_queen' => const _FrameTheme(
          <Color>[Color(0xFFFFF3B0), Color(0xFFFFB11B), Color(0xFFBA6509)],
          'butterfly',
        ),
      'frame_purple_dream_butterfly' => const _FrameTheme(
          <Color>[Color(0xFFF7C9FF), Color(0xFFB84DFF), Color(0xFF5520BD)],
          'butterfly',
        ),
      'frame_golden_crown' => const _FrameTheme(
          <Color>[Color(0xFFFFF3B0), Color(0xFFFFB11B), Color(0xFFE46A15)],
          'crown',
        ),
      'frame_pink_heart' => const _FrameTheme(
          <Color>[Color(0xFFFFB7F4), Color(0xFFFF4FA8), Color(0xFF8C48FF)],
          'heart',
        ),
      'frame_blue_butterfly' => const _FrameTheme(
          <Color>[Color(0xFFC8F6FF), Color(0xFF39A7FF), Color(0xFF456BFF)],
          'butterfly',
        ),
      'frame_red_rose' => const _FrameTheme(
          <Color>[Color(0xFFFFC4C4), Color(0xFFFF4E56), Color(0xFF9A1624)],
          'rose',
        ),
      'frame_purple_star' => const _FrameTheme(
          <Color>[Color(0xFFE4C7FF), Color(0xFF9B58FF), Color(0xFF5321B9)],
          'star',
        ),
      'frame_golden_flower' => const _FrameTheme(
          <Color>[Color(0xFFFFF0B4), Color(0xFFFFC34E), Color(0xFFC98118)],
          'flower',
        ),
      'frame_pink_blossom' => const _FrameTheme(
          <Color>[Color(0xFFFFD3E8), Color(0xFFFF7DB6), Color(0xFFFFB7D4)],
          'blossom',
        ),
      'frame_blue_angel_crown' => const _FrameTheme(
          <Color>[Color(0xFFE5FBFF), Color(0xFF72D8FF), Color(0xFF4588FF)],
          'angel',
        ),
      'frame_red_black_royal_wings' => const _FrameTheme(
          <Color>[Color(0xFFFFD36E), Color(0xFFFF3636), Color(0xFF4B1116)],
          'royal_wings',
        ),
      'frame_purple_butterfly' => const _FrameTheme(
          <Color>[Color(0xFFF0D5FF), Color(0xFFB956FF), Color(0xFF6131C6)],
          'butterfly',
        ),
      'frame_royal_love' => const _FrameTheme(
          <Color>[Color(0xFFFFE59A), Color(0xFFFF4B6A), Color(0xFFFF9D2E)],
          'royal_love',
        ),
      'frame_green_nature' => const _FrameTheme(
          <Color>[Color(0xFF8DFFB0), Color(0xFF2FBF71), Color(0xFF0B6B3A)],
          'nature',
        ),
      'frame_neon_butterfly' => const _FrameTheme(
          <Color>[Color(0xFFB8FFFF), Color(0xFF38DFFF), Color(0xFF873BFF)],
          'butterfly',
        ),
      'frame_royal' => const _FrameTheme(
          <Color>[Color(0xFFFFE49B), Color(0xFFCC542E), Color(0xFFFFC95C)],
          'ring',
        ),
      'frame_sapphire' => const _FrameTheme(
          <Color>[Color(0xFFB8F4FF), Color(0xFF397BFF), Color(0xFF62D9FF)],
          'ring',
        ),
      'frame_phoenix' => const _FrameTheme(
          <Color>[Color(0xFFFFD37A), Color(0xFFE33F65), Color(0xFFFF8B40)],
          'ring',
        ),
      'frame_king' => const _FrameTheme(
          <Color>[Color(0xFFFFF0A6), Color(0xFFFF9F24), Color(0xFFDB62FF)],
          'ring',
        ),
      _ => level >= 18
          ? const _FrameTheme(
              <Color>[Color(0xFFFFF2B0), Color(0xFFFFA52E), Color(0xFFFFE59A)],
              'ring',
            )
          : level >= 12
              ? const _FrameTheme(
                  <Color>[Color(0xFFFFE8A3), Color(0xFFB87333), Color(0xFFFFD36A)],
                  'ring',
                )
              : const _FrameTheme(
                  <Color>[Color(0xFFB8A1FF), Color(0xFF55D9FF), Color(0xFFFFD36A)],
                  'ring',
                ),
    };

class _VipRingPainter extends CustomPainter {
  const _VipRingPainter(this.progress, this.level, this.styleId);
  final double progress;
  final int level;
  final String? styleId;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide / 2 - 3;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final theme = _themeFor(styleId, level);
    final colors = theme.colors;
    final phase = progress * math.pi * 2;

    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..color = colors.first.withValues(alpha: .22)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
    canvas.drawCircle(center, radius - 1, glow);

    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.7
      ..shader = SweepGradient(
        transform: GradientRotation(phase),
        colors: <Color>[
          colors.first.withValues(alpha: .2),
          colors.first,
          colors[1],
          colors.last,
          colors.first.withValues(alpha: .2),
        ],
        stops: const <double>[0, .22, .5, .78, 1],
      ).createShader(rect);
    canvas.drawCircle(center, radius - 2, ring);

    final detail = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = colors.first.withValues(alpha: .85);
    canvas.drawCircle(center, radius - 5, detail);

    _drawMovingSparkles(canvas, center, radius, colors.first, phase);

    switch (theme.motif) {
      case 'crown':
        _drawCrown(canvas, center, radius, colors, phase);
        break;
      case 'heart':
        _drawHearts(canvas, center, radius, colors, phase);
        break;
      case 'butterfly':
        _drawButterflies(canvas, center, radius, colors, phase);
        break;
      case 'rose':
        _drawRoses(canvas, center, radius, colors, phase);
        break;
      case 'star':
        _drawStars(canvas, center, radius, colors, phase);
        break;
      case 'flower':
        _drawFlowers(canvas, center, radius, colors, phase);
        break;
      case 'blossom':
        _drawBlossoms(canvas, center, radius, colors, progress);
        break;
      case 'angel':
        _drawAngel(canvas, center, radius, colors, phase);
        break;
      case 'royal_wings':
        _drawRoyalWings(canvas, center, radius, colors, phase);
        break;
      case 'royal_love':
        _drawRoyalLove(canvas, center, radius, colors, phase);
        break;
      case 'nature':
        _drawNature(canvas, center, radius, colors, phase);
        break;
      default:
        break;
    }
  }

  void _drawMovingSparkles(
    Canvas canvas,
    Offset center,
    double radius,
    Color color,
    double phase,
  ) {
    final paint = Paint()..color = color;
    for (var i = 0; i < 6; i++) {
      final a = phase + i * math.pi / 3;
      final p = Offset(
        center.dx + math.cos(a) * (radius - 2),
        center.dy + math.sin(a) * (radius - 2),
      );
      final pulse = 1.2 + (math.sin(a * 2) + 1) * .7;
      _drawSparkle(canvas, p, pulse, paint);
    }
  }

  void _drawCrown(
    Canvas canvas,
    Offset center,
    double radius,
    List<Color> colors,
    double phase,
  ) {
    // A2: the crown used to sit at the TOP of the ring only, adding to
    // the top-heavy look. Draw its twin at the bottom too, flipped so
    // both crowns point outward from the ring.
    final w = radius * .9;
    final pulse = 1 + math.sin(phase) * .05;
    for (final below in <bool>[false, true]) {
      final y = below ? center.dy + radius + 4 : center.dy - radius - 4;
      canvas.save();
      canvas.translate(center.dx, y);
      canvas.scale(pulse, below ? -pulse : pulse);
      final path = Path()
        ..moveTo(-w / 2, 8)
        ..lineTo(-w * .35, -2)
        ..lineTo(-w * .1, 5)
        ..lineTo(0, -8)
        ..lineTo(w * .1, 5)
        ..lineTo(w * .35, -2)
        ..lineTo(w / 2, 8)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..shader = LinearGradient(colors: colors).createShader(
            Rect.fromLTWH(-w / 2, -8, w, 18),
          ),
      );
      canvas.restore();
    }
  }

  void _drawHearts(
    Canvas canvas,
    Offset center,
    double radius,
    List<Color> colors,
    double phase,
  ) {
    for (var i = 0; i < 4; i++) {
      final a = -math.pi / 4 + i * math.pi / 2;
      final p = Offset(
        center.dx + math.cos(a) * (radius + 1),
        center.dy + math.sin(a) * (radius + 1),
      );
      final s = 3.5 + (math.sin(phase + i) + 1) * 1.2;
      _drawHeart(canvas, p, s, Paint()..color = colors[1]);
    }
  }

  void _drawButterflies(
    Canvas canvas,
    Offset center,
    double radius,
    List<Color> colors,
    double phase,
  ) {
    final flap = .55 + .45 * ((math.sin(phase * 2) + 1) / 2);
    for (final a in <double>[-2.45, -.7, .9, 2.4]) {
      final p = Offset(
        center.dx + math.cos(a) * (radius + 1),
        center.dy + math.sin(a) * (radius + 1),
      );
      _drawButterfly(canvas, p, 5.2, flap, colors[1]);
    }
  }

  void _drawRoses(
    Canvas canvas,
    Offset center,
    double radius,
    List<Color> colors,
    double phase,
  ) {
    for (final a in <double>[-2.4, -.9, .8, 2.25]) {
      final p = Offset(
        center.dx + math.cos(a) * radius,
        center.dy + math.sin(a) * radius,
      );
      _drawFlower(canvas, p, 5.3, colors[1], phase + a);
    }
  }

  void _drawStars(
    Canvas canvas,
    Offset center,
    double radius,
    List<Color> colors,
    double phase,
  ) {
    for (var i = 0; i < 5; i++) {
      final a = phase * .35 + i * math.pi * 2 / 5;
      final p = Offset(
        center.dx + math.cos(a) * radius,
        center.dy + math.sin(a) * radius,
      );
      _drawStar(canvas, p, 5.4, colors[i.isEven ? 0 : 1], a);
    }
  }

  void _drawFlowers(
    Canvas canvas,
    Offset center,
    double radius,
    List<Color> colors,
    double phase,
  ) {
    for (var i = 0; i < 5; i++) {
      final a = i * math.pi * 2 / 5;
      final p = Offset(
        center.dx + math.cos(a) * radius,
        center.dy + math.sin(a) * radius,
      );
      _drawFlower(canvas, p, 5.4, colors[1], phase + a);
    }
  }

  void _drawBlossoms(
    Canvas canvas,
    Offset center,
    double radius,
    List<Color> colors,
    double progress,
  ) {
    final paint = Paint()..color = colors[1].withValues(alpha: .9);
    for (var i = 0; i < 7; i++) {
      final t = (progress + i / 7) % 1;
      final x = center.dx - radius + ((i * 17) % 100) / 100 * radius * 2;
      final y = center.dy - radius + t * radius * 2;
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(t * math.pi * 2);
      canvas.drawOval(
        const Rect.fromLTWH(-2.8, -1.5, 5.6, 3),
        paint,
      );
      canvas.restore();
    }
  }

  void _drawAngel(
    Canvas canvas,
    Offset center,
    double radius,
    List<Color> colors,
    double phase,
  ) {
    final flap = 2 + math.sin(phase * 2) * 2;
    _drawWing(canvas, Offset(center.dx - radius * .72, center.dy), -1, flap, colors[1]);
    _drawWing(canvas, Offset(center.dx + radius * .72, center.dy), 1, flap, colors[1]);
    _drawCrown(canvas, center, radius, colors, phase);
  }

  void _drawRoyalWings(
    Canvas canvas,
    Offset center,
    double radius,
    List<Color> colors,
    double phase,
  ) {
    final flap = 3 + math.sin(phase * 2) * 1.5;
    _drawWing(canvas, Offset(center.dx - radius * .72, center.dy), -1, flap, colors[1]);
    _drawWing(canvas, Offset(center.dx + radius * .72, center.dy), 1, flap, colors[1]);
    final paint = Paint()..color = colors[0];
    _drawSparkle(canvas, Offset(center.dx, center.dy - radius - 2), 3.5, paint);
  }

  void _drawRoyalLove(
    Canvas canvas,
    Offset center,
    double radius,
    List<Color> colors,
    double phase,
  ) {
    _drawHearts(canvas, center, radius, colors, phase);
    _drawCrown(canvas, center, radius, colors, phase);
  }

  void _drawNature(
    Canvas canvas,
    Offset center,
    double radius,
    List<Color> colors,
    double phase,
  ) {
    for (var i = 0; i < 7; i++) {
      final a = -2.7 + i * .9 + math.sin(phase + i) * .08;
      final p = Offset(
        center.dx + math.cos(a) * radius,
        center.dy + math.sin(a) * radius,
      );
      _drawLeaf(canvas, p, a, colors[1]);
    }
  }

  void _drawSparkle(Canvas canvas, Offset p, double size, Paint paint) {
    final path = Path()
      ..moveTo(p.dx, p.dy - size)
      ..lineTo(p.dx + size * .28, p.dy - size * .28)
      ..lineTo(p.dx + size, p.dy)
      ..lineTo(p.dx + size * .28, p.dy + size * .28)
      ..lineTo(p.dx, p.dy + size)
      ..lineTo(p.dx - size * .28, p.dy + size * .28)
      ..lineTo(p.dx - size, p.dy)
      ..lineTo(p.dx - size * .28, p.dy - size * .28)
      ..close();
    canvas.drawPath(path, paint);
  }

  void _drawHeart(Canvas canvas, Offset p, double size, Paint paint) {
    final path = Path()
      ..moveTo(p.dx, p.dy + size * .8)
      ..cubicTo(
        p.dx - size * 1.4,
        p.dy,
        p.dx - size,
        p.dy - size,
        p.dx,
        p.dy - size * .25,
      )
      ..cubicTo(
        p.dx + size,
        p.dy - size,
        p.dx + size * 1.4,
        p.dy,
        p.dx,
        p.dy + size * .8,
      )
      ..close();
    canvas.drawPath(path, paint);
  }

  void _drawButterfly(
    Canvas canvas,
    Offset p,
    double size,
    double flap,
    Color color,
  ) {
    final paint = Paint()..color = color.withValues(alpha: .92);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(p.dx - size * .45, p.dy),
        width: size * flap,
        height: size,
      ),
      paint,
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(p.dx + size * .45, p.dy),
        width: size * flap,
        height: size,
      ),
      paint,
    );
    canvas.drawCircle(p, size * .12, Paint()..color = Colors.white70);
  }

  void _drawFlower(
    Canvas canvas,
    Offset p,
    double size,
    Color color,
    double rotation,
  ) {
    canvas.save();
    canvas.translate(p.dx, p.dy);
    canvas.rotate(rotation);
    final petal = Paint()..color = color.withValues(alpha: .9);
    for (var i = 0; i < 5; i++) {
      canvas.save();
      canvas.rotate(i * math.pi * 2 / 5);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(0, -size * .42),
          width: size * .45,
          height: size * .9,
        ),
        petal,
      );
      canvas.restore();
    }
    canvas.drawCircle(Offset.zero, size * .18, Paint()..color = Colors.white70);
    canvas.restore();
  }

  void _drawStar(
    Canvas canvas,
    Offset p,
    double radius,
    Color color,
    double rotation,
  ) {
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final r = i.isEven ? radius : radius * .42;
      final a = rotation - math.pi / 2 + i * math.pi / 5;
      final point = Offset(
        p.dx + math.cos(a) * r,
        p.dy + math.sin(a) * r,
      );
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    path.close();
    canvas.drawPath(path, Paint()..color = color);
  }

  void _drawWing(
    Canvas canvas,
    Offset p,
    double direction,
    double flap,
    Color color,
  ) {
    final path = Path()
      ..moveTo(p.dx, p.dy)
      ..quadraticBezierTo(
        p.dx + direction * (12 + flap),
        p.dy - 10,
        p.dx + direction * (18 + flap),
        p.dy - 2,
      )
      ..quadraticBezierTo(
        p.dx + direction * 12,
        p.dy + 5,
        p.dx,
        p.dy + 3,
      )
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: .82)
        ..style = PaintingStyle.fill,
    );
  }

  void _drawLeaf(
    Canvas canvas,
    Offset p,
    double angle,
    Color color,
  ) {
    canvas.save();
    canvas.translate(p.dx, p.dy);
    canvas.rotate(angle);
    canvas.drawOval(
      const Rect.fromLTWH(-4.5, -2.4, 9, 4.8),
      Paint()..color = color.withValues(alpha: .9),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _VipRingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.level != level ||
      oldDelegate.styleId != styleId;
}

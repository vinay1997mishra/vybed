import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Jeevant (alive) gift show pieces (Mr. Wrong, 2026-12-17): big gift,
/// flower/coin rain, small counting strip, big-win orb. Light particle
/// count so a low-end phone stays smooth. Dark purple-gold look.
class JeevantRain extends StatelessWidget {
  const JeevantRain({super.key, required this.progress, this.seed = 7});

  final double progress;
  final int seed;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        size: Size.infinite,
        painter: _RainPainter(progress: progress, seed: seed),
      ),
    );
  }
}

class _RainPainter extends CustomPainter {
  _RainPainter({required this.progress, required this.seed});

  final double progress;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(seed);
    const count = 34;
    for (var i = 0; i < count; i++) {
      final x0 = rnd.nextDouble();
      final speed = 0.55 + rnd.nextDouble() * 0.7;
      final sway = rnd.nextDouble() * math.pi * 2;
      final r = 3.0 + rnd.nextDouble() * 5.0;
      final kind = i % 3;
      final t = (progress * speed + rnd.nextDouble() * 0.25).clamp(0.0, 1.0);
      final x = x0 * size.width + math.sin(sway + t * 6) * 14;
      final y = -20 + t * (size.height * 0.72);
      final alpha = (1 - t).clamp(0.0, 1.0) * 0.95;
      if (alpha <= 0.02) continue;
      if (kind == 0) {
        // gold coin
        canvas.drawCircle(
          Offset(x, y),
          r,
          Paint()..color = const Color(0xFFFFD45A).withValues(alpha: alpha),
        );
        canvas.drawCircle(
          Offset(x, y),
          r * 0.55,
          Paint()..color = const Color(0xFFFFF3C4).withValues(alpha: alpha),
        );
      } else if (kind == 1) {
        // pink petal
        canvas.save();
        canvas.translate(x, y);
        canvas.rotate(sway + t * 4);
        canvas.drawOval(
          Rect.fromCenter(center: Offset.zero, width: r * 1.7, height: r),
          Paint()..color = const Color(0xFFFF8FC7).withValues(alpha: alpha),
        );
        canvas.restore();
      } else {
        // purple sparkle
        final p = Paint()
          ..color = const Color(0xFFC9A7FF).withValues(alpha: alpha)
          ..strokeWidth = 1.6;
        canvas.drawLine(Offset(x - r, y), Offset(x + r, y), p);
        canvas.drawLine(Offset(x, y - r), Offset(x, y + r), p);
      }
    }
  }

  @override
  bool shouldRepaint(_RainPainter old) =>
      old.progress != progress || old.seed != seed;
}

/// Small counting strip: sender DP, sender -> receiver, gift name,
/// xN with tick, red +coins pill. Milestone turns gold.
class JeevantCountingStrip extends StatelessWidget {
  const JeevantCountingStrip({
    super.key,
    required this.senderName,
    required this.receiverName,
    required this.giftName,
    required this.count,
    required this.coins,
    this.senderAvatar,
  });

  final String senderName;
  final String receiverName;
  final String giftName;
  final int count;
  final int coins;
  final ImageProvider? senderAvatar;

  static const milestones = <int>{
    30,
    50,
    75,
    100,
    125,
    150,
    200,
    250,
    300,
    350,
    400,
    500,
    600,
    700,
  };

  @override
  Widget build(BuildContext context) {
    final milestone = milestones.contains(count);
    return Container(
      key: const Key('jeevant-counting-strip'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: milestone
              ? const [Color(0xF2B8860B), Color(0xF2FFD45A)]
              : const [Color(0xE61A0B2E), Color(0xE63B1454)],
        ),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: milestone ? Colors.white : const Color(0xFFFFD45A),
          width: milestone ? 1.6 : 1,
        ),
        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 10)],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            radius: 15,
            backgroundColor: const Color(0xFF241038),
            backgroundImage: senderAvatar,
            child: senderAvatar == null
                ? const Icon(
                    Icons.person_rounded,
                    size: 17,
                    color: Colors.white,
                  )
                : null,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              '$senderName → $receiverName · $giftName',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: milestone ? const Color(0xFF241038) : Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 13,
              ),
            ),
          ),
          const SizedBox(width: 8),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            transitionBuilder: (child, anim) => ScaleTransition(
              scale: Tween<double>(begin: 1.45, end: 1).animate(anim),
              child: FadeTransition(opacity: anim, child: child),
            ),
            child: Text(
              'x$count',
              key: ValueKey<int>(count),
              style: TextStyle(
                color: milestone
                    ? const Color(0xFF8B0000)
                    : const Color(0xFFFFD45A),
                fontWeight: FontWeight.w900,
                fontSize: 17,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xFFE53935),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '+$coins',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Big-win orb, only above 5x. Crystal-ball style with ribbon coins.
class JeevantWinOrb extends StatelessWidget {
  const JeevantWinOrb({
    super.key,
    required this.multiplier,
    required this.winCoins,
    required this.progress,
  });

  final int multiplier;
  final int winCoins;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final size =
        MediaQuery.sizeOf(context).width *
        (multiplier >= 100
            ? 0.66
            : multiplier >= 25
            ? 0.58
            : 0.5);
    final pop = Curves.easeOutBack.transform(progress.clamp(0.0, 1.0));
    final colors = multiplier >= 100
        ? const [Color(0xFFFFD45A), Color(0xFFFF7A18)]
        : multiplier >= 25
        ? const [Color(0xFFC9A7FF), Color(0xFF7B2FF7)]
        : const [Color(0xFF8FE3FF), Color(0xFF2D7FF9)];
    return IgnorePointer(
      child: Transform.scale(
        scale: 0.4 + 0.6 * pop,
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: CustomPaint(painter: _RibbonPainter(colors: colors)),
              ),
              Container(
                width: size * 0.72,
                height: size * 0.72,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    center: const Alignment(-0.35, -0.4),
                    colors: [
                      Colors.white.withValues(alpha: 0.95),
                      colors[0].withValues(alpha: 0.85),
                      colors[1].withValues(alpha: 0.92),
                    ],
                    stops: const [0, 0.45, 1],
                  ),
                  border: Border.all(color: Colors.white, width: 2),
                  boxShadow: [
                    BoxShadow(
                      color: colors[1].withValues(alpha: 0.65),
                      blurRadius: 34,
                      spreadRadius: 4,
                    ),
                  ],
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (multiplier >= 100)
                      const Text(
                        'HIGHEST',
                        style: TextStyle(
                          color: Color(0xFF8B0000),
                          fontWeight: FontWeight.w900,
                          letterSpacing: 2,
                          fontSize: 13,
                        ),
                      ),
                    Text(
                      'x$multiplier',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: size * 0.2,
                        shadows: const [
                          Shadow(color: Colors.black54, blurRadius: 8),
                        ],
                      ),
                    ),
                    Text(
                      'WIN +$winCoins',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 15,
                        shadows: [Shadow(color: Colors.black54, blurRadius: 6)],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RibbonPainter extends CustomPainter {
  _RibbonPainter({required this.colors});

  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final rnd = math.Random(11);
    for (var i = 0; i < 22; i++) {
      final angle = rnd.nextDouble() * math.pi * 2;
      final dist = size.width * (0.38 + rnd.nextDouble() * 0.13);
      final p = center + Offset(math.cos(angle) * dist, math.sin(angle) * dist);
      canvas.drawCircle(
        p,
        4 + rnd.nextDouble() * 5,
        Paint()..color = const Color(0xFFFFD45A).withValues(alpha: 0.9),
      );
    }
    final arc = Paint()
      ..color = colors[0].withValues(alpha: 0.75)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: size.width * 0.44),
      0.4,
      2.2,
      false,
      arc,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: size.width * 0.44),
      3.6,
      2.0,
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(_RibbonPainter old) => old.colors != colors;
}

/// Designed fallback when a gift photo is missing: never blank, no emoji.
class JeevantGiftFallback extends StatelessWidget {
  const JeevantGiftFallback({
    super.key,
    required this.giftName,
    required this.size,
  });

  final String giftName;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          center: Alignment(-0.35, -0.4),
          colors: [Color(0xFFFFF3C4), Color(0xFFFF8FC7), Color(0xFF7B2FF7)],
          stops: [0, 0.5, 1],
        ),
        boxShadow: [
          BoxShadow(color: Color(0x88FF8FC7), blurRadius: 30, spreadRadius: 4),
        ],
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.card_giftcard_rounded,
            size: size * 0.34,
            color: Colors.white,
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              giftName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
                fontSize: size * 0.09,
                shadows: const [Shadow(color: Colors.black54, blurRadius: 6)],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Chat win card: one colourful card per sender+gift instead of a plain
/// gift line repeated for every send. Shows sender -> receiver, gift,
/// xN, and the Lucky win when there is one. No emoji.
class JeevantChatWinCard extends StatelessWidget {
  const JeevantChatWinCard({
    super.key,
    required this.senderName,
    required this.receiverName,
    required this.giftName,
    required this.count,
    this.winCoins = 0,
    this.multiplier = 0,
    this.highest = false,
  });

  final String senderName;
  final String receiverName;
  final String giftName;
  final int count;
  final int winCoins;
  final int multiplier;
  final bool highest;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('jeevant-chat-win-card'),
      constraints: const BoxConstraints(maxWidth: 300),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: winCoins > 0
              ? const [Color(0xFF3B1454), Color(0xFF7B2FF7), Color(0xFFB8860B)]
              : const [Color(0xFF241038), Color(0xFF3B1454)],
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFFD45A), width: 1),
        boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 8)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.card_giftcard_rounded,
                size: 18,
                color: Color(0xFFFFD45A),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '$senderName → $receiverName',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                    fontSize: 13,
                  ),
                ),
              ),
              if (highest) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE53935),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Text(
                    'HIGHEST',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: 9,
                      letterSpacing: 1,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 3),
          Text(
            winCoins > 0
                ? 'Won +$winCoins by sending $giftName x$count'
                      '${multiplier > 0 ? ' (${multiplier}x)' : ''}'
                : 'Sent $giftName x$count',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Color(0xFFFFF3C4),
              fontWeight: FontWeight.w800,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }
}

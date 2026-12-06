import 'package:material_ui/material_ui.dart';

/// Game remote (Vinay, 2026-12-03): the room's Game Center button used to
/// be a piano keyboard — he asked for a remote-like icon instead. It looks
/// like the 🎮 game controller: WHITE body, D-pad on the left, 4 action
/// buttons on the right in the emoji's colours (yellow / red / green /
/// blue). 2026-12-03: NO square box around it — the button IS the gamepad
/// shape itself ("square me hai... aisa nhi hai... pura wala hta diyo"),
/// with a 3D gradient + gloss + drop shadow. Tapping it still opens the
/// game panel, exactly like the piano button did.
class RoomGameRemoteLogo extends StatelessWidget {
  const RoomGameRemoteLogo({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      key: const Key('game-remote-logo'),
      width: size,
      height: size * 0.66,
      child: CustomPaint(
        painter: _GameRemotePainter(),
      ),
    );
  }
}

class _GameRemotePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    const dark = Color(0xFF222222);

    // Gamepad silhouette (🎮): wide top, two handles curving down.
    // No square/rect box — the shape itself is the button.
    final body = Path()
      ..moveTo(w * 0.07, h * 0.30)
      ..cubicTo(w * 0.08, h * 0.10, w * 0.20, h * 0.02, w * 0.32, h * 0.04)
      ..lineTo(w * 0.68, h * 0.04)
      ..cubicTo(w * 0.80, h * 0.02, w * 0.92, h * 0.10, w * 0.93, h * 0.30)
      ..cubicTo(w * 0.94, h * 0.48, w * 0.96, h * 0.62, w * 0.93, h * 0.82)
      ..cubicTo(w * 0.91, h * 0.96, w * 0.84, h * 1.00, w * 0.79, h * 0.94)
      ..cubicTo(w * 0.74, h * 0.88, w * 0.70, h * 0.72, w * 0.66, h * 0.66)
      ..cubicTo(w * 0.60, h * 0.58, w * 0.40, h * 0.58, w * 0.34, h * 0.66)
      ..cubicTo(w * 0.30, h * 0.72, w * 0.26, h * 0.88, w * 0.21, h * 0.94)
      ..cubicTo(w * 0.16, h * 1.00, w * 0.09, h * 0.96, w * 0.07, h * 0.82)
      ..cubicTo(w * 0.04, h * 0.62, w * 0.06, h * 0.48, w * 0.07, h * 0.30)
      ..close();

    // Soft drop shadow (3D lift).
    canvas.drawShadow(body, const Color(0x88000000), 4.0, false);

    // Body: white 3D gradient — light on top, light grey at the bottom.
    canvas.drawPath(
      body,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFFFFFFFF), Color(0xFFE7E7E7)],
        ).createShader(Offset.zero & size),
    );

    // Gloss highlight across the top.
    final gloss = Path()
      ..moveTo(w * 0.18, h * 0.18)
      ..quadraticBezierTo(w * 0.50, h * 0.07, w * 0.82, h * 0.18)
      ..quadraticBezierTo(w * 0.50, h * 0.13, w * 0.18, h * 0.18)
      ..close();
    canvas.drawPath(
      gloss,
      Paint()..color = Colors.white.withValues(alpha: 0.9),
    );

    // D-pad (left): a plus-shaped cross, dark on the white body.
    final dpadCenter = Offset(w * 0.24, h * 0.42);
    final dpadArm = w * 0.075;
    final dpadThick = w * 0.055;
    final dpadPaint = Paint()..color = dark;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: dpadCenter,
          width: dpadArm * 2,
          height: dpadThick,
        ),
        Radius.circular(dpadThick * 0.4),
      ),
      dpadPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: dpadCenter,
          width: dpadThick,
          height: dpadArm * 2,
        ),
        Radius.circular(dpadThick * 0.4),
      ),
      dpadPaint,
    );

    // 4 action buttons (right): the 🎮 emoji's colours —
    // top yellow, right red, bottom green, left blue.
    final btnCenter = Offset(w * 0.74, h * 0.42);
    final btnR = w * 0.062;
    final btnGap = w * 0.085;
    _draw3dButton(
      canvas,
      Offset(btnCenter.dx, btnCenter.dy - btnGap),
      btnR,
      const Color(0xFFFFC107),
    );
    _draw3dButton(
      canvas,
      Offset(btnCenter.dx + btnGap, btnCenter.dy),
      btnR,
      const Color(0xFFE53935),
    );
    _draw3dButton(
      canvas,
      Offset(btnCenter.dx, btnCenter.dy + btnGap),
      btnR,
      const Color(0xFF43A047),
    );
    _draw3dButton(
      canvas,
      Offset(btnCenter.dx - btnGap, btnCenter.dy),
      btnR,
      const Color(0xFF1E88E5),
    );

    // Centre: two tiny dots (start / select).
    final dotPaint = Paint()..color = dark.withValues(alpha: 0.6);
    canvas.drawCircle(Offset(w * 0.47, h * 0.38), w * 0.02, dotPaint);
    canvas.drawCircle(Offset(w * 0.53, h * 0.52), w * 0.02, dotPaint);
  }

  void _draw3dButton(Canvas canvas, Offset center, double r, Color color) {
    // Tiny shadow under the button, then a radial-shaded face with a
    // gloss dot — the button looks raised (3D).
    canvas.drawCircle(
      center + Offset(0, r * 0.14),
      r,
      Paint()..color = Colors.black.withValues(alpha: 0.25),
    );
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.35, -0.4),
          colors: <Color>[
            Color.lerp(color, Colors.white, 0.55)!,
            color,
            Color.lerp(color, Colors.black, 0.25)!,
          ],
          stops: const <double>[0, 0.55, 1],
        ).createShader(Rect.fromCircle(center: center, radius: r)),
    );
    canvas.drawCircle(
      center + Offset(-r * 0.3, -r * 0.35),
      r * 0.28,
      Paint()..color = Colors.white.withValues(alpha: 0.75),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class RoomGameKeyboardLogo extends StatelessWidget {
  const RoomGameKeyboardLogo({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      key: const Key('game-keyboard-logo'),
      width: size,
      height: size * 0.66,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFF050505),
          borderRadius: BorderRadius.circular(size * 0.16),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.88),
            width: 1.2,
          ),
          boxShadow: const <BoxShadow>[
            BoxShadow(
              color: Color(0x55FFFFFF),
              blurRadius: 8,
              spreadRadius: 0.5,
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(size * 0.13),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final whiteKeyWidth = constraints.maxWidth / 6;
              return Stack(
                children: <Widget>[
                  Row(
                    children: List<Widget>.generate(
                      6,
                      (index) => Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFFF5F5F3),
                            border: Border(
                              right: index == 5
                                  ? BorderSide.none
                                  : const BorderSide(
                                      color: Color(0xFF161616),
                                      width: 1,
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  for (final index in <int>[0, 1, 3, 4])
                    Positioned(
                      left: whiteKeyWidth * (index + 1) -
                          whiteKeyWidth * 0.19,
                      top: 0,
                      width: whiteKeyWidth * 0.38,
                      height: constraints.maxHeight * 0.60,
                      child: Container(
                        decoration: const BoxDecoration(
                          color: Color(0xFF080808),
                          borderRadius: BorderRadius.vertical(
                            bottom: Radius.circular(3),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class RoomStealthRocketLogo extends StatelessWidget {
  const RoomStealthRocketLogo({
    super.key,
    required this.size,
    this.level = 1,
  });

  final double size;
  final int level;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      key: const Key('realistic-black-rocket-logo'),
      width: size,
      height: size,
      child: Transform.rotate(
        angle: 0.42,
        child: CustomPaint(
          painter: _StealthRocketPainter(level: level),
          size: Size.square(size),
        ),
      ),
    );
  }
}

class _StealthRocketPainter extends CustomPainter {
  const _StealthRocketPainter({required this.level});

  final int level;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stage = level.clamp(1, 18).toInt();
    const bodyColors = <Color>[
      Color(0xFF61758D),
      Color(0xFF1768D2),
      Color(0xFF713BC0),
      Color(0xFF0A9479),
      Color(0xFFB8294B),
      Color(0xFF8B7CFF),
      Color(0xFFB52FB3),
      Color(0xFF078DAE),
      Color(0xFF5842C8),
      Color(0xFF50D8FF),
      // Lv.11-18 (Mr. Wrong, 2026-12-06: har level ka alag colour).
      Color(0xFFFFB300),
      Color(0xFFF4511E),
      Color(0xFF43A047),
      Color(0xFFEC407A),
      Color(0xFFC0CA33),
      Color(0xFF8D6E63),
      Color(0xFF66BB6A),
      Color(0xFFEF5350),
    ];
    const accentColors = <Color>[
      Color(0xFF57E9FF),
      Color(0xFF4BA8FF),
      Color(0xFFD06BFF),
      Color(0xFF62FFD1),
      Color(0xFFFF5B83),
      Color(0xFF50D8FF),
      Color(0xFFFF83E6),
      Color(0xFF54F4FF),
      Color(0xFFAFA0FF),
      Color(0xFFEAF5FF),
      // Lv.11-18 (Mr. Wrong, 2026-12-06: har level ka alag colour).
      Color(0xFFFFD54F),
      Color(0xFFFF8A65),
      Color(0xFF81C784),
      Color(0xFFF48FB1),
      Color(0xFFDCE775),
      Color(0xFFBCAAA4),
      Color(0xFFA5D6A7),
      Color(0xFFE57373),
    ];
    final bodyColor = bodyColors[stage - 1];
    final accentColor = accentColors[stage - 1];
    final bodyDark = Color.lerp(bodyColor, Colors.black, .72)!;
    final bodyLight = Color.lerp(
      bodyColor,
      Colors.white,
      stage >= 8 ? .66 : .38,
    )!;

    if (stage >= 7) {
      // Ring size caps at Lv.10 — higher levels change colour, not size.
      final ringStage = stage.clamp(7, 10);
      canvas.save();
      canvas.translate(w * .50, h * .46);
      canvas.rotate(-.55);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset.zero,
          width: w * (1.04 + (ringStage - 7) * .045),
          height: h * (.22 + (ringStage - 7) * .025),
        ),
        Paint()
          ..color = accentColor.withValues(alpha: stage >= 9 ? .74 : .52)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * (stage >= 9 ? .026 : .018),
      );
      canvas.restore();
      final stars = <Offset>[
        Offset(w * .13, h * .24),
        Offset(w * .83, h * .30),
        Offset(w * .17, h * .59),
        Offset(w * .80, h * .65),
        Offset(w * .50, h * .10),
      ];
      final starCount = stage >= 9 ? stars.length : 3;
      for (var index = 0; index < starCount; index++) {
        canvas.drawCircle(
          stars[index],
          w * (stage >= 9 ? .035 : .025),
          Paint()..color = accentColor.withValues(alpha: .82),
        );
      }
    }

    final flameGlow = Paint()
      ..shader = RadialGradient(
        colors: <Color>[
          accentColor.withValues(alpha: .78),
          accentColor.withValues(alpha: .24),
          Colors.transparent,
        ],
        stops: const <double>[0, 0.48, 1],
      ).createShader(
        Rect.fromCircle(
          center: Offset(w * 0.50, h * 0.89),
          radius: w * 0.34,
        ),
      );
    canvas.drawCircle(Offset(w * 0.50, h * 0.89), w * 0.34, flameGlow);

    final outerFlame = Path()
      ..moveTo(w * 0.40, h * 0.78)
      ..cubicTo(
        w * 0.31,
        h * 0.88,
        w * 0.40,
        h * 0.98,
        w * 0.50,
        h,
      )
      ..cubicTo(
        w * 0.60,
        h * 0.98,
        w * 0.69,
        h * 0.88,
        w * 0.60,
        h * 0.78,
      )
      ..close();
    canvas.drawPath(
      outerFlame,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color.lerp(accentColor, Colors.white, .76)!,
            accentColor,
            Color.lerp(accentColor, Colors.black, .12)!,
            Color.lerp(accentColor, Colors.black, .38)!,
          ],
        ).createShader(Rect.fromLTWH(0, h * 0.76, w, h * 0.24)),
    );

    final innerFlame = Path()
      ..moveTo(w * 0.45, h * 0.79)
      ..quadraticBezierTo(w * 0.50, h * 0.95, w * 0.55, h * 0.79)
      ..close();
    canvas.drawPath(
      innerFlame,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Colors.white,
            Color.lerp(accentColor, Colors.white, .58)!,
            accentColor,
          ],
        ).createShader(Rect.fromLTWH(0, h * 0.78, w, h * 0.18)),
    );

    final leftFin = Path()
      ..moveTo(w * 0.36, h * 0.58)
      ..lineTo(w * 0.12, h * 0.79)
      ..lineTo(w * 0.38, h * 0.73)
      ..close();
    final rightFin = Path()
      ..moveTo(w * 0.64, h * 0.58)
      ..lineTo(w * 0.88, h * 0.79)
      ..lineTo(w * 0.62, h * 0.73)
      ..close();

    final finPaint = Paint()
      ..shader = LinearGradient(
        colors: <Color>[
          bodyDark,
          Color.lerp(bodyColor, Colors.white, .12)!,
          bodyDark,
        ],
      ).createShader(Rect.fromLTWH(0, h * 0.55, w, h * 0.26));
    canvas.drawPath(leftFin, finPaint);
    canvas.drawPath(rightFin, finPaint);

    final finEdge = Paint()
      ..color = accentColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.035
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(w * 0.15, h * 0.78),
      Offset(w * 0.37, h * 0.62),
      finEdge,
    );
    canvas.drawLine(
      Offset(w * 0.85, h * 0.78),
      Offset(w * 0.63, h * 0.62),
      finEdge,
    );

    final body = Path()
      ..moveTo(w * 0.50, h * 0.04)
      ..cubicTo(
        w * 0.33,
        h * 0.14,
        w * 0.30,
        h * 0.40,
        w * 0.34,
        h * 0.70,
      )
      ..quadraticBezierTo(w * 0.50, h * 0.77, w * 0.66, h * 0.70)
      ..cubicTo(
        w * 0.70,
        h * 0.40,
        w * 0.67,
        h * 0.14,
        w * 0.50,
        h * 0.04,
      )
      ..close();

    final bodyRect =
        Rect.fromLTWH(w * 0.30, h * 0.03, w * 0.40, h * 0.75);
    canvas.drawPath(
      body,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: <Color>[
            bodyDark,
            Color.lerp(bodyColor, Colors.black, .30)!,
            bodyLight,
            bodyColor,
            bodyDark,
          ],
          stops: const <double>[0, 0.24, 0.48, 0.72, 1],
        ).createShader(bodyRect),
    );

    canvas.drawPath(
      body,
      Paint()
        ..color = Color.lerp(bodyColor, Colors.white, .62)!
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.025,
    );

    final highlight = Path()
      ..moveTo(w * 0.43, h * 0.12)
      ..cubicTo(
        w * 0.38,
        h * 0.28,
        w * 0.39,
        h * 0.50,
        w * 0.41,
        h * 0.63,
      );
    canvas.drawPath(
      highlight,
      Paint()
        ..color = Color.lerp(accentColor, Colors.white, .52)!
            .withValues(alpha: .76)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.035
        ..strokeCap = StrokeCap.round,
    );

    final accentY = h * 0.28;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.34, accentY, w * 0.32, h * 0.06),
        Radius.circular(w * 0.025),
      ),
      Paint()
        ..shader = LinearGradient(
          colors: <Color>[
            Color.lerp(accentColor, Colors.black, .42)!,
            accentColor,
            Color.lerp(accentColor, Colors.white, .22)!,
          ],
        ).createShader(
          Rect.fromLTWH(w * 0.34, accentY, w * 0.32, h * 0.06),
        ),
    );

    final panelLine = Paint()
      ..color = accentColor.withValues(alpha: .48)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.014;
    canvas.drawLine(
      Offset(w * 0.36, h * 0.47),
      Offset(w * 0.64, h * 0.47),
      panelLine,
    );
    canvas.drawLine(
      Offset(w * 0.37, h * 0.61),
      Offset(w * 0.63, h * 0.61),
      panelLine,
    );

    final windowCenter = Offset(w * 0.50, h * 0.42);
    canvas.drawCircle(
      windowCenter,
      w * 0.135,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            Color.lerp(bodyColor, Colors.white, .78)!,
            Color.lerp(bodyColor, Colors.white, .24)!,
            bodyDark,
          ],
        ).createShader(
          Rect.fromCircle(center: windowCenter, radius: w * 0.135),
        ),
    );
    canvas.drawCircle(
      windowCenter,
      w * 0.095,
      Paint()
        ..shader = RadialGradient(
          center: Alignment(-0.35, -0.40),
          colors: <Color>[
            Color.lerp(accentColor, Colors.white, .78)!,
            Color.lerp(accentColor, Colors.white, .22)!,
            accentColor,
            bodyDark,
          ],
          stops: const <double>[0, 0.22, 0.60, 1],
        ).createShader(
          Rect.fromCircle(center: windowCenter, radius: w * 0.095),
        ),
    );
    canvas.drawCircle(
      Offset(windowCenter.dx - w * 0.026, windowCenter.dy - h * 0.032),
      w * 0.022,
      Paint()..color = Colors.white.withValues(alpha: .9),
    );

    final nozzleRect =
        Rect.fromLTWH(w * 0.38, h * 0.70, w * 0.24, h * 0.12);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        nozzleRect,
        Radius.circular(w * 0.04),
      ),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: <Color>[
            bodyDark,
            Color.lerp(bodyColor, Colors.white, .86)!,
            Color.lerp(bodyColor, Colors.white, .26)!,
            bodyDark,
          ],
        ).createShader(nozzleRect),
    );
    canvas.drawLine(
      Offset(w * 0.39, h * 0.755),
      Offset(w * 0.61, h * 0.755),
      Paint()
        ..color = accentColor.withValues(alpha: .78)
        ..strokeWidth = w * 0.025,
    );
  }

  @override
  bool shouldRepaint(covariant _StealthRocketPainter oldDelegate) =>
      oldDelegate.level != level;
}


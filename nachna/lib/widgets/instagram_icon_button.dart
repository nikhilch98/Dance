import 'package:flutter/material.dart';

import '../utils/url_launcher_utils.dart';

/// Official-style Instagram gradient squircle icon button for artist & studio headers.
class InstagramIconButton extends StatelessWidget {
  final String instagramUrl;
  final double size;
  final double iconSize;
  final String tooltip;

  const InstagramIconButton({
    super.key,
    required this.instagramUrl,
    this.size = 30,
    this.iconSize = 18,
    this.tooltip = 'Open on Instagram',
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.27);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          onTap: () => UrlLauncherUtils.launchInstagram(instagramUrl),
          borderRadius: radius,
          child: Ink(
            width: size,
            height: size,
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: const RadialGradient(
                center: Alignment(-0.4, 1.14),
                radius: 1.35,
                colors: [
                  Color(0xFFFDF497),
                  Color(0xFFFDF497),
                  Color(0xFFFD5949),
                  Color(0xFFD6249F),
                  Color(0xFF285AEB),
                ],
                stops: [0.0, 0.05, 0.45, 0.60, 0.90],
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x38D6249F),
                  blurRadius: 6,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: Center(
              child: CustomPaint(
                size: Size.square(iconSize),
                painter: const _InstagramGlyphPainter(color: Colors.white),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InstagramGlyphPainter extends CustomPainter {
  final Color color;

  const _InstagramGlyphPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final strokeWidth = (s * 0.115).clamp(1.25, 2.2);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final inset = strokeWidth * 0.6;
    final rect = Rect.fromLTWH(inset, inset, s - inset * 2, s - inset * 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(s * 0.27)),
      paint,
    );

    canvas.drawCircle(Offset(s * 0.5, s * 0.5), s * 0.215, paint);

    final dotPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    canvas.drawCircle(Offset(s * 0.75, s * 0.25), s * 0.068, dotPaint);
  }

  @override
  bool shouldRepaint(covariant _InstagramGlyphPainter oldDelegate) =>
      oldDelegate.color != color;
}

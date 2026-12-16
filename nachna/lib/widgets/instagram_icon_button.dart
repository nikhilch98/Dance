import 'package:flutter/material.dart';

import '../theme/nachna_theme.dart';
import '../utils/url_launcher_utils.dart';

/// Compact circular Instagram icon linkout button for artist & studio headers.
class InstagramIconButton extends StatelessWidget {
  final String instagramUrl;
  final double size;
  final double iconSize;
  final String tooltip;

  const InstagramIconButton({
    super.key,
    required this.instagramUrl,
    this.size = 32,
    this.iconSize = 15,
    this.tooltip = 'Open on Instagram',
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: NachnaTheme.surface,
        shape: const CircleBorder(),
        child: InkWell(
          onTap: () => UrlLauncherUtils.launchInstagram(instagramUrl),
          customBorder: const CircleBorder(),
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: NachnaTheme.border),
            ),
            alignment: Alignment.center,
            child: CustomPaint(
              size: Size.square(iconSize),
              painter: const _InstagramGlyphPainter(color: NachnaTheme.ink2),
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
    final strokeWidth = (s * 0.115).clamp(1.2, 2.2);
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

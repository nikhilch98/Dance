import 'package:flutter/material.dart';
import '../theme/nachna_theme.dart';

/// Clean elevated editorial card matching nachna.com's surface style.
class GlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final BorderRadiusGeometry? borderRadius;
  final double? width;
  final double? height;
  final List<BoxShadow>? boxShadow;
  final Color? color;

  const GlassCard({
    super.key,
    required this.child,
    this.padding,
    this.borderRadius,
    this.width,
    this.height,
    this.boxShadow,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final radius = borderRadius ?? BorderRadius.circular(16);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: radius,
        color: color ?? NachnaTheme.surface,
        border: Border.all(
          color: NachnaTheme.border,
          width: 1,
        ),
        boxShadow: boxShadow ??
            [
              BoxShadow(
                color: NachnaTheme.ink.withOpacity(0.045),
                offset: const Offset(0, 6),
                blurRadius: 18,
              ),
            ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Container(
          padding: padding,
          child: child,
        ),
      ),
    );
  }
}

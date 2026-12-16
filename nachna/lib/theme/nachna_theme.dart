import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Unified editorial warm-white design system matching nachna.com.
class NachnaTheme {
  // Core surfaces & canvas
  static const Color bg = Color(0xFFFAF9F6);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color subtle = Color(0xFFF2F0EB);
  static const Color surfaceSubtle = subtle;
  static const Color subtleHover = Color(0xFFE9E6DF);
  static const double radiusSm = 8.0;
  static const double radiusMd = 12.0;
  static const double radiusLg = 16.0;
  static const double radiusPill = 999.0;

  static List<BoxShadow> get softShadow => [
        BoxShadow(
          color: ink.withOpacity(0.05),
          blurRadius: 12,
          offset: const Offset(0, 4),
        ),
      ];

  static List<BoxShadow> get elevatedShadow => [
        BoxShadow(
          color: ink.withOpacity(0.10),
          blurRadius: 20,
          offset: const Offset(0, 8),
        ),
      ];

  // Borders
  static const Color border = Color(0x17111113); // rgba(17, 17, 19, 0.09)
  static const Color borderStrong = Color(0x2E111113); // rgba(17, 17, 19, 0.18)

  // Ink hierarchy
  static const Color ink = Color(0xFF121116);
  static const Color ink2 = Color(0xFF52505C);
  static const Color ink3 = Color(0xFF83808E);

  // Brand accents
  static const Color accent = Color(0xFFE11D48);
  static const Color accent2 = Color(0xFFF97316);
  static const Color accentSoft = Color(0xFFFFF1F2);
  static const Color emerald = Color(0xFF059669);
  static const Color emeraldSoft = Color(0xFFECFDF5);
  static const Color darkSurface = Color(0xFF121116);

  static const LinearGradient coralGradient = LinearGradient(
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
    colors: [accent, accent2],
  );

  static const SystemUiOverlayStyle lightOverlay = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: bg,
    systemNavigationBarIconBrightness: Brightness.dark,
  );

  static const SystemUiOverlayStyle darkOverlay = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
    systemNavigationBarColor: Colors.black,
    systemNavigationBarIconBrightness: Brightness.light,
  );

  static const Map<String, Color> studioColors = {
    'manifestbytmn': Color(0xFFE11D48),
    'dance.inn.bangalore': Color(0xFFEA580C),
    'vins.dance.co': Color(0xFF4F46E5),
    'dance_n_addiction': Color(0xFF7C3AED),
    'theroyaldancespace': Color(0xFFD97706),
    'beinrtribe': Color(0xFF059669),
    'goodmove_studios': Color(0xFF0284C7),
    'chapterone.move': Color(0xFFB45309),
    'tangerineartsstudio': Color(0xFFF97316),
    'taranggstudio': Color(0xFF0D9488),
    'allthingsstudio': Color(0xFFE11D48),
    'yellowstripedance': Color(0xFFCA8A04),
    'malangdancecompany': Color(0xFFDB2777),
    '10ftdown.studios': Color(0xFF2563EB),
    'peachdancestudio': Color(0xFFFB7185),
  };

  static const Map<String, String> studioDefaultAreas = {
    'manifestbytmn': 'Sarjapur',
    'vins.dance.co': 'Koramangala',
    'dance.inn.bangalore': 'JP Nagar',
    'dance_n_addiction': 'HSR Layout',
    'theroyaldancespace': 'Koramangala',
    'beinrtribe': 'Koramangala',
    'goodmove_studios': 'Koramangala',
    'chapterone.move': 'Koramangala',
    'tangerineartsstudio': 'Bandra West',
    'taranggstudio': 'Bandra / Khar',
    'allthingsstudio': 'Andheri West',
    'yellowstripedance': 'Saket',
    'malangdancecompany': 'Ashok Vihar',
    '10ftdown.studios': 'CR Park & Gurugram',
    'peachdancestudio': 'Rohini',
  };

  static Color studioColor(String? studioId) {
    if (studioId == null) return accent;
    return studioColors[studioId] ?? accent;
  }

  static String studioArea(
    String? studioId, {
    String? apiArea,
    String fallback = 'Bengaluru',
  }) {
    if (apiArea != null && apiArea.trim().isNotEmpty) return apiArea.trim();
    if (studioId != null && studioDefaultAreas.containsKey(studioId)) {
      return studioDefaultAreas[studioId]!;
    }
    return fallback;
  }

  static String cityDisplayName(String? slug) {
    switch ((slug ?? 'bengaluru').toLowerCase()) {
      case 'bengaluru':
      case 'bangalore':
        return 'Bengaluru';
      case 'mumbai':
        return 'Mumbai';
      case 'delhi-ncr':
      case 'delhi':
        return 'Delhi NCR';
      case 'hyderabad':
        return 'Hyderabad';
      case 'pune':
        return 'Pune';
      case 'chennai':
        return 'Chennai';
      default:
        final s = (slug ?? 'Bengaluru').replaceAll('-', ' ');
        return titleCase(s);
    }
  }

  static String titleCase(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '';
    return raw.trim().split(RegExp(r'\s+')).map((w) {
      if (w.isEmpty) return w;
      final lower = w.toLowerCase();
      if (lower == 'x') return '×';
      if (lower == 'dmk') return 'DMK';
      if (lower == 'dna') return 'DNA';
      if (lower == 'ysdc') return 'YSDC';
      if (lower == 'ncr') return 'NCR';
      if (RegExp(r'^[A-Z0-9&()\[\]]+$').hasMatch(w) && w.length <= 4) {
        return w;
      }
      return w.replaceFirstMapped(
        RegExp(r'^([(\["\x27]*)([a-z])'),
        (m) => '${m.group(1)}${m.group(2)!.toUpperCase()}',
      );
    }).join(' ');
  }

  static int? parsePriceNum(double? currentPrice, String? pricingInfo) {
    if (currentPrice != null && currentPrice > 0) return currentPrice.round();
    final raw = pricingInfo ?? '';
    final m = RegExp(r'₹\s*([0-9,]+)').firstMatch(raw);
    if (m != null) {
      return int.tryParse(m.group(1)!.replaceAll(',', ''));
    }
    final n = RegExp(r'\b([0-9]{3,4})\b').firstMatch(raw);
    if (n != null) return int.tryParse(n.group(1)!);
    return null;
  }

  static String formatPrice(double? currentPrice, String? pricingInfo) {
    final n = parsePriceNum(currentPrice, pricingInfo);
    if (n == null) return 'See tiers';
    final s = n.toString();
    if (s.length > 3) {
      return '₹${s.substring(0, s.length - 3)},${s.substring(s.length - 3)}';
    }
    return '₹$s';
  }

  static List<String> parsePriceTiers(double? currentPrice, String? pricingInfo) {
    if (pricingInfo == null || pricingInfo.trim().isEmpty) {
      return [formatPrice(currentPrice, pricingInfo)];
    }
    final lines = pricingInfo
        .split(RegExp(r'\n+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    return lines.isEmpty ? [formatPrice(currentPrice, pricingInfo)] : lines;
  }

  static bool hasEarlyBird(String? pricingInfo) {
    if (pricingInfo == null || pricingInfo.isEmpty) return false;
    return RegExp(r'early\s*bird', caseSensitive: false).hasMatch(pricingInfo);
  }

  static String? formatFollowerCount(int? count) {
    if (count == null || count <= 0) return null;
    if (count >= 1000000) {
      final v = count / 1000000.0;
      return '${v >= 10 ? v.toStringAsFixed(0) : v.toStringAsFixed(1)}M';
    }
    if (count >= 1000) {
      final v = count / 1000.0;
      return '${v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '')}K';
    }
    return '$count';
  }

  static BoxDecoration cardDecoration({
    double radius = 16,
    Color color = surface,
    Color? borderColor,
    bool elevated = true,
  }) {
    return BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: borderColor ?? border, width: 1),
      boxShadow: elevated
          ? [
              BoxShadow(
                color: ink.withOpacity(0.045),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ]
          : null,
    );
  }

  static ThemeData get themeData {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: bg,
      colorScheme: const ColorScheme.light(
        primary: ink,
        secondary: accent,
        tertiary: accent2,
        surface: surface,
        onPrimary: Colors.white,
        onSecondary: Colors.white,
        onSurface: ink,
        outline: border,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        systemOverlayStyle: lightOverlay,
        titleTextStyle: TextStyle(
          color: ink,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
        iconTheme: IconThemeData(color: ink),
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: Colors.transparent,
        elevation: 0,
        type: BottomNavigationBarType.fixed,
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: subtle,
        hintStyle: const TextStyle(color: ink3, fontSize: 14),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: ink, width: 1.5),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: ink,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(999),
          ),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 14,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: ink,
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      dividerColor: border,
      snackBarTheme: SnackBarThemeData(
        backgroundColor: ink,
        contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13.5),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }
}

/// Signature `nachna.` wordmark paired with the Style 2 dancer emblem.
class NachnaWordmark extends StatelessWidget {
  final double fontSize;
  final Color color;
  final bool showLogo;

  const NachnaWordmark({
    super.key,
    this.fontSize = 22,
    this.color = NachnaTheme.ink,
    this.showLogo = true,
  });

  @override
  Widget build(BuildContext context) {
    final logoSize = (fontSize * 1.25).clamp(24.0, 56.0);
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (showLogo) ...[
          Container(
            width: logoSize,
            height: logoSize,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(logoSize * 0.28),
              border: Border.all(color: NachnaTheme.border),
              boxShadow: NachnaTheme.softShadow,
            ),
            clipBehavior: Clip.antiAlias,
            child: Image.asset(
              'logo.png',
              fit: BoxFit.cover,
            ),
          ),
          SizedBox(width: (fontSize * 0.36).clamp(7.0, 12.0)),
        ],
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              'nachna',
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.9,
                color: color,
                height: 1.0,
              ),
            ),
            const SizedBox(width: 3),
            Container(
              width: fontSize * 0.28,
              height: fontSize * 0.28,
              decoration: const BoxDecoration(
                color: NachnaTheme.accent,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Warm-white editorial background with a subtle coral & amber top glow.
class NachnaCanvas extends StatelessWidget {
  final Widget child;

  const NachnaCanvas({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(-0.75, -1.05),
          radius: 1.15,
          colors: [
            Color(0xFFFAF2F1),
            Color(0xFFFAF6F1),
            NachnaTheme.bg,
          ],
          stops: [0.0, 0.42, 1.0],
        ),
      ),
      child: child,
    );
  }
}

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/city_provider.dart';
import '../theme/nachna_theme.dart';

/// Compact top-bar location pill (`📍 Bengaluru ▾`) matching nachna.com.
class CitySelectorPill extends StatelessWidget {
  const CitySelectorPill({super.key});

  static void openSheet(BuildContext context) {
    const CitySelectorPill()._openCitySheet(context);
  }

  void _openCitySheet(BuildContext context) {
    final cityProvider = context.read<CityProvider>();
    cityProvider.refreshCities();

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: NachnaTheme.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        return Consumer<CityProvider>(
          builder: (_, cp, __) {
            return SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: NachnaTheme.borderStrong,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Select City',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: NachnaTheme.ink,
                            letterSpacing: -0.3,
                          ),
                        ),
                        InkWell(
                          onTap: cp.isDetecting ? null : () => cp.detectCityNow(),
                          borderRadius: BorderRadius.circular(999),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: NachnaTheme.accentSoft,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: NachnaTheme.accent.withOpacity(0.18),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                cp.isDetecting
                                    ? const SizedBox(
                                        width: 12,
                                        height: 12,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: NachnaTheme.accent,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.my_location_rounded,
                                        size: 14,
                                        color: NachnaTheme.accent,
                                      ),
                                const SizedBox(width: 6),
                                const Text(
                                  'Detect location',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: NachnaTheme.accent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (cp.statusMessage != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: NachnaTheme.subtle,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          cp.statusMessage!,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: NachnaTheme.ink2,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    const Text(
                      'LIVE CITIES',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: NachnaTheme.ink3,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ...cp.activeCities.map((city) {
                      final isSelected = city.slug == cp.selectedCity;
                      final metaParts = <String>[];
                      if (city.studioCount > 0) {
                        metaParts.add(
                          '${city.studioCount} studio${city.studioCount == 1 ? '' : 's'}',
                        );
                      }
                      if (city.workshopCount > 0) {
                        metaParts.add('${city.workshopCount} live');
                      }
                      final sub = metaParts.isNotEmpty
                          ? metaParts.join(' · ')
                          : city.state;

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: InkWell(
                          onTap: () {
                            cp.selectCity(city.slug);
                            Navigator.of(sheetCtx).pop();
                          },
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? NachnaTheme.subtle
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isSelected
                                    ? NachnaTheme.borderStrong
                                    : NachnaTheme.border,
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        city.name,
                                        style: const TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                          color: NachnaTheme.ink,
                                        ),
                                      ),
                                      if (sub.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          sub,
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            color: NachnaTheme.ink3,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                if (isSelected)
                                  const Icon(
                                    Icons.check_rounded,
                                    color: NachnaTheme.accent,
                                    size: 20,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                    if (cp.comingSoonCities.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'COMING SOON',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                          color: NachnaTheme.ink3,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: cp.comingSoonCities.map((c) {
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: NachnaTheme.subtle.withOpacity(0.65),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  c.name,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    color: NachnaTheme.ink3,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                const Text(
                                  'SOON',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.5,
                                    color: NachnaTheme.ink3,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<CityProvider>(
      builder: (context, cityProvider, _) {
        return InkWell(
          onTap: () => _openCitySheet(context),
          borderRadius: BorderRadius.circular(999),
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: BoxDecoration(
              color: NachnaTheme.surface,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: NachnaTheme.border),
              boxShadow: [
                BoxShadow(
                  color: NachnaTheme.ink.withOpacity(0.04),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.location_on_outlined,
                  size: 14,
                  color: NachnaTheme.accent,
                ),
                const SizedBox(width: 4),
                Text(
                  cityProvider.selectedCityName,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: NachnaTheme.ink,
                  ),
                ),
                const SizedBox(width: 2),
                const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 16,
                  color: NachnaTheme.ink3,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

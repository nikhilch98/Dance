import 'package:flutter/material.dart';
import '../theme/nachna_theme.dart';
import '../utils/url_launcher_utils.dart';
import 'cached_image.dart';

/// Day section header with coral timeline dot and class count pill.
class TimelineDayHeader extends StatelessWidget {
  final String label;
  final int count;
  final EdgeInsetsGeometry padding;

  const TimelineDayHeader({
    super.key,
    required this.label,
    required this.count,
    this.padding = const EdgeInsets.only(top: 18, bottom: 10),
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: NachnaTheme.accentSoft,
              border: Border.all(color: NachnaTheme.accent.withOpacity(0.35)),
            ),
            child: Center(
              child: Container(
                width: 6,
                height: 6,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: NachnaTheme.accent,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
                color: NachnaTheme.ink,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: NachnaTheme.subtle,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '$count class${count == 1 ? '' : 'es'}',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: NachnaTheme.ink2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Pinned SliverPersistentHeaderDelegate that sticks the current day & date at
/// the top of a SliverMainAxisGroup until the next date section pushes it out.
class StickyTimelineDayHeaderDelegate extends SliverPersistentHeaderDelegate {
  final String label;
  final int count;
  final double textScale;

  StickyTimelineDayHeaderDelegate({
    required this.label,
    required this.count,
    this.textScale = 1.0,
  });

  double get _clampedScale => textScale.clamp(1.0, 1.45);

  @override
  double get minExtent => (46.0 * _clampedScale).ceilToDouble();

  @override
  double get maxExtent => (52.0 * _clampedScale).ceilToDouble();

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final isPinned = overlapsContent || shrinkOffset > 0.5;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isPinned ? NachnaTheme.bg : Colors.transparent,
        border: Border(
          bottom: BorderSide(
            color: isPinned ? NachnaTheme.border : Colors.transparent,
            width: 1,
          ),
        ),
        boxShadow: isPinned
            ? [
                BoxShadow(
                  color: NachnaTheme.ink.withOpacity(0.045),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ]
            : const [],
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TimelineDayHeader(
          label: label,
          count: count,
          padding: const EdgeInsets.symmetric(horizontal: 16),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant StickyTimelineDayHeaderDelegate oldDelegate) {
    return label != oldDelegate.label ||
        count != oldDelegate.count ||
        textScale != oldDelegate.textScale;
  }
}

/// Resolves a deduplicated list of artist image URLs for a workshop, falling
/// back to `/api/image/artist/<id>` for any linked artist ID without an explicit URL.
List<String> resolveWorkshopArtistImages(
  List<String?>? artistImageUrls,
  List<String>? artistIdList,
) {
  final urls = <String>[];
  final seen = <String>{};
  final rawUrls = artistImageUrls ?? const <String?>[];
  final rawIds = artistIdList ?? const <String>[];
  final maxLen = rawUrls.length > rawIds.length ? rawUrls.length : rawIds.length;

  for (int i = 0; i < maxLen; i++) {
    String? candidate;
    if (i < rawUrls.length && (rawUrls[i]?.trim().isNotEmpty ?? false)) {
      candidate = rawUrls[i]!.trim();
    } else if (i < rawIds.length && rawIds[i].trim().isNotEmpty) {
      candidate = 'https://nachna.com/api/image/artist/${rawIds[i].trim()}';
    }
    if (candidate != null && seen.add(candidate)) {
      urls.add(candidate);
    }
  }
  return urls;
}

/// Renders a single artist portrait or overlapping rounded-square portraits for
/// collab workshops (matching Nachna's classic stacked collab avatar look).
class ArtistPhotoCollage extends StatelessWidget {
  final List<String> imageUrls;
  final String? fallbackUrl;
  final double width;
  final double height;
  final double borderRadius;
  final double dividerWidth;
  final Color dividerColor;
  final Color backgroundColor;

  const ArtistPhotoCollage({
    super.key,
    required this.imageUrls,
    this.fallbackUrl,
    required this.width,
    required this.height,
    this.borderRadius = 12,
    this.dividerWidth = 2.5,
    this.dividerColor = Colors.white,
    this.backgroundColor = NachnaTheme.subtle,
  });

  Widget _overlapCard(
    String url, {
    required double size,
    required double radius,
    int extraCount = 0,
    bool elevated = false,
  }) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: dividerColor, width: dividerWidth),
        color: backgroundColor,
        boxShadow: [
          BoxShadow(
            color: NachnaTheme.ink.withOpacity(elevated ? 0.16 : 0.10),
            blurRadius: elevated ? 10 : 6,
            offset: Offset(0, elevated ? 4 : 2),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular((radius - dividerWidth).clamp(2.0, radius)),
        child: Stack(
          fit: StackFit.expand,
          children: [
            CachedImage(
              imageUrl: url,
              width: size,
              height: size,
              fit: BoxFit.cover,
              borderRadius: 0,
              alignment: Alignment.topCenter,
              placeholderIcon: Icons.person_rounded,
            ),
            if (extraCount > 0)
              Container(
                color: NachnaTheme.ink.withOpacity(0.58),
                alignment: Alignment.center,
                child: Text(
                  '+$extraCount',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (imageUrls.isEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: Container(
          width: width,
          height: height,
          color: backgroundColor,
          child: CachedImage(
            imageUrl: fallbackUrl,
            width: width,
            height: height,
            fit: BoxFit.contain,
            borderRadius: 0,
            placeholderIcon: Icons.person_rounded,
          ),
        ),
      );
    }

    if (imageUrls.length == 1) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: Container(
          width: width,
          height: height,
          color: backgroundColor,
          child: CachedImage(
            imageUrl: imageUrls[0],
            width: width,
            height: height,
            fit: BoxFit.cover,
            borderRadius: 0,
            alignment: Alignment.topCenter,
            placeholderIcon: Icons.person_rounded,
          ),
        ),
      );
    }

    if (imageUrls.length == 2) {
      final boxWidth = width + 10;
      final cardSize = (height * 0.74).roundToDouble();
      final cardRadius = (borderRadius * 0.9).clamp(8.0, 14.0);
      return SizedBox(
        width: boxWidth,
        height: height,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: 0,
              top: 1,
              child: _overlapCard(
                imageUrls[0],
                size: cardSize,
                radius: cardRadius,
                elevated: false,
              ),
            ),
            Positioned(
              right: 0,
              bottom: 1,
              child: _overlapCard(
                imageUrls[1],
                size: cardSize,
                radius: cardRadius,
                elevated: true,
              ),
            ),
          ],
        ),
      );
    }

    // 3 or more artists: horizontally overlapping stack with optional +N badge
    final visibleCount = imageUrls.length > 3 ? 3 : imageUrls.length;
    final extra = imageUrls.length - 3;
    final cardSize = (height * 0.64).roundToDouble();
    final step = (cardSize * 0.48).roundToDouble();
    final boxWidth = cardSize + (visibleCount - 1) * step;
    final cardRadius = (borderRadius * 0.85).clamp(8.0, 12.0);
    final topOffset = ((height - cardSize) / 2).clamp(0.0, height);

    return SizedBox(
      width: boxWidth,
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        children: List.generate(visibleCount, (i) {
          return Positioned(
            left: i * step,
            top: topOffset,
            child: _overlapCard(
              imageUrls[i],
              size: cardSize,
              radius: cardRadius,
              extraCount: (i == visibleCount - 1 && extra > 0) ? extra : 0,
              elevated: i > 0,
            ),
          );
        }),
      ),
    );
  }
}

/// Editorial timeline card matching nachna.com's `.tl-card`.
class WorkshopTimelineCard extends StatelessWidget {
  final String song;
  final String artist;
  final String time;
  final String studioId;
  final String studioName;
  final String area;
  final String priceLabel;
  final int tierCount;
  final bool hasEarlyBird;
  final bool hasChoreoReel;
  final String? choreoInstaLink;
  final String? artistImageUrl;
  final List<String>? artistImageUrls;
  final VoidCallback onTap;

  const WorkshopTimelineCard({
    super.key,
    required this.song,
    required this.artist,
    required this.time,
    required this.studioId,
    required this.studioName,
    required this.area,
    required this.priceLabel,
    required this.tierCount,
    required this.hasEarlyBird,
    required this.hasChoreoReel,
    this.choreoInstaLink,
    this.artistImageUrl,
    this.artistImageUrls,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accentColor = NachnaTheme.studioColor(studioId);
    final studioLogoUrl =
        studioId.isNotEmpty ? 'https://nachna.com/api/image/studio/$studioId' : null;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: NachnaTheme.surface,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: NachnaTheme.border),
              boxShadow: [
                BoxShadow(
                  color: NachnaTheme.ink.withOpacity(0.035),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(15),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Studio color edge strip
                    Container(width: 3.5, color: accentColor),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        time,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: NachnaTheme.ink3,
                                        ),
                                      ),
                                      if (hasEarlyBird)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: NachnaTheme.accentSoft,
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: const Text(
                                            'Early Bird',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: NachnaTheme.accent,
                                            ),
                                          ),
                                        ),
                                      if (hasChoreoReel)
                                        Tooltip(
                                          message: 'Watch Choreo Reel',
                                          child: GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            onTap: (choreoInstaLink != null &&
                                                    choreoInstaLink!.isNotEmpty)
                                                ? () => UrlLauncherUtils
                                                    .launchInstagram(
                                                      choreoInstaLink!,
                                                    )
                                                : null,
                                            child: Container(
                                              width: 24,
                                              height: 24,
                                              decoration: BoxDecoration(
                                                color: NachnaTheme.accent,
                                                shape: BoxShape.circle,
                                                boxShadow: [
                                                  BoxShadow(
                                                    color: NachnaTheme.accent
                                                        .withOpacity(0.32),
                                                    blurRadius: 6,
                                                    offset: const Offset(0, 2),
                                                  ),
                                                ],
                                              ),
                                              child: const Center(
                                                child: Icon(
                                                  Icons.play_arrow_rounded,
                                                  size: 16,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    song,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.3,
                                      color: NachnaTheme.ink,
                                      height: 1.2,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    artist,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w500,
                                      color: NachnaTheme.ink2,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      if (studioLogoUrl != null) ...[
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(4),
                                          child: CachedImage(
                                            imageUrl: studioLogoUrl,
                                            width: 18,
                                            height: 18,
                                            fit: BoxFit.contain,
                                            placeholderIcon:
                                                Icons.business_rounded,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                      ],
                                      Flexible(
                                        child: Text(
                                          '$studioName · $area',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            color: NachnaTheme.ink2,
                                            fontWeight: FontWeight.w500,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        priceLabel,
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w800,
                                          color: NachnaTheme.ink,
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (tierCount > 1) ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      '$tierCount tiers',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: NachnaTheme.ink3,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            ArtistPhotoCollage(
                              imageUrls: (artistImageUrls != null &&
                                      artistImageUrls!.isNotEmpty)
                                  ? artistImageUrls!
                                  : (artistImageUrl != null &&
                                          artistImageUrl!.isNotEmpty
                                      ? [artistImageUrl!]
                                      : const []),
                              fallbackUrl: studioLogoUrl,
                              width: 74,
                              height: 74,
                              borderRadius: 12,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

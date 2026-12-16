import 'package:flutter/material.dart';
import '../models/workshop.dart';
import '../theme/nachna_theme.dart';
import '../utils/payment_link_utils.dart';
import '../utils/url_launcher_utils.dart';
import '../services/share_service.dart';
import '../services/deep_link_service.dart';
import 'cached_image.dart';

/// Editorial light-theme workshop detail modal matching nachna.com.
class WorkshopDetailModal extends StatelessWidget {
  final WorkshopSession workshop;
  final String? studioName;
  final String? studioArea;
  final VoidCallback? onOpenStudio;
  final VoidCallback? onOpenArtist;

  const WorkshopDetailModal({
    super.key,
    required this.workshop,
    this.studioName,
    this.studioArea,
    this.onOpenStudio,
    this.onOpenArtist,
  });

  /// Convenience helper to present as a crisp modal bottom sheet or dialog.
  static Future<void> show(
    BuildContext context, {
    required WorkshopSession workshop,
    String? studioName,
    String? studioArea,
    VoidCallback? onOpenStudio,
    VoidCallback? onOpenArtist,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Container(
          decoration: const BoxDecoration(
            color: NachnaTheme.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: WorkshopDetailModal(
              workshop: workshop,
              studioName: studioName,
              studioArea: studioArea,
              onOpenStudio: onOpenStudio,
              onOpenArtist: onOpenArtist,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final song = NachnaTheme.titleCase(workshop.song ?? 'Choreography Session');
    final artist = NachnaTheme.titleCase(workshop.artist ?? 'Guest Choreographer');
    final sid = workshop.studioId ?? '';
    final resolvedStudioName =
        (studioName != null && studioName!.isNotEmpty)
            ? studioName!
            : _friendlyStudioName(sid);
    final resolvedArea = NachnaTheme.studioArea(
      sid,
      apiArea: studioArea,
      fallback: NachnaTheme.cityDisplayName(workshop.city),
    );
    final priceLabel =
        NachnaTheme.formatPrice(workshop.currentPrice, workshop.pricingInfo);
    final tiers =
        NachnaTheme.parsePriceTiers(workshop.currentPrice, workshop.pricingInfo);
    final isNachna = workshop.paymentLinkType?.toLowerCase() == 'nachna';
    final canRegister =
        (workshop.paymentLink?.isNotEmpty ?? false) || isNachna;

    final artistImg = (workshop.artistImageUrls?.isNotEmpty ?? false)
        ? workshop.artistImageUrls!.first
        : ((workshop.artistIdList?.isNotEmpty ?? false)
            ? 'https://nachna.com/api/image/artist/${workshop.artistIdList!.first}'
            : null);
    final artistInsta = (workshop.artistInstagramLinks?.isNotEmpty ?? false)
        ? workshop.artistInstagramLinks!.first
        : null;
    final studioImg =
        sid.isNotEmpty ? 'https://nachna.com/api/image/studio/$sid' : null;

    return Container(
      decoration: const BoxDecoration(
        color: NachnaTheme.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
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
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  width: 66,
                  height: 66,
                  color: NachnaTheme.subtle,
                  child: CachedImage(
                    imageUrl: artistImg ?? studioImg,
                    width: 66,
                    height: 66,
                    fit: BoxFit.cover,
                    placeholderIcon: Icons.person_rounded,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${workshop.date ?? 'TBA'} · ${workshop.time ?? 'TBA'}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: NachnaTheme.ink3,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      song,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                        color: NachnaTheme.ink,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 3),
                    GestureDetector(
                      onTap: onOpenArtist,
                      child: Text(
                        artist,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: NachnaTheme.ink2,
                          decoration: onOpenArtist != null
                              ? TextDecoration.underline
                              : TextDecoration.none,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, color: NachnaTheme.ink2),
                style: IconButton.styleFrom(
                  backgroundColor: NachnaTheme.subtle,
                  fixedSize: const Size(34, 34),
                  padding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Studio info strip
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: NachnaTheme.subtle,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                if (studioImg != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: CachedImage(
                      imageUrl: studioImg,
                      width: 24,
                      height: 24,
                      fit: BoxFit.contain,
                      placeholderIcon: Icons.business_rounded,
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: RichText(
                    text: TextSpan(
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: NachnaTheme.ink2,
                      ),
                      children: [
                        TextSpan(
                          text: resolvedStudioName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: NachnaTheme.ink,
                          ),
                        ),
                        TextSpan(text: ' · $resolvedArea'),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (onOpenStudio != null)
                  GestureDetector(
                    onTap: () {
                      Navigator.of(context).pop();
                      onOpenStudio!();
                    },
                    child: const Text(
                      'Studio →',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: NachnaTheme.ink,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          // Pricing tiers box
          Container(
            decoration: BoxDecoration(
              color: NachnaTheme.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: NachnaTheme.border),
            ),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  decoration: const BoxDecoration(
                    color: NachnaTheme.subtle,
                    borderRadius:
                        BorderRadius.vertical(top: Radius.circular(13)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'PRICING',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.7,
                          color: NachnaTheme.ink3,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          isNachna ? 'INSTANT QR PASS' : 'DIRECT REGISTRATION',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                            color: NachnaTheme.ink3,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                ...tiers.asMap().entries.map((entry) {
                  final idx = entry.key;
                  final line = entry.value;
                  return Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      border: idx > 0
                          ? const Border(
                              top: BorderSide(color: NachnaTheme.border),
                            )
                          : null,
                    ),
                    child: Text(
                      line,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: NachnaTheme.ink,
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
          if ((workshop.choreoInstaLink?.isNotEmpty ?? false) ||
              (artistInsta?.isNotEmpty ?? false)) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (workshop.choreoInstaLink?.isNotEmpty ?? false)
                  OutlinedButton.icon(
                    onPressed: () => UrlLauncherUtils.launchInstagram(
                      workshop.choreoInstaLink!,
                    ),
                    icon: const Icon(Icons.play_arrow_rounded, size: 16),
                    label: const Text('Choreo Reel'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: NachnaTheme.ink,
                      side: const BorderSide(color: NachnaTheme.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                    ),
                  ),
                if (artistInsta?.isNotEmpty ?? false)
                  OutlinedButton.icon(
                    onPressed: () =>
                        UrlLauncherUtils.launchInstagram(artistInsta!),
                    icon: const Icon(Icons.open_in_new_rounded, size: 14),
                    label: const Text('Artist Instagram'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: NachnaTheme.ink,
                      side: const BorderSide(color: NachnaTheme.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              if (canRegister)
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: ElevatedButton(
                      onPressed: () async {
                        final workshopIdentifier =
                            workshop.uuid?.isNotEmpty == true
                                ? workshop.uuid!
                                : workshop.timestampEpoch?.toString();
                        if (workshopIdentifier == null ||
                            workshopIdentifier.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content:
                                  Text('Workshop information not available'),
                            ),
                          );
                          return;
                        }
                        await PaymentLinkUtils.launchPaymentLink(
                          paymentLink: workshop.paymentLink,
                          paymentLinkType: workshop.paymentLinkType,
                          context: context,
                          workshopDetails: {
                            'song': workshop.song,
                            'artist': workshop.artist,
                            'studio': resolvedStudioName,
                            'date': workshop.date,
                            'time': workshop.time,
                            'pricing': workshop.pricingInfo,
                          },
                          workshopUuid: workshopIdentifier,
                          workshop: workshop,
                        );
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor:
                            isNachna ? NachnaTheme.accent : NachnaTheme.ink,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          isNachna
                              ? 'Book with Nachna · $priceLabel'
                              : 'Register Now · $priceLabel',
                          maxLines: 1,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (canRegister) const SizedBox(width: 10),
              SizedBox(
                height: 48,
                child: OutlinedButton(
                  onPressed: () async {
                    final url = sid.isNotEmpty
                        ? DeepLinkService.generateStudioShareUrl(sid)
                        : 'https://nachna.com';
                    await ShareService.showShareOptions(
                      context: context,
                      text:
                          '$song by $artist at $resolvedStudioName (${workshop.date ?? ''} ${workshop.time ?? ''}) — $url',
                      instagramShareUrl: url,
                    );
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: NachnaTheme.ink,
                    side: const BorderSide(color: NachnaTheme.borderStrong),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                  ),
                  child: const Text(
                    'Share',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
    ),
    );
  }

  static String _friendlyStudioName(String studioId) {
    final key = studioId.toLowerCase().trim();
    const map = <String, String>{
      'dance.inn.bangalore': 'Dance Inn',
      'vins.dance.co': 'Vins',
      'beinrtribe': 'RTribe',
      'manifestbytmn': 'Manifest',
      'goodmove_studios': 'Good Move Studios',
      'dance_n_addiction': 'DNA',
      'theroyaldancespace': 'The Royals',
      'tangerineartsstudio': 'Tangerine Arts Studio',
      'taranggstudio': 'Tarangg Studio',
      'allthingsstudio': 'All Things Studio',
      'yellowstripedance': 'Yellow Stripe Dance',
      'malangdancecompany': 'Malang Dance Company',
      '10ftdown.studios': '10ft Down Studios',
      'peachdancestudio': 'Peach Dance Studio',
    };
    if (map.containsKey(key)) return map[key]!;
    if (key.isEmpty) return 'Partner Studio';
    return NachnaTheme.titleCase(key.replaceAll('.', ' ').replaceAll('_', ' '));
  }
}

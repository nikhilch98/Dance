import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/artist.dart';
import '../models/studio.dart';
import '../models/workshop.dart';
import '../providers/city_provider.dart';
import '../services/api_service.dart';
import '../services/deep_link_service.dart';
import '../services/share_service.dart';
import '../theme/nachna_theme.dart';
import '../utils/error_handler.dart';
import '../widgets/cached_image.dart';
import '../widgets/instagram_icon_button.dart';
import '../widgets/reaction_buttons.dart';
import '../widgets/workshop_detail_modal.dart';
import '../widgets/workshop_timeline_card.dart';
import 'studio_detail_screen.dart';

class ArtistDetailScreen extends StatefulWidget {
  final Artist? artist;
  final String? artistId;
  final bool fromNotification;

  const ArtistDetailScreen({
    super.key,
    this.artist,
    this.artistId,
    this.fromNotification = false,
  }) : assert(artist != null || artistId != null,
            'Either artist or artistId must be provided');

  @override
  State<ArtistDetailScreen> createState() => _ArtistDetailScreenState();
}

class _ArtistDetailScreenState extends State<ArtistDetailScreen> {
  final ApiService _apiService = ApiService();

  Artist? _artist;
  bool _loading = true;
  String? _error;
  List<WorkshopSession> _workshops = [];
  Map<String, Studio> _studioMap = {};

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      Artist? resolved = widget.artist;
      final id = resolved?.id ?? widget.artistId!;

      final futures = await Future.wait<dynamic>([
        resolved == null
            ? _apiService.fetchArtists()
            : Future.value(<Artist>[]),
        _apiService.fetchWorkshopsByArtist(id),
        _apiService.fetchStudios().catchError((_) => <Studio>[]),
      ]);

      if (!mounted) return;

      if (resolved == null) {
        final all = futures[0] as List<Artist>;
        resolved = all.firstWhere(
          (a) => a.id == id,
          orElse: () => Artist(
            id: id,
            name: id,
            instagramLink: 'https://www.instagram.com/$id/',
          ),
        );
      }

      final sessions = futures[1] as List<WorkshopSession>;
      final studios = futures[2] as List<Studio>;

      setState(() {
        _artist = resolved;
        _workshops = sessions;
        _studioMap = {for (final s in studios) s.id: s};
        _loading = false;
      });
    } catch (e) {
      ErrorHandler.logError(e, context: 'ArtistDetailScreen._loadAll');
      if (!mounted) return;
      setState(() {
        _error = 'Could not load artist workshops.';
        _loading = false;
      });
    }
  }

  Future<void> _shareArtist() async {
    final artist = _artist;
    if (artist == null) return;
    final url = DeepLinkService.generateArtistShareUrl(artist.id);
    final name = NachnaTheme.titleCase(artist.name);
    await ShareService.showShareOptions(
      context: context,
      text: 'Check out $name\'s upcoming dance workshops on Nachna: $url',
      instagramShareUrl: url,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cityName = context.watch<CityProvider>().selectedCityName;
    final artist = _artist;
    final displayName =
        NachnaTheme.titleCase(artist?.name ?? widget.artistId ?? 'Artist');
    final avatarUrl = artist?.imageUrl?.isNotEmpty == true
        ? artist!.imageUrl
        : 'https://nachna.com/api/image/artist/${artist?.id ?? widget.artistId}';
    final followers = NachnaTheme.formatFollowerCount(artist?.followerCount);

    final grouped = <String, List<WorkshopSession>>{};
    for (final w in _workshops) {
      final label = (w.date?.isNotEmpty == true) ? w.date! : 'Upcoming';
      grouped.putIfAbsent(label, () => []).add(w);
    }

    final uniqueStudioCount = _workshops
        .map((w) => w.studioId)
        .where((id) => id != null && id.isNotEmpty)
        .toSet()
        .length;

    return Scaffold(
      backgroundColor: NachnaTheme.bg,
      appBar: AppBar(
        title: Text(displayName),
        actions: [
          IconButton(
            onPressed: _shareArtist,
            icon: const Icon(Icons.ios_share_rounded, size: 20),
          ),
        ],
      ),
      body: NachnaCanvas(
        child: RefreshIndicator(
          color: NachnaTheme.accent,
          onRefresh: _loadAll,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            slivers: [
              // Artist Hero Card matching /web/artist/{artist_id}
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Container(
                    decoration: NachnaTheme.cardDecoration(radius: 20),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(19),
                      child: Column(
                        children: [
                          Container(
                            height: 4,
                            decoration: const BoxDecoration(
                              gradient: NachnaTheme.coralGradient,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    ClipOval(
                                      child: Container(
                                        width: 72,
                                        height: 72,
                                        color: NachnaTheme.subtle,
                                        child: CachedImage(
                                          imageUrl: avatarUrl,
                                          width: 72,
                                          height: 72,
                                          fit: BoxFit.cover,
                                          placeholderIcon: Icons.person_rounded,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Container(
                                                width: 7,
                                                height: 7,
                                                decoration: const BoxDecoration(
                                                  color: NachnaTheme.accent,
                                                  shape: BoxShape.circle,
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              Flexible(
                                                child: Text(
                                                  'CHOREOGRAPHER · ${cityName.toUpperCase()}',
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w700,
                                                    letterSpacing: 0.7,
                                                    color: NachnaTheme.accent,
                                                  ),
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  displayName,
                                                  style: const TextStyle(
                                                    fontSize: 23,
                                                    fontWeight: FontWeight.w800,
                                                    letterSpacing: -0.5,
                                                    color: NachnaTheme.ink,
                                                  ),
                                                ),
                                              ),
                                              if (artist != null &&
                                                  artist.instagramLink
                                                      .isNotEmpty) ...[
                                                const SizedBox(width: 8),
                                                InstagramIconButton(
                                                  instagramUrl:
                                                      artist.instagramLink,
                                                  size: 30,
                                                  iconSize: 19,
                                                  tooltip:
                                                      'Open $displayName on Instagram',
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            _loading
                                                ? 'Loading upcoming classes...'
                                                : '${_workshops.length} upcoming workshop${_workshops.length == 1 ? '' : 's'}'
                                                    '${uniqueStudioCount > 0 ? ' across $uniqueStudioCount studio${uniqueStudioCount == 1 ? '' : 's'}' : ''}'
                                                    '${followers != null ? ' · $followers followers' : ''}',
                                            style: const TextStyle(
                                              fontSize: 13,
                                              color: NachnaTheme.ink2,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: _shareArtist,
                                        icon: const Icon(
                                            Icons.ios_share_rounded,
                                            size: 15),
                                        label: const Text('Share Profile'),
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: NachnaTheme.ink,
                                          side: const BorderSide(
                                              color: NachnaTheme.border),
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                              vertical: 11),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (artist != null) ...[
                                  const SizedBox(height: 12),
                                  ArtistReactionButtons(artistId: artist.id),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              if (_loading)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: CircularProgressIndicator(
                      color: NachnaTheme.accent,
                      strokeWidth: 2.5,
                    ),
                  ),
                )
              else if (_error != null)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!,
                            style: const TextStyle(color: NachnaTheme.ink2)),
                        const SizedBox(height: 12),
                        ElevatedButton(
                          onPressed: _loadAll,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              else if (_workshops.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Container(
                      padding: const EdgeInsets.all(32),
                      decoration: NachnaTheme.cardDecoration(radius: 16),
                      child: Column(
                        children: [
                          const Text(
                            'No upcoming workshops right now',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: NachnaTheme.ink,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Tap "Get Alerts" above to be notified as soon as $displayName announces a new class.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 13.5,
                              color: NachnaTheme.ink2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, idx) {
                        final entry = grouped.entries.elementAt(idx);
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TimelineDayHeader(
                              label: entry.key,
                              count: entry.value.length,
                            ),
                            ...entry.value.map((w) {
                              final sid = w.studioId ?? '';
                              final studio = _studioMap[sid];
                              final studioName = studio?.name ??
                                  NachnaTheme.titleCase(
                                      sid.isNotEmpty ? sid : 'Partner Studio');
                              final area = NachnaTheme.studioArea(
                                sid,
                                apiArea: studio?.area,
                                fallback: NachnaTheme.cityDisplayName(w.city),
                              );
                              final tiers = NachnaTheme.parsePriceTiers(
                                  w.currentPrice, w.pricingInfo);

                              final collabImgs = resolveWorkshopArtistImages(
                                  w.artistImageUrls, w.artistIdList);
                              return WorkshopTimelineCard(
                                song: NachnaTheme.titleCase(
                                    w.song ?? 'Choreography Session'),
                                artist: (w.artist != null &&
                                        w.artist!.trim().isNotEmpty)
                                    ? NachnaTheme.titleCase(w.artist!)
                                    : displayName,
                                time: (w.time ?? 'TBA').trim(),
                                studioId: sid,
                                studioName: studioName,
                                area: area,
                                priceLabel: NachnaTheme.formatPrice(
                                    w.currentPrice, w.pricingInfo),
                                tierCount: tiers.length,
                                hasEarlyBird:
                                    NachnaTheme.hasEarlyBird(w.pricingInfo),
                                hasChoreoReel:
                                    w.choreoInstaLink?.isNotEmpty ?? false,
                                choreoInstaLink: w.choreoInstaLink,
                                artistImageUrls: collabImgs.isNotEmpty
                                    ? collabImgs
                                    : (avatarUrl != null && avatarUrl.isNotEmpty
                                        ? [avatarUrl]
                                        : const []),
                                onTap: () => WorkshopDetailModal.show(
                                  context,
                                  workshop: w,
                                  studioName: studioName,
                                  studioArea: area,
                                  onOpenStudio: studio != null
                                      ? () => Navigator.of(context).push(
                                            MaterialPageRoute(
                                              builder: (_) =>
                                                  StudioDetailScreen(
                                                      studio: studio),
                                            ),
                                          )
                                      : null,
                                ),
                              );
                            }),
                          ],
                        );
                      },
                      childCount: grouped.length,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

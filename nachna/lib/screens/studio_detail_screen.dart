import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/artist.dart';
import '../models/reaction.dart';
import '../models/studio.dart';
import '../models/workshop.dart';
import '../providers/reaction_provider.dart';
import '../services/api_service.dart';
import '../services/deep_link_service.dart';
import '../services/notification_service.dart';
import '../services/share_service.dart';
import '../theme/nachna_theme.dart';
import '../widgets/cached_image.dart';
import '../widgets/instagram_icon_button.dart';
import '../widgets/workshop_detail_modal.dart';
import '../widgets/workshop_timeline_card.dart';
import 'artist_detail_screen.dart';

class StudioDetailScreen extends StatefulWidget {
  final Studio studio;

  const StudioDetailScreen({super.key, required this.studio});

  @override
  State<StudioDetailScreen> createState() => _StudioDetailScreenState();
}

class _StudioDetailScreenState extends State<StudioDetailScreen> {
  final ApiService _apiService = ApiService();

  bool _loading = true;
  String? _error;
  List<WorkshopListItem> _workshops = [];
  String _selectedDateKey = 'all';
  bool _earlyBirdOnly = false;

  @override
  void initState() {
    super.initState();
    _loadWorkshops();
  }

  Future<void> _loadWorkshops() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final resp = await _apiService.fetchWorkshopsByStudio(widget.studio.id);
      if (!mounted) return;
      final flat = <WorkshopListItem>[];
      for (final d in resp.thisWeek) {
        flat.addAll(d.workshops);
      }
      flat.addAll(resp.postThisWeek);
      flat.sort((a, b) => a.timestampEpoch.compareTo(b.timestampEpoch));
      setState(() {
        _workshops = flat;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load studio workshops.';
        _loading = false;
      });
    }
  }

  Future<void> _shareStudio() async {
    final shareUrl = DeepLinkService.generateStudioShareUrl(widget.studio.id);
    final studioName = NachnaTheme.titleCase(widget.studio.name);
    await ShareService.showShareOptions(
      context: context,
      text: 'Check out $studioName workshops on Nachna: $shareUrl',
      instagramShareUrl: shareUrl,
    );
  }

  String _dateKey(String? rawDate) {
    final raw = (rawDate ?? '').trim();
    final m = RegExp(r'^(\d+)(?:st|nd|rd|th)?\s+([A-Za-z]+)').firstMatch(raw);
    if (m != null) {
      final mon = m.group(2)!.substring(0, m.group(2)!.length.clamp(0, 3));
      return '${m.group(1)} ${mon[0].toUpperCase()}${mon.substring(1).toLowerCase()}';
    }
    return raw.isNotEmpty ? raw : 'Upcoming';
  }

  String _dateLong(String? rawDate) {
    final raw = (rawDate ?? '').trim();
    return raw.isNotEmpty ? raw : 'Upcoming';
  }

  String? _artistImg(WorkshopListItem w) {
    if (w.artistImageUrls?.isNotEmpty == true &&
        (w.artistImageUrls!.first?.isNotEmpty ?? false)) {
      return w.artistImageUrls!.first;
    }
    if (w.artistIdList?.isNotEmpty == true) {
      return 'https://nachna.com/api/image/artist/${w.artistIdList!.first}';
    }
    return null;
  }

  void _openModal(WorkshopListItem w, String area) {
    final session = WorkshopSession(
      uuid: w.uuid,
      date: w.date,
      time: w.time,
      song: w.song,
      studioId: w.studioId,
      city: w.city,
      artist: w.by,
      artistIdList: w.artistIdList,
      artistImageUrls: w.artistImageUrls,
      artistInstagramLinks: w.artistInstagramLinks,
      paymentLink: w.paymentLink,
      paymentLinkType: w.paymentLinkType,
      pricingInfo: w.pricingInfo,
      currentPrice: w.currentPrice,
      timestampEpoch: w.timestampEpoch,
      eventType: w.eventType,
      choreoInstaLink: w.choreoInstaLink,
    );
    final firstArtistId =
        w.artistIdList?.isNotEmpty == true ? w.artistIdList!.first : null;

    WorkshopDetailModal.show(
      context,
      workshop: session,
      studioName: widget.studio.name,
      studioArea: area,
      onOpenArtist: firstArtistId != null
          ? () {
              Navigator.of(context).pop();
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ArtistDetailScreen(
                    artist: Artist(
                      id: firstArtistId,
                      name: w.by ?? firstArtistId,
                      imageUrl: _artistImg(w),
                      instagramLink:
                          (w.artistInstagramLinks?.isNotEmpty == true &&
                                  w.artistInstagramLinks!.first != null)
                              ? w.artistInstagramLinks!.first!
                              : 'https://www.instagram.com/$firstArtistId/',
                    ),
                  ),
                ),
              );
            }
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final studioName = NachnaTheme.titleCase(widget.studio.name);
    final cityName = NachnaTheme.cityDisplayName(widget.studio.city);
    final area = NachnaTheme.studioArea(
      widget.studio.id,
      apiArea: widget.studio.area,
      fallback: cityName,
    );
    final accent = NachnaTheme.studioColor(widget.studio.id);
    final logoUrl = widget.studio.imageUrl?.isNotEmpty == true
        ? widget.studio.imageUrl
        : 'https://nachna.com/api/image/studio/${widget.studio.id}';

    final dateCounts = <String, int>{};
    for (final w in _workshops) {
      final k = _dateKey(w.date);
      dateCounts[k] = (dateCounts[k] ?? 0) + 1;
    }
    final hasAnyEB =
        _workshops.any((w) => NachnaTheme.hasEarlyBird(w.pricingInfo));

    final filtered = _workshops.where((w) {
      if (_selectedDateKey != 'all' && _dateKey(w.date) != _selectedDateKey) {
        return false;
      }
      if (_earlyBirdOnly && !NachnaTheme.hasEarlyBird(w.pricingInfo)) {
        return false;
      }
      return true;
    }).toList();

    final grouped = <String, List<WorkshopListItem>>{};
    for (final w in filtered) {
      grouped.putIfAbsent(_dateLong(w.date), () => []).add(w);
    }

    return Scaffold(
      backgroundColor: NachnaTheme.bg,
      appBar: AppBar(
        title: Text(studioName),
        actions: [
          IconButton(
            onPressed: _shareStudio,
            icon: const Icon(Icons.ios_share_rounded, size: 20),
          ),
        ],
      ),
      body: NachnaCanvas(
        child: RefreshIndicator(
          color: NachnaTheme.accent,
          onRefresh: _loadWorkshops,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            slivers: [
              // Studio Hero Card matching /web/{studio_id}
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Container(
                    decoration: NachnaTheme.cardDecoration(radius: 20),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(19),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(height: 4, color: accent),
                          Padding(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      width: 68,
                                      height: 68,
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: NachnaTheme.surface,
                                        borderRadius: BorderRadius.circular(16),
                                        border: Border.all(
                                            color: NachnaTheme.border),
                                      ),
                                      child: CachedImage(
                                        imageUrl: logoUrl,
                                        width: 52,
                                        height: 52,
                                        fit: BoxFit.contain,
                                        placeholderIcon: Icons.business_rounded,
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
                                                decoration: BoxDecoration(
                                                  color: accent,
                                                  shape: BoxShape.circle,
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              Flexible(
                                                child: Text(
                                                  '${area.toUpperCase()}, ${cityName.toUpperCase()}',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w700,
                                                    letterSpacing: 0.7,
                                                    color: accent,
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
                                                  studioName,
                                                  style: const TextStyle(
                                                    fontSize: 24,
                                                    fontWeight: FontWeight.w800,
                                                    letterSpacing: -0.6,
                                                    color: NachnaTheme.ink,
                                                  ),
                                                ),
                                              ),
                                              if (widget.studio.instagramLink
                                                  .isNotEmpty) ...[
                                                const SizedBox(width: 8),
                                                InstagramIconButton(
                                                  instagramUrl: widget
                                                      .studio.instagramLink,
                                                  size: 30,
                                                  iconSize: 19,
                                                  tooltip:
                                                      'Open $studioName on Instagram',
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            _loading
                                                ? 'Loading schedule...'
                                                : '${_workshops.length} upcoming workshop${_workshops.length == 1 ? '' : 's'}',
                                            style: const TextStyle(
                                              fontSize: 13.5,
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
                                      child: Consumer<ReactionProvider>(
                                        builder: (context, reactionProvider, _) {
                                          final isNotified = reactionProvider
                                              .isStudioNotified(widget.studio.id);
                                          return ElevatedButton.icon(
                                            onPressed: () async {
                                              final wasNotified = isNotified;
                                              final messenger =
                                                  ScaffoldMessenger.of(context);
                                              await reactionProvider
                                                  .toggleStudioReaction(
                                                widget.studio.id,
                                                ReactionType.NOTIFY,
                                              );
                                              if (!wasNotified &&
                                                  !NotificationService()
                                                      .permissionsGranted) {
                                                await NotificationService()
                                                    .requestPermissionsAndGetToken();
                                              }
                                              if (!mounted) return;
                                              messenger.showSnackBar(
                                                SnackBar(
                                                  content: Text(
                                                    wasNotified
                                                        ? 'Alerts turned off for $studioName'
                                                        : 'You\'ll get alerts when $studioName posts new workshops',
                                                  ),
                                                  duration:
                                                      const Duration(seconds: 2),
                                                ),
                                              );
                                            },
                                            icon: Icon(
                                              isNotified
                                                  ? Icons
                                                      .notifications_active_rounded
                                                  : Icons
                                                      .notifications_none_rounded,
                                              size: 16,
                                            ),
                                            label: Text(
                                              isNotified
                                                  ? 'Alerts On'
                                                  : 'Get Alerts',
                                            ),
                                            style: ElevatedButton.styleFrom(
                                              elevation: 0,
                                              backgroundColor: isNotified
                                                  ? NachnaTheme.accent
                                                  : NachnaTheme.subtle,
                                              foregroundColor: isNotified
                                                  ? Colors.white
                                                  : NachnaTheme.ink,
                                              side: BorderSide(
                                                color: isNotified
                                                    ? NachnaTheme.accent
                                                    : NachnaTheme.border,
                                              ),
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                              ),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      vertical: 11),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: _shareStudio,
                                        icon: const Icon(
                                            Icons.ios_share_rounded,
                                            size: 15),
                                        label: const Text('Share Studio'),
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
                          onPressed: _loadWorkshops,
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
                            'No upcoming workshops posted yet',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: NachnaTheme.ink,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Check back soon for new classes at $studioName.',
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
              else ...[
                // Date + Early Bird chips
                SliverToBoxAdapter(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _chip(
                          'All dates (${_workshops.length})',
                          _selectedDateKey == 'all',
                          () => setState(() => _selectedDateKey = 'all'),
                        ),
                        ...dateCounts.entries.map(
                          (e) => Padding(
                            padding: const EdgeInsets.only(left: 7),
                            child: _chip(
                              '${e.key} (${e.value})',
                              _selectedDateKey == e.key,
                              () => setState(() => _selectedDateKey = e.key),
                            ),
                          ),
                        ),
                        if (hasAnyEB)
                          Padding(
                            padding: const EdgeInsets.only(left: 7),
                            child: _chip(
                              'Early Bird',
                              _earlyBirdOnly,
                              () => setState(
                                  () => _earlyBirdOnly = !_earlyBirdOnly),
                              coral: true,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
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
                              final tiers = NachnaTheme.parsePriceTiers(
                                  w.currentPrice, w.pricingInfo);
                              return WorkshopTimelineCard(
                                song: NachnaTheme.titleCase(
                                    w.song ?? 'Choreography Session'),
                                artist: NachnaTheme.titleCase(
                                    w.by ?? 'Guest Choreographer'),
                                time: (w.time ?? 'TBA').trim(),
                                studioId: widget.studio.id,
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
                                artistImageUrls: resolveWorkshopArtistImages(
                                    w.artistImageUrls, w.artistIdList),
                                onTap: () => _openModal(w, area),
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
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap,
      {bool coral = false}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? (coral ? NachnaTheme.accent : NachnaTheme.ink)
              : NachnaTheme.subtle,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
            color: selected ? Colors.white : NachnaTheme.ink2,
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/artist.dart';
import '../models/studio.dart';
import '../models/workshop.dart';
import '../providers/city_provider.dart';
import '../services/api_service.dart';
import '../theme/nachna_theme.dart';
import '../widgets/cached_image.dart';
import '../widgets/city_selector_pill.dart';
import '../widgets/workshop_detail_modal.dart';
import '../widgets/workshop_timeline_card.dart';
import 'artist_detail_screen.dart';
import 'studio_detail_screen.dart';

class WorkshopsScreen extends StatefulWidget {
  const WorkshopsScreen({super.key});

  @override
  State<WorkshopsScreen> createState() => _WorkshopsScreenState();
}

class _WorkshopsScreenState extends State<WorkshopsScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  final ApiService _apiService = ApiService();
  final TextEditingController _searchController = TextEditingController();

  String? _loadedCity;
  bool _loading = true;
  String? _error;

  List<WorkshopListItem> _allWorkshops = [];
  Map<String, Studio> _studioMap = {};
  List<Studio> _studios = [];
  Map<String, int> _artistFollowers = {};

  String _selectedDateKey = 'all';
  String _selectedStudioId = 'all';
  bool _earlyBirdOnly = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      if (_searchController.text != _query) {
        setState(() => _query = _searchController.text);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final city = context.watch<CityProvider>().selectedCity;
    if (_loadedCity != city) {
      _loadedCity = city;
      _loadData(city);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _applyLoadedData(
    CategorizedWorkshopResponse catResp,
    List<Studio> studios,
    List<Artist> artists,
  ) {
    final followerMap = <String, int>{
      for (final a in artists)
        if (a.followerCount != null) a.id: a.followerCount!,
    };
    final flat = <WorkshopListItem>[];
    for (final day in catResp.thisWeek) {
      flat.addAll(day.workshops);
    }
    flat.addAll(catResp.postThisWeek);
    flat.sort((a, b) => a.timestampEpoch.compareTo(b.timestampEpoch));

    final counts = <String, int>{};
    for (final w in flat) {
      counts[w.studioId] = (counts[w.studioId] ?? 0) + 1;
    }
    final sortedStudios = List<Studio>.from(studios)
      ..sort((a, b) => (counts[b.id] ?? 0).compareTo(counts[a.id] ?? 0));

    setState(() {
      _allWorkshops = flat;
      _studios = sortedStudios;
      _studioMap = {for (final s in sortedStudios) s.id: s};
      _artistFollowers = followerMap;
      _loading = false;
      _error = null;
    });
  }

  Future<void> _loadData(String city, {bool forceRefresh = false}) async {
    bool hydratedFromCache = false;
    if (!forceRefresh) {
      // Instant stale-while-revalidate hydration from memory or disk cache (<30ms)
      final cached = await Future.wait<dynamic>([
        _apiService.getCachedWorkshops(city: city),
        _apiService.getCachedStudios(city: city),
        _apiService.getCachedArtists(hasWorkshops: true, city: city),
      ]);
      if (!mounted || _loadedCity != city) return;
      final cWs = cached[0] as CategorizedWorkshopResponse?;
      final cSt = cached[1] as List<Studio>?;
      final cArt = cached[2] as List<Artist>?;
      if (cWs != null && cSt != null) {
        hydratedFromCache = true;
        _selectedDateKey = 'all';
        _selectedStudioId = 'all';
        _earlyBirdOnly = false;
        _applyLoadedData(cWs, cSt, cArt ?? const <Artist>[]);
      }
    }

    if (!hydratedFromCache) {
      setState(() {
        _loading = true;
        _error = null;
        _selectedDateKey = 'all';
        _selectedStudioId = 'all';
        _earlyBirdOnly = false;
      });
    }

    try {
      final results = await Future.wait<dynamic>([
        _apiService.fetchAllWorkshops(city: city, forceRefresh: forceRefresh),
        _apiService.fetchStudios(city: city, forceRefresh: forceRefresh),
        _apiService
            .fetchArtists(hasWorkshops: true, city: city, forceRefresh: forceRefresh)
            .catchError((_) => <Artist>[]),
      ]);

      if (!mounted || _loadedCity != city) return;

      _applyLoadedData(
        results[0] as CategorizedWorkshopResponse,
        results[1] as List<Studio>,
        results[2] as List<Artist>,
      );
    } catch (e) {
      if (!mounted || _loadedCity != city) return;
      if (!hydratedFromCache && _allWorkshops.isEmpty) {
        setState(() {
          _error = 'Could not load workshops right now.';
          _loading = false;
        });
      }
    }
  }

  _DateParts _parseDate(String? rawDate) {
    final raw = (rawDate ?? '').trim();
    final m = RegExp(
      r'^(\d+)(?:st|nd|rd|th)?\s+([A-Za-z]+)(?:\s*\(([^)]+)\))?',
      caseSensitive: false,
    ).firstMatch(raw);
    if (m != null) {
      final num = m.group(1)!;
      final mon = m.group(2)!.substring(0, m.group(2)!.length.clamp(0, 3));
      final capMon = mon[0].toUpperCase() + mon.substring(1).toLowerCase();
      final dayRaw = m.group(3) ?? '';
      final dayShort = dayRaw.isNotEmpty
          ? dayRaw.substring(0, dayRaw.length.clamp(0, 3))
          : '';
      final capDay = dayShort.isNotEmpty
          ? dayShort[0].toUpperCase() + dayShort.substring(1).toLowerCase()
          : '';
      const dayFull = {
        'Mon': 'Monday',
        'Tue': 'Tuesday',
        'Wed': 'Wednesday',
        'Thu': 'Thursday',
        'Fri': 'Friday',
        'Sat': 'Saturday',
        'Sun': 'Sunday',
      };
      return _DateParts(
        key: '$num $capMon',
        shortLabel: capDay.isNotEmpty ? '$capDay $num $capMon' : '$num $capMon',
        longLabel: dayFull.containsKey(capDay)
            ? '${dayFull[capDay]}, $num $capMon'
            : '$num $capMon',
      );
    }
    final fb = raw.isNotEmpty ? raw : 'Upcoming';
    return _DateParts(key: fb, shortLabel: fb, longLabel: fb);
  }

  String? _primaryArtistImg(WorkshopListItem w) {
    if (w.artistImageUrls != null &&
        w.artistImageUrls!.isNotEmpty &&
        (w.artistImageUrls!.first?.isNotEmpty ?? false)) {
      return w.artistImageUrls!.first;
    }
    if (w.artistIdList != null && w.artistIdList!.isNotEmpty) {
      return 'https://nachna.com/api/image/artist/${w.artistIdList!.first}';
    }
    return null;
  }

  void _openWorkshopModal(WorkshopListItem w) {
    final studio = _studioMap[w.studioId];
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
        (w.artistIdList != null && w.artistIdList!.isNotEmpty)
            ? w.artistIdList!.first
            : null;

    WorkshopDetailModal.show(
      context,
      workshop: session,
      studioName: w.studioName,
      studioArea: studio?.area,
      onOpenStudio: studio != null
          ? () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => StudioDetailScreen(studio: studio),
                ),
              )
          : null,
      onOpenArtist: firstArtistId != null
          ? () {
              Navigator.of(context).pop();
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ArtistDetailScreen(
                    artist: Artist(
                      id: firstArtistId,
                      name: w.by ?? firstArtistId,
                      imageUrl: _primaryArtistImg(w),
                      instagramLink:
                          (w.artistInstagramLinks?.isNotEmpty ?? false) &&
                                  w.artistInstagramLinks!.first != null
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
    super.build(context);
    final cityProvider = context.watch<CityProvider>();
    final cityName = cityProvider.selectedCityName;

    // Build date chip list
    final dateMap = <String, _DateBucket>{};
    for (final w in _allWorkshops) {
      final dp = _parseDate(w.date);
      final bucket = dateMap.putIfAbsent(
        dp.key,
        () => _DateBucket(parts: dp, count: 0),
      );
      bucket.count++;
    }
    final dateBuckets = dateMap.values.toList();
    final hasAnyEarlyBird =
        _allWorkshops.any((w) => NachnaTheme.hasEarlyBird(w.pricingInfo));

    // Apply filters
    final q = _query.trim().toLowerCase();
    final filtered = _allWorkshops.where((w) {
      if (_selectedDateKey != 'all' &&
          _parseDate(w.date).key != _selectedDateKey) {
        return false;
      }
      if (_selectedStudioId != 'all' && w.studioId != _selectedStudioId) {
        return false;
      }
      if (_earlyBirdOnly && !NachnaTheme.hasEarlyBird(w.pricingInfo)) {
        return false;
      }
      if (q.isNotEmpty) {
        final area = NachnaTheme.studioArea(
          w.studioId,
          apiArea: _studioMap[w.studioId]?.area,
          fallback: cityName,
        );
        final hay =
            '${w.song ?? ''} ${w.by ?? ''} ${w.studioName} $area'.toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    // Featured Workshops: top 5 in the city sorted by artist Instagram follower count (unique artists)
    final isUnfiltered = _selectedDateKey == 'all' &&
        _selectedStudioId == 'all' &&
        !_earlyBirdOnly &&
        q.isEmpty;
    final spotlightPicks = <WorkshopListItem>[];
    if (isUnfiltered) {
      int maxFollowersFor(WorkshopListItem w) {
        int best = 0;
        for (final id in w.artistIdList ?? const <String>[]) {
          final cnt = _artistFollowers[id] ?? 0;
          if (cnt > best) best = cnt;
        }
        return best;
      }

      final ranked = List<WorkshopListItem>.from(_allWorkshops)
        ..sort((a, b) {
          final fb = maxFollowersFor(b);
          final fa = maxFollowersFor(a);
          if (fb != fa) return fb.compareTo(fa);
          return a.timestampEpoch.compareTo(b.timestampEpoch);
        });

      final seenArtists = <String>{};
      for (final w in ranked) {
        final img = _primaryArtistImg(w);
        final primaryId = (w.artistIdList?.isNotEmpty ?? false)
            ? w.artistIdList!.first.toLowerCase()
            : '';
        final artistKey = primaryId.isNotEmpty
            ? primaryId
            : (w.by ?? '').trim().toLowerCase();
        if (img != null && (artistKey.isEmpty || !seenArtists.contains(artistKey))) {
          spotlightPicks.add(w);
          if (artistKey.isNotEmpty) seenArtists.add(artistKey);
        }
        if (spotlightPicks.length == 5) break;
      }
    }

    // Group filtered workshops by day label
    final grouped = <String, List<WorkshopListItem>>{};
    for (final w in filtered) {
      final label = _parseDate(w.date).longLabel;
      grouped.putIfAbsent(label, () => []).add(w);
    }

    // Studios with active classes for quick filter bar
    final studioCounts = <String, int>{};
    for (final w in _allWorkshops) {
      studioCounts[w.studioId] = (studioCounts[w.studioId] ?? 0) + 1;
    }
    final activeStudios =
        _studios.where((s) => (studioCounts[s.id] ?? 0) > 0).toList();

    return Scaffold(
      backgroundColor: NachnaTheme.bg,
      body: NachnaCanvas(
        child: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            color: NachnaTheme.accent,
            onRefresh: () => _loadData(cityProvider.selectedCity, forceRefresh: true),
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              slivers: [
                // Sticky-feel Header: nachna. + Location Selector + Search
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: const [
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: NachnaWordmark(fontSize: 23),
                              ),
                            ),
                            SizedBox(width: 8),
                            CitySelectorPill(),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Container(
                          constraints: const BoxConstraints(minHeight: 42),
                          decoration: BoxDecoration(
                            color: NachnaTheme.subtle,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: NachnaTheme.border),
                          ),
                          child: TextField(
                            controller: _searchController,
                            style: const TextStyle(
                              fontSize: 14,
                              color: NachnaTheme.ink,
                            ),
                            decoration: InputDecoration(
                              hintText: 'Search song, artist, or studio...',
                              hintStyle: const TextStyle(
                                color: NachnaTheme.ink3,
                                fontSize: 13.5,
                              ),
                              prefixIcon: const Icon(
                                Icons.search_rounded,
                                size: 18,
                                color: NachnaTheme.ink3,
                              ),
                              suffixIcon: _query.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        size: 16,
                                        color: NachnaTheme.ink2,
                                      ),
                                      onPressed: () =>
                                          _searchController.clear(),
                                    )
                                  : null,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              contentPadding: const EdgeInsets.symmetric(
                                vertical: 10,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Feed Title & Eyebrow
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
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
                            const SizedBox(width: 7),
                            Text(
                              '${cityName.toUpperCase()} LIVE SCHEDULE',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.9,
                                color: NachnaTheme.accent,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Dance Workshops This Week',
                          style: TextStyle(
                            fontSize: 27,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.7,
                            color: NachnaTheme.ink,
                            height: 1.12,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _loading
                              ? 'Loading live classes across $cityName studios...'
                              : '${_allWorkshops.length} upcoming classes across ${_studios.length} $cityName studios',
                          style: const TextStyle(
                            fontSize: 13.5,
                            color: NachnaTheme.ink2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Loading / Error states
                if (_loading)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Padding(
                        padding: EdgeInsets.only(bottom: 80),
                        child: CircularProgressIndicator(
                          color: NachnaTheme.accent,
                          strokeWidth: 2.5,
                        ),
                      ),
                    ),
                  )
                else if (_error != null)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _error!,
                              style: const TextStyle(
                                color: NachnaTheme.ink2,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 12),
                            ElevatedButton(
                              onPressed: () =>
                                  _loadData(cityProvider.selectedCity),
                              child: const Text('Try Again'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                else ...[
                  // Weekend Visual Spotlight
                  if (spotlightPicks.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.fromLTRB(16, 0, 16, 10),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Featured Workshops',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: NachnaTheme.ink,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                                Text(
                                  'Top choreographers',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: NachnaTheme.ink3,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(
                            height: 174,
                            child: ListView.separated(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              scrollDirection: Axis.horizontal,
                              itemCount: spotlightPicks.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(width: 10),
                              itemBuilder: (context, idx) {
                                final w = spotlightPicks[idx];
                                return _SpotlightCard(
                                  song: NachnaTheme.titleCase(
                                      w.song ?? 'Choreography Session'),
                                  artist: NachnaTheme.titleCase(
                                      w.by ?? 'Guest Choreographer'),
                                  studioName: w.studioName,
                                  dateLabel: _parseDate(w.date).shortLabel,
                                  priceLabel: NachnaTheme.formatPrice(
                                      w.currentPrice, w.pricingInfo),
                                  imageUrls: resolveWorkshopArtistImages(
                                      w.artistImageUrls, w.artistIdList),
                                  onTap: () => _openWorkshopModal(w),
                                );
                              },
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],
                      ),
                    ),

                  // Date + Early Bird filter chips
                  SliverToBoxAdapter(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _FilterPill(
                            label: 'All dates',
                            count: _allWorkshops.length,
                            selected: _selectedDateKey == 'all',
                            onTap: () =>
                                setState(() => _selectedDateKey = 'all'),
                          ),
                          ...dateBuckets.map(
                            (b) => Padding(
                              padding: const EdgeInsets.only(left: 7),
                              child: _FilterPill(
                                label: b.parts.shortLabel,
                                count: b.count,
                                selected: _selectedDateKey == b.parts.key,
                                onTap: () => setState(
                                    () => _selectedDateKey = b.parts.key),
                              ),
                            ),
                          ),
                          if (hasAnyEarlyBird)
                            Padding(
                              padding: const EdgeInsets.only(left: 7),
                              child: _FilterPill(
                                label: 'Early Bird',
                                selected: _earlyBirdOnly,
                                isCoral: true,
                                onTap: () => setState(
                                    () => _earlyBirdOnly = !_earlyBirdOnly),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),

                  // Studio Quick Filter Strip
                  if (activeStudios.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              _StudioQuickChip(
                                label: 'All studios',
                                selected: _selectedStudioId == 'all',
                                onTap: () =>
                                    setState(() => _selectedStudioId = 'all'),
                              ),
                              ...activeStudios.map(
                                (s) => Padding(
                                  padding: const EdgeInsets.only(left: 7),
                                  child: _StudioQuickChip(
                                    label: s.name,
                                    logoUrl:
                                        'https://nachna.com/api/image/studio/${s.id}',
                                    selected: _selectedStudioId == s.id,
                                    onTap: () => setState(() {
                                      _selectedStudioId =
                                          _selectedStudioId == s.id
                                              ? 'all'
                                              : s.id;
                                    }),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // Chronological Workshop Timeline
                  if (filtered.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 28, 16, 120),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 36,
                          ),
                          decoration: NachnaTheme.cardDecoration(radius: 16),
                          child: Column(
                            children: [
                              const Text(
                                'No workshops match these filters',
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700,
                                  color: NachnaTheme.ink,
                                ),
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'Try another date or clear your current filters.',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: NachnaTheme.ink2,
                                ),
                              ),
                              const SizedBox(height: 14),
                              OutlinedButton(
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() {
                                    _selectedDateKey = 'all';
                                    _selectedStudioId = 'all';
                                    _earlyBirdOnly = false;
                                    _query = '';
                                  });
                                },
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: NachnaTheme.ink,
                                  side: const BorderSide(
                                    color: NachnaTheme.borderStrong,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                                child: const Text('Show all workshops'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  else ...[
                    const SliverToBoxAdapter(child: SizedBox(height: 8)),
                    ...grouped.entries.map((entry) {
                      final dayItems = entry.value;
                      final textScale =
                          MediaQuery.textScalerOf(context).scale(16) / 16.0;
                      return SliverMainAxisGroup(
                        key: ValueKey('day-group-${entry.key}'),
                        slivers: [
                          SliverPersistentHeader(
                            pinned: true,
                            delegate: StickyTimelineDayHeaderDelegate(
                              label: entry.key,
                              count: dayItems.length,
                              textScale: textScale,
                            ),
                          ),
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                            sliver: SliverList(
                              delegate: SliverChildBuilderDelegate(
                                (context, idx) {
                                  final w = dayItems[idx];
                                  final studio = _studioMap[w.studioId];
                                  final tiers = NachnaTheme.parsePriceTiers(
                                      w.currentPrice, w.pricingInfo);
                                  return WorkshopTimelineCard(
                                    song: NachnaTheme.titleCase(
                                        w.song ?? 'Choreography Session'),
                                    artist: NachnaTheme.titleCase(
                                        w.by ?? 'Guest Choreographer'),
                                    time: (w.time ?? 'TBA').trim(),
                                    studioId: w.studioId,
                                    studioName: w.studioName,
                                    area: NachnaTheme.studioArea(
                                      w.studioId,
                                      apiArea: studio?.area,
                                      fallback: cityName,
                                    ),
                                    priceLabel: NachnaTheme.formatPrice(
                                        w.currentPrice, w.pricingInfo),
                                    tierCount: tiers.length,
                                    hasEarlyBird: NachnaTheme.hasEarlyBird(
                                        w.pricingInfo),
                                    hasChoreoReel:
                                        w.choreoInstaLink?.isNotEmpty ?? false,
                                    choreoInstaLink: w.choreoInstaLink,
                                    artistImageUrls:
                                        resolveWorkshopArtistImages(
                                            w.artistImageUrls, w.artistIdList),
                                    onTap: () => _openWorkshopModal(w),
                                  );
                                },
                                childCount: dayItems.length,
                              ),
                            ),
                          ),
                        ],
                      );
                    }),
                    const SliverToBoxAdapter(child: SizedBox(height: 98)),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DateParts {
  final String key;
  final String shortLabel;
  final String longLabel;
  const _DateParts({
    required this.key,
    required this.shortLabel,
    required this.longLabel,
  });
}

class _DateBucket {
  final _DateParts parts;
  int count;
  _DateBucket({required this.parts, required this.count});
}

class _SpotlightCard extends StatelessWidget {
  final String song;
  final String artist;
  final String studioName;
  final String dateLabel;
  final String priceLabel;
  final List<String> imageUrls;
  final VoidCallback onTap;

  const _SpotlightCard({
    required this.song,
    required this.artist,
    required this.studioName,
    required this.dateLabel,
    required this.priceLabel,
    required this.imageUrls,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Container(
          width: 246,
          color: NachnaTheme.darkSurface,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (imageUrls.isNotEmpty)
                CachedImage(
                  imageUrl: imageUrls.first,
                  width: 246,
                  height: 174,
                  fit: BoxFit.cover,
                  borderRadius: 0,
                  alignment: Alignment.topCenter,
                ),
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withOpacity(0.12),
                      Colors.black.withOpacity(0.78),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.92),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            dateLabel,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: NachnaTheme.ink,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(0.65),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            priceLabel,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          song,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            letterSpacing: -0.2,
                            height: 1.2,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            if (imageUrls.length > 1) ...[
                              SizedBox(
                                width: 22 + (imageUrls.take(3).length - 1) * 13,
                                height: 22,
                                child: Stack(
                                  children: List.generate(
                                    imageUrls.take(3).length,
                                    (i) => Positioned(
                                      left: i * 13.0,
                                      child: Container(
                                        width: 22,
                                        height: 22,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: Colors.white,
                                            width: 1.5,
                                          ),
                                        ),
                                        child: CachedImage.circular(
                                          imageUrl: imageUrls[i],
                                          size: 19,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Expanded(
                              child: Text(
                                '$artist · $studioName',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.white.withOpacity(0.84),
                                  fontWeight: FontWeight.w500,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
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
    );
  }
}

class _FilterPill extends StatelessWidget {
  final String label;
  final int? count;
  final bool selected;
  final bool isCoral;
  final VoidCallback onTap;

  const _FilterPill({
    required this.label,
    this.count,
    required this.selected,
    this.isCoral = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? (isCoral ? NachnaTheme.accent : NachnaTheme.ink)
        : NachnaTheme.subtle;
    final fg = selected ? Colors.white : NachnaTheme.ink2;

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 13),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: fg,
              ),
            ),
            if (count != null) ...[
              const SizedBox(width: 5),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 11.5,
                  color: fg.withOpacity(0.7),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StudioQuickChip extends StatelessWidget {
  final String label;
  final String? logoUrl;
  final bool selected;
  final VoidCallback onTap;

  const _StudioQuickChip({
    required this.label,
    this.logoUrl,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 11),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? NachnaTheme.ink : NachnaTheme.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? NachnaTheme.ink : NachnaTheme.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (logoUrl != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: CachedImage(
                  imageUrl: logoUrl,
                  width: 16,
                  height: 16,
                  fit: BoxFit.contain,
                  placeholderIcon: Icons.business_rounded,
                ),
              ),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? Colors.white : NachnaTheme.ink2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

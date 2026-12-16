import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/studio.dart';
import '../models/workshop.dart';
import '../providers/city_provider.dart';
import '../services/api_service.dart';
import '../theme/nachna_theme.dart';
import '../widgets/cached_image.dart';
import '../widgets/city_selector_pill.dart';
import '../widgets/instagram_icon_button.dart';
import 'studio_detail_screen.dart';

class StudiosScreen extends StatefulWidget {
  const StudiosScreen({super.key});

  @override
  State<StudiosScreen> createState() => _StudiosScreenState();
}

class _StudiosScreenState extends State<StudiosScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  final ApiService _apiService = ApiService();

  String? _loadedCity;
  bool _loading = true;
  String? _error;
  List<Studio> _studios = [];
  Map<String, int> _workshopCounts = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final city = context.watch<CityProvider>().selectedCity;
    if (_loadedCity != city) {
      _loadedCity = city;
      _loadStudios(city);
    }
  }

  void _applyStudios(List<Studio> studios, CategorizedWorkshopResponse wsResp) {
    final counts = <String, int>{};
    for (final d in wsResp.thisWeek) {
      for (final w in d.workshops) {
        counts[w.studioId] = (counts[w.studioId] ?? 0) + 1;
      }
    }
    for (final w in wsResp.postThisWeek) {
      counts[w.studioId] = (counts[w.studioId] ?? 0) + 1;
    }
    final sorted = List<Studio>.from(studios)
      ..sort((a, b) => (counts[b.id] ?? 0).compareTo(counts[a.id] ?? 0));
    setState(() {
      _studios = sorted;
      _workshopCounts = counts;
      _loading = false;
      _error = null;
    });
  }

  Future<void> _loadStudios(String city, {bool forceRefresh = false}) async {
    bool hydrated = false;
    if (!forceRefresh) {
      final cached = await Future.wait<dynamic>([
        _apiService.getCachedStudios(city: city),
        _apiService.getCachedWorkshops(city: city),
      ]);
      if (!mounted || _loadedCity != city) return;
      final cSt = cached[0] as List<Studio>?;
      final cWs = cached[1] as CategorizedWorkshopResponse?;
      if (cSt != null) {
        hydrated = true;
        _applyStudios(
          cSt,
          cWs ?? CategorizedWorkshopResponse(thisWeek: [], postThisWeek: []),
        );
      }
    }
    if (!hydrated) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final results = await Future.wait<dynamic>([
        _apiService.fetchStudios(city: city, forceRefresh: forceRefresh),
        _apiService
            .fetchAllWorkshops(city: city, forceRefresh: forceRefresh)
            .catchError(
              (_) => CategorizedWorkshopResponse(thisWeek: [], postThisWeek: []),
            ),
      ]);
      if (!mounted || _loadedCity != city) return;
      _applyStudios(
        results[0] as List<Studio>,
        results[1] as CategorizedWorkshopResponse,
      );
    } catch (e) {
      if (!mounted || _loadedCity != city) return;
      if (!hydrated && _studios.isEmpty) {
        setState(() {
          _error = 'Could not load studios right now.';
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cityProvider = context.watch<CityProvider>();
    final cityName = cityProvider.selectedCityName;

    return Scaffold(
      backgroundColor: NachnaTheme.bg,
      body: NachnaCanvas(
        child: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            color: NachnaTheme.accent,
            onRefresh: () => _loadStudios(cityProvider.selectedCity, forceRefresh: true),
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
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
                        const SizedBox(height: 18),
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
                              '${cityName.toUpperCase()} PARTNER STUDIOS',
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
                        Text(
                          'Studios in $cityName',
                          style: const TextStyle(
                            fontSize: 27,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.7,
                            color: NachnaTheme.ink,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _loading
                              ? 'Loading partner studios...'
                              : '${_studios.length} partner studio${_studios.length == 1 ? '' : 's'}',
                          style: const TextStyle(
                            fontSize: 13.5,
                            color: NachnaTheme.ink2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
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
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _error!,
                            style: const TextStyle(color: NachnaTheme.ink2),
                          ),
                          const SizedBox(height: 12),
                          ElevatedButton(
                            onPressed: () =>
                                _loadStudios(cityProvider.selectedCity),
                            child: const Text('Try Again'),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 110),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final studio = _studios[index];
                          final count = _workshopCounts[studio.id] ?? 0;
                          final area = NachnaTheme.studioArea(
                            studio.id,
                            apiArea: studio.area,
                            fallback: cityName,
                          );
                          final accent = NachnaTheme.studioColor(studio.id);
                          final logoUrl =
                              studio.imageUrl?.isNotEmpty == true
                                  ? studio.imageUrl
                                  : 'https://nachna.com/api/image/studio/${studio.id}';

                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Material(
                              color: NachnaTheme.surface,
                              borderRadius: BorderRadius.circular(16),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(16),
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        StudioDetailScreen(studio: studio),
                                  ),
                                ),
                                child: Container(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(16),
                                    border:
                                        Border.all(color: NachnaTheme.border),
                                    boxShadow: [
                                      BoxShadow(
                                        color: NachnaTheme.ink
                                            .withOpacity(0.035),
                                        blurRadius: 14,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(15),
                                    child: IntrinsicHeight(
                                      child: Row(
                                        children: [
                                          Container(width: 4, color: accent),
                                          Expanded(
                                            child: Padding(
                                              padding: const EdgeInsets.all(14),
                                              child: Row(
                                                children: [
                                                  Container(
                                                    width: 52,
                                                    height: 52,
                                                    padding:
                                                        const EdgeInsets.all(6),
                                                    decoration: BoxDecoration(
                                                      color: NachnaTheme.surface,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              12),
                                                      border: Border.all(
                                                          color: NachnaTheme
                                                              .border),
                                                    ),
                                                    child: CachedImage(
                                                      imageUrl: logoUrl,
                                                      width: 40,
                                                      height: 40,
                                                      fit: BoxFit.contain,
                                                      placeholderIcon: Icons
                                                          .business_rounded,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 14),
                                                  Expanded(
                                                    child: Column(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      mainAxisAlignment:
                                                          MainAxisAlignment
                                                              .center,
                                                      children: [
                                                        Text(
                                                          NachnaTheme.titleCase(
                                                              studio.name),
                                                          style:
                                                              const TextStyle(
                                                            fontSize: 16,
                                                            fontWeight:
                                                                FontWeight.w800,
                                                            color:
                                                                NachnaTheme.ink,
                                                            letterSpacing: -0.2,
                                                          ),
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                        ),
                                                        const SizedBox(
                                                            height: 3),
                                                        Text(
                                                          '$area · $cityName',
                                                          style:
                                                              const TextStyle(
                                                            fontSize: 13,
                                                            color: NachnaTheme
                                                                .ink2,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 10,
                                                      vertical: 5,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: count > 0
                                                          ? NachnaTheme
                                                              .accentSoft
                                                          : NachnaTheme.subtle,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              999),
                                                    ),
                                                    child: Text(
                                                      '$count live',
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: count > 0
                                                            ? NachnaTheme.accent
                                                            : NachnaTheme.ink3,
                                                      ),
                                                    ),
                                                  ),
                                                  if (studio.instagramLink
                                                      .isNotEmpty) ...[
                                                    const SizedBox(width: 8),
                                                    InstagramIconButton(
                                                      instagramUrl:
                                                          studio.instagramLink,
                                                      size: 26,
                                                      iconSize: 16,
                                                      tooltip:
                                                          'Open ${studio.name} on Instagram',
                                                    ),
                                                  ],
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
                        },
                        childCount: _studios.length,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

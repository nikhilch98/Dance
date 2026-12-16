import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/artist.dart';
import '../providers/city_provider.dart';
import '../services/api_service.dart';
import '../theme/nachna_theme.dart';
import '../widgets/cached_image.dart';
import '../widgets/city_selector_pill.dart';
import '../widgets/reaction_buttons.dart';
import 'artist_detail_screen.dart';

class ArtistsScreen extends StatefulWidget {
  const ArtistsScreen({super.key});

  @override
  State<ArtistsScreen> createState() => _ArtistsScreenState();
}

class _ArtistsScreenState extends State<ArtistsScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  final ApiService _apiService = ApiService();
  final TextEditingController _searchController = TextEditingController();

  String? _loadedCity;
  bool _loading = true;
  String? _error;
  List<Artist> _allArtists = [];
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
      _loadArtists(city);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadArtists(String city, {bool forceRefresh = false}) async {
    bool hydrated = false;
    if (!forceRefresh) {
      final cached = await _apiService.getCachedArtists(
        hasWorkshops: true,
        city: city,
      );
      if (!mounted || _loadedCity != city) return;
      if (cached != null) {
        hydrated = true;
        setState(() {
          _allArtists = cached;
          _loading = false;
          _error = null;
        });
      }
    }
    if (!hydrated) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final artists = await _apiService.fetchArtists(
        hasWorkshops: true,
        city: city,
        forceRefresh: forceRefresh,
      );
      if (!mounted || _loadedCity != city) return;
      setState(() {
        _allArtists = artists;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || _loadedCity != city) return;
      if (!hydrated && _allArtists.isEmpty) {
        setState(() {
          _error = 'Could not load choreographers right now.';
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
    final q = _query.trim().toLowerCase();

    final displayed = q.isEmpty
        ? _allArtists
        : _allArtists
            .where((a) =>
                a.name.toLowerCase().contains(q) ||
                a.id.toLowerCase().contains(q))
            .toList();

    return Scaffold(
      backgroundColor: NachnaTheme.bg,
      body: NachnaCanvas(
        child: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            color: NachnaTheme.accent,
            onRefresh: () => _loadArtists(cityProvider.selectedCity, forceRefresh: true),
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
                              hintText: 'Search choreographers...',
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
                              contentPadding:
                                  const EdgeInsets.symmetric(vertical: 10),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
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
                              'TEACHING IN ${cityName.toUpperCase()}',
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
                          'Choreographers',
                          style: TextStyle(
                            fontSize: 27,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.7,
                            color: NachnaTheme.ink,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _loading
                              ? 'Loading active choreographers...'
                              : '${displayed.length} choreographer${displayed.length == 1 ? '' : 's'} with upcoming classes',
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
                          Text(_error!,
                              style: const TextStyle(color: NachnaTheme.ink2)),
                          const SizedBox(height: 12),
                          ElevatedButton(
                            onPressed: () =>
                                _loadArtists(cityProvider.selectedCity),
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
                          final artist = displayed[index];
                          final displayName =
                              NachnaTheme.titleCase(artist.name);
                          final followers = NachnaTheme.formatFollowerCount(
                              artist.followerCount);
                          final avatarUrl = artist.imageUrl?.isNotEmpty == true
                              ? artist.imageUrl
                              : 'https://nachna.com/api/image/artist/${artist.id}';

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
                                        ArtistDetailScreen(artist: artist),
                                  ),
                                ),
                                child: Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration:
                                      NachnaTheme.cardDecoration(radius: 16),
                                  child: Row(
                                    children: [
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(14),
                                        child: Container(
                                          width: 54,
                                          height: 54,
                                          color: NachnaTheme.subtle,
                                          child: CachedImage(
                                            imageUrl: avatarUrl,
                                            width: 54,
                                            height: 54,
                                            fit: BoxFit.cover,
                                            placeholderIcon:
                                                Icons.person_rounded,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 13),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              displayName,
                                              style: const TextStyle(
                                                fontSize: 15.5,
                                                fontWeight: FontWeight.w800,
                                                color: NachnaTheme.ink,
                                                letterSpacing: -0.2,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            const SizedBox(height: 3),
                                            Row(
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    '@${artist.id}',
                                                    style: const TextStyle(
                                                      fontSize: 12.5,
                                                      color: NachnaTheme.ink3,
                                                    ),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                if (followers != null) ...[
                                                  const SizedBox(width: 8),
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 7,
                                                      vertical: 2,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: NachnaTheme.subtle,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              999),
                                                    ),
                                                    child: Text(
                                                      '$followers',
                                                      style: const TextStyle(
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: NachnaTheme.ink2,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      ArtistReactionButtons(
                                        artistId: artist.id,
                                        isCompact: true,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                        childCount: displayed.length,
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

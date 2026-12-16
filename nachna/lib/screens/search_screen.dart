import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/artist.dart';
import '../models/search.dart';
import '../models/workshop.dart';
import '../screens/artist_detail_screen.dart';
import '../services/search_service.dart';
import '../theme/nachna_theme.dart';
import '../utils/error_handler.dart';
import '../widgets/cached_image.dart';
import '../widgets/city_selector_pill.dart';
import '../widgets/workshop_detail_modal.dart';
import '../widgets/workshop_timeline_card.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen>
    with TickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  final TextEditingController _searchController = TextEditingController();
  final SearchService _searchService = SearchService();

  TabController? _tabController;
  Timer? _debounceTimer;

  List<SearchArtistResult> _artistResults = [];
  List<WorkshopListItem> _workshopResults = [];
  List<SearchUserResult> _userResults = [];
  List<String> _recentSearches = [];
  List<String> _tabLabels = [];

  bool _isSearching = false;
  String _currentQuery = '';
  bool _showResults = false;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    _loadRecentSearches();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _tabController?.dispose();
    _debounceTimer?.cancel();
    super.dispose();
  }

  void _onSearchChanged() {
    final query = _searchController.text.trim();
    if (_debounceTimer?.isActive ?? false) _debounceTimer!.cancel();

    if (query.isEmpty) {
      setState(() {
        _showResults = false;
        _isSearching = false;
        _currentQuery = '';
        _artistResults = [];
        _workshopResults = [];
        _userResults = [];
        _tabLabels = [];
      });
      return;
    }

    _debounceTimer = Timer(const Duration(milliseconds: 420), () {
      if (query != _currentQuery) {
        _currentQuery = query;
        _performSearch(query);
      }
    });
  }

  Future<void> _loadRecentSearches() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList('recent_searches') ?? [];
      if (mounted) setState(() => _recentSearches = saved);
    } catch (e) {
      ErrorHandler.logError(e, context: 'SearchScreen._loadRecentSearches');
    }
  }

  Future<void> _saveRecentSearch(String query) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _recentSearches.remove(query);
      _recentSearches.insert(0, query);
      if (_recentSearches.length > 8) {
        _recentSearches = _recentSearches.take(8).toList();
      }
      await prefs.setStringList('recent_searches', _recentSearches);
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _removeRecentSearch(String query) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _recentSearches.remove(query);
      await prefs.setStringList('recent_searches', _recentSearches);
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _performSearch(String query) async {
    if (query.length < 2) {
      setState(() {
        _isSearching = false;
        _showResults = false;
      });
      return;
    }

    setState(() {
      _isSearching = true;
      _showResults = true;
    });

    try {
      final results = await Future.wait<dynamic>([
        _searchService.searchWorkshops(query).catchError((_) => <WorkshopListItem>[]),
        _searchService.searchArtists(query).catchError((_) => <SearchArtistResult>[]),
        _searchService.searchUsers(query).catchError((_) => <SearchUserResult>[]),
      ]);

      if (!mounted) return;

      final workshops = results[0] as List<WorkshopListItem>;
      final artists = results[1] as List<SearchArtistResult>;
      final users = results[2] as List<SearchUserResult>;

      if (workshops.isNotEmpty || artists.isNotEmpty || users.isNotEmpty) {
        _saveRecentSearch(query);
      }

      final labels = <String>[];
      if (workshops.isNotEmpty) labels.add('Workshops (${workshops.length})');
      if (artists.isNotEmpty) labels.add('Artists (${artists.length})');
      if (users.isNotEmpty) labels.add('Dancers (${users.length})');

      _tabController?.dispose();
      _tabController = labels.isNotEmpty
          ? TabController(length: labels.length, vsync: this)
          : null;

      setState(() {
        _workshopResults = workshops;
        _artistResults = artists;
        _userResults = users;
        _tabLabels = labels;
        _isSearching = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSearching = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Search failed: $e')),
      );
    }
  }

  void _openWorkshop(WorkshopListItem w) {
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
    WorkshopDetailModal.show(
      context,
      workshop: session,
      studioName: w.studioName,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      backgroundColor: NachnaTheme.bg,
      body: NachnaCanvas(
        child: GestureDetector(
          onTap: () => FocusScope.of(context).unfocus(),
          child: SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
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
                      const SizedBox(height: 16),
                      const Text(
                        'Search',
                        style: TextStyle(
                          fontSize: 27,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.7,
                          color: NachnaTheme.ink,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        constraints: const BoxConstraints(minHeight: 44),
                        decoration: BoxDecoration(
                          color: NachnaTheme.surface,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: NachnaTheme.borderStrong),
                          boxShadow: [
                            BoxShadow(
                              color: NachnaTheme.ink.withOpacity(0.04),
                              blurRadius: 12,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: TextField(
                          controller: _searchController,
                          style: const TextStyle(
                            fontSize: 14.5,
                            color: NachnaTheme.ink,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Songs, choreographers, or dancers...',
                            hintStyle: const TextStyle(
                              color: NachnaTheme.ink3,
                              fontSize: 14,
                            ),
                            prefixIcon: const Icon(
                              Icons.search_rounded,
                              size: 19,
                              color: NachnaTheme.ink3,
                            ),
                            suffixIcon: _searchController.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 17,
                                      color: NachnaTheme.ink2,
                                    ),
                                    onPressed: () => _searchController.clear(),
                                  )
                                : null,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            filled: false,
                            contentPadding:
                                const EdgeInsets.symmetric(vertical: 11),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_tabLabels.isNotEmpty && _tabController != null)
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: const BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: NachnaTheme.border),
                      ),
                    ),
                    child: TabBar(
                      controller: _tabController,
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      labelColor: NachnaTheme.ink,
                      unselectedLabelColor: NachnaTheme.ink3,
                      indicatorColor: NachnaTheme.accent,
                      indicatorWeight: 2.5,
                      labelStyle: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                      tabs: _tabLabels.map((l) => Tab(text: l)).toList(),
                    ),
                  ),
                Expanded(child: _buildBody()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_isSearching) {
      return const Center(
        child: CircularProgressIndicator(
          color: NachnaTheme.accent,
          strokeWidth: 2.5,
        ),
      );
    }

    if (!_showResults) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
        children: [
          if (_recentSearches.isNotEmpty) ...[
            const Text(
              'RECENT SEARCHES',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
                color: NachnaTheme.ink3,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _recentSearches.map((q) {
                return InputChip(
                  label: Text(
                    q,
                    style: const TextStyle(
                      fontSize: 13,
                      color: NachnaTheme.ink,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  backgroundColor: NachnaTheme.surface,
                  side: const BorderSide(color: NachnaTheme.border),
                  deleteIconColor: NachnaTheme.ink3,
                  onPressed: () {
                    _searchController.text = q;
                    _currentQuery = q;
                    _performSearch(q);
                  },
                  onDeleted: () => _removeRecentSearch(q),
                );
              }).toList(),
            ),
          ] else
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'POPULAR SEARCHES',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color: NachnaTheme.ink3,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      'Dharmik',
                      'Vins',
                      'Dance Inn',
                      'Manifest',
                      'RTribe',
                      'Good Move',
                      'Aanchal',
                      'Cherry',
                    ].map((term) {
                      return GestureDetector(
                        onTap: () {
                          _searchController.text = term;
                          _currentQuery = term;
                          _performSearch(term);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: NachnaTheme.surface,
                            borderRadius:
                                BorderRadius.circular(NachnaTheme.radiusPill),
                            border: Border.all(color: NachnaTheme.border),
                            boxShadow: NachnaTheme.softShadow,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.trending_up_rounded,
                                size: 14,
                                color: NachnaTheme.accent,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                term,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: NachnaTheme.ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
        ],
      );
    }

    if (_tabLabels.isEmpty || _tabController == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'No results for "$_currentQuery"',
            style: const TextStyle(fontSize: 15, color: NachnaTheme.ink2),
          ),
        ),
      );
    }

    final views = <Widget>[];
    if (_workshopResults.isNotEmpty) views.add(_buildWorkshopList());
    if (_artistResults.isNotEmpty) views.add(_buildArtistList());
    if (_userResults.isNotEmpty) views.add(_buildUserList());

    return TabBarView(controller: _tabController, children: views);
  }

  Widget _buildWorkshopList() {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      itemCount: _workshopResults.length,
      itemBuilder: (context, idx) {
        final w = _workshopResults[idx];
        final artistImg = (w.artistImageUrls?.isNotEmpty == true &&
                (w.artistImageUrls!.first?.isNotEmpty ?? false))
            ? w.artistImageUrls!.first
            : (w.artistIdList?.isNotEmpty == true
                ? 'https://nachna.com/api/image/artist/${w.artistIdList!.first}'
                : null);
        return WorkshopTimelineCard(
          song: NachnaTheme.titleCase(w.song ?? 'Choreography Session'),
          artist: NachnaTheme.titleCase(w.by ?? 'Guest Choreographer'),
          time: '${w.date ?? ''} · ${w.time ?? 'TBA'}',
          studioId: w.studioId,
          studioName: w.studioName,
          area: NachnaTheme.studioArea(
            w.studioId,
            fallback: NachnaTheme.cityDisplayName(w.city),
          ),
          priceLabel: NachnaTheme.formatPrice(w.currentPrice, w.pricingInfo),
          tierCount:
              NachnaTheme.parsePriceTiers(w.currentPrice, w.pricingInfo).length,
          hasEarlyBird: NachnaTheme.hasEarlyBird(w.pricingInfo),
          hasChoreoReel: w.choreoInstaLink?.isNotEmpty ?? false,
          artistImageUrl: artistImg,
          onTap: () => _openWorkshop(w),
        );
      },
    );
  }

  Widget _buildArtistList() {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      itemCount: _artistResults.length,
      itemBuilder: (context, idx) {
        final a = _artistResults[idx];
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Material(
            color: NachnaTheme.surface,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ArtistDetailScreen(
                    artist: Artist(
                      id: a.id,
                      name: a.name,
                      imageUrl: a.imageUrl,
                      instagramLink: a.instagramLink,
                    ),
                  ),
                ),
              ),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: NachnaTheme.cardDecoration(radius: 14),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: CachedImage(
                        imageUrl: a.imageUrl?.isNotEmpty == true
                            ? a.imageUrl
                            : 'https://nachna.com/api/image/artist/${a.id}',
                        width: 48,
                        height: 48,
                        fit: BoxFit.cover,
                        placeholderIcon: Icons.person_rounded,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            NachnaTheme.titleCase(a.name),
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: NachnaTheme.ink,
                            ),
                          ),
                          Text(
                            '@${a.id}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: NachnaTheme.ink3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: NachnaTheme.ink3,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildUserList() {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      itemCount: _userResults.length,
      itemBuilder: (context, idx) {
        final u = _userResults[idx];
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: NachnaTheme.cardDecoration(radius: 14),
            child: Row(
              children: [
                CachedImage.circular(
                  imageUrl: u.profilePictureUrl,
                  size: 46,
                  fallbackText: u.name,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    u.name,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: NachnaTheme.ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

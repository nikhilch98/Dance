import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/reel.dart';
import '../services/api_service.dart';
import '../theme/nachna_theme.dart';
import '../utils/payment_link_utils.dart';
import '../widgets/cached_image.dart';
import '../widgets/reel_player_widget.dart';
import 'artist_detail_screen.dart';

/// Vertical choreography reels feed adhering to the warm-white editorial Nachna theme.
class ReelsScreen extends StatefulWidget {
  const ReelsScreen({super.key});

  @override
  State<ReelsScreen> createState() => _ReelsScreenState();
}

class _ReelsScreenState extends State<ReelsScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  late Future<List<Reel>> futureReels;
  List<Reel> allReels = [];
  List<Reel> displayedReels = [];

  List<String> availableDates = [];
  List<String> availableInstructors = [];
  List<String> availableStudios = [];

  List<String> selectedDates = [];
  List<String> selectedInstructors = [];
  List<String> selectedStudios = [];

  late PageController _pageController;
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    futureReels = _loadReels();
  }

  Future<List<Reel>> _loadReels() async {
    final apiService = ApiService();
    final reelsResponse = await apiService.fetchReels(
      limit: 100,
      videoOnly: true,
    );

    allReels = reelsResponse.reels;
    _initializeFiltersFromApiReels(reelsResponse.reels);
    _applyFilters();
    return reelsResponse.reels;
  }

  void _initializeFiltersFromApiReels(List<Reel> reels) {
    availableDates = reels
        .where((r) => r.date != null && r.date!.isNotEmpty && r.date != 'TBA')
        .map((r) => r.date!)
        .toSet()
        .toList()
      ..sort();

    availableInstructors = reels
        .where((r) =>
            r.artistName != null &&
            r.artistName!.isNotEmpty &&
            r.artistName != 'TBA')
        .map((r) => r.artistName!)
        .toSet()
        .toList()
      ..sort();

    availableStudios = reels
        .where((r) => r.studioName.isNotEmpty && r.studioName != 'TBA')
        .map((r) => r.studioName)
        .toSet()
        .toList()
      ..sort();
  }

  void _applyFilters() {
    if (!mounted) return;
    setState(() {
      displayedReels = allReels.where((reel) {
        if (selectedDates.isNotEmpty &&
            (reel.date == null || !selectedDates.contains(reel.date!))) {
          return false;
        }
        if (selectedInstructors.isNotEmpty &&
            (reel.artistName == null ||
                !selectedInstructors.contains(reel.artistName!))) {
          return false;
        }
        if (selectedStudios.isNotEmpty &&
            !selectedStudios.contains(reel.studioName)) {
          return false;
        }
        return true;
      }).toList();
      _currentIndex = 0;
    });
  }

  void _resetFilters() {
    setState(() {
      selectedDates.clear();
      selectedInstructors.clear();
      selectedStudios.clear();
    });
    _applyFilters();
  }

  bool get hasActiveFilters =>
      selectedDates.isNotEmpty ||
      selectedInstructors.isNotEmpty ||
      selectedStudios.isNotEmpty;

  int get activeFilterCount =>
      selectedDates.length + selectedInstructors.length + selectedStudios.length;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      backgroundColor: NachnaTheme.bg,
      body: NachnaCanvas(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _buildHeader(),
              Expanded(
                child: FutureBuilder<List<Reel>>(
                  future: futureReels,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return _buildLoadingState();
                    }
                    if (snapshot.hasError) {
                      return _buildErrorState(snapshot.error.toString());
                    }
                    if (displayedReels.isEmpty) {
                      return _buildEmptyState();
                    }

                    return PageView.builder(
                      controller: _pageController,
                      scrollDirection: Axis.vertical,
                      itemCount: displayedReels.length,
                      onPageChanged: (index) {
                        setState(() => _currentIndex = index);
                      },
                      itemBuilder: (context, index) =>
                          _buildReelPage(displayedReels[index], index),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 10),
      child: Row(
        children: [
          const Text(
            'Reels',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              color: NachnaTheme.ink,
              letterSpacing: -0.9,
            ),
          ),
          if (displayedReels.isNotEmpty) ...[
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: NachnaTheme.surfaceSubtle,
                borderRadius: BorderRadius.circular(NachnaTheme.radiusPill),
                border: Border.all(color: NachnaTheme.border),
              ),
              child: Text(
                '${_currentIndex + 1} / ${displayedReels.length}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: NachnaTheme.ink2,
                ),
              ),
            ),
          ],
          const Spacer(),
          if (allReels.isNotEmpty)
            GestureDetector(
              onTap: _showFilterSheet,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
              decoration: BoxDecoration(
                color: hasActiveFilters
                    ? NachnaTheme.ink
                    : NachnaTheme.surface,
                borderRadius: BorderRadius.circular(NachnaTheme.radiusPill),
                border: Border.all(
                  color: hasActiveFilters
                      ? NachnaTheme.ink
                      : NachnaTheme.border,
                ),
                boxShadow: hasActiveFilters ? null : NachnaTheme.softShadow,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.tune_rounded,
                    size: 16,
                    color: hasActiveFilters ? Colors.white : NachnaTheme.ink,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Filter',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: hasActiveFilters ? Colors.white : NachnaTheme.ink,
                    ),
                  ),
                  if (hasActiveFilters) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: NachnaTheme.accent,
                        borderRadius:
                            BorderRadius.circular(NachnaTheme.radiusPill),
                      ),
                      child: Text(
                        '$activeFilterCount',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReelPage(Reel reel, int index) {
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 2, 16, bottomInset + 84),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          color: NachnaTheme.ink,
          border: Border.all(color: NachnaTheme.border),
          boxShadow: NachnaTheme.elevatedShadow,
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ReelPlayerWidget(reel: reel),

            // Subtle bottom scrim so the floating warm card pops cleanly
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 180,
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [
                        NachnaTheme.ink.withOpacity(0.55),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Editorial warm-white info card
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: NachnaTheme.surface.withOpacity(0.96),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: NachnaTheme.border),
                  boxShadow: NachnaTheme.elevatedShadow,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Row 1: Artist + Instagram + Date pill
                    Row(
                      children: [
                        GestureDetector(
                          onTap: () => _navigateToArtist(reel),
                          child: _buildArtistAvatars(reel),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: GestureDetector(
                                      onTap: () => _navigateToArtist(reel),
                                      child: Text(
                                        NachnaTheme.titleCase(
                                            reel.artistName ?? 'Choreographer'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: NachnaTheme.ink,
                                          fontSize: 15,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -0.2,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  _buildArtistInstagramIcons(reel),
                                ],
                              ),
                              if (reel.songName != null &&
                                  reel.songName!.isNotEmpty &&
                                  reel.songName != 'TBA')
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    NachnaTheme.titleCase(reel.songName!),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: NachnaTheme.accent,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (reel.date != null &&
                            reel.date!.isNotEmpty &&
                            reel.date != 'TBA') ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                              color: NachnaTheme.surfaceSubtle,
                              borderRadius:
                                  BorderRadius.circular(NachnaTheme.radiusPill),
                              border: Border.all(color: NachnaTheme.border),
                            ),
                            child: Text(
                              reel.date!,
                              style: const TextStyle(
                                color: NachnaTheme.ink,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),

                    const SizedBox(height: 10),
                    Container(height: 1, color: NachnaTheme.border),
                    const SizedBox(height: 10),

                    // Row 2: Studio, Time, Price + Register CTA
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(
                                    Icons.storefront_outlined,
                                    size: 13,
                                    color: NachnaTheme.ink2,
                                  ),
                                  const SizedBox(width: 5),
                                  Expanded(
                                    child: Text(
                                      NachnaTheme.titleCase(reel.studioName),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: NachnaTheme.ink2,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Row(
                                children: [
                                  if (reel.time != null &&
                                      reel.time!.isNotEmpty &&
                                      reel.time != 'TBA') ...[
                                    const Icon(
                                      Icons.schedule_rounded,
                                      size: 13,
                                      color: NachnaTheme.ink3,
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        reel.time!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: NachnaTheme.ink3,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                  if (_formattedPrice(reel) != null) ...[
                                    if (reel.time != null &&
                                        reel.time!.isNotEmpty &&
                                        reel.time != 'TBA')
                                      const SizedBox(width: 8),
                                    Text(
                                      _formattedPrice(reel)!,
                                      style: const TextStyle(
                                        color: NachnaTheme.emerald,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        _buildRegisterButton(reel),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String? _formattedPrice(Reel reel) {
    if (reel.pricingInfo != null && reel.pricingInfo!.isNotEmpty) {
      return NachnaTheme.formatPrice(reel.currentPrice, reel.pricingInfo);
    }
    if (reel.currentPrice != null) {
      return '₹${reel.currentPrice!.toInt()}';
    }
    return null;
  }

  Widget _buildArtistAvatars(Reel reel) {
    final avatarUrls = reel.artistImageUrls ?? [];
    final displayCount = avatarUrls.length.clamp(0, 3);

    if (displayCount == 0) {
      return Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: NachnaTheme.accentSoft,
          border: Border.all(color: NachnaTheme.border),
        ),
        child: const Icon(
          Icons.person_rounded,
          color: NachnaTheme.accent,
          size: 20,
        ),
      );
    }

    if (displayCount == 1) {
      return CachedImage.circular(
        imageUrl: avatarUrls[0],
        size: 40,
        fallbackText: reel.artistName,
        fallbackGradientColors: const [NachnaTheme.accent, NachnaTheme.accent2],
      );
    }

    const avatarSize = 34.0;
    return SizedBox(
      width: avatarSize + (displayCount - 1) * 14.0,
      height: avatarSize,
      child: Stack(
        children: List.generate(displayCount, (index) {
          return Positioned(
            left: index * 14.0,
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: NachnaTheme.surface, width: 2),
              ),
              child: CachedImage.circular(
                imageUrl: avatarUrls[index],
                size: avatarSize - 4,
                fallbackText: reel.artistName,
                fallbackGradientColors: const [
                  NachnaTheme.accent,
                  NachnaTheme.accent2,
                ],
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildArtistInstagramIcons(Reel reel) {
    final links = (reel.artistInstagramLinks ?? [])
        .where((e) => (e ?? '').isNotEmpty)
        .cast<String>()
        .toList();

    if (links.isEmpty) return const SizedBox.shrink();

    const maxIcons = 2;
    final showCount = links.length > maxIcons ? maxIcons : links.length;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < showCount; i++)
          Padding(
            padding: EdgeInsets.only(left: i == 0 ? 0 : 4),
            child: GestureDetector(
              onTap: () => _launchInstagramProfile(links[i]),
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: NachnaTheme.surfaceSubtle,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: NachnaTheme.border),
                ),
                child: const Icon(
                  Icons.camera_alt_outlined,
                  color: NachnaTheme.ink2,
                  size: 13,
                ),
              ),
            ),
          ),
        if (links.length > maxIcons)
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(
              '+${links.length - maxIcons}',
              style: const TextStyle(
                color: NachnaTheme.ink3,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _launchInstagramProfile(String instagramUrl) async {
    try {
      String? username;
      if (instagramUrl.contains('instagram.com/')) {
        final parts = instagramUrl.split('instagram.com/');
        if (parts.length > 1) {
          username = parts[1].split('/')[0].split('?')[0];
        }
      }

      if (username != null && username.isNotEmpty) {
        final appUrl = 'instagram://user?username=$username';
        final webUrl = 'https://instagram.com/$username';
        if (await canLaunchUrl(Uri.parse(appUrl))) {
          await launchUrl(Uri.parse(appUrl));
        } else {
          await launchUrl(Uri.parse(webUrl),
              mode: LaunchMode.externalApplication);
        }
      } else {
        final uri = Uri.parse(instagramUrl);
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
      }
    } catch (_) {}
  }

  Widget _buildRegisterButton(Reel reel) {
    final isNachna = reel.paymentLinkType?.toLowerCase() == 'nachna';
    final hasPaymentLink = (reel.paymentLink?.isNotEmpty ?? false) || isNachna;

    if (!hasPaymentLink) return const SizedBox.shrink();

    return GestureDetector(
      onTap: () => _handleBooking(reel),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: isNachna ? NachnaTheme.accent : NachnaTheme.ink,
        ),
        child: Text(
          isNachna ? 'Book Now' : 'Register',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  void _showFilterSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => _buildFilterSheet(),
    );
  }

  Widget _buildFilterSheet() {
    return StatefulBuilder(
      builder: (context, setSheetState) {
        return Container(
          height: MediaQuery.of(context).size.height * 0.72,
          decoration: const BoxDecoration(
            color: NachnaTheme.bg,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: NachnaTheme.borderStrong,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 16, 12),
                child: Row(
                  children: [
                    const Text(
                      'Filter Reels',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: NachnaTheme.ink,
                        letterSpacing: -0.4,
                      ),
                    ),
                    const Spacer(),
                    if (hasActiveFilters)
                      TextButton(
                        onPressed: () {
                          setSheetState(() {
                            selectedDates.clear();
                            selectedInstructors.clear();
                            selectedStudios.clear();
                          });
                        },
                        child: const Text(
                          'Reset All',
                          style: TextStyle(
                            color: NachnaTheme.accent,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Container(height: 1, color: NachnaTheme.border),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    _buildFilterSection(
                      title: 'Date',
                      icon: Icons.calendar_today_outlined,
                      options: availableDates,
                      selected: selectedDates,
                      onChanged: (v) => setSheetState(() => selectedDates = v),
                    ),
                    const SizedBox(height: 22),
                    _buildFilterSection(
                      title: 'Choreographer',
                      icon: Icons.person_outline_rounded,
                      options: availableInstructors,
                      selected: selectedInstructors,
                      onChanged: (v) =>
                          setSheetState(() => selectedInstructors = v),
                    ),
                    const SizedBox(height: 22),
                    _buildFilterSection(
                      title: 'Studio',
                      icon: Icons.storefront_outlined,
                      options: availableStudios,
                      selected: selectedStudios,
                      onChanged: (v) =>
                          setSheetState(() => selectedStudios = v),
                    ),
                  ],
                ),
              ),
              Container(
                padding: EdgeInsets.fromLTRB(
                  20,
                  12,
                  20,
                  16 + MediaQuery.of(context).padding.bottom,
                ),
                decoration: const BoxDecoration(
                  color: NachnaTheme.surface,
                  border: Border(top: BorderSide(color: NachnaTheme.border)),
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.pop(context);
                      _applyFilters();
                      if (_pageController.hasClients &&
                          displayedReels.isNotEmpty) {
                        _pageController.jumpToPage(0);
                      }
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: NachnaTheme.ink,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text(
                      'Apply Filters',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildFilterSection({
    required String title,
    required IconData icon,
    required List<String> options,
    required List<String> selected,
    required Function(List<String>) onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: NachnaTheme.ink2, size: 17),
            const SizedBox(width: 7),
            Text(
              title,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: NachnaTheme.ink,
              ),
            ),
            if (selected.isNotEmpty) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: NachnaTheme.accentSoft,
                  borderRadius: BorderRadius.circular(NachnaTheme.radiusPill),
                ),
                child: Text(
                  '${selected.length}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: NachnaTheme.accent,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: options.map((option) {
            final isSelected = selected.contains(option);
            return GestureDetector(
              onTap: () {
                final next = List<String>.from(selected);
                if (isSelected) {
                  next.remove(option);
                } else {
                  next.add(option);
                }
                onChanged(next);
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(NachnaTheme.radiusPill),
                  color: isSelected
                      ? NachnaTheme.ink
                      : NachnaTheme.surface,
                  border: Border.all(
                    color: isSelected ? NachnaTheme.ink : NachnaTheme.border,
                  ),
                ),
                child: Text(
                  option,
                  style: TextStyle(
                    fontSize: 13,
                    color: isSelected ? Colors.white : NachnaTheme.ink2,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildLoadingState() {
    return const Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          CircularProgressIndicator(
            color: NachnaTheme.accent,
            strokeWidth: 2.5,
          ),
          SizedBox(height: 14),
          Text(
            'Loading reels...',
            style: TextStyle(
              color: NachnaTheme.ink2,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState(String error) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: NachnaTheme.accentSoft,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.error_outline_rounded,
                color: NachnaTheme.accent,
                size: 28,
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Unable to load reels',
              style: TextStyle(
                color: NachnaTheme.ink,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              error,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: NachnaTheme.ink2,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 18),
            ElevatedButton(
              onPressed: () => setState(() => futureReels = _loadReels()),
              style: ElevatedButton.styleFrom(
                backgroundColor: NachnaTheme.ink,
                foregroundColor: Colors.white,
                elevation: 0,
                padding:
                    const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text(
                'Try Again',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    final hasFilters = hasActiveFilters;
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 0, 28, 96),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: NachnaTheme.surface,
                shape: BoxShape.circle,
                border: Border.all(color: NachnaTheme.border),
              ),
              child: Icon(
                hasFilters
                    ? Icons.filter_list_off_rounded
                    : Icons.play_circle_outline_rounded,
                color: NachnaTheme.accent,
                size: 32,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              hasFilters ? 'No matching reels' : 'No choreography reels yet',
              style: const TextStyle(
                color: NachnaTheme.ink,
                fontSize: 18,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              hasFilters
                  ? 'Try adjusting or clearing your filters.'
                  : 'Check back soon for new workshop choreography videos.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: NachnaTheme.ink2,
                fontSize: 13.5,
              ),
            ),
            if (hasFilters) ...[
              const SizedBox(height: 18),
              ElevatedButton(
                onPressed: _resetFilters,
                style: ElevatedButton.styleFrom(
                  backgroundColor: NachnaTheme.ink,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  'Clear Filters',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _navigateToArtist(Reel reel) {
    if (reel.artistIdList != null && reel.artistIdList!.isNotEmpty) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (context) =>
              ArtistDetailScreen(artistId: reel.artistIdList!.first),
        ),
      );
    }
  }

  void _handleBooking(Reel reel) {
    final workshopDetails = {
      'song': reel.songName,
      'artist': reel.artistName,
      'studio': reel.studioName,
      'date': reel.date,
      'time': reel.time,
      'pricing': reel.pricingInfo,
    };

    PaymentLinkUtils.launchPaymentLink(
      paymentLink: reel.paymentLink,
      paymentLinkType: reel.paymentLinkType,
      context: context,
      workshopDetails: workshopDetails,
      workshopUuid: reel.workshopUuid,
    );
  }
}

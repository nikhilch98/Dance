import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'dart:ui';

import '../providers/config_provider.dart';
import '../services/pending_order_service.dart';
import '../theme/nachna_theme.dart';
import './studios_screen.dart';
import './artists_screen.dart';
import './workshops_screen.dart';
import './reels_screen.dart';
import './profile_screen.dart';
import './admin_screen.dart';
import './search_screen.dart';

class HomeScreen extends StatefulWidget {
  /// Defaults to tab 2 (Workshops timeline) while preserving tab indices
  /// for deep links (0: Studios, 1: Artists, 2: Workshops, 3: Reels, 4: Search).
  final int initialTabIndex;

  const HomeScreen({super.key, this.initialTabIndex = 2});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late int _selectedIndex;
  late PageController _pageController;
  bool? _isAdminCached;

  @override
  void initState() {
    super.initState();
    _selectedIndex = widget.initialTabIndex;
    _pageController = PageController(initialPage: _selectedIndex);
  }

  Future<void> checkPendingOrders() async {
    try {
      await PendingOrderService.instance.checkAndNavigateToPendingOrder();
    } catch (e) {
      debugPrint('[HomeScreen] Error checking pending orders: $e');
    }
  }

  void _onItemTapped(int index) {
    setState(() => _selectedIndex = index);
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    SystemChrome.setSystemUIOverlayStyle(NachnaTheme.lightOverlay);

    return Consumer<ConfigProvider>(
      builder: (context, configProvider, child) {
        if (configProvider.state == ConfigState.initial) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            configProvider.loadConfig();
          });
        }

        final isAdmin = configProvider.isAdmin;
        if (_isAdminCached != isAdmin) {
          _isAdminCached = isAdmin;
          final maxIndex = isAdmin ? 6 : 5;
          if (_selectedIndex > maxIndex) {
            _selectedIndex = maxIndex;
          }
          _pageController.dispose();
          _pageController = PageController(initialPage: _selectedIndex);
        }

        final screens = <Widget>[
          const StudiosScreen(key: PageStorageKey('studios')),
          const ArtistsScreen(key: PageStorageKey('artists')),
          const WorkshopsScreen(key: PageStorageKey('workshops')),
          const ReelsScreen(key: PageStorageKey('reels')),
          const SearchScreen(key: PageStorageKey('search')),
          if (isAdmin) const AdminScreen(key: PageStorageKey('admin')),
          const ProfileScreen(key: PageStorageKey('profile')),
        ];

        return Scaffold(
          backgroundColor: NachnaTheme.bg,
          extendBody: true,
          body: PageView(
            controller: _pageController,
            physics: const NeverScrollableScrollPhysics(),
            onPageChanged: (index) => setState(() => _selectedIndex = index),
            children: screens,
          ),
          bottomNavigationBar: SafeArea(
            top: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 390 || isAdmin;
                return Padding(
                  padding: EdgeInsets.fromLTRB(
                    isCompact ? 10 : 14,
                    0,
                    isCompact ? 10 : 14,
                    10,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 62),
                        padding: EdgeInsets.symmetric(
                          horizontal: isCompact ? 5 : 8,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: NachnaTheme.surface.withOpacity(0.94),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: NachnaTheme.border),
                          boxShadow: [
                            BoxShadow(
                              color: NachnaTheme.ink.withOpacity(0.08),
                              blurRadius: 24,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            _buildNavItem(
                              icon: Icons.event_rounded,
                              label: 'Classes',
                              index: 2,
                              compact: isCompact,
                            ),
                            _buildNavItem(
                              icon: Icons.storefront_rounded,
                              label: 'Studios',
                              index: 0,
                              compact: isCompact,
                            ),
                            _buildNavItem(
                              icon: Icons.people_alt_rounded,
                              label: 'Artists',
                              index: 1,
                              compact: isCompact,
                            ),
                            _buildNavItem(
                              icon: Icons.play_circle_outline_rounded,
                              label: 'Reels',
                              index: 3,
                              compact: isCompact,
                            ),
                            _buildNavItem(
                              icon: Icons.search_rounded,
                              label: 'Search',
                              index: 4,
                              compact: isCompact,
                            ),
                            if (isAdmin)
                              _buildNavItem(
                                icon: Icons.admin_panel_settings_outlined,
                                label: 'Admin',
                                index: 5,
                                compact: isCompact,
                              ),
                            _buildNavItem(
                              icon: Icons.person_outline_rounded,
                              label: 'Profile',
                              index: isAdmin ? 6 : 5,
                              compact: isCompact,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _buildNavItem({
    required IconData icon,
    required String label,
    required int index,
    required bool compact,
  }) {
    final isSelected = _selectedIndex == index;

    return Flexible(
      flex: isSelected ? 2 : 1,
      child: GestureDetector(
        onTap: () => _onItemTapped(index),
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: EdgeInsets.symmetric(
            horizontal: isSelected ? (compact ? 9 : 12) : (compact ? 6 : 9),
            vertical: 8,
          ),
          decoration: BoxDecoration(
            color: isSelected ? NachnaTheme.ink : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: compact ? 19 : 20,
                  color: isSelected ? Colors.white : NachnaTheme.ink2,
                ),
                if (isSelected) ...[
                  const SizedBox(width: 4),
                  Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: compact ? 11 : 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

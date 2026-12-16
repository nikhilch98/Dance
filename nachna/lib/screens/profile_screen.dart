import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../models/user.dart';
import '../providers/auth_provider.dart';
import '../providers/config_provider.dart';
import '../providers/global_config_provider.dart';
import '../providers/reaction_provider.dart';
import '../services/auth_service.dart';
import '../theme/nachna_theme.dart';
import '../widgets/cached_image.dart';
import 'orders_screen.dart';
import 'rewards_center_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  final ImagePicker _picker = ImagePicker();
  String? _localProfilePictureUrl;
  String? _lastSyncedProfilePictureUrl;
  bool _isUploadingImage = false;

  @override
  void initState() {
    super.initState();
    final user = Provider.of<AuthProvider>(context, listen: false).user;
    if (user != null) {
      _localProfilePictureUrl = user.profilePictureUrl;
      _lastSyncedProfilePictureUrl = user.profilePictureUrl;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final user = Provider.of<AuthProvider>(context, listen: false).user;
    if (user != null && user.profilePictureUrl != _lastSyncedProfilePictureUrl) {
      _lastSyncedProfilePictureUrl = user.profilePictureUrl;
      _localProfilePictureUrl = user.profilePictureUrl;
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Consumer<AuthProvider>(
      builder: (context, authProvider, child) {
        final user = authProvider.user;
        final authState = authProvider.state;

        if (user == null && authState == AuthState.unauthenticated) {
          return const SizedBox.shrink();
        }

        if (user == null) {
          return const Scaffold(
            backgroundColor: NachnaTheme.bg,
            body: Center(
              child: CircularProgressIndicator(color: NachnaTheme.accent),
            ),
          );
        }

        final bottomInset = MediaQuery.of(context).padding.bottom;

        return Scaffold(
          backgroundColor: NachnaTheme.bg,
          body: NachnaCanvas(
            child: SafeArea(
              bottom: false,
              child: CustomScrollView(
                physics: const BouncingScrollPhysics(),
                slivers: [
                  // Editorial top header
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Profile',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                                color: NachnaTheme.ink,
                                letterSpacing: -0.9,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          GestureDetector(
                            onTap: _showLogoutDialog,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 13, vertical: 8),
                              decoration: BoxDecoration(
                                color: NachnaTheme.surface,
                                borderRadius: BorderRadius.circular(
                                    NachnaTheme.radiusPill),
                                border: Border.all(color: NachnaTheme.border),
                                boxShadow: NachnaTheme.softShadow,
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.logout_rounded,
                                    color: NachnaTheme.accent,
                                    size: 16,
                                  ),
                                  SizedBox(width: 6),
                                  Text(
                                    'Log out',
                                    style: TextStyle(
                                      color: NachnaTheme.ink,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Body sections
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(20, 4, 20, bottomInset + 104),
                    sliver: SliverList(
                      delegate: SliverChildListDelegate([
                        _buildProfileHeroCard(user),
                        const SizedBox(height: 16),
                        _buildProfileStats(user),
                        const SizedBox(height: 16),
                        _buildOrdersCard(),
                        const SizedBox(height: 14),
                        _buildRewardsCard(),
                        const SizedBox(height: 16),
                        _buildPersonalInfoCard(user),
                        const SizedBox(height: 22),
                        _buildDeleteAccountButton(authProvider),
                      ]),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildProfileHeroCard(User user) {
    final isComplete = user.profileComplete;

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: NachnaTheme.surface,
        borderRadius: BorderRadius.circular(NachnaTheme.radiusLg),
        border: Border.all(color: NachnaTheme.border),
        boxShadow: NachnaTheme.softShadow,
      ),
      child: Column(
        children: [
          Stack(
            children: [
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: NachnaTheme.accent.withOpacity(0.35),
                    width: 2,
                  ),
                ),
                child: CachedImage.circular(
                  imageUrl: 'https://nachna.com/api/image/user/${user.userId}',
                  size: 88,
                  fallbackText: user.name,
                  fallbackGradientColors: const [
                    NachnaTheme.accent,
                    NachnaTheme.accent2,
                  ],
                ),
              ),
              Positioned(
                bottom: 0,
                right: 0,
                child: GestureDetector(
                  onTap: () => _showImagePickerDialog(user),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: NachnaTheme.ink,
                      shape: BoxShape.circle,
                      border: Border.all(color: NachnaTheme.surface, width: 2.5),
                      boxShadow: NachnaTheme.softShadow,
                    ),
                    child: _isUploadingImage
                        ? const Padding(
                            padding: EdgeInsets.all(7),
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor:
                                  AlwaysStoppedAnimation<Color>(Colors.white),
                            ),
                          )
                        : const Icon(
                            Icons.camera_alt_rounded,
                            color: Colors.white,
                            size: 15,
                          ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            user.name?.isNotEmpty == true ? user.name! : 'Dance Enthusiast',
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: NachnaTheme.ink,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '+91 ${user.mobileNumber}',
            style: const TextStyle(
              fontSize: 13.5,
              color: NachnaTheme.ink2,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
            decoration: BoxDecoration(
              color: isComplete
                  ? NachnaTheme.emeraldSoft
                  : NachnaTheme.accentSoft,
              borderRadius: BorderRadius.circular(NachnaTheme.radiusPill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isComplete
                      ? Icons.verified_rounded
                      : Icons.info_outline_rounded,
                  size: 14,
                  color: isComplete ? NachnaTheme.emerald : NachnaTheme.accent,
                ),
                const SizedBox(width: 5),
                Text(
                  isComplete ? 'Profile Complete' : 'Complete Profile',
                  style: TextStyle(
                    color:
                        isComplete ? NachnaTheme.emerald : NachnaTheme.accent,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _navigateToEditProfile,
              icon: const Icon(Icons.edit_outlined, size: 17),
              label: const Text(
                'Edit Profile',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: NachnaTheme.ink,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProfileStats(User user) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      decoration: BoxDecoration(
        color: NachnaTheme.surface,
        borderRadius: BorderRadius.circular(NachnaTheme.radiusMd),
        border: Border.all(color: NachnaTheme.border),
        boxShadow: NachnaTheme.softShadow,
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildStatItem(
              'Member Since',
              _formatMemberSince(user.createdAt),
            ),
          ),
          Container(width: 1, height: 34, color: NachnaTheme.border),
          Expanded(
            child: _buildStatItem(
              'Status',
              user.profileComplete ? 'Complete' : 'Pending',
            ),
          ),
          Container(width: 1, height: 34, color: NachnaTheme.border),
          Expanded(
            child: _buildStatItem(
              'Role',
              user.isAdmin == true ? 'Admin' : 'Member',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatItem(String label, String value) {
    return Column(
      children: [
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: NachnaTheme.ink,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: NachnaTheme.ink3,
          ),
        ),
      ],
    );
  }

  Widget _buildOrdersCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: NachnaTheme.surface,
        borderRadius: BorderRadius.circular(NachnaTheme.radiusLg),
        border: Border.all(color: NachnaTheme.border),
        boxShadow: NachnaTheme.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: NachnaTheme.surfaceSubtle,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: NachnaTheme.border),
                ),
                child: const Icon(
                  Icons.receipt_long_rounded,
                  color: NachnaTheme.ink,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'My Orders',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: NachnaTheme.ink,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'View passes & workshop registrations',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: NachnaTheme.ink2,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _navigateToOrders,
              icon: const Icon(Icons.confirmation_number_outlined, size: 17),
              label: const Text(
                'View All Orders',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: NachnaTheme.ink,
                backgroundColor: NachnaTheme.surfaceSubtle,
                side: const BorderSide(color: NachnaTheme.border),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRewardsCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: NachnaTheme.surface,
        borderRadius: BorderRadius.circular(NachnaTheme.radiusLg),
        border: Border.all(color: NachnaTheme.border),
        boxShadow: NachnaTheme.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: NachnaTheme.accentSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.account_balance_wallet_outlined,
                  color: NachnaTheme.accent,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Rewards Center',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: NachnaTheme.ink,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Cashback points on every Nachna booking',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: NachnaTheme.ink2,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: NachnaTheme.surfaceSubtle,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: NachnaTheme.border),
            ),
            child: const Column(
              children: [
                Row(
                  children: [
                    Icon(Icons.stars_rounded,
                        color: NachnaTheme.accent, size: 16),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Earn points on every workshop booking',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: NachnaTheme.ink2,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 6),
                Row(
                  children: [
                    Icon(Icons.local_offer_outlined,
                        color: NachnaTheme.emerald, size: 16),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Redeem for discounts on future classes',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: NachnaTheme.ink2,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _navigateToRewardsCenter,
              icon: const Icon(Icons.card_giftcard_rounded, size: 17),
              label: const Text(
                'Open Rewards Center',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: NachnaTheme.accent,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPersonalInfoCard(User user) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: NachnaTheme.surface,
        borderRadius: BorderRadius.circular(NachnaTheme.radiusLg),
        border: Border.all(color: NachnaTheme.border),
        boxShadow: NachnaTheme.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Personal Information',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: NachnaTheme.ink,
            ),
          ),
          const SizedBox(height: 12),
          _buildInfoRow('Full Name', user.name ?? 'Not provided'),
          _buildInfoDivider(),
          _buildInfoRow('Date of Birth', user.dateOfBirth ?? 'Not provided'),
          _buildInfoDivider(),
          _buildInfoRow(
            'Gender',
            user.gender != null
                ? NachnaTheme.titleCase(user.gender!)
                : 'Not provided',
          ),
          _buildInfoDivider(),
          _buildInfoRow('Mobile', '+91 ${user.mobileNumber}'),
          _buildInfoDivider(),
          _buildInfoRow(
            'Account Type',
            user.isAdmin == true ? 'Administrator' : 'Member',
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          SizedBox(
            width: 118,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                color: NachnaTheme.ink3,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13.5,
                color: NachnaTheme.ink,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoDivider() =>
      Container(height: 1, color: NachnaTheme.border);

  Widget _buildDeleteAccountButton(AuthProvider authProvider) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: () => _showDeleteAccountConfirmationDialog(authProvider),
        icon: const Icon(Icons.delete_outline_rounded, size: 18),
        label: const Text(
          'Delete Account',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: NachnaTheme.accent,
          backgroundColor: NachnaTheme.accentSoft.withOpacity(0.5),
          side: BorderSide(color: NachnaTheme.accent.withOpacity(0.35)),
          padding: const EdgeInsets.symmetric(vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),
        ),
      ),
    );
  }

  String _formatMemberSince(DateTime date) {
    final difference = DateTime.now().difference(date);
    if (difference.inDays < 30) {
      return '${difference.inDays}d';
    } else if (difference.inDays < 365) {
      return '${(difference.inDays / 30).floor()}m';
    } else {
      return '${(difference.inDays / 365).floor()}y';
    }
  }

  void _showImagePickerDialog(User user) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        padding: EdgeInsets.fromLTRB(
          20,
          12,
          20,
          20 + MediaQuery.of(context).padding.bottom,
        ),
        decoration: const BoxDecoration(
          color: NachnaTheme.bg,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: NachnaTheme.borderStrong,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Profile Picture',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: NachnaTheme.ink,
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () =>
                        _pickImageWithPermissionCheck(ImageSource.camera),
                    icon: const Icon(Icons.camera_alt_outlined, size: 18),
                    label: const Text(
                      'Camera',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: NachnaTheme.ink,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(13),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () =>
                        _pickImageWithPermissionCheck(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined, size: 18),
                    label: const Text(
                      'Gallery',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: NachnaTheme.ink,
                      backgroundColor: NachnaTheme.surface,
                      side: const BorderSide(color: NachnaTheme.border),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(13),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (user.profilePictureUrl != null ||
                _localProfilePictureUrl != null) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: TextButton.icon(
                  onPressed: _removeProfilePicture,
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text(
                    'Remove Picture',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: NachnaTheme.accent,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _pickImageWithPermissionCheck(ImageSource source) async {
    Navigator.pop(context);

    try {
      final XFile? image = await _picker.pickImage(
        source: source,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 85,
        preferredCameraDevice: CameraDevice.front,
      );

      if (image != null) {
        await _uploadProfilePicture(File(image.path));
      } else if (mounted) {
        setState(() => _isUploadingImage = false);
      }
    } catch (e) {
      if (mounted) setState(() => _isUploadingImage = false);
      String errorMessage = 'Failed to pick image.';
      if (e.toString().contains('permission')) {
        errorMessage = source == ImageSource.camera
            ? 'Camera permission denied. Please enable camera access in Settings.'
            : 'Photo library permission denied. Please enable photo access in Settings.';
      } else if (e.toString().contains('camera')) {
        errorMessage =
            'Camera not available. Please try using gallery instead.';
      }
      _showErrorSnackBar(errorMessage);
    }
  }

  Future<void> _uploadProfilePicture(File imageFile) async {
    setState(() => _isUploadingImage = true);

    try {
      final imageUrl = await AuthService.uploadProfilePicture(imageFile);
      if (mounted) {
        setState(() {
          _localProfilePictureUrl = imageUrl;
          _isUploadingImage = false;
        });
      }
      if (mounted) {
        await Provider.of<AuthProvider>(context, listen: false)
            .refreshProfile();
        _showSuccessSnackBar('Profile picture updated!');
      }
    } catch (e) {
      if (mounted) setState(() => _isUploadingImage = false);
      String errorMessage = 'Failed to upload profile picture.';
      if (e.toString().contains('size')) {
        errorMessage = 'Image file is too large. Choose a smaller image.';
      } else if (e.toString().contains('format')) {
        errorMessage = 'Invalid image format. Choose a JPEG or PNG image.';
      } else if (e.toString().contains('network')) {
        errorMessage = 'Network error. Please check your connection.';
      }
      _showErrorSnackBar(errorMessage);
    }
  }

  Future<void> _removeProfilePicture() async {
    Navigator.pop(context);
    setState(() => _isUploadingImage = true);

    try {
      await AuthService.removeProfilePicture();
      if (mounted) {
        setState(() {
          _localProfilePictureUrl = null;
          _isUploadingImage = false;
        });
        await Provider.of<AuthProvider>(context, listen: false)
            .refreshProfile();
        _showSuccessSnackBar('Profile picture removed.');
      }
    } catch (e) {
      if (mounted) setState(() => _isUploadingImage = false);
      _showErrorSnackBar('Failed to remove profile picture: $e');
    }
  }

  void _navigateToEditProfile() {
    Navigator.pushNamed(context, '/profile-setup');
  }

  void _navigateToOrders() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const OrdersScreen()),
    );
  }

  void _navigateToRewardsCenter() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const RewardsCenterScreen()),
    );
  }

  void _showLogoutDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: NachnaTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: NachnaTheme.border),
        ),
        title: const Text(
          'Log out?',
          style: TextStyle(
            color: NachnaTheme.ink,
            fontWeight: FontWeight.w800,
          ),
        ),
        content: const Text(
          'Are you sure you want to log out of your Nachna account?',
          style: TextStyle(color: NachnaTheme.ink2),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text(
              'Cancel',
              style: TextStyle(
                color: NachnaTheme.ink2,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            onPressed: _handleLogout,
            child: const Text(
              'Log out',
              style: TextStyle(
                color: NachnaTheme.accent,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _handleLogout() async {
    Navigator.pop(context);

    bool isLogoutInProgress = true;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
            decoration: BoxDecoration(
              color: NachnaTheme.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: NachnaTheme.border),
              boxShadow: NachnaTheme.elevatedShadow,
            ),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: NachnaTheme.accent),
                SizedBox(height: 14),
                Text(
                  'Logging out...',
                  style: TextStyle(
                    color: NachnaTheme.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    try {
      final authProvider = Provider.of<AuthProvider>(context, listen: false);
      await authProvider.logout();

      if (mounted) {
        try {
          Provider.of<ConfigProvider>(context, listen: false).clearConfig();
        } catch (_) {}
        try {
          await Provider.of<GlobalConfigProvider>(context, listen: false)
              .clearConfig();
        } catch (_) {}
        try {
          Provider.of<ReactionProvider>(context, listen: false)
              .setAuthToken('');
        } catch (_) {}
      }

      if (mounted && isLogoutInProgress) {
        Navigator.of(context).pop();
        isLogoutInProgress = false;
      }

      if (mounted) {
        Navigator.of(context).pushNamedAndRemoveUntil('/', (route) => false);
      }
    } catch (_) {
      if (mounted && isLogoutInProgress) {
        Navigator.of(context).pop();
        isLogoutInProgress = false;
      }

      if (mounted) {
        Provider.of<AuthProvider>(context, listen: false).forceLogout();
        try {
          Provider.of<ConfigProvider>(context, listen: false).clearConfig();
          Provider.of<GlobalConfigProvider>(context, listen: false)
              .clearConfig();
          Provider.of<ReactionProvider>(context, listen: false)
              .setAuthToken('');
        } catch (_) {}
        Navigator.of(context).pushNamedAndRemoveUntil('/', (route) => false);
      }
    }
  }

  void _showSuccessSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: NachnaTheme.emerald,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  void _showErrorSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: NachnaTheme.accent,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  void _showDeleteAccountConfirmationDialog(AuthProvider authProvider) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          backgroundColor: NachnaTheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: NachnaTheme.border),
          ),
          title: const Text(
            'Delete Account?',
            style: TextStyle(
              color: NachnaTheme.ink,
              fontWeight: FontWeight.w800,
              fontSize: 19,
            ),
          ),
          content: const Text(
            'Are you sure you want to delete your account? This action is irreversible and all your data will be removed.',
            style: TextStyle(
              color: NachnaTheme.ink2,
              fontSize: 14,
              height: 1.45,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text(
                'Cancel',
                style: TextStyle(
                  color: NachnaTheme.ink2,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                backgroundColor: NachnaTheme.accentSoft,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () async {
                Navigator.of(dialogContext).pop();
                await _handleAccountDeletion(authProvider);
              },
              child: const Text(
                'Delete',
                style: TextStyle(
                  color: NachnaTheme.accent,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _handleAccountDeletion(AuthProvider authProvider) async {
    bool isDeletionInProgress = true;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
            decoration: BoxDecoration(
              color: NachnaTheme.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: NachnaTheme.border),
              boxShadow: NachnaTheme.elevatedShadow,
            ),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: NachnaTheme.accent),
                SizedBox(height: 14),
                Text(
                  'Deleting account...',
                  style: TextStyle(
                    color: NachnaTheme.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    try {
      final success = await authProvider.deleteAccount();

      if (mounted && isDeletionInProgress) {
        Navigator.of(context).pop();
        isDeletionInProgress = false;
      }

      if (!success && mounted) {
        _showErrorSnackBar(
          authProvider.errorMessage ?? 'Account deletion failed',
        );
      }
    } catch (e) {
      if (mounted && isDeletionInProgress) {
        Navigator.of(context).pop();
        isDeletionInProgress = false;
      }
      if (mounted) {
        _showErrorSnackBar('Failed to delete account: $e');
      }
    }
  }
}

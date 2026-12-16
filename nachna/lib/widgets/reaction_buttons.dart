import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/reaction_provider.dart';
import '../models/reaction.dart';
import '../theme/nachna_theme.dart';

class ArtistReactionButtons extends StatelessWidget {
  final String artistId;
  final bool isCompact;
  final Color? primaryColor;

  const ArtistReactionButtons({
    super.key,
    required this.artistId,
    this.isCompact = false,
    this.primaryColor,
  });

  @override
  Widget build(BuildContext context) {
    return Consumer<ReactionProvider>(
      builder: (context, reactionProvider, child) {
        final isLiked = reactionProvider.isArtistLiked(artistId);
        final isNotified = reactionProvider.isArtistNotified(artistId);
        final effectiveColor = primaryColor ?? NachnaTheme.accent;

        if (isCompact) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildCompactButton(
                context,
                icon: isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                isActive: isLiked,
                color: effectiveColor,
                onTap: () => _handleReaction(context, reactionProvider, ReactionType.LIKE),
              ),
              const SizedBox(width: 6),
              _buildCompactButton(
                context,
                icon: isNotified
                    ? Icons.notifications_active_rounded
                    : Icons.notifications_none_rounded,
                isActive: isNotified,
                color: NachnaTheme.accent2,
                onTap: () => _handleReaction(context, reactionProvider, ReactionType.NOTIFY),
              ),
            ],
          );
        }

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: NachnaTheme.cardDecoration(radius: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _buildReactionButton(
                context,
                icon: isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                label: isLiked ? 'Liked' : 'Like',
                isActive: isLiked,
                color: effectiveColor,
                onTap: () => _handleReaction(context, reactionProvider, ReactionType.LIKE),
              ),
              Container(height: 32, width: 1, color: NachnaTheme.border),
              _buildReactionButton(
                context,
                icon: isNotified
                    ? Icons.notifications_active_rounded
                    : Icons.notifications_none_rounded,
                label: isNotified ? 'Alerts On' : 'Get Alerts',
                isActive: isNotified,
                color: NachnaTheme.accent2,
                onTap: () => _handleReaction(context, reactionProvider, ReactionType.NOTIFY),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildReactionButton(
    BuildContext context, {
    required IconData icon,
    required String label,
    required bool isActive,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: isActive ? color : NachnaTheme.ink2, size: 22),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                color: isActive ? color : NachnaTheme.ink2,
                fontSize: 12,
                fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompactButton(
    BuildContext context, {
    required IconData icon,
    required bool isActive,
    required Color color,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: isActive ? color.withOpacity(0.12) : NachnaTheme.subtle,
          shape: BoxShape.circle,
          border: Border.all(
            color: isActive ? color.withOpacity(0.35) : NachnaTheme.border,
          ),
        ),
        child: Icon(
          icon,
          color: isActive ? color : NachnaTheme.ink2,
          size: 16,
        ),
      ),
    );
  }

  Future<void> _handleReaction(
    BuildContext context,
    ReactionProvider reactionProvider,
    ReactionType reactionType,
  ) async {
    try {
      await reactionProvider.toggleArtistReaction(artistId, reactionType);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update reaction: $e')),
        );
      }
    }
  }
}

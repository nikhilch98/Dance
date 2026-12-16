import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
import '../models/reel.dart';
import '../theme/nachna_theme.dart';

/// Native choreography reel video player — tap to play/pause.
class ReelPlayerWidget extends StatefulWidget {
  final Reel reel;
  final VoidCallback? onLoadComplete;
  final VoidCallback? onLoadError;
  final bool autoPlay;

  const ReelPlayerWidget({
    super.key,
    required this.reel,
    this.onLoadComplete,
    this.onLoadError,
    this.autoPlay = true,
  });

  @override
  State<ReelPlayerWidget> createState() => _ReelPlayerWidgetState();
}

class _ReelPlayerWidgetState extends State<ReelPlayerWidget> {
  VideoPlayerController? _videoController;
  bool _isLoading = true;
  bool _hasError = false;
  String? _errorMessage;
  bool _showPlayIcon = false;

  @override
  void initState() {
    super.initState();
    _initializePlayer();
  }

  @override
  void dispose() {
    _videoController?.dispose();
    super.dispose();
  }

  Future<void> _initializePlayer() async {
    if (!widget.reel.hasVideo || widget.reel.videoUrl == null) {
      setState(() {
        _hasError = true;
        _errorMessage = 'Video not available';
        _isLoading = false;
      });
      widget.onLoadError?.call();
      return;
    }

    setState(() {
      _isLoading = true;
      _hasError = false;
    });

    try {
      final videoUrl = widget.reel.videoUrl!;

      _videoController = VideoPlayerController.networkUrl(
        Uri.parse(videoUrl),
        httpHeaders: {'Accept': 'video/mp4'},
      );

      await _videoController!.initialize();

      if (!mounted) return;

      _videoController!.setLooping(true);
      if (widget.autoPlay) {
        _videoController!.play();
      }

      setState(() {
        _isLoading = false;
      });

      widget.onLoadComplete?.call();
    } catch (e) {
      debugPrint('Video initialization error: $e');
      if (!mounted) return;
      setState(() {
        _hasError = true;
        _errorMessage = 'Failed to load video';
        _isLoading = false;
      });
      widget.onLoadError?.call();
    }
  }

  void _togglePlayPause() {
    if (_videoController == null) return;

    setState(() {
      if (_videoController!.value.isPlaying) {
        _videoController!.pause();
        _showPlayIcon = true;
      } else {
        _videoController!.play();
        _showPlayIcon = false;
      }
    });

    if (!_videoController!.value.isPlaying) {
      Future.delayed(const Duration(seconds: 2), () {
        if (mounted && !_videoController!.value.isPlaying) {
          setState(() => _showPlayIcon = false);
        }
      });
    }
  }

  Future<void> _openInInstagram() async {
    try {
      final uri = Uri.parse(widget.reel.instagramUrl);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {}
  }

  void _retry() {
    _videoController?.dispose();
    _videoController = null;
    setState(() {
      _hasError = false;
      _isLoading = true;
      _errorMessage = null;
    });
    _initializePlayer();
  }

  @override
  Widget build(BuildContext context) {
    if (_hasError) return _buildErrorState();
    if (_isLoading ||
        _videoController == null ||
        !_videoController!.value.isInitialized) {
      return _buildLoadingState();
    }
    return _buildVideoPlayer();
  }

  Widget _buildVideoPlayer() {
    final videoAspect = _videoController!.value.aspectRatio;

    return GestureDetector(
      onTap: _togglePlayPause,
      child: Container(
        color: NachnaTheme.ink,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: AspectRatio(
                aspectRatio: videoAspect,
                child: VideoPlayer(_videoController!),
              ),
            ),
            if (_showPlayIcon || !_videoController!.value.isPlaying)
              Center(
                child: AnimatedOpacity(
                  opacity: _showPlayIcon ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 200),
                  child: Container(
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(
                      color: NachnaTheme.ink.withOpacity(0.65),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      _videoController!.value.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 32,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingState() {
    return Container(
      color: NachnaTheme.surfaceSubtle,
      child: const Center(
        child: CircularProgressIndicator(
          color: NachnaTheme.accent,
          strokeWidth: 2.5,
        ),
      ),
    );
  }

  Widget _buildErrorState() {
    return Container(
      color: NachnaTheme.surfaceSubtle,
      padding: const EdgeInsets.all(24),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: NachnaTheme.surface,
                shape: BoxShape.circle,
                border: Border.all(color: NachnaTheme.border),
              ),
              child: const Icon(
                Icons.videocam_off_outlined,
                color: NachnaTheme.ink2,
                size: 26,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              _errorMessage ?? 'Unable to load video',
              style: const TextStyle(
                color: NachnaTheme.ink,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _buildActionChip(
                  icon: Icons.refresh_rounded,
                  label: 'Retry',
                  onTap: _retry,
                ),
                const SizedBox(width: 10),
                _buildActionChip(
                  icon: Icons.open_in_new_rounded,
                  label: 'Instagram',
                  onTap: _openInInstagram,
                  isPrimary: true,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionChip({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool isPrimary = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(NachnaTheme.radiusPill),
          color: isPrimary ? NachnaTheme.accent : NachnaTheme.surface,
          border: Border.all(
            color: isPrimary ? NachnaTheme.accent : NachnaTheme.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              color: isPrimary ? Colors.white : NachnaTheme.ink,
              size: 16,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: isPrimary ? Colors.white : NachnaTheme.ink,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

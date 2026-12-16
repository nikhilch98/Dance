import 'dart:io' show Platform;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../theme/nachna_theme.dart';
import '../utils/responsive_utils.dart';

class ForceUpdateDialog extends StatelessWidget {
  final String message;
  final String appStoreUrl;
  final String currentVersion;
  final String minimumVersion;

  const ForceUpdateDialog({
    super.key,
    required this.message,
    required this.appStoreUrl,
    required this.currentVersion,
    required this.minimumVersion,
  });

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async => false, // Prevent back button dismiss
      child: Dialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        backgroundColor: Colors.transparent,
        child: Container(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.9,
            maxHeight: MediaQuery.of(context).size.height * 0.8,
          ),
          decoration: NachnaTheme.cardDecoration(radius: 22),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Icon
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: NachnaTheme.accentSoft,
                        border: Border.all(
                          color: NachnaTheme.accent.withOpacity(0.25),
                          width: 1.5,
                        ),
                      ),
                      child: const Icon(
                        Icons.system_update_rounded,
                        size: 40,
                        color: NachnaTheme.accent,
                      ),
                    ),

                    const SizedBox(height: 20),

                    // Title
                    Text(
                      'Update Required',
                      style: TextStyle(
                        fontSize: ResponsiveUtils.h2(context),
                        fontWeight: FontWeight.w800,
                        color: NachnaTheme.ink,
                        letterSpacing: -0.4,
                      ),
                      textAlign: TextAlign.center,
                    ),

                    const SizedBox(height: 14),

                    // Version info
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color: NachnaTheme.subtle,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: NachnaTheme.border),
                      ),
                      child: Column(
                        children: [
                          Text(
                            'Current Version: $currentVersion',
                            style: TextStyle(
                              fontSize: ResponsiveUtils.body2(context),
                              color: NachnaTheme.ink2,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Required Version: $minimumVersion',
                            style: TextStyle(
                              fontSize: ResponsiveUtils.body2(context),
                              color: NachnaTheme.accent,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 18),

                    // Message
                    Text(
                      message,
                      style: TextStyle(
                        fontSize: ResponsiveUtils.body1(context),
                        color: NachnaTheme.ink2,
                        height: 1.5,
                      ),
                      textAlign: TextAlign.center,
                    ),

                    const SizedBox(height: 26),

                    // Update button
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: () => _launchAppStore(),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: NachnaTheme.ink,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          elevation: 8,
                          shadowColor: const Color(0xFFE11D48).withOpacity(0.25),
                        ),
                        child: Text(
                          'Update Now',
                          style: TextStyle(
                            fontSize: ResponsiveUtils.h3(context),
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.1,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 12),

                    // Note
                    Text(
                      'You cannot continue using the app until you update.',
                      style: TextStyle(
                        fontSize: ResponsiveUtils.caption(context),
                        color: NachnaTheme.ink3,
                        fontStyle: FontStyle.italic,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
          ),
        ),
      ),
    );
  }

  Future<void> _launchAppStore() async {
    try {
      final Uri url = Uri.parse(appStoreUrl);
      if (await canLaunchUrl(url)) {
        await launchUrl(
          url,
          mode: LaunchMode.externalApplication,
        );
      } else {
        // Fallback - try to open platform store directly
        final Uri fallbackUrl = Uri.parse(
          Platform.isAndroid
              ? 'https://play.google.com/store/apps/details?id=com.nachna.nachna'
              : 'https://apps.apple.com/in/app/nachna-discover-dance/id6746702742',
        );
        if (await canLaunchUrl(fallbackUrl)) {
          await launchUrl(
            fallbackUrl,
            mode: LaunchMode.externalApplication,
          );
        }
      }
    } catch (e) {
      print('Error launching App Store: $e');
      // Show error message to user
    }
  }
}

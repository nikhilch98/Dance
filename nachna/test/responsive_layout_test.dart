import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:nachna/models/user.dart';
import 'package:nachna/models/workshop.dart';
import 'package:nachna/providers/auth_provider.dart';
import 'package:nachna/providers/city_provider.dart';
import 'package:nachna/providers/config_provider.dart';
import 'package:nachna/providers/global_config_provider.dart';
import 'package:nachna/providers/reaction_provider.dart';
import 'package:nachna/screens/home_screen.dart';
import 'package:nachna/screens/mobile_input_screen.dart';
import 'package:nachna/screens/otp_verification_screen.dart';
import 'package:nachna/screens/profile_screen.dart';
import 'package:nachna/screens/profile_setup_screen.dart';
import 'package:nachna/screens/search_screen.dart';
import 'package:nachna/theme/nachna_theme.dart';
import 'package:nachna/widgets/workshop_detail_modal.dart';
import 'package:nachna/widgets/workshop_timeline_card.dart';

class _TestAuthProvider extends AuthProvider {
  final User _u = User(
    userId: 'test_user_1',
    mobileNumber: '9876543210',
    name: 'Aarav Subramanian',
    dateOfBirth: '1998-06-15',
    gender: 'male',
    profileComplete: true,
    isAdmin: true,
    adminAccessList: const ['all'],
    createdAt: DateTime(2025, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  );
  @override
  AuthState get state => AuthState.authenticated;
  @override
  User? get user => _u;
  @override
  bool get isAuthenticated => true;
  @override
  bool get isProfileComplete => true;
  @override
  Future<void> initializeAuth() async {}
}

class _TestConfigProvider extends ConfigProvider {
  final bool admin;
  _TestConfigProvider({this.admin = false});
  @override
  ConfigState get state => ConfigState.loaded;
  @override
  AppConfig? get config => AppConfig(isAdmin: admin);
  @override
  bool get isAdmin => admin;
  @override
  bool get isLoaded => true;
  @override
  Future<void> loadConfig() async {}
}

class _ViewportProfile {
  final String name;
  final Size size;
  final double textScale;
  const _ViewportProfile(this.name, this.size, this.textScale);
}

const _profiles = <_ViewportProfile>[
  _ViewportProfile('Narrow 360x740', Size(360, 740), 1.0),
  _ViewportProfile('iPhone SE 375x667', Size(375, 667), 1.0),
  _ViewportProfile('iPhone SE Large Text 1.25x', Size(375, 667), 1.25),
  _ViewportProfile('iPhone 16 393x852', Size(393, 852), 1.0),
  _ViewportProfile('iPhone Pro Max 440x956', Size(440, 956), 1.0),
];

Widget _wrap(Widget child, {bool isAdmin = false, double textScale = 1.0}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>(create: (_) => _TestAuthProvider()),
      ChangeNotifierProvider<ConfigProvider>(
          create: (_) => _TestConfigProvider(admin: isAdmin)),
      ChangeNotifierProvider<GlobalConfigProvider>(
          create: (_) => GlobalConfigProvider()),
      ChangeNotifierProvider<ReactionProvider>(
          create: (_) => ReactionProvider()),
      ChangeNotifierProvider<CityProvider>(create: (_) => CityProvider()),
    ],
    child: MaterialApp(
      theme: NachnaTheme.themeData,
      builder: (context, w) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: w!,
      ),
      home: child,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final profile in _profiles) {
    testWidgets('No layout overflow on ${profile.name}', (tester) async {
      final errors = <String>[];
      var currentStep = 'init';
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        final msg = details.exceptionAsString();
        if (msg.contains('overflowed') ||
            msg.contains('RenderFlex') ||
            msg.contains('RenderBox')) {
          final full = details.toString();
          final fileLines = RegExp(r'file:///[^\s\)]+')
              .allMatches(full)
              .map((m) => m.group(0)!)
              .where((s) => s.contains('/lib/'))
              .toSet()
              .join(', ');
          errors.add('[$currentStep] $msg ($fileLines)');
        }
      };

      tester.view.physicalSize = profile.size * 2;
      tester.view.devicePixelRatio = 2.0;

      try {
        // 1. Mobile Login Screen
        currentStep = 'MobileInputScreen';
        await tester.pumpWidget(
          _wrap(const MobileInputScreen(), textScale: profile.textScale),
        );
        await tester.pump(const Duration(milliseconds: 200));

        // 2. OTP Verification Screen
        currentStep = 'OTPVerificationScreen';
        await tester.pumpWidget(
          _wrap(
            const OTPVerificationScreen(mobileNumber: '9876543210'),
            textScale: profile.textScale,
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        // 3. Profile Setup Screen
        currentStep = 'ProfileSetupScreen';
        await tester.pumpWidget(
          _wrap(const ProfileSetupScreen(), textScale: profile.textScale),
        );
        await tester.pump(const Duration(milliseconds: 200));

        // 4. Profile Screen
        currentStep = 'ProfileScreen';
        await tester.pumpWidget(
          _wrap(const ProfileScreen(), textScale: profile.textScale),
        );
        await tester.pump(const Duration(milliseconds: 200));

        // 5. Search Screen
        currentStep = 'SearchScreen';
        await tester.pumpWidget(
          _wrap(const SearchScreen(), textScale: profile.textScale),
        );
        await tester.pump(const Duration(milliseconds: 200));

        // 6. WorkshopTimelineCard + WorkshopDetailModal with long strings
        currentStep = 'TimelineCard+DetailModal';
        final longSession = WorkshopSession(
          uuid: 'ws_long_1',
          date: '18th Dec (Fri)',
          time: '6:30-8:30 PM',
          song: 'Christmas Dance Riot Choreography Intensive | Special Edition',
          studioId: 'goodmove_studios',
          city: 'bengaluru',
          artist: 'Dharmik Samani x Vikas Paudel',
          paymentLink: 'https://nachna.com/pay',
          paymentLinkType: 'nachna',
          pricingInfo: '₹850 (Early Bird) / ₹950 (Regular) / ₹1200 (OTS)',
          currentPrice: 850,
          choreoInstaLink: 'https://instagram.com/nachna',
        );

        await tester.pumpWidget(
          _wrap(
            Scaffold(
              backgroundColor: NachnaTheme.bg,
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    WorkshopTimelineCard(
                      song: longSession.song!,
                      artist: longSession.artist!,
                      time: longSession.time!,
                      studioId: longSession.studioId!,
                      studioName: 'Good Move Studios',
                      area: 'Koramangala',
                      priceLabel: '₹850',
                      tierCount: 3,
                      hasEarlyBird: true,
                      hasChoreoReel: true,
                      artistImageUrl: null,
                      onTap: () {},
                    ),
                    const SizedBox(height: 16),
                    WorkshopDetailModal(
                      workshop: longSession,
                      studioName: 'Good Move Studios',
                      studioArea: 'Koramangala',
                    ),
                  ],
                ),
              ),
            ),
            textScale: profile.textScale,
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        // 7. HomeScreen bottom nav with 7 Admin tabs (worst-case width)
        currentStep = 'HomeScreen(admin)';
        await tester.pumpWidget(
          _wrap(
            const HomeScreen(initialTabIndex: 6),
            isAdmin: true,
            textScale: profile.textScale,
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        // 8. HomeScreen bottom nav with 6 regular tabs
        currentStep = 'HomeScreen(regular)';
        await tester.pumpWidget(
          _wrap(
            const HomeScreen(initialTabIndex: 4),
            isAdmin: false,
            textScale: profile.textScale,
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          errors,
          isEmpty,
          reason: 'Layout overflow(s) on ${profile.name}:\n${errors.join('\n')}',
        );
      } finally {
        FlutterError.onError = prevOnError;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      }
    });
  }
}

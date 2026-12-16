import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/city.dart';
import '../services/api_service.dart';
import '../theme/nachna_theme.dart';

/// Holds the active city selection, live city directory, and silent auto-detection.
class CityProvider with ChangeNotifier {
  static const String _prefKey = 'nachna_selected_city';

  final ApiService _apiService = ApiService();

  String _selectedCity = 'bengaluru';
  List<CityInfo> _activeCities = const [
    CityInfo(
      slug: 'bengaluru',
      name: 'Bengaluru',
      state: 'Karnataka',
      active: true,
    ),
  ];
  List<CityInfo> _comingSoonCities = const [
    CityInfo(slug: 'hyderabad', name: 'Hyderabad', state: 'Telangana'),
    CityInfo(slug: 'pune', name: 'Pune', state: 'Maharashtra'),
    CityInfo(slug: 'chennai', name: 'Chennai', state: 'Tamil Nadu'),
  ];

  LocationDetectResponse? _detectedLocation;
  bool _initialized = false;
  bool _isDetecting = false;
  String? _statusMessage;

  String get selectedCity => _selectedCity;
  String get selectedCityName {
    final match = _activeCities.where((c) => c.slug == _selectedCity);
    if (match.isNotEmpty) return match.first.name;
    return NachnaTheme.cityDisplayName(_selectedCity);
  }

  List<CityInfo> get activeCities => _activeCities;
  List<CityInfo> get comingSoonCities => _comingSoonCities;
  LocationDetectResponse? get detectedLocation => _detectedLocation;
  bool get isDetecting => _isDetecting;
  String? get statusMessage => _statusMessage;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_prefKey);
      if (saved != null && saved.isNotEmpty) {
        _selectedCity = saved;
        notifyListeners();
      }

      // Fetch live cities & auto-detect silently in parallel
      final results = await Future.wait<dynamic>([
        _apiService.fetchCities().catchError((_) => null),
        saved == null
            ? _apiService.detectLocation().catchError((_) => null)
            : Future.value(null),
      ]);

      final citiesResp = results[0] as CitiesResponse?;
      final detectResp = results[1] as LocationDetectResponse?;

      if (citiesResp != null && citiesResp.cities.isNotEmpty) {
        _activeCities = citiesResp.cities;
        _comingSoonCities = citiesResp.comingSoon;
      }

      if (detectResp != null) {
        _detectedLocation = detectResp;
        if (saved == null && _isCityActive(detectResp.city)) {
          _selectedCity = detectResp.city;
        }
      }

      // Ensure selected city exists in active cities
      if (!_isCityActive(_selectedCity) && _activeCities.isNotEmpty) {
        _selectedCity = _activeCities.first.slug;
      }

      notifyListeners();
    } catch (_) {
      // Keep default Bengaluru silently on offline launch
    }
  }

  bool _isCityActive(String slug) {
    return _activeCities.any((c) => c.slug == slug);
  }

  Future<void> refreshCities() async {
    try {
      final resp = await _apiService.fetchCities();
      if (resp.cities.isNotEmpty) {
        _activeCities = resp.cities;
        _comingSoonCities = resp.comingSoon;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> selectCity(String slug) async {
    if (slug == _selectedCity) return;
    _selectedCity = slug;
    _statusMessage = null;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKey, slug);
    } catch (_) {}
  }

  Future<String> detectCityNow() async {
    _isDetecting = true;
    _statusMessage = 'Detecting your city...';
    notifyListeners();
    try {
      final detect = await _apiService.detectLocation();
      _detectedLocation = detect;
      if (detect.isSupported && _isCityActive(detect.city)) {
        await selectCity(detect.city);
        _statusMessage = 'Location set to ${detect.cityName}.';
      } else if (detect.detectedCityName != null &&
          detect.detectedCityName!.isNotEmpty) {
        _statusMessage =
            'Detected ${detect.detectedCityName} — currently showing $selectedCityName.';
      } else {
        _statusMessage = 'Showing $selectedCityName.';
      }
    } catch (_) {
      _statusMessage = 'Could not detect location — showing $selectedCityName.';
    } finally {
      _isDetecting = false;
      notifyListeners();
    }
    return _statusMessage!;
  }
}

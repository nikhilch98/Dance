class CityInfo {
  final String slug;
  final String name;
  final String state;
  final String country;
  final double? lat;
  final double? lng;
  final bool active;
  final int studioCount;
  final int workshopCount;

  const CityInfo({
    required this.slug,
    required this.name,
    this.state = '',
    this.country = 'IN',
    this.lat,
    this.lng,
    this.active = false,
    this.studioCount = 0,
    this.workshopCount = 0,
  });

  factory CityInfo.fromJson(Map<String, dynamic> json) {
    return CityInfo(
      slug: (json['slug'] as String?) ?? 'bengaluru',
      name: (json['name'] as String?) ?? 'Bengaluru',
      state: (json['state'] as String?) ?? '',
      country: (json['country'] as String?) ?? 'IN',
      lat: (json['lat'] as num?)?.toDouble(),
      lng: (json['lng'] as num?)?.toDouble(),
      active: (json['active'] as bool?) ?? false,
      studioCount: (json['studio_count'] as num?)?.toInt() ?? 0,
      workshopCount: (json['workshop_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class CitiesResponse {
  final String defaultCity;
  final List<CityInfo> cities;
  final List<CityInfo> comingSoon;

  const CitiesResponse({
    required this.defaultCity,
    required this.cities,
    required this.comingSoon,
  });

  factory CitiesResponse.fromJson(Map<String, dynamic> json) {
    return CitiesResponse(
      defaultCity: (json['default_city'] as String?) ?? 'bengaluru',
      cities: ((json['cities'] as List<dynamic>?) ?? const [])
          .map((e) => CityInfo.fromJson(e as Map<String, dynamic>))
          .toList(),
      comingSoon: ((json['coming_soon'] as List<dynamic>?) ?? const [])
          .map((e) => CityInfo.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

class LocationDetectResponse {
  final String city;
  final String cityName;
  final String? detectedCity;
  final String? detectedCityName;
  final bool isSupported;
  final String source;
  final double? distanceKm;

  const LocationDetectResponse({
    required this.city,
    required this.cityName,
    this.detectedCity,
    this.detectedCityName,
    required this.isSupported,
    required this.source,
    this.distanceKm,
  });

  factory LocationDetectResponse.fromJson(Map<String, dynamic> json) {
    return LocationDetectResponse(
      city: (json['city'] as String?) ?? 'bengaluru',
      cityName: (json['city_name'] as String?) ?? 'Bengaluru',
      detectedCity: json['detected_city'] as String?,
      detectedCityName: json['detected_city_name'] as String?,
      isSupported: (json['is_supported'] as bool?) ?? true,
      source: (json['source'] as String?) ?? 'default',
      distanceKm: (json['distance_km'] as num?)?.toDouble(),
    );
  }
}

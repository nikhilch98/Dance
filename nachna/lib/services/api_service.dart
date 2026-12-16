import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/artist.dart';
import '../models/city.dart';
import '../models/studio.dart';
import '../models/workshop.dart';
import '../models/reel.dart';
import '../utils/error_handler.dart';
import './auth_service.dart';
import './http_client_service.dart';

/// Service class for making API calls to the Nachna backend.
///
/// Provides methods for fetching studios, artists, workshops, and reels.
/// Includes automatic retry logic with exponential backoff for transient failures.
class ApiService {
  /// Base URL for the Nachna API (production server).
  final String baseUrl = 'https://nachna.com';

  /// Timeout duration for network requests.
  static const Duration requestTimeout = Duration(seconds: 10);

  /// Maximum number of retry attempts for failed requests.
  static const int maxRetries = 3;

  /// Initial delay before first retry (doubles with each attempt).
  static const Duration initialRetryDelay = Duration(milliseconds: 500);

  /// HTTP client instance for making requests.
  http.Client get _httpClient => HttpClientService.instance.client;

  // Shared in-memory SWR cache + in-flight request deduplication across screens
  static final Map<String, _CacheEntry> _memCache = {};
  static final Map<String, Future<String>> _inFlight = {};
  static const Duration _memTtl = Duration(minutes: 3);
  static const Duration _diskMaxAge = Duration(hours: 24);
  static const String _diskPrefix = 'nachna_api_cache_v1_';

  static Future<String?> _readCachedBody(String key, {bool allowStale = false}) async {
    final mem = _memCache[key];
    if (mem != null) {
      if (allowStale || DateTime.now().difference(mem.storedAt) < _memTtl) {
        return mem.body;
      }
    }
    if (!allowStale) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final body = prefs.getString('$_diskPrefix$key');
      final ts = prefs.getInt('${_diskPrefix}ts_$key');
      if (body != null && body.isNotEmpty && ts != null) {
        final age = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ts));
        if (age < _diskMaxAge) {
          _memCache[key] = _CacheEntry(body, DateTime.fromMillisecondsSinceEpoch(ts));
          return body;
        }
      }
    } catch (_) {}
    return null;
  }

  static Future<void> _writeCachedBody(String key, String body, {bool persistDisk = true}) async {
    final now = DateTime.now();
    _memCache[key] = _CacheEntry(body, now);
    if (!persistDisk) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$_diskPrefix$key', body);
      await prefs.setInt('${_diskPrefix}ts_$key', now.millisecondsSinceEpoch);
    } catch (_) {}
  }

  Future<String> _getJsonCached(
    Uri uri,
    String cacheKey, {
    bool forceRefresh = false,
    bool persistDisk = true,
  }) async {
    if (!forceRefresh) {
      final fresh = await _readCachedBody(cacheKey, allowStale: false);
      if (fresh != null) return fresh;
    }

    final existing = _inFlight[cacheKey];
    if (existing != null) return existing;

    final future = () async {
      final response = await _executeWithRetry(
        () => _httpClient
            .get(uri, headers: HttpClientService.getHeaders())
            .timeout(requestTimeout),
      );
      HttpClientService.logCompressionInfo(response);
      if (response.statusCode == 200) {
        unawaited(_writeCachedBody(cacheKey, response.body, persistDisk: persistDisk));
        return response.body;
      }
      throw Exception('HTTP ${response.statusCode} for ${uri.path}');
    }();

    _inFlight[cacheKey] = future;
    try {
      return await future;
    } finally {
      _inFlight.remove(cacheKey);
    }
  }

  static String _studiosCacheKey(String? city) =>
      'studios_${(city == null || city.isEmpty) ? 'all' : city}';

  static String _artistsCacheKey(bool? hasWorkshops, String? city) =>
      'artists_${hasWorkshops ?? 'any'}_${(city == null || city.isEmpty) ? 'all' : city}';

  static String _workshopsCacheKey(String? city) =>
      'workshops_${(city == null || city.isEmpty) ? 'all' : city}';

  /// Instantly returns cached studios (memory or disk) for stale-while-revalidate UI.
  Future<List<Studio>?> getCachedStudios({String? city}) async {
    final raw = await _readCachedBody(_studiosCacheKey(city), allowStale: true);
    if (raw == null) return null;
    try {
      final List<dynamic> body = json.decode(raw);
      return body.map((dynamic item) => Studio.fromJson(item)).toList();
    } catch (_) {
      return null;
    }
  }

  /// Instantly returns cached artists (memory or disk) for stale-while-revalidate UI.
  Future<List<Artist>?> getCachedArtists({bool? hasWorkshops, String? city}) async {
    final raw = await _readCachedBody(_artistsCacheKey(hasWorkshops, city), allowStale: true);
    if (raw == null) return null;
    try {
      final List<dynamic> body = json.decode(raw);
      return body.map((dynamic item) => Artist.fromJson(item)).toList();
    } catch (_) {
      return null;
    }
  }

  /// Instantly returns cached categorized workshops (memory or disk) for SWR UI.
  Future<CategorizedWorkshopResponse?> getCachedWorkshops({String? city}) async {
    final raw = await _readCachedBody(_workshopsCacheKey(city), allowStale: true);
    if (raw == null) return null;
    try {
      return CategorizedWorkshopResponse.fromJson(json.decode(raw));
    } catch (_) {
      return null;
    }
  }

  /// Execute an HTTP request with exponential backoff retry logic.
  ///
  /// Retries on timeout, network errors, and 5xx server errors.
  /// Uses exponential backoff: 500ms, 1000ms, 2000ms
  Future<http.Response> _executeWithRetry(
    Future<http.Response> Function() request, {
    int retries = maxRetries,
  }) async {
    int attempt = 0;
    dynamic lastError;

    while (attempt < retries) {
      try {
        final response = await request();

        // Retry on server errors (5xx)
        if (response.statusCode >= 500 && response.statusCode < 600) {
          if (attempt < retries - 1) {
            final delay = initialRetryDelay * (1 << attempt); // Exponential backoff
            ErrorHandler.logError(
              'Server error ${response.statusCode}, retrying in ${delay.inMilliseconds}ms (attempt ${attempt + 1}/$retries)',
              context: 'ApiService._executeWithRetry',
            );
            await Future.delayed(delay);
            attempt++;
            continue;
          }
        }

        return response;
      } on TimeoutException catch (e) {
        lastError = e;
        if (attempt < retries - 1) {
          final delay = initialRetryDelay * (1 << attempt);
          ErrorHandler.logError(
            'Request timeout, retrying in ${delay.inMilliseconds}ms (attempt ${attempt + 1}/$retries)',
            context: 'ApiService._executeWithRetry',
          );
          await Future.delayed(delay);
          attempt++;
          continue;
        }
      } on SocketException catch (e) {
        lastError = e;
        if (attempt < retries - 1) {
          final delay = initialRetryDelay * (1 << attempt);
          ErrorHandler.logError(
            'Network error, retrying in ${delay.inMilliseconds}ms (attempt ${attempt + 1}/$retries)',
            context: 'ApiService._executeWithRetry',
          );
          await Future.delayed(delay);
          attempt++;
          continue;
        }
      } catch (e) {
        // Check if it's a retryable network error
        final errorString = e.toString().toLowerCase();
        if (errorString.contains('connection') ||
            errorString.contains('network') ||
            errorString.contains('socket')) {
          lastError = e;
          if (attempt < retries - 1) {
            final delay = initialRetryDelay * (1 << attempt);
            ErrorHandler.logError(
              'Connection error, retrying in ${delay.inMilliseconds}ms (attempt ${attempt + 1}/$retries)',
              context: 'ApiService._executeWithRetry',
            );
            await Future.delayed(delay);
            attempt++;
            continue;
          }
        }
        // Non-retryable error, rethrow immediately
        rethrow;
      }

      attempt++;
    }

    // All retries exhausted
    if (lastError != null) {
      throw lastError;
    }
    throw Exception('Request failed after $retries attempts');
  }

  /// Fetches active and coming-soon cities from the API.
  Future<CitiesResponse> fetchCities({bool forceRefresh = false}) async {
    try {
      final raw = await _getJsonCached(
        Uri.parse('$baseUrl/api/cities'),
        'cities',
        forceRefresh: forceRefresh,
        persistDisk: true,
      );
      return CitiesResponse.fromJson(
        json.decode(raw) as Map<String, dynamic>,
      );
    } catch (e) {
      ErrorHandler.logError(e, context: 'ApiService.fetchCities');
      rethrow;
    }
  }

  /// Silently detects the user's city via Cloudflare GeoIP headers or optional GPS coords.
  Future<LocationDetectResponse> detectLocation({
    double? lat,
    double? lng,
  }) async {
    try {
      final uri = (lat != null && lng != null)
          ? Uri.parse('$baseUrl/api/location/detect?lat=$lat&lng=$lng')
          : Uri.parse('$baseUrl/api/location/detect');
      final response = await _httpClient
          .get(uri, headers: HttpClientService.getHeaders())
          .timeout(requestTimeout);
      if (response.statusCode == 200) {
        return LocationDetectResponse.fromJson(
          json.decode(response.body) as Map<String, dynamic>,
        );
      }
      throw Exception('Failed to detect location: ${response.statusCode}');
    } catch (e) {
      ErrorHandler.logError(e, context: 'ApiService.detectLocation');
      rethrow;
    }
  }

  /// Fetches dance studios from the API, optionally filtered by city slug.
  Future<List<Studio>> fetchStudios({String? city, bool forceRefresh = false}) async {
    try {
      String url = '$baseUrl/api/studios?version=v2';
      if (city != null && city.isNotEmpty) {
        url += '&city=${Uri.encodeQueryComponent(city)}';
      }
      final raw = await _getJsonCached(
        Uri.parse(url),
        _studiosCacheKey(city),
        forceRefresh: forceRefresh,
        persistDisk: true,
      );
      final List<dynamic> body = json.decode(raw);
      return body.map((dynamic item) => Studio.fromJson(item)).toList();
    } catch (e) {
      ErrorHandler.logError(e, context: 'ApiService.fetchStudios');
      throw Exception('Network error while fetching studios: $e');
    }
  }

  /// Fetches artists from the API, optionally filtered by active workshops & city.
  Future<List<Artist>> fetchArtists({
    bool? hasWorkshops,
    String? city,
    bool forceRefresh = false,
  }) async {
    try {
      String url = '$baseUrl/api/artists?version=v2';
      if (hasWorkshops != null) {
        url += '&has_workshops=$hasWorkshops';
      }
      if (city != null && city.isNotEmpty) {
        url += '&city=${Uri.encodeQueryComponent(city)}';
      }

      final raw = await _getJsonCached(
        Uri.parse(url),
        _artistsCacheKey(hasWorkshops, city),
        forceRefresh: forceRefresh,
        persistDisk: true,
      );
      final List<dynamic> body = json.decode(raw);
      return body.map((dynamic item) => Artist.fromJson(item)).toList();
    } catch (e) {
      ErrorHandler.logError(e, context: 'ApiService.fetchArtists');
      throw Exception('Network error while fetching artists: $e');
    }
  }

  /// Fetches workshops categorized by time period, optionally filtered by city.
  Future<CategorizedWorkshopResponse> fetchAllWorkshops({
    String? city,
    bool forceRefresh = false,
  }) async {
    try {
      String url = '$baseUrl/api/workshops?version=v2';
      if (city != null && city.isNotEmpty) {
        url += '&city=${Uri.encodeQueryComponent(city)}';
      }
      final raw = await _getJsonCached(
        Uri.parse(url),
        _workshopsCacheKey(city),
        forceRefresh: forceRefresh,
        persistDisk: true,
      );
      return CategorizedWorkshopResponse.fromJson(json.decode(raw));
    } catch (e) {
      ErrorHandler.logError(e, context: 'ApiService.fetchAllWorkshops');
      throw Exception('Network error while fetching workshops: $e');
    }
  }

  /// Fetches workshops taught by a specific artist.
  ///
  /// [artistId] - The unique identifier of the artist.
  /// Returns a list of [WorkshopSession] objects for the artist.
  Future<List<WorkshopSession>> fetchWorkshopsByArtist(
    String artistId, {
    bool forceRefresh = false,
  }) async {
    try {
      final raw = await _getJsonCached(
        Uri.parse('$baseUrl/api/workshops_by_artist/$artistId?version=v2'),
        'artist_ws_$artistId',
        forceRefresh: forceRefresh,
        persistDisk: false,
      );
      final List<dynamic> body = json.decode(raw);
      return body.map((dynamic item) => WorkshopSession.fromJson(item)).toList();
    } catch (e) {
      ErrorHandler.logError(e, context: 'ApiService.fetchWorkshopsByArtist');
      throw Exception('Network error while fetching artist workshops: $e');
    }
  }

  /// Fetches workshops at a specific studio, categorized by time period.
  ///
  /// [studioId] - The unique identifier of the studio.
  /// Returns a [CategorizedWorkshopResponse] with the studio's workshops.
  Future<CategorizedWorkshopResponse> fetchWorkshopsByStudio(
    String studioId, {
    bool forceRefresh = false,
  }) async {
    try {
      final raw = await _getJsonCached(
        Uri.parse('$baseUrl/api/workshops_by_studio/$studioId?version=v2'),
        'studio_ws_$studioId',
        forceRefresh: forceRefresh,
        persistDisk: false,
      );
      return CategorizedWorkshopResponse.fromJson(json.decode(raw));
    } catch (e) {
      ErrorHandler.logError(e, context: 'ApiService.fetchWorkshopsByStudio');
      throw Exception('Network error while fetching studio workshops: $e');
    }
  }

  /// Fetches app configuration from the server.
  ///
  /// Requires authentication. Returns a map containing app settings
  /// like admin status, device token sync status, and feature flags.
  static Future<Map<String, dynamic>> getConfig() async {
    try {
      final token = await AuthService.getToken();
      if (token == null) {
        throw Exception('No authentication token found');
      }

      // Use instance method for retry logic
      final apiService = ApiService();
      final response = await apiService._executeWithRetry(
        () => HttpClientService.instance.client
            .get(
              Uri.parse('https://nachna.com/api/config'),
              headers: HttpClientService.getHeaders(authToken: token),
            )
            .timeout(requestTimeout),
      );

      if (response.statusCode == 200) {
        return json.decode(response.body);
      } else {
        throw Exception('Failed to load config: ${response.statusCode}');
      }
    } catch (e) {
      ErrorHandler.logError(e, context: 'ApiService.getConfig');
      throw Exception('Network error while fetching config: $e');
    }
  }

  // ========================================
  // Reels API Methods
  // ========================================

  /// Fetches available reels with video data from the API.
  /// 
  /// [limit] - Maximum number of reels to fetch (default: 50)
  /// [offset] - Number of reels to skip for pagination (default: 0)
  /// [videoOnly] - If true, only return reels with processed videos (default: true)
  /// [includePending] - If true, include videos being processed (default: false)
  /// Fetches reels from the API.
  /// 
  /// The API returns reels using the same filtering as "All Workshops":
  /// - Only non-archived workshops
  /// - Only workshops from current week onwards
  /// - Only workshops with choreo_insta_link
  /// 
  /// By default, only returns reels with completed video processing.
  Future<ReelsApiResponse> fetchReels({
    int limit = 50,
    int offset = 0,
    bool videoOnly = true,
    bool forceRefresh = false,
  }) async {
    try {
      final queryParams = {
        'limit': limit.toString(),
        'offset': offset.toString(),
        'video_only': videoOnly.toString(),
      };

      final uri = Uri.parse('$baseUrl/api/reels/videos').replace(queryParameters: queryParams);
      final raw = await _getJsonCached(
        uri,
        'reels_${limit}_${offset}_$videoOnly',
        forceRefresh: forceRefresh,
        persistDisk: false,
      );
      return ReelsApiResponse.fromJson(json.decode(raw));
    } catch (e) {
      ErrorHandler.logError(e, context: 'ApiService.fetchReels');
      throw Exception('Network error while fetching reels: $e');
    }
  }

  /// Fetches video processing status counts.
  Future<VideoStatusCounts> fetchReelsStatus() async {
    try {
      final response = await _executeWithRetry(
        () => _httpClient
            .get(
              Uri.parse('$baseUrl/api/reels/status'),
              headers: HttpClientService.getHeaders(),
            )
            .timeout(requestTimeout),
      );

      if (response.statusCode == 200) {
        final body = json.decode(response.body);
        return VideoStatusCounts.fromJson(body);
      } else {
        throw Exception('Failed to load reels status: ${response.statusCode}');
      }
    } catch (e) {
      ErrorHandler.logError(e, context: 'ApiService.fetchReelsStatus');
      throw Exception('Network error while fetching reels status: $e');
    }
  }

  /// Gets the video stream URL for a specific reel.
  /// This URL can be passed directly to a video player.
  String getVideoStreamUrl(String choreoLinkId) {
    return '$baseUrl/api/reels/video/$choreoLinkId';
  }

  /// Fetches metadata for a specific video.
  Future<Reel?> fetchReelMetadata(String choreoLinkId) async {
    try {
      final response = await _executeWithRetry(
        () => _httpClient
            .get(
              Uri.parse('$baseUrl/api/reels/video/$choreoLinkId/metadata'),
              headers: HttpClientService.getHeaders(),
            )
            .timeout(requestTimeout),
      );

      if (response.statusCode == 200) {
        final body = json.decode(response.body);
        return Reel.fromApiResponse(body);
      } else if (response.statusCode == 404) {
        return null;
      } else {
        throw Exception('Failed to load reel metadata: ${response.statusCode}');
      }
    } catch (e) {
      ErrorHandler.logError(e, context: 'ApiService.fetchReelMetadata');
      throw Exception('Network error while fetching reel metadata: $e');
    }
  }
}

class _CacheEntry {
  final String body;
  final DateTime storedAt;
  const _CacheEntry(this.body, this.storedAt);
}

/// Response model for the reels list API.
class ReelsApiResponse {
  final List<Reel> reels;
  final int total;
  final bool hasMore;

  ReelsApiResponse({
    required this.reels,
    required this.total,
    required this.hasMore,
  });

  factory ReelsApiResponse.fromJson(Map<String, dynamic> json) {
    final reelsList = (json['reels'] as List<dynamic>)
        .map((e) => Reel.fromApiResponse(e as Map<String, dynamic>))
        .where((r) => r != null)
        .cast<Reel>()
        .toList();

    return ReelsApiResponse(
      reels: reelsList,
      total: json['total'] as int? ?? 0,
      hasMore: json['has_more'] as bool? ?? false,
    );
  }
}

/// Video processing status counts.
class VideoStatusCounts {
  final int unprocessed;
  final int pending;
  final int processing;
  final int completed;
  final int failed;
  final int total;

  VideoStatusCounts({
    required this.unprocessed,
    required this.pending,
    required this.processing,
    required this.completed,
    required this.failed,
    required this.total,
  });

  factory VideoStatusCounts.fromJson(Map<String, dynamic> json) {
    return VideoStatusCounts(
      unprocessed: json['unprocessed'] as int? ?? 0,
      pending: json['pending'] as int? ?? 0,
      processing: json['processing'] as int? ?? 0,
      completed: json['completed'] as int? ?? 0,
      failed: json['failed'] as int? ?? 0,
      total: json['total'] as int? ?? 0,
    );
  }

  double get completionPercentage {
    if (total == 0) return 0;
    return (completed / total) * 100;
  }
} 
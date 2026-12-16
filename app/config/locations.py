"""City registry and zero-popup location detection for Nachna.

Currently all live studios are in Bengaluru (`DEFAULT_CITY = "bengaluru"`).
Adding a new city requires:
1. Flipping `"active": True` for that city below (or adding a new entry), and
2. Tagging studios/workshops in that city with `"city": "<slug>"` in MongoDB / scrapers.
"""

from __future__ import annotations

import math
import re
from typing import Any, Dict, List, Optional, Set, Tuple

DEFAULT_CITY = "bengaluru"
MAX_NEAREST_CITY_KM = 120.0

CITIES: Dict[str, Dict[str, Any]] = {
    "bengaluru": {
        "slug": "bengaluru",
        "name": "Bengaluru",
        "state": "Karnataka",
        "country": "IN",
        "lat": 12.9716,
        "lng": 77.5946,
        "active": True,
        "aliases": (
            "bengaluru",
            "bangalore",
            "blr",
            "bengaluru urban",
            "bengaluru rural",
            "electronic city",
            "whitefield",
            "yelahanka",
            "koramangala",
            "indiranagar",
            "hsr layout",
            "jayanagar",
            "jp nagar",
            "marathahalli",
            "hebbal",
            "hosur",
        ),
    },
    "mumbai": {
        "slug": "mumbai",
        "name": "Mumbai",
        "state": "Maharashtra",
        "country": "IN",
        "lat": 19.0760,
        "lng": 72.8777,
        "active": True,
        "aliases": (
            "mumbai",
            "bombay",
            "navi mumbai",
            "thane",
            "bandra",
            "andheri",
            "kalyan",
            "dombivli",
            "powai",
            "juhu",
        ),
    },
    "delhi-ncr": {
        "slug": "delhi-ncr",
        "name": "Delhi NCR",
        "state": "Delhi",
        "country": "IN",
        "lat": 28.6139,
        "lng": 77.2090,
        "active": True,
        "aliases": (
            "delhi",
            "new delhi",
            "delhi ncr",
            "delhi-ncr",
            "ncr",
            "gurugram",
            "gurgaon",
            "noida",
            "greater noida",
            "faridabad",
            "ghaziabad",
        ),
    },
    "hyderabad": {
        "slug": "hyderabad",
        "name": "Hyderabad",
        "state": "Telangana",
        "country": "IN",
        "lat": 17.3850,
        "lng": 78.4867,
        "active": False,
        "aliases": (
            "hyderabad",
            "secunderabad",
            "cyberabad",
            "gachibowli",
            "hitech city",
            "jubilee hills",
            "banjara hills",
        ),
    },
    "pune": {
        "slug": "pune",
        "name": "Pune",
        "state": "Maharashtra",
        "country": "IN",
        "lat": 18.5204,
        "lng": 73.8567,
        "active": False,
        "aliases": (
            "pune",
            "pimpri-chinchwad",
            "pimpri",
            "chinchwad",
            "hinjawadi",
            "koregaon park",
            "baner",
        ),
    },
    "chennai": {
        "slug": "chennai",
        "name": "Chennai",
        "state": "Tamil Nadu",
        "country": "IN",
        "lat": 13.0827,
        "lng": 80.2707,
        "active": False,
        "aliases": (
            "chennai",
            "madras",
            "tambaram",
            "velachery",
            "adyar",
            "anna nagar",
        ),
    },
}

# Fallback neighborhood names for existing studios until MongoDB documents carry `area`.
STUDIO_DEFAULT_AREAS: Dict[str, str] = {
    "manifestbytmn": "Sarjapur",
    "vins.dance.co": "Koramangala",
    "dance.inn.bangalore": "JP Nagar",
    "dance_n_addiction": "HSR Layout",
    "theroyaldancespace": "Koramangala",
    "beinrtribe": "Koramangala",
    "goodmove_studios": "Koramangala",
    "chapterone.move": "Koramangala",
    # Mumbai
    "tangerineartsstudio": "Bandra West",
    "taranggstudio": "Bandra / Khar",
    "allthingsstudio": "Andheri West",
    # Delhi NCR
    "yellowstripedance": "Saket",
    "malangdancecompany": "Ashok Vihar",
    "10ftdown.studios": "CR Park & Gurugram",
    "peachdancestudio": "Rohini",
}

# Fast lookup table from normalized alias -> canonical city slug
_ALIAS_TO_SLUG: Dict[str, str] = {}
for _slug, _cfg in CITIES.items():
    _ALIAS_TO_SLUG[_slug] = _slug
    _ALIAS_TO_SLUG[_cfg["name"].lower()] = _slug
    for _alias in _cfg.get("aliases", ()):
        _ALIAS_TO_SLUG[_alias.strip().lower()] = _slug


def normalize_city_slug(raw: Optional[str]) -> Optional[str]:
    """Normalize a city name, alias, or slug into a canonical city slug."""
    if not raw or not isinstance(raw, str):
        return None
    cleaned = re.sub(r"\s+", " ", raw.strip().lower())
    if not cleaned:
        return None
    if cleaned in _ALIAS_TO_SLUG:
        return _ALIAS_TO_SLUG[cleaned]
    slugified = re.sub(r"[^a-z0-9]+", "-", cleaned).strip("-")
    if slugified in _ALIAS_TO_SLUG:
        return _ALIAS_TO_SLUG[slugified]
    return slugified or None


def get_city_info(slug: Optional[str]) -> Dict[str, Any]:
    """Return city metadata dictionary for a slug (defaults to Bengaluru if unknown)."""
    normalized = normalize_city_slug(slug) or DEFAULT_CITY
    if normalized in CITIES:
        cfg = CITIES[normalized]
        return {
            "slug": cfg["slug"],
            "name": cfg["name"],
            "state": cfg["state"],
            "country": cfg["country"],
            "lat": cfg["lat"],
            "lng": cfg["lng"],
            "active": cfg["active"],
        }
    display = normalized.replace("-", " ").title()
    return {
        "slug": normalized,
        "name": display,
        "state": "",
        "country": "IN",
        "lat": None,
        "lng": None,
        "active": False,
    }


def get_city_name(slug: Optional[str]) -> str:
    """Return human-readable city display name."""
    return get_city_info(slug)["name"]


def get_active_city_slugs(extra_active: Optional[Set[str]] = None) -> Set[str]:
    """Return canonical slugs of all active cities."""
    active = {slug for slug, cfg in CITIES.items() if cfg.get("active")}
    if extra_active:
        for raw in extra_active:
            norm = normalize_city_slug(raw)
            if norm:
                active.add(norm)
    return active


def haversine_km(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """Great-circle distance in kilometers between two WGS84 coordinates."""
    r = 6371.0
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlambda = math.radians(lng2 - lng1)
    a = math.sin(dphi / 2) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlambda / 2) ** 2
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def find_nearest_city(
    lat: float,
    lng: float,
    max_distance_km: float = MAX_NEAREST_CITY_KM,
    only_active: bool = False,
) -> Optional[Tuple[str, float]]:
    """Find the closest registered city within max_distance_km."""
    best_slug: Optional[str] = None
    best_dist = float("inf")
    for slug, cfg in CITIES.items():
        if only_active and not cfg.get("active"):
            continue
        c_lat = cfg.get("lat")
        c_lng = cfg.get("lng")
        if c_lat is None or c_lng is None:
            continue
        dist = haversine_km(lat, lng, c_lat, c_lng)
        if dist < best_dist:
            best_dist = dist
            best_slug = slug
    if best_slug is not None and best_dist <= max_distance_km:
        return best_slug, round(best_dist, 1)
    return None


def _parse_float(raw: Optional[str]) -> Optional[float]:
    if raw is None:
        return None
    try:
        val = float(raw)
        if math.isnan(val) or math.isinf(val):
            return None
        return val
    except (TypeError, ValueError):
        return None


def _clean_header_text(raw: Optional[str]) -> Optional[str]:
    if not raw:
        return None
    text = raw.strip()
    if not text or text.lower() in ("unknown", "none", "null", "xx"):
        return None
    return text[:80]


def detect_location_from_request(
    request: Any,
    lat: Optional[float] = None,
    lng: Optional[float] = None,
    active_city_slugs: Optional[Set[str]] = None,
) -> Dict[str, Any]:
    """Resolve visitor city from explicit coordinates or Cloudflare GeoIP headers.

    Never raises; falls back cleanly to `DEFAULT_CITY` ("bengaluru").
    """
    active_slugs = get_active_city_slugs(active_city_slugs)
    headers = getattr(request, "headers", None) or {}

    cf_country = _clean_header_text(headers.get("cf-ipcountry"))
    cf_city_raw = _clean_header_text(headers.get("cf-ipcity"))
    cf_lat = _parse_float(headers.get("cf-iplatitude"))
    cf_lng = _parse_float(headers.get("cf-iplongitude"))

    source = "default"
    detected_slug: Optional[str] = None
    detected_name: Optional[str] = None
    distance_km: Optional[float] = None

    # 1. Explicit browser/app GPS coordinates take top precedence
    if lat is not None and lng is not None and -90.0 <= lat <= 90.0 and -180.0 <= lng <= 180.0:
        source = "gps"
        nearest = find_nearest_city(lat, lng)
        if nearest:
            detected_slug, distance_km = nearest
            detected_name = CITIES[detected_slug]["name"]
        else:
            detected_slug = None
            detected_name = None

    # 2. Cloudflare GeoIP headers (zero-popup silent detection)
    elif cf_city_raw or (cf_lat is not None and cf_lng is not None):
        source = "cloudflare"
        if cf_city_raw:
            matched = normalize_city_slug(cf_city_raw)
            if matched in CITIES:
                detected_slug = matched
                detected_name = CITIES[matched]["name"]
            else:
                detected_name = cf_city_raw
        if detected_slug is None and cf_lat is not None and cf_lng is not None:
            nearest = find_nearest_city(cf_lat, cf_lng)
            if nearest:
                detected_slug, distance_km = nearest
                detected_name = CITIES[detected_slug]["name"]

    is_supported = bool(detected_slug and detected_slug in active_slugs)
    resolved_slug = detected_slug if is_supported else DEFAULT_CITY
    resolved_info = get_city_info(resolved_slug)

    if source == "default":
        detected_slug = DEFAULT_CITY
        detected_name = resolved_info["name"]
        is_supported = True

    return {
        "city": resolved_slug,
        "city_name": resolved_info["name"],
        "detected_city": detected_slug,
        "detected_city_name": detected_name,
        "is_supported": is_supported,
        "source": source,
        "distance_km": distance_km,
        "country": cf_country,
    }


def list_configured_cities() -> List[Dict[str, Any]]:
    """Return ordered list of all configured city metadata dicts."""
    return [get_city_info(slug) for slug in CITIES.keys()]

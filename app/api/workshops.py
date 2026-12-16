"""Workshop API routes."""

import asyncio
import re
from collections import OrderedDict
from typing import List, Optional
from urllib.parse import unquote, urlparse
from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import Response
import requests
import gzip
import io
from datetime import datetime, timedelta

import time as _time
from app.config.locations import (
    DEFAULT_CITY,
    detect_location_from_request,
    get_active_city_slugs,
    normalize_city_slug,
)
from app.config.logging_config import get_logger
from app.database.workshops import DatabaseOperations
from app.database.images import ImageDatabase, prefer_stored_image_url, stored_image_ids
from app.models.workshops import (
    WorkshopListItem,
    Artist,
    Studio,
    WorkshopSession,
    CategorizedWorkshopResponse,
    CitiesResponse,
    LocationDetectResponse,
    DiscoverResponse,
)
from app.middleware.version import validate_version
from utils.utils import cache_response

logger = get_logger(__name__)

router = APIRouter()


@router.get("/cities", response_model=CitiesResponse)
@cache_response(expire=600)
async def get_cities():
    """Return active and upcoming cities with live studio and workshop counts."""
    try:
        return await asyncio.to_thread(DatabaseOperations.get_cities_summary)
    except Exception as e:
        logger.exception(f"Error fetching cities: {e}")
        raise HTTPException(status_code=500, detail="Failed to fetch cities")


@router.get("/discover", response_model=DiscoverResponse)
@cache_response(expire=3600)
async def get_discover(city: Optional[str] = None):
    """Combined discovery payload (workshops + studios + active artists) for a city in 1 round trip."""
    try:
        normalized_city = normalize_city_slug(city) if city else DEFAULT_CITY
        return await asyncio.to_thread(DatabaseOperations.get_city_discover, normalized_city)
    except Exception as e:
        logger.exception(f"Error fetching discover payload for city={city}: {e}")
        raise HTTPException(status_code=500, detail="Failed to fetch discovery data")


_ACTIVE_CITIES_CACHE = {"slugs": None, "ts": 0.0}
_ACTIVE_CITIES_TTL_SECONDS = 300.0


def _cached_active_city_slugs() -> set:
    now = _time.monotonic()
    if _ACTIVE_CITIES_CACHE["slugs"] is not None and (now - _ACTIVE_CITIES_CACHE["ts"]) < _ACTIVE_CITIES_TTL_SECONDS:
        return _ACTIVE_CITIES_CACHE["slugs"]
    try:
        summary = DatabaseOperations.get_cities_summary()
        slugs = {c["slug"] for c in summary.get("cities", [])}
        if not slugs:
            slugs = get_active_city_slugs()
    except Exception:
        slugs = get_active_city_slugs()
    _ACTIVE_CITIES_CACHE["slugs"] = slugs
    _ACTIVE_CITIES_CACHE["ts"] = now
    return slugs


@router.get("/location/detect", response_model=LocationDetectResponse)
async def detect_location(
    request: Request,
    lat: Optional[float] = None,
    lng: Optional[float] = None,
):
    """Silently detect the visitor's city from Cloudflare GeoIP headers or optional GPS coords.

    Intentionally uncached because every caller has a distinct IP / coordinate pair.
    """
    try:
        active_slugs = await asyncio.to_thread(_cached_active_city_slugs)
        return detect_location_from_request(
            request,
            lat=lat,
            lng=lng,
            active_city_slugs=active_slugs,
        )
    except Exception as e:
        logger.exception(f"Error detecting location: {e}")
        return detect_location_from_request(request, lat=lat, lng=lng)


@router.get("/workshops", response_model=CategorizedWorkshopResponse)
@cache_response(expire=3600)
async def get_workshops(city: Optional[str] = None):
    """Fetch all workshops, categorized by current week (daily) and future.

    Optional `city` query param filters by city slug (e.g. `bengaluru`).
    """
    try:
        normalized_city = normalize_city_slug(city) if city else None
        workshops_data = await asyncio.to_thread(
            DatabaseOperations.get_all_workshops_categorized, None, normalized_city
        )
        if not workshops_data.this_week and not workshops_data.post_this_week:
            return CategorizedWorkshopResponse(this_week=[], post_this_week=[])
        return workshops_data
    except Exception as e:
        logger.exception(f"Error fetching all workshops: {e}")
        raise HTTPException(status_code=500, detail="Failed to fetch workshops")





@router.get("/studios", response_model=List[Studio])
@cache_response(expire=3600)
async def get_studios(city: Optional[str] = None):
    """Get all studios, optionally filtered by city slug."""
    try:
        normalized_city = normalize_city_slug(city) if city else None
        return await asyncio.to_thread(_studios_with_stored_images, normalized_city)
    except Exception as e:
        # Raise (not return []) so a DB blip isn't cached as "no studios" for an hour
        logger.exception(f"Error fetching studios: {e}")
        raise HTTPException(status_code=500, detail="Failed to fetch studios")


def _studios_with_stored_images(city: Optional[str] = None) -> list:
    studios = DatabaseOperations.get_studios(city=city)
    stored = stored_image_ids("studio")
    for studio in studios:
        studio["image_url"] = prefer_stored_image_url("studio", studio["id"], studio.get("image_url"), stored)
    return studios


def _artists_with_stored_images(has_workshops: Optional[bool] = None, city: Optional[str] = None) -> list:
    artists = DatabaseOperations.get_artists(has_workshops=has_workshops, city=city)
    stored = stored_image_ids("artist")
    for artist in artists:
        artist["image_url"] = prefer_stored_image_url("artist", artist["id"], artist.get("image_url"), stored)
    return artists


@router.get("/studio/{studio_id}", response_model=Studio)
@cache_response(expire=3600) 
async def get_studio_by_id(studio_id: str):
    """Get a specific studio by ID."""
    try:
        studios = await asyncio.to_thread(_studios_with_stored_images)
        for studio in studios:
            if studio.get('id') == studio_id:
                return studio
        raise HTTPException(status_code=404, detail="Studio not found")
    except HTTPException:
        raise
    except Exception as e:
        logger.exception(f"Error fetching studio {studio_id}: {e}")
        raise HTTPException(status_code=500, detail="Failed to fetch studio")


@router.get("/artists", response_model=List[Artist])
@cache_response(expire=3600)
async def get_artists(has_workshops: Optional[bool] = None, city: Optional[str] = None):
    """Get all artists with active workshops, optionally filtered by city."""
    try:
        normalized_city = normalize_city_slug(city) if city else None
        return await asyncio.to_thread(_artists_with_stored_images, has_workshops, normalized_city)
    except Exception as e:
        # Raise (not return []) so a DB blip isn't cached as "no artists" for an hour
        logger.exception(f"Error fetching artists: {e}")
        raise HTTPException(status_code=500, detail="Failed to fetch artists")


@router.get("/workshops_by_artist/{artist_id}", response_model=List[WorkshopSession])
@cache_response(expire=3600)
async def get_workshops_by_artist(
    artist_id: str,
):
    """Get workshops for a specific artist."""
    try:
        return await asyncio.to_thread(DatabaseOperations.get_workshops_by_artist, artist_id)
    except Exception as e:
        logger.exception(f"Error fetching workshops for artist {artist_id}: {e}")
        raise HTTPException(status_code=500, detail="Failed to fetch workshops for artist")


@router.get("/workshops_by_studio/{studio_id}", response_model=CategorizedWorkshopResponse)
@cache_response(expire=3600)
async def get_workshops_by_studio(
    studio_id: str,
):
    """Fetch workshops for a specific studio, categorized by current week (daily) and future."""
    try:
        workshops_data = await asyncio.to_thread(DatabaseOperations.get_all_workshops_categorized, studio_id)
        if not workshops_data.this_week and not workshops_data.post_this_week:
            return CategorizedWorkshopResponse(this_week=[], post_this_week=[])
        return workshops_data
    except Exception as e:
        logger.exception(f"Error fetching workshops for studio {studio_id}: {e}")
        raise HTTPException(status_code=500, detail="Failed to fetch workshops for studio")


# Bounded LRU cache for proxied images (was an unbounded dict keyed by caller-chosen URLs)
image_cache: "OrderedDict[str, dict]" = OrderedDict()
PROXY_CACHE_MAX_ENTRIES = 300
PROXY_MAX_BYTES = 5 * 1024 * 1024
# Only Instagram's image CDNs: this endpoint used to fetch any URL for anyone (SSRF / open proxy)
PROXY_ALLOWED_HOST_SUFFIXES = (".cdninstagram.com", ".fbcdn.net")
OWN_HOSTS = ("nachna.com", "www.nachna.com")

# Centralized image cache with expiration (60 minutes)
centralized_image_cache = {}
CACHE_EXPIRATION_MINUTES = 60


def _fetch_proxied_image(url: str) -> tuple:
    """Fetch an allowed image URL: no redirects, timeouts, size cap, image content type only."""
    headers = {
        "User-Agent": (
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
            "AppleWebKit/537.36 (KHTML, like Gecko) "
            "Chrome/91.0.4472.124 Safari/537.36"
        )
    }
    with requests.get(url, headers=headers, stream=True, timeout=(5, 15), allow_redirects=False) as response:
        response.raise_for_status()
        content_type = response.headers.get("content-type", "").split(";")[0].strip().lower()
        if not content_type.startswith("image/"):
            raise ValueError(f"not an image: {content_type or 'no content-type'}")
        chunks, size = [], 0
        for chunk in response.iter_content(64 * 1024):
            size += len(chunk)
            if size > PROXY_MAX_BYTES:
                raise ValueError("image too large")
            chunks.append(chunk)
    return b"".join(chunks), content_type


@router.get("/proxy-image/")
async def proxy_image(url: str, request: Request):
    """Proxy Instagram CDN images (CORS / hotlinking) with gzip compression.

    URLs of our own stored images (https://nachna.com/api/image/<type>/<id>) are served straight
    from the image store. Anything other than https Instagram CDN hosts is rejected.
    """
    parsed = urlparse(url)
    host = (parsed.hostname or "").lower()
    if parsed.scheme == "https" and host in OWN_HOSTS:
        own = re.fullmatch(r"/api/image/(studio|artist|user)/([^/]+)", parsed.path)
        if own:
            return await get_centralized_image(own.group(1), unquote(own.group(2)), request)
        raise HTTPException(status_code=400, detail="URL not allowed")
    if parsed.scheme != "https" or not host.endswith(PROXY_ALLOWED_HOST_SUFFIXES):
        raise HTTPException(status_code=400, detail="URL not allowed")

    try:
        # Check if client supports gzip compression
        accept_encoding = request.headers.get("accept-encoding", "").lower()
        supports_gzip = "gzip" in accept_encoding
        
        # Create cache key with compression info
        cache_key = f"{url}:gzip={supports_gzip}"
        
        # Check if the image is already cached
        if cache_key in image_cache:
            image_cache.move_to_end(cache_key)
            cached_data = image_cache[cache_key]
            response_headers = {"Cache-Control": "public, max-age=3600"}
            if cached_data.get("is_compressed"):
                response_headers["Content-Encoding"] = "gzip"
            
            return Response(
                content=cached_data["data"], 
                media_type=cached_data.get("content_type", "image/jpeg"),
                headers=response_headers
            )
        else:
            data, content_type = await asyncio.to_thread(_fetch_proxied_image, url)
            
            # Prepare response data and headers
            response_data = data
            response_headers = {"Cache-Control": "public, max-age=3600"}
            is_compressed = False
            
            # Apply gzip compression if supported and beneficial
            if supports_gzip and len(data) > 1024:  # Only compress if > 1KB
                try:
                    # Compress the image data
                    buffer = io.BytesIO()
                    with gzip.GzipFile(fileobj=buffer, mode='wb') as f:
                        f.write(data)
                    
                    compressed_data = buffer.getvalue()
                    
                    # Only use compressed data if it's actually smaller
                    if len(compressed_data) < len(data):
                        response_data = compressed_data
                        response_headers["Content-Encoding"] = "gzip"
                        is_compressed = True
                        
                except Exception as e:
                    # If compression fails, use original data
                    logger.warning(f"Gzip compression failed for proxy image: {e}")
            
            # Cache the processed data (bounded: evict least recently used)
            image_cache[cache_key] = {
                "data": response_data,
                "is_compressed": is_compressed,
                "content_type": content_type,
            }
            while len(image_cache) > PROXY_CACHE_MAX_ENTRIES:
                image_cache.popitem(last=False)
            
            return Response(
                content=response_data, 
                media_type=content_type,
                headers=response_headers
            )
    except (requests.exceptions.RequestException, ValueError) as e:
        logger.warning(f"proxy-image fetch failed for {host}: {e}")
        raise HTTPException(status_code=502, detail="Error fetching image")


@router.get("/image/{image_type}/{entity_id}")
async def get_centralized_image(image_type: str, entity_id: str, request: Request):
    """
    Get image from centralized image storage with caching and gzip compression.
    
    Args:
        image_type: Type of entity (studio, artist, user)
        entity_id: ID of the entity
        request: FastAPI request object to check Accept-Encoding
    """
    # Validate image type
    valid_types = ["studio", "artist", "user"]
    if image_type not in valid_types:
        raise HTTPException(
            status_code=400, 
            detail=f"Invalid image type. Must be one of: {', '.join(valid_types)}"
        )
    
    # Create cache key
    cache_key = f"{image_type}:{entity_id}"
    
    # Check if client supports gzip compression
    accept_encoding = request.headers.get("accept-encoding", "").lower()
    supports_gzip = "gzip" in accept_encoding
    
    # Create cache key with compression info
    cache_key_with_compression = f"{cache_key}:gzip={supports_gzip}"
    
    # Check cache first
    if cache_key_with_compression in centralized_image_cache:
        cached_data = centralized_image_cache[cache_key_with_compression]
        
        # Check if cache is still valid (60 minutes)
        if datetime.utcnow() < cached_data["expires_at"]:
            headers = {"Cache-Control": "public, max-age=3600, s-maxage=86400, stale-while-revalidate=604800"}
            if cached_data.get("is_compressed"):
                headers["Content-Encoding"] = "gzip"
            
            return Response(
                content=cached_data["data"],
                media_type=cached_data["content_type"],
                headers=headers
            )
        else:
            # Remove expired cache entry
            del centralized_image_cache[cache_key_with_compression]
    
    # Get image from database in threadpool so uvloop never blocks on MongoDB RTT
    image_data = await asyncio.to_thread(ImageDatabase.get_image, image_type, entity_id)
    
    if not image_data:
        raise HTTPException(status_code=404, detail="Image not found")
    
    # Prepare response data and headers
    response_data = image_data["data"]
    response_headers = {"Cache-Control": "public, max-age=3600, s-maxage=86400, stale-while-revalidate=604800"}
    is_compressed = False
    
    # Apply gzip compression if supported and beneficial
    if supports_gzip and len(image_data["data"]) > 1024:  # Only compress if > 1KB
        try:
            # Compress the image data
            buffer = io.BytesIO()
            with gzip.GzipFile(fileobj=buffer, mode='wb') as f:
                f.write(image_data["data"])
            
            compressed_data = buffer.getvalue()
            
            # Only use compressed data if it's actually smaller
            if len(compressed_data) < len(image_data["data"]):
                response_data = compressed_data
                response_headers["Content-Encoding"] = "gzip"
                is_compressed = True
                
        except Exception as e:
            # If compression fails, use original data
            logger.warning(f"Gzip compression failed for {cache_key}: {e}")
    
    # Cache the processed data with expiration
    centralized_image_cache[cache_key_with_compression] = {
        "data": response_data,
        "content_type": image_data["content_type"],
        "is_compressed": is_compressed,
        "expires_at": datetime.utcnow() + timedelta(minutes=CACHE_EXPIRATION_MINUTES)
    }
    
    return Response(
        content=response_data,
        media_type=image_data["content_type"],
        headers=response_headers
    )


@router.get("/profile-picture/{user_id}")
async def get_profile_picture(user_id: str):
    """
    Serve profile picture from MongoDB.
    
    This endpoint maintains backward compatibility while using the new centralized image system.
    It first tries the new centralized collection, then falls back to the old collection.
    """
    try:
        # First try the new centralized image system
        image_data = ImageDatabase.get_image("user", user_id)
        
        if image_data:
            return Response(
                content=image_data["data"],
                media_type=image_data["content_type"],
                headers={
                    "Cache-Control": "public, max-age=3600",  # Cache for 1 hour
                }
            )
        
        # Fallback to old profile_pictures collection for backward compatibility
        from bson import ObjectId
        from utils.utils import get_mongo_client
        
        client = get_mongo_client()
        
        # Get profile picture from old collection
        picture_doc = client["dance_app"]["profile_pictures"].find_one(
            {"user_id": user_id}
        )
        
        if not picture_doc:
            raise HTTPException(
                status_code=404,
                detail="Profile picture not found"
            )
        
        # Optionally migrate to new system on access (background migration)
        try:
            ImageDatabase.store_image(
                data=picture_doc["image_data"],
                image_type="user",
                entity_id=user_id,
                content_type=picture_doc.get("content_type", "image/jpeg")
            )
            logger.debug(f"Auto-migrated profile picture for user {user_id}")
        except Exception as e:
            logger.debug(f"Auto-migration skipped for user {user_id}: {e}")
        
        # Return image data from old collection
        return Response(
            content=picture_doc["image_data"],
            media_type=picture_doc.get("content_type", "image/jpeg"),
            headers={
                "Cache-Control": "public, max-age=3600",  # Cache for 1 hour
            }
        )
        
    except HTTPException:
        raise
    except Exception as e:
        logger.exception(f"Error retrieving profile picture for user {user_id}")
        raise HTTPException(status_code=500, detail="Failed to retrieve profile picture") 
"""Workshop-related data models."""

from typing import List, Optional
from pydantic import BaseModel, HttpUrl


class TimeDetails(BaseModel):
    """Time details for a workshop session."""
    day: int
    month: int
    year: int
    start_time: str
    end_time: Optional[str] = None


class WorkshopListItem(BaseModel):
    """Complete workshop information including all sessions."""
    uuid: str
    payment_link: str
    payment_link_type: str
    studio_id: str
    studio_name: str
    city: str = "bengaluru"
    updated_at: float
    by: Optional[str]
    song: Optional[str]
    pricing_info: Optional[str]
    current_price: Optional[float] = None  # Current price in rupees based on tiered pricing
    timestamp_epoch: int
    artist_id_list: Optional[List[str]] = []
    artist_image_urls: Optional[List[Optional[HttpUrl]]] = []
    artist_instagram_links: Optional[List[HttpUrl]] = []
    date: Optional[str]
    time: Optional[str]
    event_type: Optional[str]
    choreo_insta_link: Optional[HttpUrl]


class Artist(BaseModel):
    """Artist profile information."""
    id: str
    name: str
    image_url: Optional[HttpUrl]
    instagram_link: HttpUrl
    follower_count: Optional[int] = None


class Studio(BaseModel):
    """Studio profile information."""
    id: str
    name: str
    image_url: Optional[HttpUrl]
    instagram_link: HttpUrl
    city: str = "bengaluru"
    area: Optional[str] = None


class WorkshopSession(BaseModel):
    """Individual workshop session information."""
    uuid: str
    date: str
    time: str
    song: Optional[str]
    studio_id: Optional[str]
    city: str = "bengaluru"
    artist: Optional[str]
    artist_id_list: Optional[List[str]] = []
    payment_link: str
    payment_link_type: str
    pricing_info: Optional[str]
    current_price: Optional[float] = None  # Current price in rupees based on tiered pricing
    timestamp_epoch: int
    event_type: Optional[str]
    choreo_insta_link: Optional[HttpUrl]


class DaySchedule(BaseModel):
    """Schedule of workshops for a specific day."""
    day: str
    workshops: List[WorkshopListItem]


class CategorizedWorkshopResponse(BaseModel):
    """Response structure for workshops categorized by week."""
    this_week: List[DaySchedule]
    post_this_week: List[WorkshopListItem]


class EventDetails(BaseModel):
    """Event details model for workshop processing."""
    mongo_id: str
    payment_link: str
    payment_link_type: str
    studio_id: str
    city: str = "bengaluru"
    uuid: str
    event_type: str
    artist_name: Optional[str]
    artist_id_list: Optional[List[str]] = []
    song: Optional[str]
    pricing_info: Optional[str]
    current_price: Optional[float] = None  # Current price in rupees based on tiered pricing
    updated_at: float
    date_without_day: str
    date_with_day: str
    time_str: str
    timestamp_epoch: int
    time_year: Optional[int]
    time_month: Optional[int]
    time_day: Optional[int]
    time_day_full_string: Optional[str]
    choreo_insta_link: Optional[HttpUrl]


class CityInfo(BaseModel):
    """City metadata and live inventory counts."""
    slug: str
    name: str
    state: str = ""
    country: str = "IN"
    lat: Optional[float] = None
    lng: Optional[float] = None
    active: bool = False
    studio_count: int = 0
    workshop_count: int = 0


class CitiesResponse(BaseModel):
    """Supported and upcoming cities list."""
    default_city: str
    cities: List[CityInfo]
    coming_soon: List[CityInfo]


class LocationDetectResponse(BaseModel):
    """Result of automatic or GPS-based city detection."""
    city: str
    city_name: str
    detected_city: Optional[str] = None
    detected_city_name: Optional[str] = None
    is_supported: bool
    source: str
    distance_km: Optional[float] = None
    country: Optional[str] = None


class DiscoverResponse(BaseModel):
    """Combined payload for a city's discovery page (workshops + studios + active artists)."""
    city: str
    workshops: CategorizedWorkshopResponse
    studios: List[Studio]
    artists: List[Artist]


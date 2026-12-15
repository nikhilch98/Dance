"""Workshop database operations."""

from datetime import datetime, timedelta
from zoneinfo import ZoneInfo
import re
from typing import List, Optional, Dict, Any
from collections import defaultdict

from utils.utils import (
    get_mongo_client,
    get_formatted_date,
    get_formatted_date_with_day,
    get_formatted_time,
    get_timestamp_epoch,
    get_formatted_date_without_day,
)
from app.config.locations import (
    CITIES,
    DEFAULT_CITY,
    STUDIO_DEFAULT_AREAS,
    get_city_info,
    normalize_city_slug,
)
from app.models.workshops import (
    EventDetails,
    WorkshopListItem,
    Artist,
    Studio,
    WorkshopSession,
    DaySchedule,
    CategorizedWorkshopResponse,
)


def _city_filter_clause(city: Optional[str]) -> Optional[Dict[str, Any]]:
    """Build a MongoDB filter clause for a city slug (backwards-compatible with untagged docs)."""
    if not city:
        return None
    norm = normalize_city_slug(city)
    if not norm or norm == "all":
        return None
    if norm == DEFAULT_CITY:
        return {"$or": [{"city": DEFAULT_CITY}, {"city": {"$exists": False}}, {"city": None}]}
    return {"city": norm}


def format_workshop_data(workshop: dict) -> List[EventDetails]:
    """Process workshop data from the database."""
    event_details = []
    for time_details in workshop["time_details"]:
        if workshop["event_type"] not in ["workshop", "intensive"]:
            continue
        date_without_day = get_formatted_date_without_day(time_details)
        if date_without_day is None:
            print(f"Skipping workshop {workshop['uuid']} due to missing data in time_details", time_details)
            continue
            
        # Use artist_id_list directly
        artist_id_list = workshop.get("artist_id_list", [])
        date_with_day, time_day_full_string = get_formatted_date_with_day(time_details)
        # Calculate current price
        pricing_info = workshop.get("pricing_info", "")
        from app.api.orders import calculate_current_price
        current_price = calculate_current_price(pricing_info, workshop["uuid"]) if pricing_info else None

        event_details.append(EventDetails(
            mongo_id=str(workshop["_id"]),
            payment_link=workshop["payment_link"],
            payment_link_type=workshop["payment_link_type"],
            studio_id=workshop["studio_id"],
            city=normalize_city_slug(workshop.get("city")) or DEFAULT_CITY,
            uuid=workshop["uuid"],
            event_type=workshop["event_type"],
            artist_name=workshop["by"],
            artist_id_list=artist_id_list,
            song=workshop["song"],
            pricing_info=pricing_info,
            current_price=current_price,
            updated_at=workshop["updated_at"],
            date_without_day=date_without_day,
            date_with_day=date_with_day,
            time_str=get_formatted_time(time_details),
            timestamp_epoch=get_timestamp_epoch(time_details),
            time_year=time_details["year"],
            time_month=time_details["month"],
            time_day=time_details["day"],
            time_day_full_string=time_day_full_string,
            choreo_insta_link=workshop["choreo_insta_link"],
        ))
    return event_details


def _prefer_stored_artist_images(artists: list) -> None:
    """For API responses: point artist image_url at our stored copy when one exists.
    (Not used by get_artists, whose raw Instagram URLs feed the image refresh/migration.)"""
    from app.database.images import prefer_stored_image_url, stored_image_ids

    stored = stored_image_ids("artist")
    for artist in artists:
        artist["image_url"] = prefer_stored_image_url("artist", artist.get("artist_id"), artist.get("image_url"), stored)


class DatabaseOperations:
    """Database operations for the application."""

    @staticmethod
    def get_workshops(
        studio_id: Optional[str] = None,
        event_type_blacklist: Optional[List[str]] = ["regulars"],
        sort_by_timestamp: bool = True,
        song_whitelist: Optional[List[str]] = [],
        artist_id_whitelist: Optional[List[str]] = [],
        search_query: Optional[str] = None,
        city: Optional[str] = None,
    ) -> List[EventDetails]:
        """Fetch all workshops from the database.

        Returns:
            List of workshops with formatted details
        """
        client = get_mongo_client()
        and_clauses: List[Dict[str, Any]] = [{"is_archived": {"$ne": True}}]
        if studio_id:
            and_clauses.append({"studio_id": studio_id})
        if event_type_blacklist:
            and_clauses.append({"event_type": {"$nin": event_type_blacklist}})
        if song_whitelist:
            and_clauses.append({"song": {"$in": song_whitelist}})
        if artist_id_whitelist:
            # Only use artist_id_list field
            and_clauses.append({"artist_id_list": {"$in": artist_id_whitelist}})
        city_clause = _city_filter_clause(city)
        if city_clause:
            and_clauses.append(city_clause)
        if search_query:
            pattern = re.compile(re.escape(search_query.strip()), re.IGNORECASE)
            and_clauses.append({
                "$or": [
                    {"song": {"$regex": pattern}},
                    {"by": {"$regex": pattern}}
                ]
            })
        mongo_filter: Dict[str, Any] = and_clauses[0] if len(and_clauses) == 1 else {"$and": and_clauses}

        # Build a mapping from studio_id to studio_name
        workshops_cursor: List[EventDetails] = []
        for workshop in list(client["discovery"]["workshops_v2"].find(mongo_filter)):
            workshops_cursor += format_workshop_data(workshop)
        if sort_by_timestamp:
            workshops_cursor.sort(key=lambda x: x.timestamp_epoch)
        return workshops_cursor

    def get_all_workshops(search_query: Optional[str] = None, city: Optional[str] = None) -> List[WorkshopListItem]:
        """Fetch all workshops from the database."""
        client = get_mongo_client()
        studios = list(client["discovery"]["studios"].find({}))
        studios_map = {studio["studio_id"]: studio["studio_name"] for studio in studios}
        
        # Build a mapping from artist_id to artist image_url (stored copy when we have one)
        artists = list(client["discovery"]["artists_v2"].find({}))
        _prefer_stored_artist_images(artists)
        artists_map = {artist["artist_id"]: artist for artist in artists}

        def format_artist_name(artist_id_list, extracted_artist_name) -> str:
            artist_names = []
            for artist_id in artist_id_list:
                if artist_id not in artists_map:
                    continue
                name = artists_map[artist_id]["artist_name"]
                artist_names += [name]
            if not artist_names:
                return extracted_artist_name
            if len(artist_names) == 1:
                return artist_names[0]
            return " X ".join([name.split()[0] for name in artist_names])

        workshops =  [
            WorkshopListItem(
            uuid=workshop.uuid,
            payment_link=workshop.payment_link,
            payment_link_type=workshop.payment_link_type,
            studio_id=workshop.studio_id,
            studio_name=studios_map.get(workshop.studio_id, workshop.studio_id),
            city=workshop.city,
            updated_at=workshop.updated_at,
            by=format_artist_name(workshop.artist_id_list, workshop.artist_name),
            song=workshop.song,
            pricing_info=workshop.pricing_info,
            current_price=workshop.current_price,
            timestamp_epoch=workshop.timestamp_epoch,
            artist_id_list=workshop.artist_id_list,
            artist_instagram_links=[artists_map.get(artist_id,{}).get("instagram_link") for artist_id in workshop.artist_id_list] if workshop.artist_id_list else [],
            artist_image_urls=[artists_map.get(artist_id,{}).get("image_url") for artist_id in workshop.artist_id_list] if workshop.artist_id_list else [],
            date=workshop.date_with_day,
            time=workshop.time_str,
            event_type=workshop.event_type,
            choreo_insta_link=workshop.choreo_insta_link,
        )
            for workshop in DatabaseOperations.get_workshops(sort_by_timestamp=True, search_query=search_query, city=city)
        ]
        return workshops

    @staticmethod
    def get_studios(city: Optional[str] = None) -> List[Studio]:
        """Fetch all active studios from the database, optionally filtered by city.

        Returns:
            List of studios with active workshops
        """
        client = get_mongo_client()
        query = _city_filter_clause(city) or {}
        return [
            {
                "id": studio["studio_id"],
                "name": studio["studio_name"],
                "image_url": studio.get("image_url"),
                "instagram_link": studio["instagram_link"],
                "city": normalize_city_slug(studio.get("city")) or DEFAULT_CITY,
                "area": studio.get("area") or STUDIO_DEFAULT_AREAS.get(studio["studio_id"]),
            }
            for studio in client["discovery"]["studios"].find(query)
        ]

    @staticmethod
    def get_artists(has_workshops: Optional[bool] = None, city: Optional[str] = None) -> List[Artist]:
        """Fetch all active artists from the database.

        Returns:
            List of artists with active workshops
        """
        client = get_mongo_client()
        # Get artists that appear in artist_id_list arrays
        workshop_clauses: List[Dict[str, Any]] = [{"is_archived": {"$ne": True}}]
        city_clause = _city_filter_clause(city)
        if city_clause:
            workshop_clauses.append(city_clause)
        workshop_filter = workshop_clauses[0] if len(workshop_clauses) == 1 else {"$and": workshop_clauses}

        artists_with_workshops = set()
        for workshop in client["discovery"]["workshops_v2"].find(workshop_filter, {"artist_id_list": 1}):
            artist_list = workshop.get("artist_id_list", [])
            if artist_list:
                artists_with_workshops.update(artist_list)
        
        all_artists = list(client["discovery"]["artists_v2"].find({}))
        
        return sorted([
            {
                "id": artist["artist_id"],
                "name": artist["artist_name"],
                "image_url": artist.get("image_url"),
                "instagram_link": artist["instagram_link"],
            }
            for artist in all_artists if has_workshops is None or (has_workshops and artist["artist_id"] in artists_with_workshops) or (not has_workshops and artist["artist_id"] not in artists_with_workshops)
        ], key=lambda x: x["name"])

    @staticmethod
    def get_workshops_by_artist(artist_id: str) -> List[WorkshopSession]:
        """Fetch workshops for a specific artist.

        Args:
            artist_id: Unique identifier for the artist

        Returns:
            List of workshop sessions sorted by timestamp
        """
        client = get_mongo_client()
        workshops = []
        
        # Find workshops where the artist_id is in the artist_id_list
        workshops_cursor = client["discovery"]["workshops_v2"].find({
            "artist_id_list": artist_id,
            "is_archived": {"$ne": True}
        })
        
        for workshop in workshops_cursor:
            for time_detail in workshop.get("time_details", []):
                if not time_detail:
                    continue
                    
                # Calculate current price
                pricing_info = workshop.get("pricing_info", "")
                from app.api.orders import calculate_current_price
                current_price = calculate_current_price(pricing_info, workshop.get("uuid")) if pricing_info else None

                workshops.append(
                    WorkshopSession(
                        uuid=workshop.get("uuid"),
                        date=get_formatted_date_with_day(time_detail)[0],
                        time=get_formatted_time(time_detail),
                        song=workshop.get("song"),
                        studio_id=workshop.get("studio_id"),
                        city=normalize_city_slug(workshop.get("city")) or DEFAULT_CITY,
                        artist_id_list=workshop.get("artist_id_list", []),
                        artist=workshop.get("by"),
                        payment_link=workshop.get("payment_link"),
                        payment_link_type=workshop.get("payment_link_type"),
                        pricing_info=pricing_info,
                        current_price=current_price,
                        timestamp_epoch=get_timestamp_epoch(time_detail),
                        event_type=workshop.get("event_type"),
                        choreo_insta_link=workshop.get("choreo_insta_link"),
                    )
                )

        return sorted(workshops, key=lambda x: x.timestamp_epoch)

    @staticmethod
    def get_all_workshops_categorized(
        studio_id: Optional[str] = None,
        city: Optional[str] = None,
    ) -> CategorizedWorkshopResponse:
        """Fetch workshops for a specific studio or city grouped by this week (daily) and post this week.

        Args:
            studio_id: Optional unique identifier for the studio
            city: Optional canonical city slug (e.g. "bengaluru")

        Returns:
            Object containing 'this_week' (list of daily schedules) and 'post_this_week' workshops.
        """
        client = get_mongo_client()
        studios = list(client["discovery"]["studios"].find({}))
        studios_map = {studio["studio_id"]: studio["studio_name"] for studio in studios}
        
        # Build a mapping from artist_id to artist image_url (stored copy when we have one)
        artists = list(client["discovery"]["artists_v2"].find({}))
        _prefer_stored_artist_images(artists)
        artists_map = {artist["artist_id"]: artist for artist in artists}

        temp_this_week: List[EventDetails] = []
        temp_post_this_week: List[EventDetails] = []

        # Calculate current week boundaries (Monday to Sunday)
        # Workshops are in India: bucket by IST, not the server's UTC date (between 00:00 and
        # 05:30 IST on Mondays the previous week was still treated as "this week").
        today = datetime.now(ZoneInfo("Asia/Kolkata")).date()
        start_of_week = today - timedelta(days=today.weekday())
        end_of_week = start_of_week + timedelta(days=6)
        workshops_cursor: List[EventDetails] = DatabaseOperations.get_workshops(
            studio_id=studio_id,
            city=city,
        )

        for workshop in workshops_cursor:
            # Categorize by week using time_details
            try:
                workshop_date = datetime(
                    year=workshop.time_year,
                    month=workshop.time_month,
                    day=workshop.time_day,
                ).date()
            except KeyError as e:
                print(
                    f"Skipping session due to incomplete time_details: {e} in {workshop}"
                )
                continue

            if start_of_week <= workshop_date <= end_of_week:
                temp_this_week.append(workshop)
            elif workshop_date > end_of_week:
                temp_post_this_week.append(workshop)

        # Process 'this_week' workshops into daily structure
        this_week_by_day: Dict[str, List[EventDetails]] = {}
        for workshop in temp_this_week:
            # TODO: What happends if the day is not in the list? when day is not present , it is None
            weekday = workshop.time_day_full_string
            if weekday not in this_week_by_day:
                this_week_by_day[weekday] = []
            this_week_by_day[weekday].append(workshop)

        final_this_week = []
        days_order = [
            "Monday",
            "Tuesday",
            "Wednesday",
            "Thursday",
            "Friday",
            "Saturday",
            "Sunday",
        ]

        def format_artist_name(artist_id_list, extracted_artist_name) -> str:
            artist_names = []
            for artist_id in artist_id_list:
                if artist_id not in artists_map:
                    continue
                name = artists_map[artist_id]["artist_name"]
                artist_names += [name]
            if not artist_names:
                return extracted_artist_name
            if len(artist_names) == 1:
                return artist_names[0]
            return " X ".join([name.split()[0] for name in artist_names])

        for day in days_order:
            if not this_week_by_day.get(day,[]):
                continue
            sorted_workshops_raw = sorted(
                this_week_by_day[day],
                key=lambda x: x.timestamp_epoch, 
            )
            final_this_week.append(
                DaySchedule(
                    day=day,
                    workshops=[WorkshopListItem(
                        uuid=x.uuid,
                        payment_link=x.payment_link,
                        payment_link_type=x.payment_link_type,
                        studio_id=x.studio_id,
                        studio_name=studios_map.get(x.studio_id, x.studio_id),
                        city=x.city,
                        updated_at=x.updated_at,
                        by=format_artist_name(x.artist_id_list, x.artist_name),
                        song=x.song,
                        pricing_info=x.pricing_info,
                        current_price=x.current_price,
                        timestamp_epoch=x.timestamp_epoch,
                        artist_id_list=x.artist_id_list,
                        artist_instagram_links=[artists_map.get(artist_id,{}).get("instagram_link") for artist_id in x.artist_id_list] if x.artist_id_list else [],
                        artist_image_urls=[artists_map.get(artist_id,{}).get("image_url") for artist_id in x.artist_id_list] if x.artist_id_list else [],
                        date=x.date_with_day,
                        time=x.time_str,
                        event_type=x.event_type,
                        choreo_insta_link=x.choreo_insta_link,
                    ) for x in sorted_workshops_raw]
                )
            )

        # Sort 'post_this_week' workshops chronologically using timestamp_epoch

        sorted_post_this_week = [WorkshopListItem(
                        uuid=x.uuid,
                        payment_link=x.payment_link,
                        payment_link_type=x.payment_link_type,
                        studio_id=x.studio_id,
                        studio_name=studios_map.get(x.studio_id, x.studio_id),
                        city=x.city,
                        updated_at=x.updated_at,
                        by=format_artist_name(x.artist_id_list, x.artist_name),
                        song=x.song,
                        pricing_info=x.pricing_info,
                        current_price=x.current_price,
                        timestamp_epoch=x.timestamp_epoch,
                        artist_id_list=x.artist_id_list,
                        artist_instagram_links=[artists_map.get(artist_id,{}).get("instagram_link") for artist_id in x.artist_id_list] if x.artist_id_list else [],
                        artist_image_urls=[artists_map.get(artist_id,{}).get("image_url") for artist_id in x.artist_id_list] if x.artist_id_list else [],
                        date=x.date_with_day,
                        time=x.time_str,
                        event_type=x.event_type,
                        choreo_insta_link=x.choreo_insta_link,
                    ) for x in sorted(
            temp_post_this_week,
            key=lambda x: x.timestamp_epoch, 
        )]
        return CategorizedWorkshopResponse(
            this_week=final_this_week, post_this_week=sorted_post_this_week
        )

    @staticmethod
    def get_cities_summary() -> Dict[str, Any]:
        """Return active and coming-soon cities with live studio and workshop counts."""
        client = get_mongo_client()
        studio_counts: Dict[str, int] = defaultdict(int)
        for studio in client["discovery"]["studios"].find({}, {"city": 1}):
            slug = normalize_city_slug(studio.get("city")) or DEFAULT_CITY
            studio_counts[slug] += 1

        workshop_counts: Dict[str, int] = defaultdict(int)
        today = datetime.now(ZoneInfo("Asia/Kolkata")).date()
        for workshop in client["discovery"]["workshops_v2"].find(
            {"is_archived": {"$ne": True}, "event_type": {"$in": ["workshop", "intensive"]}},
            {"city": 1, "time_details": 1},
        ):
            slug = normalize_city_slug(workshop.get("city")) or DEFAULT_CITY
            for td in workshop.get("time_details") or []:
                try:
                    w_date = datetime(year=td["year"], month=td["month"], day=td["day"]).date()
                except Exception:
                    continue
                if w_date >= today:
                    workshop_counts[slug] += 1

        active_cities: List[Dict[str, Any]] = []
        coming_soon: List[Dict[str, Any]] = []
        seen_slugs = set()

        for slug in CITIES.keys():
            seen_slugs.add(slug)
            info = get_city_info(slug)
            s_cnt = studio_counts.get(slug, 0)
            w_cnt = workshop_counts.get(slug, 0)
            is_live = bool(info["active"] or s_cnt > 0 or w_cnt > 0)
            entry = {
                **info,
                "active": is_live,
                "studio_count": s_cnt,
                "workshop_count": w_cnt,
            }
            if is_live:
                active_cities.append(entry)
            else:
                coming_soon.append(entry)

        # Surface any newly added DB cities not yet listed in CITIES config
        for slug in sorted(set(studio_counts.keys()) | set(workshop_counts.keys())):
            if slug in seen_slugs:
                continue
            info = get_city_info(slug)
            active_cities.append({
                **info,
                "active": True,
                "studio_count": studio_counts.get(slug, 0),
                "workshop_count": workshop_counts.get(slug, 0),
            })

        return {
            "default_city": DEFAULT_CITY,
            "cities": active_cities,
            "coming_soon": coming_soon,
        }

    @staticmethod
    def get_workshops_missing_songs():
        """Get workshops that are missing song information."""
        client = get_mongo_client()
        
        # Find workshops where song_name is null, empty, or missing
        workshops = client["dance_app"]["workshops"].find({
            "$and": [
                {"is_archived": {"$ne": True}},
                {"$or": [
                    {"song_name": {"$exists": False}},
                    {"song_name": None},
                    {"song_name": ""},
                    {"song_name": {"$regex": "^\\s*$"}}  # Only whitespace
                ]}
            ]
        })
        
        return list(workshops)

    @staticmethod
    def get_workshop_by_uuid(uuid: str) -> Optional[Dict[str, Any]]:
        """Get a single workshop by its UUID.

        Args:
            uuid: The unique identifier of the workshop

        Returns:
            Raw workshop document from database or None if not found
        """
        client = get_mongo_client()

        # Find the workshop document
        workshop_doc = client["discovery"]["workshops_v2"].find_one({"uuid": uuid, "is_archived": {"$ne": True}})
        if not workshop_doc:
            return None

        return workshop_doc

    @staticmethod
    def get_total_workshop_count() -> int:
        """Get the total count of workshops in the database."""
        client = get_mongo_client()

        return client["discovery"]["workshops_v2"].count_documents({})
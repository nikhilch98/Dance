"""Good Move Studios (goodmove_studios) API workshop scraper.

Fetches open Bangalore workshops directly from https://goodmovestudios.in/api/getWorkshop
without requiring Selenium or screenshot-based AI extraction.
"""

from datetime import datetime, timedelta
import re
import time
from typing import Any, Dict, List, Optional, Set, Tuple

import pytz
import requests

from .base_studio import BaseStudio, ScrapeError, StudioConfig
from .rtribe import match_artists


IST = pytz.timezone("Asia/Kolkata")


def _parse_utc_to_ist(start_time_str: str, duration_min: Any) -> Optional[Dict[str, Any]]:
    """Convert UTC ISO timestamp + duration_min into IST time_details dict."""
    if not start_time_str:
        return None
    s = str(start_time_str).strip()
    if s.endswith("Z"):
        s = s[:-1] + "+00:00"
    dt_utc = datetime.fromisoformat(s)
    if dt_utc.tzinfo is None:
        dt_utc = pytz.UTC.localize(dt_utc)
    dt_start = dt_utc.astimezone(IST)
    try:
        mins = int(float(duration_min)) if duration_min not in (None, "") else 120
    except (TypeError, ValueError):
        mins = 120
    dt_end = dt_start + timedelta(minutes=mins)
    return {
        "day": dt_start.day,
        "month": dt_start.month,
        "year": dt_start.year,
        "start_time": dt_start.strftime("%I:%M %p"),
        "end_time": dt_end.strftime("%I:%M %p"),
    }


def _extract_song_from_title(title: str) -> str:
    """Strip dance style and 'Workshop' suffixes from Good Move titles."""
    s = (title or "").strip()
    s = re.sub(
        r"\s+(?:bharatanatyam|semi[-\s]?classical(?:\s+sitting)?|classical|contemporary|"
        r"bollywood|hip[-\s]?hop|heels|urban|kathak|dance|choreo(?:graphy)?)\s+workshop\b.*$",
        "",
        s,
        flags=re.IGNORECASE,
    )
    s = re.sub(r"\s+workshop\b.*$", "", s, flags=re.IGNORECASE)
    return re.sub(r"\s+", " ", s).strip()


def _extract_artist_from_description(description: str, title: str) -> Optional[str]:
    """Extract choreographer name from Good Move's ABOUT THIS WORKSHOP description."""
    desc = re.sub(r"\s+", " ", (description or "").strip())
    if desc:
        # "Semiclassical Workshop on Alfaaz with Sohum Deb!"
        m = re.search(r"\b(?:with|by)\s+([A-Z][A-Za-z.&'-]+(?:\s+[A-Z][A-Za-z.&'-]+){0,3})", desc)
        if m:
            return m.group(1).strip(" !.,")
        # "Aiswarya Rashmi bringing a Bharatanatyam Choreo on Thaalam Trip!"
        m = re.match(r"^([A-Z][A-Za-z.&'-]+(?:\s+[A-Z][A-Za-z.&'-]+){0,3})\s+(?:bringing|teaching|presents|is|will)\b", desc)
        if m:
            return m.group(1).strip(" !.,")
    # Fallback: "with <Name>" in title
    m = re.search(r"\b(?:with|by)\s+([A-Z][A-Za-z.&'-]+(?:\s+[A-Z][A-Za-z.&'-]+){0,3})", title or "")
    if m:
        return m.group(1).strip(" !.,")
    return None


def _format_tickets(tickets: Optional[List[Dict[str, Any]]]) -> Optional[str]:
    """Build clean single-class + combo pricing_info from Good Move tickets[] list."""
    enabled_tickets = [t for t in (tickets or []) if t.get("enabled", True)]
    single_lines: List[str] = []
    combo_lines: List[str] = []
    seen: Set[str] = set()

    for t in enabled_tickets:
        name = (t.get("name") or "").strip()
        desc = (t.get("description") or "").strip()
        price_val = t.get("discounted_price") if t.get("discounted_price") not in (None, 0) else t.get("price")
        if price_val is None:
            continue
        price_int = int(round(float(price_val)))
        is_combo = "combo" in name.lower()

        if is_combo:
            line = f"{name}: ₹{price_int}"
            if line not in seen:
                seen.add(line)
                combo_lines.append(line)
        else:
            if "early bird" in desc.lower() or "offer" in name.lower():
                label = "Early Bird"
            elif "regular" in name.lower():
                label = "Regular"
            else:
                label = name
            line = f"₹{price_int} ({label})" if label else f"₹{price_int}"
            if line not in seen:
                seen.add(line)
                single_lines.append(line)

    # Put Early Bird before Regular, then at most 2 combo lines so UI stays scannable
    single_lines.sort(key=lambda x: (0 if "Early Bird" in x else 1, x))
    all_lines = single_lines + combo_lines[:2]
    return "\n".join(all_lines) if all_lines else None


class GoodMoveStudio(BaseStudio):
    """Direct JSON API scraper for Good Move Studios."""

    API_URL = "https://goodmovestudios.in/api/getWorkshop"

    def __init__(
        self,
        start_url: str = "https://goodmovestudios.in/",
        studio_id: str = "goodmove_studios",
        regex_match_link: str = "https://goodmovestudios.in/workshop/",
        max_depth: int = 1,
    ):
        super().__init__(
            StudioConfig(
                start_url=start_url,
                studio_id=studio_id,
                regex_match_link=regex_match_link,
                max_depth=max_depth,
            )
        )

    def _fetch_all_items(self) -> List[Dict[str, Any]]:
        resp = requests.get(self.API_URL, timeout=20)
        resp.raise_for_status()
        payload = resp.json()
        data_block = payload.get("data", [])
        items = data_block.get("data", []) if isinstance(data_block, dict) else data_block
        return list(items or [])

    def scrape_links(self) -> List[str]:
        try:
            items = self._fetch_all_items()
            links = [
                f"https://goodmovestudios.in/workshop/{it['id']}"
                for it in items
                if it.get("id")
                and it.get("enabled", True)
                and (it.get("booking_status") or "").lower() == "open"
                and (it.get("city_slug") or "").lower() == "bangalore"
            ]
            print(f"Found {len(links)} workshop links for {self.config.studio_id}")
            return links
        except Exception as e:
            raise ScrapeError(f"{self.config.studio_id}: {e}") from e

    def fetch_structured_workshops(
        self, artists_data: List[Dict[str, Any]], version: int = 1
    ) -> Tuple[List[Dict[str, Any]], Dict[str, str], Dict[str, str], Set[Tuple[str, Optional[str]]]]:
        """Fetch and normalize all open Bangalore workshops from Good Move's public API."""
        try:
            items = self._fetch_all_items()
        except Exception as e:
            raise ScrapeError(f"{self.config.studio_id} API fetch failed: {e}") from e

        now_ist = datetime.now(IST)
        today_tuple = (now_ist.year, now_ist.month, now_ist.day)

        workshop_updates: List[Dict[str, Any]] = []
        ignored_links: Dict[str, str] = {}
        old_links: Dict[str, str] = {}
        missing_artists: Set[Tuple[str, Optional[str]]] = set()

        for item in items:
            wid = item.get("id")
            if not wid:
                continue
            link = f"https://goodmovestudios.in/workshop/{wid}"

            if not item.get("enabled", True):
                ignored_links[link] = "workshop disabled"
                continue
            if (item.get("booking_status") or "").lower() != "open":
                ignored_links[link] = f"booking status: {item.get('booking_status')}"
                continue
            if (item.get("city_slug") or "").lower() != "bangalore":
                ignored_links[link] = f"not in Bangalore (city_slug={item.get('city_slug')})"
                continue

            time_detail = _parse_utc_to_ist(item.get("start_time"), item.get("duration_min"))
            if not time_detail:
                ignored_links[link] = "error: missing start_time"
                continue

            ymd = (time_detail["year"], time_detail["month"], time_detail["day"])
            if ymd < today_tuple:
                reason = f"past event - date was {ymd[2]}/{ymd[1]}/{ymd[0]}"
                old_links[link] = reason
                ignored_links[link] = reason
                continue

            title = item.get("title") or ""
            description = item.get("description") or ""
            song_clean = _extract_song_from_title(title)
            artist_raw = _extract_artist_from_description(description, title)
            artist_ids = match_artists(artist_raw, artists_data)
            pricing = _format_tickets(item.get("tickets"))

            doc = {
                "payment_link": link,
                "payment_link_type": "url",
                "studio_id": self.config.studio_id,
                "city": self.config.city,
                "uuid": f"{self.config.studio_id}/{wid}",
                "event_type": "workshop",
                "time_details": [time_detail],
                "by": artist_raw.lower() if artist_raw else None,
                "song": song_clean.lower() if song_clean else None,
                "pricing_info": pricing,
                "artist_id_list": artist_ids,
                "updated_at": time.time(),
                "version": version,
                "choreo_insta_link": None,
                "is_archived": False,
            }
            workshop_updates.append(doc)
            if not artist_ids:
                missing_artists.add((link, artist_raw))

        return workshop_updates, ignored_links, old_links, missing_artists

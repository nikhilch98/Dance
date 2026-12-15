"""Peach Dance Studio (peachdancestudio) Linktree workshop scraper — Delhi NCR.

Reads the official Linktree (https://linktr.ee/Peachdancestudio) `__NEXT_DATA__`
JSON where every active workshop link is formatted as:
  '19th Dec | 12:00 - 2:00 PM | Jhumka Gira Re by Arpita Dubey'
pointing to a pre-filled WhatsApp registration URL (`https://wa.me/918287179858?text=...`).
"""

from datetime import date, datetime
import hashlib
import json
import re
import time
from typing import Any, Dict, List, Optional, Set, Tuple

import pytz
import requests

from .base_studio import BaseStudio, ScrapeError, StudioConfig
from .rtribe import match_artists


IST = pytz.timezone("Asia/Kolkata")
HEADERS = {
    "User-Agent": (
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
    ),
    "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8",
    "Accept-Language": "en-US,en;q=0.9",
    "Upgrade-Insecure-Requests": "1",
}


def _fetch_linktree_html(url: str) -> str:
    """Fetch Linktree HTML via requests with browser headers, falling back to Selenium on 403/406."""
    resp = requests.get(url, headers=HEADERS, timeout=20)
    if resp.status_code in (403, 406):
        from utils.utils import fetch_url_with_selenium
        _, html = fetch_url_with_selenium(url, timeout=30)
        if not html:
            resp.raise_for_status()
        return html
    resp.raise_for_status()
    return resp.text

MONTH_MAP = {
    "jan": 1, "january": 1,
    "feb": 2, "february": 2,
    "mar": 3, "march": 3,
    "apr": 4, "april": 4,
    "may": 5,
    "jun": 6, "june": 6,
    "jul": 7, "july": 7,
    "aug": 8, "august": 8,
    "sep": 9, "sept": 9, "september": 9,
    "oct": 10, "october": 10,
    "nov": 11, "november": 11,
    "dec": 12, "december": 12,
}


def _infer_year(month: int, day: int, today: date) -> int:
    """Resolve year around Dec/Jan rollover without turning recent past events into next year."""
    year = today.year
    try:
        candidate = date(year, month, day)
    except ValueError:
        return year
    delta = (candidate - today).days
    # If date appears > 180 days in the past (e.g. Jan date viewed in Dec), it's next year.
    if delta < -180:
        return year + 1
    # If date appears > 180 days in the future (e.g. Dec date viewed in Jan), it was last year.
    if delta > 180:
        return year - 1
    return year


def _parse_time_range(raw: str) -> Tuple[Optional[str], Optional[str]]:
    """Parse '12:00 - 2:00 PM' or '4:00-6:00 PM' into ('12:00 PM', '02:00 PM')."""
    m = re.search(
        r"(\d{1,2})(?::(\d{2}))?\s*(AM|PM)?\s*(?:-|–|—|to)\s*(\d{1,2})(?::(\d{2}))?\s*(AM|PM)",
        raw or "",
        re.IGNORECASE,
    )
    if not m:
        return None, None
    sh, sm = int(m.group(1)), int(m.group(2) or "0")
    eh, em = int(m.group(4)), int(m.group(5) or "0")
    e_ampm = m.group(6).upper()
    s_ampm = m.group(3).upper() if m.group(3) else e_ampm
    # Handle 11:00 - 1:00 PM -> start is AM, end is PM; 12:00 - 2:00 PM -> both PM
    if not m.group(3) and e_ampm == "PM" and sh > eh and sh != 12:
        s_ampm = "AM"
    return f"{sh:02d}:{sm:02d} {s_ampm}", f"{eh:02d}:{em:02d} {e_ampm}"


def _parse_peach_title(title: str, today: date) -> Optional[Dict[str, Any]]:
    """Parse '19th Dec | 12:00 - 2:00 PM | Jhumka Gira Re by Arpita Dubey'."""
    cleaned = re.sub(r"\s+", " ", (title or "")).strip()
    # Peach uses '|' or occasionally capital 'I' as pipe separator
    parts = [p.strip() for p in re.split(r"\s*(?:\||(?<=\s)I(?=\s))\s*", cleaned) if p.strip()]
    if len(parts) < 2:
        return None

    # Find date part
    dm = re.search(
        r"\b(\d{1,2})(?:st|nd|rd|th)?\s+([A-Za-z]{3,9})(?:\s+(\d{4}))?\b",
        parts[0],
        re.IGNORECASE,
    )
    if not dm:
        return None
    day = int(dm.group(1))
    month = MONTH_MAP.get(dm.group(2).lower())
    if not month:
        return None
    year = int(dm.group(3)) if dm.group(3) else _infer_year(month, day, today)

    # Find time part and song/artist part
    time_part = parts[1] if len(parts) >= 3 else ""
    info_part = " ".join(parts[2:]) if len(parts) >= 3 else parts[1]
    start_t, end_t = _parse_time_range(time_part)
    if not start_t:
        # Try extracting time from whole title
        start_t, end_t = _parse_time_range(cleaned)

    song = ""
    artist = ""
    am = re.search(r"^(.+?)\s+(?:by|with)\s+(.+)$", info_part, re.IGNORECASE)
    if am:
        song = re.sub(r"\s+workshop\b.*$", "", am.group(1), flags=re.IGNORECASE).strip(" -|")
        artist = am.group(2).strip(" -|")
    else:
        song = info_part.strip()

    return {
        "ymd": (year, month, day),
        "start_time": start_t,
        "end_time": end_t,
        "song": song,
        "artist": artist,
    }


class PeachStudio(BaseStudio):
    """Direct Linktree scraper for Peach Dance Studio (Rohini, Delhi)."""

    LINKTREE_URL = "https://linktr.ee/Peachdancestudio"

    def __init__(self, studio_id: str = "peachdancestudio", city: str = "delhi-ncr"):
        config = StudioConfig(
            start_url=self.LINKTREE_URL,
            studio_id=studio_id,
            regex_match_link="https://wa.me/",
            max_depth=1,
            max_workers=1,
            city=city,
        )
        super().__init__(config)

    def scrape_links(self) -> List[str]:
        return [self.LINKTREE_URL]

    def fetch_structured_workshops(
        self, artists_data: List[Dict[str, Any]], version: int = 1
    ) -> Tuple[List[Dict[str, Any]], Dict[str, str], Dict[str, str], Set[Tuple[str, Optional[str]]]]:
        """Fetch active workshops directly from Peach Dance Studio's Linktree."""
        try:
            html = _fetch_linktree_html(self.LINKTREE_URL)
            m = re.search(r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>', html, re.S)
            if not m:
                raise ValueError("Linktree __NEXT_DATA__ not found")
            nd = json.loads(m.group(1))
            links = nd.get("props", {}).get("pageProps", {}).get("links", [])
        except Exception as e:
            raise ScrapeError(f"{self.config.studio_id} Linktree fetch failed: {e}") from e

        today = datetime.now(IST).date()
        today_tuple = (today.year, today.month, today.day)

        workshop_updates: List[Dict[str, Any]] = []
        ignored_links: Dict[str, str] = {}
        old_links: Dict[str, str] = {}
        missing_artists: Set[Tuple[str, Optional[str]]] = set()

        for entry in links:
            title = (entry.get("title") or "").strip()
            url = (entry.get("url") or "").strip()
            if not title or not url:
                continue

            parsed = _parse_peach_title(title, today)
            if not parsed:
                ignored_links[f"{self.LINKTREE_URL}#{title[:40]}"] = f"could not parse title: {title}"
                continue

            ymd = parsed["ymd"]
            if ymd < today_tuple:
                reason = f"past event - date was {ymd[2]}/{ymd[1]}/{ymd[0]}"
                old_links[f"{self.LINKTREE_URL}#{title[:40]}"] = reason
                ignored_links[f"{self.LINKTREE_URL}#{title[:40]}"] = reason
                continue

            if not parsed["start_time"]:
                ignored_links[f"{self.LINKTREE_URL}#{title[:40]}"] = f"missing start_time in title: {title}"
                continue

            artist_raw = parsed["artist"]
            song_clean = parsed["song"]
            artist_ids = match_artists(artist_raw, artists_data)
            slug_hash = hashlib.md5(f"{ymd}-{parsed['start_time']}-{song_clean}-{artist_raw}".encode()).hexdigest()[:10]

            doc = {
                "payment_link": url,
                "payment_link_type": "url",
                "studio_id": self.config.studio_id,
                "city": self.config.city,
                "uuid": f"{self.config.studio_id}/{slug_hash}",
                "event_type": "workshop",
                "time_details": [
                    {
                        "day": ymd[2],
                        "month": ymd[1],
                        "year": ymd[0],
                        "start_time": parsed["start_time"],
                        "end_time": parsed["end_time"],
                    }
                ],
                "by": artist_raw.lower() if artist_raw else None,
                "song": song_clean.lower() if song_clean else None,
                "pricing_info": None,
                "artist_id_list": artist_ids,
                "updated_at": time.time(),
                "version": version,
                "choreo_insta_link": None,
                "is_archived": False,
            }
            workshop_updates.append(doc)
            if not artist_ids and artist_raw:
                missing_artists.add((url, artist_raw))

        print(f"Fetched {len(workshop_updates)} upcoming workshops for {self.config.studio_id}")
        return workshop_updates, ignored_links, old_links, missing_artists
